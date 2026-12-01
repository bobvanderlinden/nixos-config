{
  lib,
  stdenvNoCC,
  fetchurl,
  installShellFiles,
}:

let
  version = "3.24.3";
  releases = {
    aarch64-darwin = {
      platform = "macOS";
      hash = "sha256-nxF05g16JcABqowuV36ybf0IblMI+vJD+4o7ztqj73g=";
    };
    aarch64-linux = {
      platform = "aarch64-linux";
      hash = "sha256-0q0env9wivMd/xHnc5vbNOBUcB2PLmgu/SiUKs5FYyo=";
    };
    x86_64-linux = {
      platform = "x86_64-linux";
      hash = "sha256-1JWWJ4zA8Ee3RkVjfex787YHSENSZ0Kt/Wt7TFFlEx8=";
    };
  };
  release = releases.${stdenvNoCC.hostPlatform.system};
in
stdenvNoCC.mkDerivation {
  pname = "determinate-nixd";
  inherit version;

  src = fetchurl {
    url = "https://install.determinate.systems/determinate-nixd/tag/v${version}/${release.platform}";
    inherit (release) hash;
  };
  dontUnpack = true;
  dontPatchELF = true;
  dontStrip = true;
  nativeBuildInputs = [ installShellFiles ];

  installPhase = ''
    runHook preInstall

    install -Dm755 "$src" "$out/bin/determinate-nixd"
    installShellCompletion --cmd determinate-nixd \
      --bash <("$out/bin/determinate-nixd" --nix-bin "$out/bin" completion bash) \
      --fish <("$out/bin/determinate-nixd" --nix-bin "$out/bin" completion fish) \
      --zsh <("$out/bin/determinate-nixd" --nix-bin "$out/bin" completion zsh)

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/determinate-nixd" --help
    runHook postInstallCheck
  '';

  meta = {
    description = "Determinate Nix daemon";
    homepage = "https://github.com/DeterminateSystems/determinate";
    license = lib.licenses.unfree;
    mainProgram = "determinate-nixd";
    platforms = builtins.attrNames releases;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
