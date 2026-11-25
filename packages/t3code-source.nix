# Share nixpkgs' source build between the desktop and server packages.
{
  fetchFromGitHub,
  fetchPnpmDeps,
  nix-update-script,
  pnpm_11,
  t3code,
}:
let
  version = "0.1.12";
  unwrapped = t3code.unwrapped.overrideAttrs (
    finalAttrs: previousAttrs: {
      inherit version;
      src = fetchFromGitHub {
        owner = "pingdotgg";
        repo = "t3code";
        tag = "v${version}";
        hash = "sha256-BeeKQGuTSeOejhzIFzpFLhVjuVRIc7eToWzGrHGNJqc=";
      };
      pnpmDeps = fetchPnpmDeps {
        pnpm = pnpm_11;
        inherit (finalAttrs)
          pname
          version
          src
          pnpmWorkspaces
          ;
        fetcherVersion = 4;
        hash = "sha256-8MrqLkOu5wjprmkhZieZT+ZV/3D/azIPiJoFccoVFWQ=";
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
    cargoHash = "sha256-deTy3FFcOwhxZnEbWDXFGVFFoKUex434ADJQtchVzbs=";
  };
in
t3code.override {
  t3code-unwrapped = unwrapped;
  t3code-resource-monitor = resourceMonitor;
  enableCodex = false;
  enableGitHub = false;
}
