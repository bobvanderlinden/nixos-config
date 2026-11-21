{
  lib,
  appimageTools,
  fetchurl,
  cacert,
  glib-networking,
}:

# Packaged from the upstream AppImage rather than building from source, since
# the nixpkgs build suffers from a display issue and a std::locale crash on
# exit. See https://discourse.nixos.org/t/bambu-studio-any-working-method/62272/29
#
# Note: you may need to clear the `language` key in
# `~/.config/BambuStudio/BambuStudio.conf` when migrating from the nixpkgs
# build, as it leaves the value set to `en` which this AppImage interprets as
# `en_GB` and fails to load.
appimageTools.wrapType2 rec {
  pname = "bambu-studio";
  version = "02.09.01.70";

  src = fetchurl {
    url = "https://github.com/bambulab/BambuStudio/releases/download/v${version}/BambuStudio_ubu24-v${version}-20261103183404.AppImage";
    hash = "sha256-Zo2rsb5Tx1gYnta8iZNShd6l4K9GIWVGsbr9aILpr/A=";
  };

  profile = ''
    export SSL_CERT_FILE="${cacert}/etc/ssl/certs/ca-bundle.crt"
    export GIO_MODULE_DIR="${glib-networking}/lib/gio/modules/"
    # Avoid NVIDIA startup crashes in the embedded WebKit view.
    export WEBKIT_DISABLE_COMPOSITING_MODE=1
    export WEBKIT_DISABLE_DMABUF_RENDERER=1
  '';

  extraPkgs =
    pkgs: with pkgs; [
      cacert
      glib
      glib-networking
      gst_all_1.gst-plugins-bad
      gst_all_1.gst-plugins-base
      gst_all_1.gst-plugins-good
      webkitgtk_4_1
    ];

  meta = {
    description = "PC software for the Bambu Lab 3D printers";
    homepage = "https://github.com/bambulab/BambuStudio";
    license = lib.licenses.agpl3Only;
    maintainers = [ lib.maintainers.bobvanderlinden ];
    mainProgram = "bambu-studio";
    platforms = [ "x86_64-linux" ];
  };
}
