#!/usr/bin/env python3
"""Show the ten Pi sessions whose transcripts were written to most recently."""

import argparse
from datetime import datetime
import json
import os
from pathlib import Path
import re


def session_summary(path):
    name = None
    prompt = None
    with path.open(encoding="utf-8") as transcript:
        try:
            header = json.loads(next(transcript, ""))
        except json.JSONDecodeError:
            return None
        if not isinstance(header, dict) or header.get("type") != "session":
            return None

        for line in transcript:
            try:
                entry = json.loads(line)
            except json.JSONDecodeError:
                # An active session may be in the middle of writing a line.
                continue
            if not isinstance(entry, dict):
                continue
            if entry.get("type") == "session_info":
                name = entry.get("name")
            elif entry.get("type") == "message":
                message = entry.get("message")
                if isinstance(message, dict) and message.get("role") == "user":
                    prompt = message.get("content")

    if isinstance(prompt, list):
        prompt = "\n".join(
            block.get("text", "") if block.get("type") == "text" else "[attachment]"
            for block in prompt
        )
    return name or "(unnamed)", header.get("cwd") or "(unknown)", prompt or "(no prompt saved)"


def terminal_text(value):
    return re.sub(r"[\x00-\x08\x0b-\x1f\x7f-\x9f]", "", value)


def main():
    agent_dir = Path(os.environ.get("PI_CODING_AGENT_DIR") or Path.home() / ".pi/agent")
    sessions_dir = os.environ.get("PI_CODING_AGENT_SESSION_DIR") or agent_dir / "sessions"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "directory", nargs="?", type=Path, default=sessions_dir,
        help="session directory (defaults to Pi's session storage)",
    )
    directory = parser.parse_args().directory.expanduser()
    if not directory.is_dir():
        parser.error(f"session directory does not exist: {directory}")

    candidates = []
    for path in directory.rglob("*.jsonl"):
        try:
            if path.is_file():
                candidates.append((path.stat().st_mtime_ns, path))
        except FileNotFoundError:
            continue

    shown = 0
    for modified, path in sorted(candidates, reverse=True):
        try:
            summary = session_summary(path)
        except FileNotFoundError:
            continue
        if summary is None:
            continue
        name, cwd, prompt = summary
        timestamp = datetime.fromtimestamp(modified / 1_000_000_000).astimezone()
        print(f"{timestamp.isoformat(sep=' ', timespec='seconds')}  {terminal_text(name)}")
        print(f"  CWD: {terminal_text(cwd)}")
        for line in terminal_text(prompt).splitlines():
            print(f"  {line}")
        print()
        shown += 1
        if shown == 10:
            break


if __name__ == "__main__":
    main()
