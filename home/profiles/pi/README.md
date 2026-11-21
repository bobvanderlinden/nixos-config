# Pi environments and worktrees

## Nono sandbox

`programs.nono.pi.enable` wraps both `pi` and `pi-bolt` with
[nono](https://nono.sh). The module is `home/modules/nono/default.nix`.
The generated profile is also available at `~/.config/nono/profiles/pi.json`;
the launcher uses its immutable Nix store copy.

The project and Pi state are writable. Ancestor instructions and skill
directories are readable without exposing sibling projects. The launcher
refuses `/`, `/home`, and your home directory as workspaces. Start it from
the smallest project directory you need. Access to worktrees or shared virtual
environments outside that directory needs an additional explicit grant.

Patched Determinate Nix is first on PATH inside the sandbox. The local
`patches/nix-directory-opath.patch` fixes Nix 2.35 opening `/` for reading
during impure evaluation under Landlock. See
[#16703](https://github.com/NixOS/nix/issues/16703). The system configuration
also selects this patched Nix; the Determinate Nixd supervisor is unchanged.

Pathname Unix sockets are denied unless explicitly granted. The profile grants
the Nix daemon, rootless Docker, and 1Password CLI/app sockets. Direct 1Password
desktop authentication still fails because `no_new_privs` suppresses the CLI's
setgid group change. Those socket grants do not fix it. Credential injection
or a host-side broker is needed before this can replace the current workflow.
It does not grant the session D-Bus, SSH agent, or Wayland sockets. Existing `DOCKER_HOST` values
are preserved, but a non-default socket needs its own profile grant.

These compatibility exceptions limit the protection:

- Docker can ask its unsandboxed daemon to mount files outside the project.
  Rootless Docker prevents host-root access, not access to your own home files.
- `op` can retrieve credentials you authorize. Secrets already in the environment
  or project files are also accessible. Network access is unrestricted.
- Pi state is shared and writable, including extensions and authentication state.
  This allows persistence across sessions. It is not a disposable agent identity.
- MCP servers and other external command brokers can perform actions outside
  the sandbox. Do not treat their tools as sandboxed child processes.
- `pi-web` embeds Pi through its SDK and is **not** sandboxed by this CLI wrapper.
  Other launchers using a raw store path also bypass it.

The profile deliberately avoids granting all of `~/.cache`, the runtime
directory, or your home directory. Do not add those broad grants to resolve a
single permission error. A Docker-free profile with isolated Pi state would
provide a stronger boundary, but would change the current workflow.

## Ancestor MCP configuration

`parent-mcp.ts` loads `.pi/mcp.json` from every ancestor of the session's
working directory, up to the filesystem root. Nearer ancestors replace servers
with the same name. Entries without a transport override only `enabled`,
`exposure`, and `toolExposure` of an inherited server. Pi's built-in loader
still owns the current directory's config and user config; those file-defined
servers take precedence over extension registrations.

Installing this extension trusts ancestor MCP configs, regardless of Pi's
project-trust decision. They can launch processes and evaluate command-backed
credentials. Only use it under directories whose configs you trust.

Run `/reload` after changing a config. Inherited servers appear in `/mcp` as
extension registrations. Connection settings remain in the ancestor file;
changes made through `/mcp` apply only to the session. Top-level settings such
as `autoEnableCodemode` are not inherited. `pi-bolt mcp list` does not load
extensions, so it does not list inherited servers.

Test with `node --test tests/pi-parent-mcp.test.mjs`.

## Environments and worktrees

`agent-worktree` creates a worktree and starts `agent` there. For `agent` and
`pi`, the direnv extension loads the environment at session startup. Other
commands passed to `agent-worktree` still run through `direnv exec`.

The local [subagents extension](extensions/subagents/README.md) runs detached Pi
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

Children explicitly load `direnv.ts` and the subagents extension for messaging.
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
node --test tests/worktree.test.mjs tests/agent-worktree.test.mjs tests/pi-direnv.test.mjs tests/pi-subagents.test.mjs
```

The direnv tests run the extension's headless lifecycle with real direnv and an
isolated allow database. Subagent tests use a fake RPC child to check lifecycle,
model selection, worktree delegation, messaging, and cancellation. They do not
make model requests.
