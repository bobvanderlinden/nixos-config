Run the switch script from the repository root:

- `./scripts/switch home --plain` applies only Home Manager.
- `./scripts/switch system --plain` applies NixOS and Home Manager.

The script builds with `iets` if installed, or `nix` otherwise. It does not use `nix run`.
