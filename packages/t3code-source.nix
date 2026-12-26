# Share nixpkgs' source build between the desktop and server packages.
{
  lib,
  fetchFromGitHub,
  fetchPnpmDeps,
  nix-update-script,
  pnpm_12,
  t3code,
  zstd,
}:
let
  # t3code's lockfile records catalog dependencies that also have an override
  # the way pnpm 12.26 does. Older pnpm versions reject it as outdated.
  pnpm =
    assert lib.assertMsg (lib.versionOlder pnpm_12.version "12.26.0")
      "nixpkgs has pnpm_12 ${pnpm_12.version}. Remove the pnpm override in packages/t3code-source.nix.";
    (pnpm_12.override {
      version = "12.26.0";
      srcHash = "sha256-2tfLwn9otsByuIEozksOVV9f7jcPhIkVveMd6CfkQdc=";
      cargoHash = "sha256-VIwECY9es+86zTHN6nI+E8AakBn+1aB1+U0jbcV2H88=";
      # 12.26.0 already contains the fixes that nixpkgs patches into 12.9.0.
      patches = [ ];
      cargoPatches = [ ];
    }).overrideAttrs
      (previousAttrs: {
        # zstd-sys links the system zstd since 12.26.0.
        buildInputs = previousAttrs.buildInputs ++ [ zstd ];
      });
  version = "0.1.18";
  unwrapped = (t3code.unwrapped.override { pnpm_12 = pnpm; }).overrideAttrs (
    finalAttrs: previousAttrs: {
      inherit version;
      src = fetchFromGitHub {
        owner = "pingdotgg";
        repo = "t3code";
        tag = "v${version}";
        hash = "sha256-XZCFcfX3hXEYxmWjqo+18tLf/pGuvkUye1K8WXK9L04=";
      };
      pnpmDeps = fetchPnpmDeps {
        inherit pnpm;
        inherit (finalAttrs)
          pname
          version
          src
          pnpmWorkspaces
          ;
        fetcherVersion = 4;
        hash = "sha256-/oqwhr8w63TnI9BLjlqciOVS65rctqYEwFdzt4gqI84=";
      };
      # Replaces the nixpkgs update script, which targets the nixpkgs attribute.
      # Upstream publishes nightly prereleases often, so the GitHub releases API
      # is needed to find the latest stable release.
      passthru = previousAttrs.passthru // {
        updateScript = nix-update-script {
          attrPath = "t3code-server.source.unwrapped";
          extraArgs = [
            "--flake"
            "--use-github-releases"
          ];
        };
      };
    }
  );
  resourceMonitor = t3code.resourceMonitor.overrideAttrs {
    inherit (unwrapped) version src;
    # nixpkgs pins this hash to its own t3code version, so update it whenever
    # the version above changes.
    cargoHash = "sha256-QartZALjE2BxgfKcV3CJjtG6oSNE/Vcbz2ESx1UrRbk=";
  };
in
t3code.override {
  t3code-unwrapped = unwrapped;
  t3code-resource-monitor = resourceMonitor;
  enableCodex = false;
  enableGitHub = false;
}
