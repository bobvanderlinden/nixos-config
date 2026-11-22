{
  lib,
  rustPlatform,
  fetchFromGitHub,
  nix-update-script,
}:
rustPlatform.buildRustPackage rec {
  pname = "kmp-lsp";
  version = "0.25.0";

  src = fetchFromGitHub {
    owner = "Hessesian";
    repo = pname;
    tag = "v${version}";
    hash = "sha256-/z/N0pZwZgmHoVv3ss2se64Wqa0gyMoFKQUJn5OsTZI=";
  };

  cargoHash = "sha256-+pC8wnNCKDV0Hdnwl9t0abNgeFsG8XSABQkzXE9nW44=";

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
