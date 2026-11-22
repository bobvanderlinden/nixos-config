{
  lib,
  callPackage,
  stdenvNoCC,
  fetchurl,
  testers,
}:

let
  sources = lib.importJSON ./sources.json;
  platforms = {
    aarch64-darwin = "macOS_arm64";
    aarch64-linux = "linux_arm64";
    x86_64-darwin = "macOS_amd64";
    x86_64-linux = "linux_amd64";
  };
  releaseUrl =
    version: platform:
    "https://github.com/slackapi/slack-cli/releases/download/v${version}/slack_cli_${version}_${platform}.tar.gz";
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "slack-cli";
  inherit (sources) version;

  src = fetchurl {
    url = releaseUrl finalAttrs.version platforms.${stdenvNoCC.hostPlatform.system};
    hash = sources.hashes.${stdenvNoCC.hostPlatform.system};
  };
  sourceRoot = ".";

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 bin/slack "$out/bin/slack"
    install -Dm644 LICENSE "$out/share/licenses/slack-cli/LICENSE"

    runHook postInstall
  '';

  passthru = {
    tests.version = testers.testVersion {
      package = finalAttrs.finalPackage;
      version = "v${finalAttrs.version}";
      command = ''HOME="$TMPDIR" slack version'';
    };
    updateScript = callPackage ../github-release-updater.nix { } {
      owner = "slackapi";
      repo = "slack-cli";
      sourcesFile = "packages/slack-cli/sources.json";
      urls = lib.mapAttrs (_system: releaseUrl "@version@") platforms;
    };
  };

  meta = {
    description = "Official command-line interface for building Slack apps";
    homepage = "https://github.com/slackapi/slack-cli";
    license = lib.licenses.asl20;
    mainProgram = "slack";
    platforms = builtins.attrNames platforms;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
