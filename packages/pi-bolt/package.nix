{
  lib,
  callPackage,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  patchelfUnstable,
  libxcb,
  makeWrapper,
  fd,
  ripgrep,
}:
let
  sources = lib.importJSON ./sources.json;
  inherit (sources) version;
  platforms = {
    x86_64-linux = "linux-x64-baseline";
    aarch64-linux = "linux-arm64";
  };
  releaseUrl =
    version: platform:
    "https://github.com/opensec-git/Pi-Bolt/releases/download/bolt-v${version}/pi-bolt-${platform}.tar.xz";
in
stdenv.mkDerivation {
  pname = "pi-bolt";
  inherit version;

  src = fetchurl {
    url = releaseUrl version platforms.${stdenv.hostPlatform.system};
    hash = sources.hashes.${stdenv.hostPlatform.system};
  };

  nativeBuildInputs = [
    patchelfUnstable
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [ libxcb ];

  # Pi-Bolt reads embedded data at fixed ELF offsets. Preserve those sections
  # when changing the interpreter, and skip the standard binary fixups.
  dontStrip = true;
  dontPatchELF = true;
  patchelfFlags = [ "--no-clobber-old-sections" ];

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    # Pi-Bolt creates a trust lock file in the home directory on startup.
    export HOME="$(mktemp --directory)"
    "$out/bin/pi" --help > help.txt
    grep -q 'AI coding assistant' help.txt
    "$out/bin/pi" --version | grep -F 'Pi-Bolt ${version}'
    runHook postInstallCheck
  '';

  passthru.updateScript = callPackage ../github-release-updater.nix { } {
    owner = "opensec-git";
    repo = "Pi-Bolt";
    tagPrefix = "bolt-v";
    sourcesFile = "packages/pi-bolt/sources.json";
    urls = lib.mapAttrs (_system: releaseUrl "@version@") platforms;
  };

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib/pi-bolt" "$out/bin"
    cp -a . "$out/lib/pi-bolt/"
    makeWrapper "$out/lib/pi-bolt/pi" "$out/bin/pi" \
      --prefix PATH : ${
        lib.makeBinPath [
          fd
          ripgrep
        ]
      } \
      --set PI_PACKAGE_DIR "$out/lib/pi-bolt" \
      --set PI_SKIP_VERSION_CHECK 1 \
      --set PI_TELEMETRY 0
    ln -s pi "$out/bin/pi-bolt"

    runHook postInstall
  '';

  meta = {
    description = "Pi coding agent compiled ahead of time to native code";
    homepage = "https://github.com/opensec-git/Pi-Bolt";
    license = lib.licenses.mit;
    mainProgram = "pi-bolt";
    platforms = builtins.attrNames platforms;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
