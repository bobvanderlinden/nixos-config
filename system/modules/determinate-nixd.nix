{
  config,
  lib,
  pkgs,
  ...
}:

{
  environment.systemPackages = [ pkgs.determinate-nixd ];
  nix.registry.nixpkgs.exact = true;

  # determinate-nixd owns nix.conf and includes the NixOS-generated settings here.
  environment.etc."nix/nix.conf".target = "nix/nix.custom.conf";

  systemd.services.nix-daemon.serviceConfig = {
    ExecStart = [
      ""
      "@${lib.getExe pkgs.determinate-nixd} determinate-nixd --nix-bin ${config.nix.package}/bin daemon"
    ];
    KillMode = lib.mkOverride 750 "process";
    LimitNOFILE = lib.mkOverride 75 1048576;
    LimitSTACK = lib.mkOverride 750 "64M";
    TasksMax = lib.mkOverride 750 1048576;
  };

  systemd.sockets = {
    nix-daemon.socketConfig.FileDescriptorName = "nix-daemon.socket";

    determinate-nixd = {
      description = "Determinate Nixd Daemon Socket";
      wantedBy = [ "sockets.target" ];
      before = [ "multi-user.target" ];

      unitConfig.RequiresMountsFor = [
        "/nix/store"
        "/nix/var/determinate"
      ];

      socketConfig = {
        Service = "nix-daemon.service";
        FileDescriptorName = "determinate-nixd.socket";
        ListenStream = "/nix/var/determinate/determinate-nixd.socket";
        DirectoryMode = "0755";
      };
    };
  };
}
