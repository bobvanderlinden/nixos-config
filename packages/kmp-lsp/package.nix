{
  lib,
  rustPlatform,
  fetchFromGitHub,
  nix-update-script,
}:
rustPlatform.buildRustPackage rec {
  pname = "kmp-lsp";
  version = "0.28.2";

  src = fetchFromGitHub {
    owner = "Hessesian";
    repo = pname;
    tag = "v${version}";
    hash = "sha256-9pUDwfZ8QrwhVtxCnH2sm+KaQB1dhQRALVFMVGGV+uQ=";
  };

  cargoHash = "sha256-6GNgH3DpYHhWlMlsAg014j2zFx2v/YifXo612eF84Oo=";

  # Build the Cargo.lock versions of native libraries, including prefixed jemalloc.
  dontCargoUseSystemLibs = true;

  doCheck = false;

  passthru.updateScript = nix-update-script { extraArgs = [ "--flake" ]; };

  meta = {
    description = "Kotlin, Java, and Swift language server";
    homepage = "https://github.com/Hessesian/kmp-lsp";
    license = lib.licenses.mit;
    mainProgram = pname;
    platforms = lib.platforms.linux;
  };
}
