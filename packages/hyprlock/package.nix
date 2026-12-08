{ fetchurl, hyprlock }:

hyprlock.overrideAttrs (previousAttrs: {
  patches = (previousAttrs.patches or [ ]) ++ [
    # Retry after fingerprint verification errors. Keep the two commits in order.
    (fetchurl {
      url = "https://github.com/hyprwm/hyprlock/pull/1045.patch";
      hash = "sha256-swiOn9VOHXa5HoGmwpn1bk9MWOumCxwtegkuKjKqwtI=";
    })
    # Wait for USB reconnect and recreate the device proxy before claiming it.
    ./fingerprint-retry.patch
    ./fingerprint-status.patch
  ];
})
