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
  curl,
  jq,
  nix-update,
}:
let
  cudaPackages = cudaPackages_13_0;
  llamaSource = fetchFromGitHub {
    owner = "ggml-org";
    repo = "llama.cpp";
    rev = "3cf03257f219afbe7334045ff7c6a06ac68c627d";
    hash = "sha256-SRGoXa+4ACBCB3eaG9XFYhMN1i0FyPEy9Rrer+dFGYI=";
  };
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
      sys.path.insert(0, os.getcwd())
      import setup

      engine = Path(os.environ["STRATA_NIX_ENGINE"])
      llama = Path("${llamaSource}")
      setup.pip_install = lambda packages, description: setup.ok(description + " supplied by Nix")
      setup.get_llama_cpp = lambda: llama
      setup.engine_step = lambda arguments, gpu, hip, amd, toolkit, vision: (
          llama, engine, {"source": "local", "version": "${version}"}, [], gpu, vision
      )
      sys.exit(setup.main())
    '';
in
cudaPackages.backendStdenv.mkDerivation (finalAttrs: {
  pname = "strata";
  version = "0.1.44";

  src = fetchFromGitHub {
    owner = "Niko1221";
    repo = "Strata";
    tag = "v${finalAttrs.version}";
    hash = "sha256-Yjlu2tRBYrabTp/hZvZh4QECJZSTJe8Bh2P6MqvQdX0=";
  };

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
    "-DSTRATA_GGML_DIR=${llamaSource}"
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
    cp --recursive ../setup.py ../CMakeLists.txt ../requirements.txt ../serve ../tools ../data ../include ../src ../third_party "$out/share/strata/"
    ln --symbolic ${llamaSource} "$out/share/strata/third_party/llama.cpp"

    makeWrapper ${python}/bin/python "$out/bin/strata-setup" \
      --add-flags ${setupLauncher finalAttrs.version} \
      --set STRATA_NIX_ENGINE "$out/libexec/strata/engine" \
      --prefix PYTHONPATH : ${llamaSource}/gguf-py
    makeWrapper ${python}/bin/python "$out/bin/strata-server" \
      --add-flags "$out/share/strata/serve/server.py --engine strata" \
      --prefix PYTHONPATH : ${llamaSource}/gguf-py
    runHook postInstall
  '';

  passthru = {
    inherit python llamaSource;
    # Strata builds against the llama.cpp commit that its setup.py pins.
    updateScript = lib.getExe (writeShellApplication {
      name = "update-strata";
      runtimeInputs = [
        curl
        jq
        nix-update
      ];
      text = ''
        attribute=''${UPDATE_NIX_ATTR_PATH:-strata}
        package_file=packages/strata/package.nix
        nix-update --flake "$attribute"

        version=$(nix eval --raw ".#$attribute.version")
        old_revision=$(nix eval --raw ".#$attribute.llamaSource.rev")
        old_hash=$(nix eval --raw ".#$attribute.llamaSource.outputHash")
        new_revision=$(
          curl --fail --silent --show-error --location \
            "https://raw.githubusercontent.com/Niko1221/Strata/v$version/setup.py" |
            sed --quiet 's/^LLAMA_CPP_COMMIT = "\([0-9a-f]\{40\}\)"$/\1/p'
        )
        if [[ -z "$new_revision" ]]; then
          echo "Could not find LLAMA_CPP_COMMIT in Strata $version setup.py" >&2
          exit 1
        fi
        if [[ "$new_revision" == "$old_revision" ]]; then
          exit 0
        fi

        new_hash=$(
          nix flake prefetch --json "github:ggml-org/llama.cpp/$new_revision" |
            jq --raw-output .hash
        )
        sed --in-place \
          --expression "s|$old_revision|$new_revision|" \
          --expression "s|$old_hash|$new_hash|" \
          "$package_file"
        echo "Updated llama.cpp from $old_revision to $new_revision"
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
