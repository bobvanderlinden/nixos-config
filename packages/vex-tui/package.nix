{
  lib,
  buildGoModule,
  fetchFromGitHub,
  nix-update-script,
}:

buildGoModule (finalAttrs: {
  pname = "vex-tui";
  version = "2.1.0";

  src = fetchFromGitHub {
    owner = "CodeOne45";
    repo = "vex-tui";
    tag = "v${finalAttrs.version}";
    hash = "sha256-Zvk9rcUyRwLzjy151ucEDv3upeuIOmklmh7FqTkSCg0=";
  };

  vendorHash = "sha256-jE53+VEjj5E5G2Yycwb8NDA8vDtoUtarrQgZ9ULyVh0=";

  passthru.updateScript = nix-update-script { extraArgs = [ "--flake" ]; };

  meta = {
    description = "Beautiful, fast, and feature-rich terminal-based Excel and CSV viewer and editor";
    homepage = "https://github.com/CodeOne45/vex-tui";
    license = lib.licenses.mit;
    maintainers = [ lib.maintainers.bobvanderlinden ];
    mainProgram = "vex";
  };
})
