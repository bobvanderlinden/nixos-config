{
  lib,
  buildGoModule,
  fetchFromGitHub,
  nix-update-script,
  # git,
}:
let
  pname = "git-xargs";
  version = "0.1.19";
in
buildGoModule {
  inherit pname version;
  src = fetchFromGitHub {
    owner = "gruntwork-io";
    repo = pname;
    rev = "v${version}";
    hash = "sha256-3WVRhWJ8p2COcnjaO1v1AV63RLTgeSRm259B1Wn2gkw=";
  };
  vendorHash = "sha256-oEC0p6AGbJ4lp48wBwKOsdA5BIqk4m3sY1vdyS7i21U=";
  doCheck = false;
  passthru.updateScript = nix-update-script { extraArgs = [ "--flake" ]; };
  # nativeCheckInputs = [ git ];
  # preCheck = ''
  #   export HOME=$TMPDIR
  #   git config --global user.email "test@example.com"
  #   git config --global user.name "Test User"
  # '';
  meta = with lib; {
    description = "A command-line tool for making updates across multiple Github repositories";
    homepage = "https://github.com/gruntwork-io/git-xargs";
    license = licenses.asl20;
    maintainers = [ maintainers.bobvanderlinden ];
  };
}
