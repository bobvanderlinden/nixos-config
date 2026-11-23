# Subagent

The `subagent` tool is registered when Pi starts. Supply a self-contained task
and name skills in it when needed, optionally with an agent definition. Each
child starts a fresh conversation with normal project instructions and Pi
resources.

## Launch and manage

```json
{
  "action": "launch",
  "name": "Investigate display settings",
  "task": "Read the hyprctl skill and investigate the monitor configuration. Do not change files.",
  "worktree": false,
  "provider": "openai-codex",
  "model": "gpt-6.1-sol",
  "thinking": "medium"
}
```

`action` defaults to `launch`. `name` defaults to the agent name or the task's
first line. Launch returns a task ID immediately. Provider, exact model ID, and thinking level
default to the parent's selection at launch. The child checks availability and
supported thinking levels before receiving the task. Unsupported settings fail
rather than silently selecting a different model or thinking level.

- `list` lists this parent session's tasks. `/subagent` displays the same list.
- `status` with `id` returns state, working directory, and child session path.
- `result` with `id` returns bounded answer/message excerpts and full log paths.
- `message` with `id` and `text` sends another prompt to the same session.
  `mode: "steer"` delivers at the next turn boundary;
  `mode: "followUp"` waits for the current work to finish and is the default.
- `stop` with `id` requests cancellation, including child subprocesses.
  Cancellation is asynchronous and produces a notification when confirmed.

A launch or queued-message receipt is not a completion acknowledgement. Delivery
receipts are written to `messages.jsonl`. Completion and incoming child messages
wake the parent automatically. Yield instead of polling. The final answer
reports task findings; a completed agent run alone does not prove task success.

Children have a `subagent_message` tool with `kind: "progress"` or `"question"`
and `text`. Questions do not block the tool call. A child that needs an answer
should end its turn; the parent replies through `message`. Replies remain in the
child's session, and incoming messages are saved in the parent's transcript.
Nested launch tools are not registered in children. This is an orchestration
restriction, not a sandbox against a child launching processes through its shell.

## Agent definitions

`agent` names a definition in the same format as Pi's example subagent extension:

```markdown
---
name: scout
description: Fast codebase recon
tools: read, grep, find, ls, bash
model: claude-haiku-4-5
thinking: low
---
Appended to the child's system prompt.
```

Definitions are read from these directories, from highest to lowest precedence:

1. `.pi/agents/*.md` in `cwd`, then in each parent directory up to and including
   `$HOME`. Outside `$HOME` only `cwd` itself is read. A nearer
   directory overrides definitions with the same name further up. `cwd` does not
   need to exist, so its existing parents still supply definitions.
2. `~/.pi/agent/agents/*.md`, or `$PI_CODING_AGENT_DIR/agents`.

`model` is `provider/id` or a bare ID that matches one available model, preferring
the parent's provider. Explicit `provider`, `model`, and `thinking` parameters
override the definition. A definition with a model but no thinking level keeps
that model's default level; otherwise the parent's level applies. `tools`
replaces the child's tool selection; `subagent_message` is always added so the
child can still reach the parent.

Project definitions are controlled by the repository. With a UI, launching one
asks for confirmation unless the session's project is trusted and the definition
comes from the nearest `.pi/agents` of the session's directory.
`confirmProjectAgents: false` skips the question. Without a UI there is no
confirmation.

## Worktrees

Omitting `worktree`, or setting it to `false`, shares `cwd`, which defaults to the
parent's working directory. Use one writer per checkout. Read-only prompts do not
enforce read-only operating-system access.

`worktree: true` calls `worktree <cwd>`. A string instead supplies a project name,
repository path, or GitHub repository/issue/PR URL. The script owns root discovery,
fetching, revision selection, staged-change copying, and destination allocation.
Ordinary worktrees use `upstream/HEAD`, generally detached; PR URLs check out the
PR branch. The extension does not require a clean parent checkout. Unstaged and
untracked source changes are not generally copied, apart from files prepared by
`worktree --prepare`.

The task records the allocated directory, initial commit, and branch when
available. No automatic commits, merges, patch application, or worktree deletion
occur. Inspect and integrate changes explicitly. Prepared environment files can
contain secrets, and linked dependencies/caches remain shared with the source.

## Environment

The child inherits the parent's process environment by default. Its direnv
extension reloads the environment for its own working directory, including
undoing the parent's direnv changes when the child has no `.envrc`.

`environment` maps names to string values or `null` to remove them. Overrides
apply before direnv, so `.envrc` can change them. `inheritEnvironment: false`
starts from only the explicit variables plus the extension's child-task marker.
This opt-in mode may need `HOME`, `PATH`, credentials, and other variables supplied
explicitly. Normal desktop/session variables are inherited without special rules.

Explicit overrides are stored in the private task directory. The complete
inherited environment is not saved. If a worker must restart, it inherits the
then-current parent environment and reapplies the stored overrides.

## Persistence and limits

Tasks live under `$XDG_STATE_HOME/pi/subagent/<parent-session-hash>/`, defaulting
to `~/.local/state/pi/subagent/`. Files are private to the user and include:

- `launch.json`, `state.json`, and durable message/notification queues.
- `sessions/` for Pi session files, `result.txt` for the latest assistant answer.
- `messages.jsonl`, `events.jsonl`, `stderr.log`, and `worker.log` for diagnostics.

Detached workers survive parent shutdown and reload. Reopening the same parent
session reconnects to their notifications. Delivery is at least once: a crash
between sending and acknowledging a notification can repeat it. Switching or
forking to a different parent session does not claim the original session's tasks.

Workers keep completed RPC sessions open for five minutes, then stop. A follow-up
restarts the worker with the saved session file. Unexpected worker loss is shown
as interrupted; model work is not retried automatically. Explicit follow-ups can
resume the saved session. Recovery stops a surviving recorded child before
starting a replacement. Worktrees and sessions remain intact.

The default runtime deadline is one hour; `timeoutSeconds` can set 1 to 86400
seconds. It covers startup and active work, not the idle time after completion.
A follow-up to an idle session starts a fresh deadline. Steering, retries, and
messages queued during active work do not extend its deadline.
At most four starting/running tasks per parent are admitted by default. Idle,
completed sessions do not use active capacity.

`~/.pi/agent/subagent.json`, or `$PI_CODING_AGENT_DIR/subagent.json`, configures
`executable`, `nodeExecutable`, `worktreeExecutable`, and `maxConcurrent`. Home
Manager supplies absolute executable paths. Children load normal extensions and
MCP servers with the user's permissions. Unsupported RPC dialogs are cancelled
and reported to the parent, never automatically approved.

Test without model calls:

```sh
node --test tests/pi-subagent.test.mjs tests/pi-direnv.test.mjs
```
