{
  lib,
  stdenv,
  fetchFromGitHub,
  pkg-config,
  makeWrapper,
  fcitx5,
  coreutils,
  gawk,
  jq,
  systemd,
  util-linux,
  wl-clipboard,
  libnotify,
}:
stdenv.mkDerivation {
  pname = "fcitx5-dictation";
  version = "0-unstable-2026-11-16";

  src = fetchFromGitHub {
    owner = "charlielockyer-rice";
    repo = "fcitx5-dictation";
    rev = "a6e781cf4331593b1860324f5fd41fbb21ae2040";
    hash = "sha256-oMEc64y6EQKcdtBTekZetbjDUXWptb5tPFWkYh+SpXA=";
  };

  nativeBuildInputs = [
    pkg-config
    makeWrapper
  ];
  buildInputs = [ fcitx5 ];
  makeFlags = [ "PREFIX=$(out)" ];

  postInstall = ''
    install -Dm755 examples/dictate-insert "$out/bin/dictate-insert"
    # Use the running compositor's hyprctl or swaymsg from the session PATH.
    wrapProgram "$out/bin/dictate-insert" --prefix PATH : ${
      lib.makeBinPath [
        coreutils
        gawk
        jq
        systemd
        util-linux
        wl-clipboard
        libnotify
      ]
    }
  '';

  meta = {
    description = "Insert dictated text through Fcitx5 without simulating keystrokes";
    homepage = "https://github.com/charlielockyer-rice/fcitx5-dictation";
    license = lib.licenses.lgpl21Plus;
    platforms = lib.platforms.linux;
    mainProgram = "dictate-insert";
  };
}
