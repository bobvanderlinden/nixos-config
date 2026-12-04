{
  lib,
  fetchFromGitHub,
  fetchpatch,
  nix-update-script,
  pkgs,
}:

let
  buildGoModule = pkgs.buildGoModule.override { go = pkgs.go_1_27; };
in
buildGoModule (finalAttrs: {
  pname = "iron-proxy";
  version = "0.61.0";

  src = fetchFromGitHub {
    owner = "paradigmxyz";
    repo = "iron-proxy";
    tag = "v${finalAttrs.version}";
    hash = "sha256-Pggh5nK/jmzkLQPwCOfu6zJpK5pDWBbE7HdOCm7Mg0Y=";
  };

  patches = [
    (fetchpatch {
      url = "https://github.com/paradigmxyz/iron-proxy/pull/248.patch";
      hash = "sha256-ZLK+I7FpPHXWjgaMjk2IKlF2583UhWwVscwX2GekM5o=";
    })
    (fetchpatch {
      url = "https://github.com/paradigmxyz/iron-proxy/pull/234.patch";
      hash = "sha256-zIkN2aek2zzFwvbg7KXdCCgRIHK+oSdq6xy7nKGEIeQ=";
    })
    # Flush unknown-length JSON/text bodies as well as known streaming media.
    ./patches/unknown-length-streaming.patch
    # IP-literal CONNECT clients omit SNI; bind identity to that tunnel only.
    ./patches/ip-tunnel-tls.patch
    # Bind generated execution rules to the actual transport and destination port.
    ./patches/exact-endpoint.patch
    # Resolve credentials from host commands configured in local standalone YAML.
    ./patches/local-exec-secret-source.patch
  ];

  vendorHash = "sha256-Udj55HGKQyvAmFD3Gf5oDJQ6pIkaivtHg1C1dnlM70U=";
  subPackages = [ "cmd/iron-proxy" ];
  env.CGO_ENABLED = 0;
  ldflags = [
    "-s"
    "-w"
    "-X github.com/ironsh/iron-proxy/internal/version.Version=${finalAttrs.version}"
  ];

  # Only local synthetic tests. Integration tests can contact credential backends.
  checkPhase = ''
    runHook preCheck
    go test -count=1 ./cmd/iron-proxy ./internal/config ./internal/certcache ./internal/hostmatch ./internal/transform/secrets ./internal/transform/allowlist ./internal/transform/headerallowlist ./internal/proxy
    runHook postCheck
  '';

  postInstall = ''
    install -Dm644 LICENSE "$out/share/licenses/iron-proxy/LICENSE"
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    test "$("$out/bin/iron-proxy" --version)" = "${finalAttrs.version}"
    "$out/bin/iron-proxy" --help > help.txt 2>&1
    grep -F -- '-config' help.txt
    grep -F -- '-token' help.txt
    runHook postInstallCheck
  '';

  passthru = {
    go = pkgs.go_1_27;
    updateScript = nix-update-script { extraArgs = [ "--flake" ]; };
  };

  meta = {
    description = "Credential-injecting HTTP/HTTPS proxy";
    homepage = "https://github.com/paradigmxyz/iron-proxy";
    license = lib.licenses.asl20;
    mainProgram = "iron-proxy";
    sourceProvenance = [ lib.sourceTypes.fromSource ];
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
      "aarch64-darwin"
    ];
  };
})
