---
name: nix-session
description: Add, remove, list or clear temporary Nix packages for this Claude Code session. Use when a command you need is missing and a nixpkgs package provides it, for example sqlite, jq or python312Packages.black.
argument-hint: "[add] PACKAGE... | remove PACKAGE... | list | clear"
allowed-tools: Bash(nix-session:*)
---

The `nix-session` command manages Nix packages for this session. Their
programs are on PATH in every later Bash command of the session, and they
are restored when the session is resumed.

- `nix-session add sqlite jq`: add packages.
- `nix-session remove sqlite`: remove packages.
- `nix-session list`: show the active packages.
- `nix-session clear`: remove all packages.

Pass nixpkgs attribute names without the `nixpkgs#` prefix, such as `sqlite`
or `python312Packages.black`. The change takes effect from the next Bash
command, not within the command that runs `nix-session`.

If arguments were given ($ARGUMENTS), run `nix-session $ARGUMENTS` and report
its output. A bare list of packages means `add`. Without arguments, run
`nix-session list`.
