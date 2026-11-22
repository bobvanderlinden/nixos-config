---
name: update
description: Update the flake inputs and the packages in packages/, build and apply the configuration, and commit the updates. Use when asked to update the flake, nixpkgs, the system, or this repository.
---

## Update procedure

1. Inspect the working tree with `git status`, `git diff`, and `git diff --staged`.
2. Commit all existing changes before touching the flake. Read the `git-commit` skill and follow it.
3. Run `nix flake update`.
4. Run `nix run .#update-packages` to update the packages in `packages/` that have an update script. If some packages fail to update, keep the successful updates and mention the failures in the report.
5. Build the NixOS and Home Manager configurations for this host with the `nix_build` tool:

   ```json
   { "action": "start-build" }
   ```

   The tool builds in the background without activating anything and sends a message when the build warns, fails, or completes. Do not poll it.

6. If the build fails, read the `build-errors` skill and follow it. Keep the broad build running while you investigate, validate each fix with a targeted `nix_build` build, then start a new broad build.
7. After the build succeeds, apply the configuration with `nix run --impure .#switch -- --plain`. This switches both NixOS and Home Manager.
8. When the switch succeeds, commit the updates separately:
   - `flake.lock` in a commit named `flake: update inputs`.
   - Each updated package in its own commit named `<package>: <old-version> -> <new-version>`, such as `bambu-studio: 02.09.00.62 -> 02.09.01.70`.
9. Confirm the working tree is clean and report the commits created and the switch result.
