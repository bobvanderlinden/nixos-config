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
nix run --impure .#switch
```

Which does the following:

- Switch to new configuration for home-manager
- Switch to new configuration for NixOS
- Uses `iets` to evaluate and build the configuration, with [`nom`](https://github.com/maralorn/nix-output-monitor) to display progress.
- Pass `--plain` to see raw logs without `nom`: `nix run --impure .#switch -- --plain`.
- Asks for `sudo` only when system configuration has actually changed.
- Plings when actually switching system configuration.

Use `nix run --impure .#switch-home` to switch only the Home Manager configuration. Both commands launch through `nix` (Determinate Nix on these hosts) and use `iets` for the configuration build.

This is similar to using the `home-manager` and `nixos-rebuild` tools:

```console
$ home-manager switch --impure --flake .
$ nixos-rebuild --impure --flake . switch --use-remote-sudo
```

To update nixpkgs and others I usually do:

```sh
nix flake update
```

To update the packages in `packages/` that have a `passthru.updateScript`, run this from the repository root:

```sh
nix run .#update-packages
```

Pass package names to update only those, such as `nix run .#update-packages -- pi-bolt slack-cli`. The scripts edit the package files. They do not build or commit the result.
