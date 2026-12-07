{
  lib,
  fetchFromGitHub,
  cudaPackages_13_0,
  autoAddDriverRunpath,
  cmake,
  ninja,
  makeWrapper,
  python3,
  ffmpeg_8,
  models ? [ "qwen4exp" ],
}:
let
  cudaPackages = cudaPackages_13_0;
  python = python3.withPackages (packages: [
    packages.numpy
    packages.jinja2
    packages.regex
    packages.pyyaml
    packages.tqdm
    packages.pillow
    packages.pypdf
    packages.psutil
  ]);
in
cudaPackages.backendStdenv.mkDerivation {
  pname = "basalt";
  version = "0.6.2-unstable-2026-12-04";

  src = fetchFromGitHub {
    owner = "jesdga95";
    repo = "basalt";
    rev = "fb5945a3208863664524124014518fa8a9ec9524";
    hash = "sha256-fkM8pg4ND++NsxeriEfvIbJyCJbJ6Ep1DnD4aNOOK6s=";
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
    (lib.cmakeFeature "BASALT_MODELS" (lib.concatStringsSep ";" models))
    (lib.cmakeFeature "CMAKE_CUDA_ARCHITECTURES" "120")
  ];
  ninjaFlags = [
    "basalt"
    "basalt-vision"
  ];

  installPhase = ''
    runHook preInstall

    # Basalt finds the server, expert profiles and Python relative to its real executable.
    root="$out/libexec/basalt"
    mkdir -p "$root/bin" "$root/.venv/bin" "$out/bin" "$out/share/licenses/basalt"
    install -m755 ../bin/basalt ../bin/basalt-vision "$root/bin/"
    cp -r ../serve ../tools ../data "$root/"
    install -m644 ../LICENSE ../THIRD_PARTY_LICENSES "$out/share/licenses/basalt/"
    ln -s ${python}/bin/python "$root/.venv/bin/python"

    # The engine and vision sidecar load the FFmpeg libraries at runtime.
    makeWrapper "$root/bin/basalt" "$out/bin/basalt" \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ ffmpeg_8 ]}

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/basalt" --version
    "$out/bin/basalt" serve --help
    runHook postInstallCheck
  '';

  meta = {
    description = "Local LLM inference server for NVIDIA Blackwell GPUs";
    homepage = "https://github.com/jesdga95/basalt";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "basalt";
  };
}
