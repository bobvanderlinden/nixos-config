{
  lib,
  deno,
  fetchFromGitHub,
  nix-update-script,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "oauth2cli";
  version = "1.1.0-unstable-2026-11-25";

  src = fetchFromGitHub {
    owner = "bobvanderlinden";
    repo = finalAttrs.pname;
    rev = "cd064b6e57ade098ac96b3af68394dd2aea32e4a";
    hash = "sha256-D6714KiUMwtB7b6ptV+IWeX5IybtpCO3ylzc0brMDfY=";
  };

  nativeBuildInputs = [ deno ];

  outputHashMode = "recursive";
  outputHash = "sha256-qrswBwa5/n4sTgxgNgYR20AQHXiTmKEnMVI2Q49ijOo=";
  outputHashAlgo = "sha256";

  buildPhase = ''
    export DENO_DIR="$TMPDIR/deno"
    deno cache --frozen --lock=deno.lock main.ts
    # `deno compile` embeds dependency mtimes. Normalise the cache so that
    # fetching npm packages during the build does not change the output.
    find "$DENO_DIR" -exec touch -h -d @1 {} +
    deno compile --frozen --lock=deno.lock \
      --allow-net --allow-read --allow-write --allow-run --allow-env --allow-ffi --allow-sys \
      --output oauth2cli \
      main.ts
  '';

  installPhase = ''
    install -Dm755 oauth2cli "$out/bin/oauth2cli"
  '';

  # The repository has no release tags, so follow the default branch.
  passthru.updateScript = nix-update-script {
    extraArgs = [
      "--flake"
      "--version=branch"
    ];
  };

  meta = {
    description = "CLI for handling OAuth2 for curl";
    homepage = "https://github.com/bobvanderlinden/oauth2cli";
    license = lib.licenses.mit;
    mainProgram = finalAttrs.pname;
  };
})
