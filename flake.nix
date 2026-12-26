{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    # nixpkgs.url = "https://flakehub.com/f/DeterminateSystems/nixpkgs-weekly/0.1";
    vinput = {
      url = "github:vinput-universe/vinput/v3.0.1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    flake-utils.url = "github:numtide/flake-utils";
    lanzaboote.url = "github:nix-community/lanzaboote";
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-index-database.url = "github:nix-community/nix-index-database";
    # Update alongside the daemon version in packages/determinate-nixd/package.nix.
    determinate-nix.url = "https://flakehub.com/f/DeterminateSystems/nix-src/*";
    iets.url = "github:numtide/iets/3d28fa2d11a57183e9ad4e5adf21a1d58da31160";
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    impurity = {
      url = "github:outfoxxed/impurity.nix";
    };
    pyproject-nix = {
      url = "github:pyproject-nix/pyproject.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    uv2nix = {
      url = "github:pyproject-nix/uv2nix";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    pyproject-build-systems = {
      url = "github:pyproject-nix/build-system-pkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.uv2nix.follows = "uv2nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    llm-agents = {
      url = "github:numtide/llm-agents.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    scrolloverview = {
      # Hyprland 0.57 rendering, workspace events and mouse-bind API compatibility.
      # Source: https://github.com/yayuuu/hyprland-scroll-overview/pull/83
      url = "github:yayuuu/hyprland-scroll-overview/7af2497494be22661c093d3307f49fdf05874834";
      flake = false;
    };
    unisic = {
      url = "github:unisic/unisic";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      flake-utils,
      lanzaboote,
      nix-index-database,
      sops-nix,
      pyproject-nix,
      uv2nix,
      pyproject-build-systems,
      ...
    }@inputs:
    let
      system = "x86_64-linux";

      # We'd like to be able to add patches on top of nixpkgs, like pending pull requests.
      # Source: https://github.com/NixOS/nixpkgs/pull/142273#issuecomment-948225922
      patchedNixpkgs =
        let
          pkgs = inputs.nixpkgs.legacyPackages.${system};
        in
        pkgs.applyPatches {
          name = "nixpkgs-patched";
          src = inputs.nixpkgs;
          patches = [
            # Fixes gnustep-base 1.29.0 failing with "does not implement the -fconstant-string-class option" under Clang 23 (NixOS/nixpkgs#607236).
            # Source: https://github.com/NixOS/nixpkgs/commit/58bb696fd723fa59d82e6522e8532e5b887a17a7.patch
            (pkgs.fetchpatch {
              url = "https://github.com/NixOS/nixpkgs/commit/58bb696fd723fa59d82e6522e8532e5b887a17a7.patch";
              hash = "sha256-big/0NT8UwQ7xF8/YMYfNuljwq5auvk0Jf20j+nCmqU=";
            })
            # Fixes python3Packages.hid-parser (needed by solaar) failing with "Unmet dependencies: flit_core<4,>=3.2" (NixOS/nixpkgs#607160).
            # Source: https://github.com/NixOS/nixpkgs/commit/d3af01b570dc4bb7a91703e03f4cd1e924d8efea.patch
            (pkgs.fetchpatch {
              url = "https://github.com/NixOS/nixpkgs/commit/d3af01b570dc4bb7a91703e03f4cd1e924d8efea.patch";
              hash = "sha256-v0U1b8gh8++9RQVzCw9OmFa5YfM6Yo2AMrdOrrBtBEs=";
            })
            # Fixes devenv's nix-fetchers 2.35 failing with "GIT_STATUS_OPT_INCLUDE_UNMODIFIED was not declared" against libgit2 2.0 (NixOS/nixpkgs#606791).
            # Source: https://github.com/NixOS/nixpkgs/commit/f3123ddf2baf4ec99ef57404c75be1a0472aa5e4.patch
            (pkgs.fetchpatch {
              url = "https://github.com/NixOS/nixpkgs/commit/f3123ddf2baf4ec99ef57404c75be1a0472aa5e4.patch";
              hash = "sha256-BBKj9hcZ0vHb5umqFuDeOcW6OF9pIhwL2f8JSAOM5zY=";
            })
          ];
        };

      username = "bob.vanderlinden";
      collectNixModules =
        directory:
        let
          entries = builtins.readDir directory;
        in
        builtins.concatMap (
          name:
          let
            type = entries.${name};
            defaultModule = directory + "/${name}/default.nix";
          in
          if type == "regular" && builtins.match ".*\\.nix" name != null then
            [ (directory + "/${name}") ]
          else if type == "directory" && builtins.pathExists defaultModule then
            [ (directory + "/${name}") ]
          else
            [ ]
        ) (builtins.attrNames entries);
      systemModulePaths = collectNixModules ./system/modules;
      systemNixosModules = builtins.listToAttrs (
        builtins.map (modulePath: {
          name = inputs.nixpkgs.lib.removeSuffix ".nix" (builtins.baseNameOf modulePath);
          value = import modulePath;
        }) systemModulePaths
      );
      defaultOverlays = [
        self.overlays.llm-agents
        self.overlays.default
        self.overlays.workarounds
        self.overlays.pyproject
      ];
      mkPkgs =
        {
          system ? system,
          nixpkgs ? patchedNixpkgs,
          config ? {
            allowUnfree = true;
          },
          overlays ? defaultOverlays,
          ...
        }@options:
        import nixpkgs (options // { inherit system config overlays; });
      nixosSystem = import (patchedNixpkgs + "/nixos/lib/eval-config.nix");
      commonLaptopModules = [
        self.nixosModules.overlays
        self.nixosModules.single-user
        self.nixosModules."suite-single-user"
        self.nixosModules."suite-nix-channels"
        self.nixosModules.home-manager
        self.nixosModules.lanzaboote
        self.nixosModules.determinate
        self.nixosModules.nix-index-database-home-manager
        self.nixosModules.impurity-home-manager
      ];
      mkLaptop =
        hostModule: homeProfile: extraModules:
        nixosSystem {
          inherit system;
          specialArgs = { inherit inputs collectNixModules; };
          modules =
            commonLaptopModules
            ++ [
              ./system/profiles/laptop.nix
              hostModule
              {
                home-manager.users.${username}.imports = [ homeProfile ];
              }
            ]
            ++ extraModules;
        };
    in
    {
      overlays.llm-agents =
        final: _prev:
        let
          packages = inputs.llm-agents.packages.${final.stdenv.hostPlatform.system};
        in
        {
          inherit (packages) semble;
        };

      overlays.default =
        final: prev:
        let
          packageEntries = builtins.readDir ./packages;
          packageNames = builtins.filter (
            name:
            packageEntries.${name} == "directory" && builtins.pathExists (./packages + "/${name}/package.nix")
          ) (builtins.attrNames packageEntries);
          packages = builtins.listToAttrs (
            builtins.map (name: {
              inherit name;
              value = final.callPackage (./packages + "/${name}/package.nix") { };
            }) packageNames
          );
        in
        packages
        // {
          hyprlock = final.callPackage ./packages/hyprlock/package.nix {
            inherit (prev) hyprlock;
          };
          pi = final.pi-bolt;
          fcitx5-vinput =
            inputs.vinput.packages.${final.stdenv.hostPlatform.system}.fcitx5-vinput.overrideAttrs
              (old: {
                patches = (old.patches or [ ]) ++ [
                  # Offline previews: https://github.com/vinput-universe/vinput/pull/861
                  (final.fetchurl {
                    name = "vinput-offline-preview.patch";
                    url = "https://github.com/bobvanderlinden/vinput/compare/c4ed2f8b5cfb0546a55e8a6bfb5726fcd120b3aa...5cd2c30f375d5afad7fbd51627b4331e5b1b5e23.diff";
                    hash = "sha256-G46tHFSSNyBb5p1arIqFCC9WokeKV9yzKgb05SUScPs=";
                  })
                  # Inline dictation: https://github.com/vinput-universe/vinput/pull/863
                  (final.fetchurl {
                    name = "vinput-inline-preview.patch";
                    url = "https://github.com/bobvanderlinden/vinput/compare/2c27b3a05255dec119fcb3d05a6735c5d408548b...ba54b6d732320104a2949ece784d4fe5d055d27a.diff";
                    hash = "sha256-pXMKcV1GewvcQmhfTBgN+5vcEVztK5FuFyiozAr1IuQ=";
                  })
                ];
              });
          unisic = inputs.unisic.packages.${final.stdenv.hostPlatform.system}.unisic;
          scrolloverview = final.callPackage ./packages/scrolloverview/package.nix {
            src = inputs.scrolloverview;
          };
        };
      overlays.pyproject = _final: _prev: {
        inherit pyproject-nix uv2nix pyproject-build-systems;
      };

      overlays.workarounds =
        final: prev:
        # let
        #   pkgsStable = import inputs.nixpkgs-stable {
        #     system = prev.system;
        #     config.allowUnfree = true;
        #   };
        # in
        {
          # pasystray = prev.pasystray.overrideAttrs (prevAttrs: {
          #   patches = (prevAttrs.patches or [ ]) ++ [
          #     (prev.fetchpatch {
          #       url = "https://github.com/christophgysin/pasystray/pull/183.patch";
          #       hash = "sha256-BQ10LddqE3XwUeRklZE3S3+KOjJ9BtfddaFswgUqZ5g=";
          #     })
          #   ];
          # });

          # nix-update 1.17.0 copies the flake into the store before evaluating it.
          # Earlier versions fail with Nix 2.35 when updating packages in a dirty tree.
          # Remove once nixpkgs ships 1.17.0 or later.
          nix-update =
            if final.lib.versionOlder prev.nix-update.version "1.17.0" then
              prev.nix-update.overridePythonAttrs (_previousAttrs: {
                version = "1.17.0";
                build-system = [ final.python3Packages.hatchling ];
                dependencies = [ final.python3Packages.ast-grep-py ];
                src = final.fetchFromGitHub {
                  owner = "Mic92";
                  repo = "nix-update";
                  tag = "v1.17.0";
                  hash = "sha256-TCOhUWb53V3nrJRD3JuADly1U9fNi0Z79QMcjhbefHg=";
                };
              })
            else
              prev.nix-update;

          # q-text-as-data installs its distribution as "q", so the metadata check,
          # which looks up the pname, fails with "No package metadata was found".
          q-text-as-data = prev.q-text-as-data.overridePythonAttrs (_previousAttrs: {
            dontCheckPythonMetadata = true;
          });

          unisic = prev.unisic.overrideAttrs (_previousAttrs: {
            # Portal services and the Hyprland backend are configured by NixOS.
            propagatedBuildInputs = [ ];
            # The wheel test samples a frame timer after 24 ms. Avoid GUI test contention.
            enableParallelChecking = false;
          });

          bitwarden-desktop = final.symlinkJoin {
            name = "bitwarden-with-hibernation";
            paths = [ prev.bitwarden-desktop ];
            nativeBuildInputs = [ final.makeWrapper ];
            postBuild = ''
              # memfd_secret disables Linux hibernation. LUKS protects the hibernation
              # image, so use mlock instead. https://github.com/bitwarden/clients/issues/21661
              rm "$out/bin/bitwarden"
              makeWrapper ${final.lib.getExe prev.bitwarden-desktop} "$out/bin/bitwarden" \
                --set SECURE_KEY_CONTAINER_BACKEND mlock
            '';
            inherit (prev.bitwarden-desktop) meta;
          };

          # Portal 1.5.0 needs EGL and libsystemd through hyprtoolkit and sdbus-c++.
          xdg-desktop-portal-hyprland = prev.xdg-desktop-portal-hyprland.overrideAttrs (oldAttrs: {
            buildInputs = (oldAttrs.buildInputs or [ ]) ++ [
              prev.libGL
              prev.systemdLibs
            ];
          });

          fwupd = prev.fwupd.overrideAttrs (oldAttrs: {
            postPatch = (oldAttrs.postPatch or "") + ''
              substituteInPlace libfwupdplugin/fu-path-store.c \
                --replace-fail \
                  '{"FWUPD_LIBDIR_PKG", FU_PATH_KIND_LIBDIR_PKG},' \
                  '{"FWUPD_LIBDIR_PKG", FU_PATH_KIND_LIBDIR_PKG}, {"FWUPD_EFIAPPDIR", FU_PATH_KIND_EFIAPPDIR},'
            '';
          });

        };

      nixosModules = systemNixosModules // {
        workarounds = {
          # python3.14-fabric-3.2.3 is broken as part of azure-cli
          problems.handlers = {
            fabric.broken = "warn";
          };
        };
        overlays = {
          nixpkgs.overlays = defaultOverlays;
        };
        single-user = {
          suites.single-user.user = username;
        };
        inherit (lanzaboote.nixosModules) lanzaboote;
        inherit (sops-nix.nixosModules) sops;
        determinate = { pkgs, ... }: {
          imports = [ ./system/modules/determinate-nixd.nix ];
          nix.package = inputs.determinate-nix.packages.${pkgs.stdenv.hostPlatform.system}.default;
        };
        # inherit (nix-index-database.nixosModules) nix-index;
        nix-index-database-home-manager = {
          home-manager.sharedModules = [ nix-index-database.homeModules.nix-index ];
        };
        impurity-home-manager = {
          home-manager.sharedModules = [
            inputs.impurity.nixosModules.default
            {
              impurity.configRoot = self;
              impurity.enable = builtins.getEnv "IMPURITY_PATH" != "";
            }
          ];
        };
      };

      nixosConfigurations = {
        nac44250 = mkLaptop ./system/nac44250.nix ./home/profiles/machines/nac44250.nix [ ];
        nac54003 = mkLaptop ./system/nac54003.nix ./home/profiles/machines/nac54003.nix [
          inputs.disko.nixosModules.disko
          ./system/profiles/localllm.nix
        ];
      };

      homeConfigurations = builtins.listToAttrs (
        builtins.map (hostname: {
          name = "${username}@${hostname}";
          value = self.nixosConfigurations.${hostname}.config.home-manager.users.${username}.home // {
            config = self.nixosConfigurations.${hostname}.config.home-manager.users.${username};
          };
        }) (builtins.attrNames self.nixosConfigurations)
      );
    }
    # Define outputs that allow multiple systems with for all default systems.
    # This is to support OSX and RPI.
    // flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = mkPkgs { inherit system; };
        iets = inputs.iets.packages.${system}.static;
        switchScript = builtins.readFile ./scripts/switch;
        switchRuntimeInputs = [
          iets
          pkgs.rom
          pkgs.coin
          pkgs.coreutils
        ];
      in
      {
        checks = pkgs.lib.optionalAttrs (system == "x86_64-linux") {
          greetd-autologin-keyring = pkgs.testers.runNixOSTest (
            import ./tests/greetd-autologin-keyring.nix {
              lib = pkgs.lib;
              inherit pkgs;
              greetdAutologinKeyringModule = self.nixosModules."greetd-autologin-keyring";
            }
          );
        };

        packages =
          let
            inherit (builtins) attrNames;
            inherit (pkgs.lib) genAttrs filterAttrs;
            # We're going to use overlays.default to create an attrbute set of my packages.
            packageOverlay = self.overlays.default;
            # We extract the package names from the overlay without actually applying it (which would result in _all_ packages)
            # We'll use these names to extract the custom packages from pkgs
            packageNames =
              let
                fakePrev = { inherit (pkgs) callPackage; };
                fakeFinal = { inherit (pkgs) lib; };
              in
              attrNames (packageOverlay fakePrev fakeFinal);
            # finalPkgs contain _all_ packages (those from packageOverlay as well as all of nixpkgs), we need to pick those defined in packageOverlay.
            finalPackages = genAttrs packageNames (packageName: pkgs.${packageName});
            # Filter packages that are not compatible with the current system
            compatiblePackages = filterAttrs (
              name: package:
              (package ? meta) -> (package.meta ? platforms) -> builtins.elem system package.meta.platforms
            ) finalPackages;
          in
          compatiblePackages;

        apps.install-nixos = {
          type = "app";
          program = "${pkgs.install-nixos}/bin/install-nixos";
        };

        apps.update-packages = {
          type = "app";
          program =
            let
              inherit (pkgs) lib;
              packages = self.packages.${system};
              # Builders such as buildPythonApplication add a default update script, but
              # packages built from this repository have nothing to update. Aliases such
              # as pi = pi-bolt are updated under their own name.
              hasUpdate =
                name: package:
                package ? updateScript
                && !(builtins.isPath (package.src or null))
                && !(name != package.pname or name && packages ? ${package.pname or name});
              uniqueUpdates = lib.mapAttrsToList (name: package: {
                inherit name;
                pname = package.pname or name;
                version = package.version or "";
                command = lib.escapeShellArgs (lib.toList (package.updateScript.command or package.updateScript));
              }) (lib.filterAttrs hasUpdate packages);
              updateNames = map (entry: entry.name) uniqueUpdates;
              update-packages = pkgs.writeShellApplication {
                name = "update-packages";
                text = ''
                  if [[ ! -f flake.nix || ! -d packages ]]; then
                    echo "Run update-packages from the root of the nixos-config repository." >&2
                    exit 2
                  fi

                  run_update() {
                    case "$1" in
                  ${lib.concatMapStrings (entry: ''
                    ${lib.escapeShellArg entry.name})
                      UPDATE_NIX_ATTR_PATH=${lib.escapeShellArg entry.name} \
                      UPDATE_NIX_PNAME=${lib.escapeShellArg entry.pname} \
                      UPDATE_NIX_OLD_VERSION=${lib.escapeShellArg entry.version} \
                        ${entry.command}
                      ;;
                  '') uniqueUpdates}
                      *)
                        echo "$1 has no update script. Packages with update scripts: ${toString updateNames}" >&2
                        return 2
                        ;;
                    esac
                  }

                  if [[ $# -gt 0 ]]; then
                    packages=("$@")
                  else
                    packages=(${lib.escapeShellArgs updateNames})
                  fi

                  failed=()
                  for package in "''${packages[@]}"; do
                    echo "Updating $package" >&2
                    if ! run_update "$package"; then
                      failed+=("$package")
                    fi
                  done

                  if [[ ''${#failed[@]} -gt 0 ]]; then
                    echo "Failed to update: ''${failed[*]}" >&2
                    exit 1
                  fi
                '';
              };
            in
            "${update-packages}/bin/update-packages";
        };

        apps.switch-home = {
          type = "app";
          program =
            let
              switch-home = pkgs.writeShellApplication {
                name = "switch-home";
                text = ''
                  set -- home "$@"
                ''
                + switchScript;
                runtimeInputs = switchRuntimeInputs;
              };
            in
            "${switch-home}/bin/switch-home";
        };

        apps.switch = {
          type = "app";
          program =
            let
              switch = pkgs.writeShellApplication {
                name = "switch";
                text = ''
                  set -- system "$@"
                ''
                + switchScript;
                runtimeInputs = switchRuntimeInputs;
              };
            in
            "${switch}/bin/switch";
        };

        formatter = pkgs.nixfmt-tree;

        devShells.default = pkgs.mkShell {
          packages = with pkgs; [
            nixfmt
            nixd
            kubeseal
            patchutils # filterdiff, used by the git-commit skill to stage hunks.
          ];
        };
      }
    );
}
