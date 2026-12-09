# Pi environments and worktrees

## Local sandbox

Run `agent --nono` (or `pi-nono`) from a trusted project checkout. Plain `pi`,
plain `agent`, and `pi-web` are unchanged. Pi trusts the checkout for the
sandboxed run without changing the host's saved trust decisions. Project
extensions load inside Nono without a separate trust prompt. The launcher also
loads direnv, subagents, `nix_session`, background processes, parent skills, and
the secret filter. Direnv loads `.envrc` inside Nono and stores approvals in the
temporary session directory. Subagent state is temporary too. Session status
can publish to the host's `statebus-pub.sock` if it exists at launch. The
launcher passes through `HYPR_WINDOW_ADDRESS` so the desktop can associate the
status with its window. It does not grant access to the subscriber socket or
the whole runtime directory. Pi's built-in MCP and the other global extensions
are not loaded. The launcher reuses Home Manager's display preferences,
including the TUI mode, output padding, and built-in theme selection. It does
not copy custom theme files, keybindings, or host session history.
Use `pi-nono --exec COMMAND` to run a development command with the same policy.

Pi runs in the original host checkout at the same path. It inherits `AGENTS.md`
and `.agents/skills/` from the checkout, its parent directories, and your home
directory. It also loads `.agents/AGENTS.md` and your global Pi instructions if
present. The launcher grants only those resources outside the checkout, not the
rest of each `.agents` directory.

The launcher reads the existing OpenAI EU entry from the desktop keyring
(`application=pi`, `host=eu.api.openai.com`, `service=openai`). Nono injects
it into requests to OpenAI EU. The sandbox inherits neither the real key nor
your shell environment, and it has no keyring, 1Password, or Docker socket.
Keep secrets out of the checkout itself: the agent can read and write it,
including untracked files. Nix store paths are readable too.

For MediKitRequest, start Aidbox and PostgreSQL on the host and connect to
`127.0.0.1:8888` and `127.0.0.1:5432` inside the sandbox. Landlock allows TCP
connects on those destination ports, including at non-loopback addresses. It
does not restrict the address. The Nix daemon socket is available for builds;
keep the sandbox's host user out of Nix's `trusted-users`.

## Environments and worktrees

`agent-worktree` creates a worktree and starts `agent` there. For `agent` and
`pi`, the direnv extension loads the environment at session startup. Other
commands passed to `agent-worktree` still run through `direnv exec`.

The local [subagent extension](extensions/subagent/README.md) runs detached Pi
processes with fresh conversations. Its `subagent` tool is available at startup,
without an activation step or predefined roles. Prompts name any skills the child
should use. Children inherit the parent's environment, then load direnv for their
own working directory. Explicit environment overrides and removals are supported.

A child shares the current directory by default. With `worktree: true` or a
project/GitHub URL, it calls `worktree` directly. The script owns fetching,
revision selection, staged-change copying, and destination allocation. Ordinary
worktrees use `upstream/HEAD`; PR URLs select the PR branch. Dirty parents are
allowed. Worktrees and changes are retained after completion or cancellation.

`worktree --root` selects the nearest `.worktrees` directory above the original
checkout, or `/tmp/worktrees/$UID` if none exists. Creating a worktree from another
worktree keeps the original repository's name and root.

Both interactive and subagent worktrees use `worktree --prepare`:

- Copy local, untracked environment and agent configuration, including
  `.envrc.local`, `.env`, `.nix`, `.agents`, and `.pi`. Preserve tracked files
  from the selected base commit. Do not copy parent Pi tasks or sessions.
- Link `node_modules`, `.venv`, and `.cache` directories, including caches in
  tracked monorepo packages. Writes through these links affect the shared cache.
- Back up devenv's evaluation cache with SQLite's backup API. Do not share
  devenv service state, sockets, or generated shell scripts with absolute paths.

Direnv regenerates the child environment for its own directory. Nix's store
and download caches are already shared. Copying a parent direnv export or
sharing all of `.devenv` would retain paths and process state from the parent.
The subagent extension does not capture or apply handoff patches. Inspect the
retained checkout before integrating changes; copied environment files may
contain secrets and should not be included in commits or patches.

Children explicitly load `direnv.ts` and the subagent extension for messaging.
They also load normal Pi configuration, project instructions, skills, extensions,
and MCP servers. Worktree separation is not a security boundary.

The extension awaits `direnv export json` during `session_start` and applies
its result to the process environment. It automatically allows blocked
`.envrc` files. Its `before_agent_start` hook tells the model whether loading
succeeded, even in headless sessions and agents with replacement system
prompts. Tool allowlists can hide `direnv_reload` without disabling these
lifecycle hooks. Agents should not source `.envrc` or start another development
shell when the environment is already loaded.

Tests:

```sh
node --test tests/worktree.test.mjs tests/agent-worktree.test.mjs tests/pi-direnv.test.mjs tests/pi-subagent.test.mjs
```

The direnv tests run the extension's headless lifecycle with real direnv and an
isolated allow database. Subagent tests use a fake RPC child to check lifecycle,
model selection, worktree delegation, messaging, and cancellation. They do not
make model requests.
