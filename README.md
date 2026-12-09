# nixos-config

This repository includes the Nix configuration for my laptop.

It includes the following:

- A flake-based configuration (see [flake.nix](flake.nix))
- [NixOS](https://nixos.org/) configuration (see [configuration.nix](system/configuration.nix))
- [home-manager](https://github.com/nix-community/home-manager#home-manager-using-nix) configuration (see [home](home/default.nix))
- Custom NixOS modules (see [system/modules/](system/modules/))
- Custom home-manager modules (see [home/modules/](home/modules/))
- Custom packages (see [packages/](packages/))
- [Pi](https://github.com/badlogic/pi-mono) extensions (see [home/profiles/pi/extensions/](home/profiles/pi/extensions/))
- [Quickshell](https://quickshell.org/) configuration (see [home/profiles/quickshell/](home/profiles/quickshell/))
- Do not expect this configuration to work for your system as-is

## Usage

To switch to a new system+home configuration I usually run:

```sh
./scripts/switch system
```

Run the script from the repository root. It builds with `iets` if installed, or `nix` otherwise, and uses [`nom`](https://github.com/maralorn/nix-output-monitor) to display progress. Use `./scripts/switch home` to apply only Home Manager. Add `--plain` to either command for raw logs without `nom`. The script asks for elevated privileges and plays a sound only when the NixOS configuration changes.

The standalone script uses the tools already on `PATH`. The flake apps `.#switch` and `.#switch-home` also run this script and provide its dependencies.

This is similar to using the `home-manager` and `nixos-rebuild` tools:

```console
$ home-manager switch --impure --flake .
$ nixos-rebuild --impure --flake . switch --use-remote-sudo
```

### Switch Pi projects

In the Pi-Bolt terminal UI, run `/project-handoff ~/projects/other-project`. Relative paths are resolved from the current session's directory. Pi uses the current model to summarize the conversation, then opens the summary for review. Save it to switch projects, or cancel to stay in the current session.

Pi saves the Markdown handoff with the destination's session data, outside both working trees. It opens a fresh session in the destination and drafts a prompt to read the handoff. Submit the draft when ready. The original session remains available through `/resume`; files and uncommitted changes stay where they are.

### Updates

To update nixpkgs and others I usually do:

```sh
nix flake update
```

To update the packages in `packages/` that have a `passthru.updateScript`, run this from the repository root:

```sh
nix run .#update-packages
```

Pass package names to update only those, such as `nix run .#update-packages -- pi-bolt slack-cli`. The scripts edit the package files. They do not build or commit the result.
