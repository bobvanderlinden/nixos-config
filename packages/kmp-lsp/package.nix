{
  lib,
  rustPlatform,
  fetchFromGitHub,
  nix-update-script,
}:
rustPlatform.buildRustPackage rec {
  pname = "kmp-lsp";
  version = "0.27.0";

  src = fetchFromGitHub {
    owner = "Hessesian";
    repo = pname;
    tag = "v${version}";
    hash = "sha256-6F9g0bgsFooHzE9r1byBox13OW09MKfPOGhpCo4G0lk=";
  };

  cargoHash = "sha256-GGkb8KWc2ZicSOKMErS+a97PT983weioDyE79HRxa4I=";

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
