{
  lib,
  fetchFromGitHub,
  cudaPackages_13_0,
  autoAddDriverRunpath,
  cmake,
  ninja,
  makeWrapper,
  python3,
  writeText,
  writeShellApplication,
  nix-update,
}:
let
  cudaPackages = cudaPackages_13_0;
  python = python3.withPackages (packages: [
    packages.numpy
    packages.jinja2
    packages.regex
    packages.pyyaml
    packages.tqdm
    packages.requests
    packages.pillow
    packages.psutil
  ]);
  setupLauncher =
    version:
    writeText "strata-nix-setup.py" ''
      import os
      import sys
      from pathlib import Path

      # Upstream setup prepares the model. Nix supplies the engine and dependencies,
      # so setup must not install pip packages or download/build another engine.
      # The engine builds from the vendored ggml, so there is no llama.cpp tree (None).
      sys.path.insert(0, os.getcwd())
      import setup

      engine = Path(os.environ["STRATA_NIX_ENGINE"])
      setup.pip_install = lambda packages, description, extra=(): setup.ok(description + " supplied by Nix")
      setup.engine_step = lambda arguments, gpu, hip, amd, toolkit, vision: (
          None, engine, {"source": "local", "version": "${version}"}, [], gpu, vision
      )
      sys.exit(setup.main())
    '';
in
cudaPackages.backendStdenv.mkDerivation (finalAttrs: {
  pname = "strata";
  version = "0.2.24";

  src = fetchFromGitHub {
    owner = "Niko1221";
    repo = "Strata";
    tag = "v${finalAttrs.version}";
    hash = "sha256-+8cLd0v9By4UkIjYvJlEmZruvFONseZGHxMpzlOUsLE=";
  };

  # The engine sources are in engine/, the setup and server in terminal/.
  cmakeDir = "../engine";

  nativeBuildInputs = [
    cmake
    ninja
    makeWrapper
    autoAddDriverRunpath
    cudaPackages.cuda_nvcc
  ];
  buildInputs = [
    cudaPackages.cccl
    cudaPackages.cuda_cudart
    cudaPackages.libcublas
  ];

  cmakeFlags = [
    "-DSTRATA_ENABLE_CUDA=ON"
    "-DSTRATA_BUILD_TESTS=OFF"
    "-DSTRATA_PORTABLE=ON"
    "-DCMAKE_CUDA_ARCHITECTURES=120"
    "-DBUILD_SHARED_LIBS=OFF"
  ];
  ninjaFlags = [ "strata" ];

  installPhase = ''
    runHook preInstall
    mkdir --parents "$out/libexec/strata/engine" "$out/share/strata" "$out/bin"
    install --mode=755 strata "$out/libexec/strata/engine/strata"
    if [[ -f libstrata_kq.so ]]; then
      install --mode=755 libstrata_kq.so "$out/libexec/strata/engine/"
    fi
    cp --recursive ../terminal/. "$out/share/strata/"
    # Without an engine/ folder beside it, setup.py looks for the vendored gguf-py in its own folder.
    mkdir --parents "$out/share/strata/third_party"
    cp --recursive ../engine/third_party/strata-gguf-py "$out/share/strata/third_party/"

    makeWrapper ${python}/bin/python "$out/bin/strata-setup" \
      --add-flags ${setupLauncher finalAttrs.version} \
      --set STRATA_NIX_ENGINE "$out/libexec/strata/engine"
    makeWrapper ${python}/bin/python "$out/bin/strata-server" \
      --add-flags "$out/share/strata/serve/server.py --engine strata"
    runHook postInstall
  '';

  passthru = {
    inherit python;
    updateScript = lib.getExe (writeShellApplication {
      name = "update-strata";
      runtimeInputs = [ nix-update ];
      text = ''
        nix-update --flake "''${UPDATE_NIX_ATTR_PATH:-strata}"
      '';
    });
  };
  meta = {
    description = "Qwen3.8-Flash-Next inference with GPU expert caching and speculative decoding";
    homepage = "https://github.com/Niko1221/Strata";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "strata-server";
  };
})
