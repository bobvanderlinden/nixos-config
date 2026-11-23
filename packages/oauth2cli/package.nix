{
  lib,
  deno,
  fetchFromGitHub,
  nix-update-script,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "oauth2cli";
  version = "0-unstable-2026-09-16";

  src = fetchFromGitHub {
    owner = "bobvanderlinden";
    repo = finalAttrs.pname;
    rev = "0de226159512052660dd944acaae82525a664bbb";
    hash = "sha256-Vkccm84y25beXAzLj29NyvnaHrZu3E0B2SkjVDgDTjA=";
  };

  nativeBuildInputs = [ deno ];

  outputHashMode = "recursive";
  outputHash = "sha256-3S3jjEKA/0mayZgDKt5A1KUhOg5b9jNLeiuzhuKGF1g=";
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
