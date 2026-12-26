{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  nix-update-script,
  pi,
}:
stdenvNoCC.mkDerivation rec {
  pname = "pi-web";
  version = "0.0.1-beta.44";

  src = fetchurl {
    url = "https://github.com/ygncode/pi-web/releases/download/v${version}/pi-web-linux-amd64";
    hash = "sha256-hCwlSgpTGVM9H1938UQX0KkCezye2su6S4KKv29EhMc=";
  };

  dontUnpack = true;
  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall
    install -Dm755 "$src" "$out/bin/pi-web"
    wrapProgram "$out/bin/pi-web" --prefix PATH : ${lib.makeBinPath [ pi ]}
    runHook postInstall
  '';

  # Upstream only publishes prereleases.
  passthru.updateScript = nix-update-script {
    extraArgs = [
      "--flake"
      "--version=unstable"
    ];
  };

  meta = {
    description = "Browser interface for Pi coding agent sessions";
    homepage = "https://github.com/ygncode/pi-web";
    license = lib.licenses.mit;
    mainProgram = "pi-web";
    platforms = [ "x86_64-linux" ];
  };
}
