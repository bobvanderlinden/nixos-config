#!/usr/bin/env python3
"""
Publish Claude Code session status to statebus, like Pi's session-status extension.

Claude Code runs a hook as a short-lived process, but statebus removes a key as
soon as its publisher disconnects. The first hook of a session therefore starts
a small daemon that holds the statebus connection for that session. Later hooks
send their events to the daemon over a per-session control socket. The daemon
exits, removing the key, on SessionEnd or when the Claude process exits.

While the session is working, or waiting on subagents or background tasks, the
daemon also holds a
systemd sleep inhibitor, like Pi's and OpenCode's systemd-inhibit plugins, so
the system does not suspend or hibernate mid-task. Only sleep is inhibited, not
idle, so the screen can still blank and lock. The lock is released while Claude
waits for the user (idle, a permission prompt or a question), unless a Bash
command is still running. Stop reports the background tasks still running, and
a finished task starts a new turn whose Stop reports the rest. No hook fires
when a task ends while Claude is idle, though, and shell commands Claude moves
to the background on a timeout are not listed, so the daemon also looks for
Bash commands among the Claude process's children every few seconds. The lock
is held by a
`systemd-inhibit ... cat` child whose stdin is a pipe: closing the pipe, or the
daemon dying for any reason, makes cat exit and releases the lock.

Usage:
  session-status.py hook                      (reads hook JSON on stdin)
  session-status.py daemon SESSION_ID PID
"""

import asyncio
import fcntl
import json
import os
import re
import socket
import subprocess
import sys
import time
from pathlib import Path

RUNTIME_DIR = Path(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}")
STATEBUS_SOCKET = RUNTIME_DIR / "statebus-pub.sock"
CONTROL_DIR = RUNTIME_DIR / "claude-session-status"
RECONNECT_DELAY = 2
INHIBIT_STATUSES = {"working", "waiting"}
INHIBIT_POLL_INTERVAL = 5
# Claude Code starts every Bash tool command as `bash -c source <shell snapshot> ...`.
SHELL_SNAPSHOT_MARKER = b"/.claude/shell-snapshots/"
TITLE_LENGTH = 80
SHELLS = {"sh", "bash", "dash", "zsh", "fish", "nu", "env", "timeout"}
FORWARDED_FIELDS = (
    "hook_event_name",
    "cwd",
    "transcript_path",
    "prompt",
    "tool_name",
    "notification_type",
    "agent_id",
    "source",
    "background_tasks",
)


def control_socket(session_id: str) -> Path:
    return CONTROL_DIR / f"{session_id}.sock"


# --- hook side -----------------------------------------------------------------


def send_control(path: Path, message: dict) -> bool:
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
            connection.settimeout(1)
            connection.connect(str(path))
            connection.sendall((json.dumps(message) + "\n").encode())
        return True
    except OSError:
        return False


def parent_pid(pid: int) -> int:
    stat = Path(f"/proc/{pid}/stat").read_text()
    # The command name can contain spaces and parentheses; fields follow the last ')'.
    return int(stat[stat.rindex(")") + 2 :].split()[1])


def claude_pid() -> int:
    """Find the Claude Code process among this hook's ancestors."""
    fallback = None
    pid = os.getppid()
    while pid > 1:
        try:
            comm = Path(f"/proc/{pid}/comm").read_text().strip()
            try:
                exe = os.path.basename(os.readlink(f"/proc/{pid}/exe"))
            except OSError:
                exe = ""
            if "claude" in comm or "claude" in exe:
                return pid
            if fallback is None and comm not in SHELLS:
                fallback = pid
            pid = parent_pid(pid)
        except (OSError, ValueError):
            break
    return fallback or os.getppid()


