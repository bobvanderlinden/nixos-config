{
  lib,
  pkgs,
  osConfig,
  ...
}:
let
  vpn = osConfig.networking.wireguardNmProfile;
in
{
  systemd.user.services.t3code = {
    Unit = {
      Description = "T3 Code server";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
      ConditionEnvironment = "WAYLAND_DISPLAY";
      StartLimitIntervalSec = 0;
    };

    Service = {
      ExecStart = "${lib.getExe pkgs.t3code-server} serve --mode web --host 127.0.0.1 --port 3773 --no-browser";
      WorkingDirectory = "%h";
      Restart = "on-failure";
      RestartSec = 10;
      Slice = "session.slice";
      UMask = "0077";
    };

    Install.WantedBy = [ "graphical-session.target" ];
  };

  # Keep localhost available even when the VPN address is absent.
  systemd.user.sockets.t3code-vpn = lib.mkIf vpn.enable {
    Unit = {
      Description = "T3 Code home VPN listener";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
    };
    Socket = {
      ListenStream = "${vpn.address}:3773";
      FreeBind = true;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  systemd.user.services.t3code-vpn = lib.mkIf vpn.enable {
    Unit = {
      Description = "Forward home VPN connections to T3 Code";
      Requires = [ "t3code.service" ];
      After = [ "t3code.service" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd 127.0.0.1:3773";
      Slice = "session.slice";
    };
  };
}