def hook() -> None:
    try:
        event = json.load(sys.stdin)
    except ValueError:
        return
    session_id = event.get("session_id")
    if not isinstance(session_id, str) or not re.fullmatch(r"[A-Za-z0-9_-]+", session_id):
        return

    message = {field: event[field] for field in FORWARDED_FIELDS if field in event}
    path = control_socket(session_id)
    if send_control(path, message) or message.get("hook_event_name") == "SessionEnd":
        return

    CONTROL_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    subprocess.Popen(
        [sys.executable, os.path.abspath(__file__), "daemon", session_id, str(claude_pid())],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    for _ in range(100):
        time.sleep(0.02)
        if send_control(path, message):
            return


# --- daemon side ---------------------------------------------------------------


def repository_for_directory(cwd: str) -> str:
    try:
        result = subprocess.run(
            ["git", "config", "--get", "remote.origin.url"],
            cwd=cwd,
            capture_output=True,
            text=True,
            timeout=2,
        )
        remote = result.stdout.strip() if result.returncode == 0 else ""
    except (OSError, subprocess.SubprocessError):
        remote = ""
    if remote:
        if "://" in remote:
            remote_path = re.sub(r"^[^:]+://[^/]*", "", remote)
        else:
            match = re.fullmatch(r"(?:[^@/]+@)?[^:/]+:(.+)", remote)
            remote_path = match.group(1) if match else ""
        parts = [part for part in re.sub(r"\.git$", "", remote_path.rstrip("/")).split("/") if part]
        if parts:
            return "/".join(parts[-2:])
    return os.path.basename(cwd.rstrip("/")) or cwd


def prompt_title(prompt: str) -> str | None:
    line = next((line.strip() for line in prompt.splitlines() if line.strip()), "")
    if not line:
        return None
    return line if len(line) <= TITLE_LENGTH else line[: TITLE_LENGTH - 1] + "…"


class Daemon:
    def __init__(self, session_id: str, pid: int) -> None:
        self.session_id = session_id
        self.pid = pid
        self.key = f"claude:{session_id}"
        self.window_address = os.environ.get("HYPR_WINDOW_ADDRESS")
        self.cwd = ""
        self.repository = ""
        self.transcript = ""
        self.transcript_offset = 0
        self.custom_title = None
        self.ai_title = None
        self.first_prompt = None
        self.turn_active = False
        self.pending = None  # "permission", "question" or "error"
        self.subagents: set[str] = set()
        self.background_tasks: set[str] = set()
        self.writer: asyncio.StreamWriter | None = None
        self.published: dict | None = None
        self.inhibitor: subprocess.Popen | None = None
        self.stop = asyncio.Event()

    # Status --------------------------------------------------------------------

    def session_status(self) -> str:
        if self.pending:
            return self.pending
        if self.turn_active:
            return "working"
        if self.subagents or self.background_tasks:
            return "waiting"
        return "idle"

    def title(self) -> str:
        return self.custom_title or self.ai_title or self.first_prompt or "Untitled session"

    def apply(self, message: dict) -> None:
        cwd = message.get("cwd")
        if isinstance(cwd, str) and cwd and cwd != self.cwd:
            self.cwd = cwd
            self.repository = repository_for_directory(cwd)
        tasks = message.get("background_tasks")
        if isinstance(tasks, list):
            self.background_tasks = {
                str(task.get("id"))
                for task in tasks
                if isinstance(task, dict) and task.get("status", "running") == "running"
            }
        transcript = message.get("transcript_path")
        if isinstance(transcript, str) and transcript != self.transcript:
            self.transcript = transcript
            self.transcript_offset = 0

        name = message.get("hook_event_name")
        agent_id = message.get("agent_id")
        if name == "SessionStart":
            self.turn_active = False
            self.pending = None
            self.subagents.clear()
            self.background_tasks.clear()
        elif name == "UserPromptSubmit":
            self.turn_active = True
            self.pending = None
            if self.first_prompt is None and isinstance(message.get("prompt"), str):
                self.first_prompt = prompt_title(message["prompt"])
        elif name == "PreToolUse":
            if message.get("tool_name") == "AskUserQuestion":
                self.pending = "question"
            elif self.pending != "error":
                self.pending = None
        elif name in ("PostToolUse", "PostToolUseFailure", "PermissionDenied"):
            if self.pending != "error":
                self.pending = None
        elif name == "PermissionRequest":
            self.pending = "permission"
        elif name == "Notification":
            notification = message.get("notification_type")
            if notification == "permission_prompt":
                self.pending = "permission"
            elif notification == "elicitation_dialog":
                self.pending = "question"
        elif name == "SubagentStart" and isinstance(agent_id, str):
            self.subagents.add(agent_id)
        elif name == "SubagentStop" and isinstance(agent_id, str):
            self.subagents.discard(agent_id)
        elif name == "Stop":
            self.turn_active = False
            self.pending = None
        elif name == "StopFailure":
            self.turn_active = False
            self.pending = "error"
        elif name == "SessionEnd":
            self.stop.set()
            return

        self.read_titles()
        self.update_inhibitor()
        self.publish()

    def read_titles(self) -> None:
        """Read title entries appended to the transcript since the last read."""
        if not self.transcript:
            return
        try:
            with open(self.transcript, "rb") as transcript:
                transcript.seek(self.transcript_offset)
                data = transcript.read()
        except OSError:
            return
        end = data.rfind(b"\n")
        if end < 0:
            return
        self.transcript_offset += end + 1
        for line in data[:end].split(b"\n"):
            if b'"custom-title"' not in line and b'"ai-title"' not in line:
                continue
            try:
                entry = json.loads(line)
            except ValueError:
                continue
            if entry.get("type") == "custom-title" and entry.get("customTitle"):
                self.custom_title = entry["customTitle"]
            elif entry.get("type") == "ai-title" and entry.get("aiTitle"):
                self.ai_title = entry["aiTitle"]

    # Sleep inhibitor ------------------------------------------------------------

    def child_pids(self) -> list[int]:
        try:
            children = Path(f"/proc/{self.pid}/task/{self.pid}/children").read_text()
            return [int(pid) for pid in children.split()]
        except (OSError, ValueError):
            pass
        pids = []
        for entry in Path("/proc").iterdir():
            if entry.name.isdigit():
                try:
                    if parent_pid(int(entry.name)) == self.pid:
                        pids.append(int(entry.name))
                except (OSError, ValueError):
                    continue
        return pids

    def shell_running(self) -> bool:
        """Whether a Bash tool command, in the foreground or background, is running."""
        for pid in self.child_pids():
            try:
                if SHELL_SNAPSHOT_MARKER in Path(f"/proc/{pid}/cmdline").read_bytes():
                    return True
            except OSError:
                continue
        return False

    def update_inhibitor(self) -> None:
        if self.session_status() in INHIBIT_STATUSES or self.shell_running():
            self.acquire_inhibitor()
        else:
            self.release_inhibitor()

    def acquire_inhibitor(self) -> None:
        if self.inhibitor is not None and self.inhibitor.poll() is None:
            return
        try:
            self.inhibitor = subprocess.Popen(
                [
                    "systemd-inhibit",
                    "--what=sleep",
                    "--who=claude",
                    f"--why=Claude Code is working in {self.repository or 'a session'}",
                    "--mode=block",
                    "cat",
                ],
                stdin=subprocess.PIPE,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        except OSError:
            self.inhibitor = None

    def release_inhibitor(self) -> None:
        inhibitor, self.inhibitor = self.inhibitor, None
        if inhibitor is None:
            return
        # EOF makes cat exit, after which systemd-inhibit releases the lock.
        if inhibitor.stdin:
            inhibitor.stdin.close()
        try:
            inhibitor.wait(timeout=1)
        except subprocess.TimeoutExpired:
            inhibitor.kill()
            inhibitor.wait()

    async def poll_inhibitor(self) -> None:
        while True:
            await asyncio.sleep(INHIBIT_POLL_INTERVAL)
            self.update_inhibitor()

    # statebus -----------------------------------------------------------------

    def write(self, message: dict) -> None:
        if self.writer and not self.writer.is_closing():
            self.writer.write((json.dumps(message) + "\n").encode())

    def publish(self, force: bool = False) -> None:
        status = self.session_status()
        snapshot = {"title": self.title(), "repository": self.repository, "sessionStatus": status}
        changed = self.published is None or any(
            self.published[field] != value for field, value in snapshot.items()
        )
        if changed:
            self.published = {**snapshot, "updatedAt": int(time.time() * 1000)}
        if changed or force:
            # agents-idle and older consumers read the legacy state fields.
            agent_status = "busy" if status == "working" else status
            self.write(
                {
                    "type": "update",
                    "key": self.key,
                    **self.published,
                    "agent": "claude",
                    "windowAddress": self.window_address,
                    "cwd": self.cwd,
                    "state": agent_status,
                    "agentStatus": agent_status,
                    "agentState": agent_status,
                    "sessionState": status,
                }
            )

    async def statebus(self) -> None:
        while True:
            try:
                reader, writer = await asyncio.open_unix_connection(str(STATEBUS_SOCKET))
            except OSError:
                await asyncio.sleep(RECONNECT_DELAY)
                continue
            self.writer = writer
            if self.published is not None:
                self.publish(force=True)
            try:
                await reader.read()
            except OSError:
                pass
            self.writer = None
            writer.close()
            await asyncio.sleep(RECONNECT_DELAY)

    # Control socket -----------------------------------------------------------

    async def handle_control(self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        try:
            async for line in reader:
                try:
                    message = json.loads(line)
                except ValueError:
                    continue
                if isinstance(message, dict):
                    self.apply(message)
        except OSError:
            pass
        finally:
            writer.close()

    async def run(self) -> None:
        CONTROL_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
        lock = open(CONTROL_DIR / f"{self.session_id}.lock", "w")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            return  # Another daemon already serves this session.

        path = control_socket(self.session_id)
        path.unlink(missing_ok=True)
        server = await asyncio.start_unix_server(self.handle_control, path=str(path))
        os.chmod(path, 0o600)

        loop = asyncio.get_running_loop()
        try:
            pidfd = os.pidfd_open(self.pid)
            loop.add_reader(pidfd, self.stop.set)
        except OSError:
            self.stop.set()

        statebus = asyncio.create_task(self.statebus())
        poll_inhibitor = asyncio.create_task(self.poll_inhibitor())
        try:
            await self.stop.wait()
        finally:
            server.close()
            path.unlink(missing_ok=True)
            if self.writer:
                self.write({"type": "remove", "key": self.key})
                try:
                    await asyncio.wait_for(self.writer.drain(), 1)
                except (OSError, asyncio.TimeoutError):
                    pass
            statebus.cancel()
            poll_inhibitor.cancel()
            self.release_inhibitor()
            lock.close()


def main() -> None:
    if len(sys.argv) >= 2 and sys.argv[1] == "hook":
        try:
            hook()
        except Exception:
            pass  # Never let status reporting break a Claude Code session.
    elif len(sys.argv) == 4 and sys.argv[1] == "daemon":
        asyncio.run(Daemon(sys.argv[2], int(sys.argv[3])).run())
    else:
        print(__doc__, file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
