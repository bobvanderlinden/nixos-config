{
  pkgs,
  pi,
  ironProxy,
  services,
  guestModule ? { },
  guestEnvironment ? { },
  upstreamCA ? null,
  memory ? 4096,
  cores ? 4,
}:

let
  inherit (pkgs) lib;
  microvm = builtins.fetchTarball {
    url = "https://codeload.github.com/microvm-nix/microvm.nix/tar.gz/b3d2faec8b67921d5ddbd424c52bef040f5d17d7";
    sha256 = "046i3rrkps4hhk5livgd8zg1248pgrp7b7vjach8a7r99qg18m3w";
  };
  proxyPort = 3128;
  proxyUrl = "http://127.0.0.1:${toString proxyPort}";
  caBundle = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
  qemu = pkgs.writeShellScriptBin "qemu-system-${pkgs.stdenv.hostPlatform.qemuArch}" ''
    exec ${pkgs.qemu_kvm}/bin/qemu-system-${pkgs.stdenv.hostPlatform.qemuArch} \
      -device "vhost-vsock-pci,guest-cid=$AGENT_GUEST_CID" "$@"
  '';
  share = tag: source: mountPoint: {
    inherit tag source mountPoint;
    proto = "9p";
    readOnly = true;
  };
  guestSession = pkgs.writeShellScript "agent-session" ''
    export HOME=/home/agent USER=agent TERM=xterm-256color
    export PATH=/run/current-system/sw/bin:$PATH
    export HTTPS_PROXY=${proxyUrl} HTTP_PROXY=${proxyUrl}
    export https_proxy=$HTTPS_PROXY http_proxy=$HTTP_PROXY
    export NODE_EXTRA_CA_CERTS=/run/agent/bundle.crt SSL_CERT_FILE=/run/agent/bundle.crt
    export GIT_SSL_CAINFO=$SSL_CERT_FILE CURL_CA_BUNDLE=$SSL_CERT_FILE
    export PI_OFFLINE=1 PI_SKIP_VERSION_CHECK=1 PI_TELEMETRY=0
    export PI_CODING_AGENT_DIR=$HOME/.pi/agent
    mkdir -p "$PI_CODING_AGENT_DIR"
    for config in models.json settings.json; do
      if [[ -f /etc/agent/$config ]]; then
        cp "/etc/agent/$config" "$PI_CODING_AGENT_DIR/$config"
      fi
    done
    ${lib.concatMapStringsSep "\n" (
      name: "export ${name}=${lib.escapeShellArg guestEnvironment.${name}}"
    ) (lib.attrNames guestEnvironment)}
    exec ${lib.getExe pkgs.python3} ${./guest.py} ${pi}/bin/pi-bolt
  '';
  noVsock = {
    RestrictAddressFamilies = "~AF_VSOCK";
    SystemCallArchitectures = "native";
    SystemCallFilter = "~io_uring_setup";
  };
  guest = import (pkgs.path + "/nixos/lib/eval-config.nix") {
    inherit pkgs;
    system = pkgs.stdenv.hostPlatform.system;
    modules = [
      (microvm + "/nixos-modules/microvm")
      guestModule
      ({ ... }: {
        system.stateVersion = "26.05";
        networking.useDHCP = false;
        networking.useHostResolvConf = false;
        boot.kernelModules = [ "vmw_vsock_virtio_transport" ];
        microvm = {
          hypervisor = "qemu";
          qemu = {
            package = qemu;
            machine = "q35";
          };
          socket = null;
          vcpu = cores;
          mem = memory;
          interfaces = lib.mkForce [ ];
          shares = [
            (share "store" "/nix/store" "/nix/.ro-store")
            (share "session" "public" "/run/agent-session")
          ];
          writableStoreOverlay = "/nix/.rw-store";
        };
        users.users.agent = {
          isNormalUser = true;
          uid = 1000;
        };
        environment.systemPackages = [
          pkgs.git
          pkgs.curl
        ];
        systemd.services = {
          "serial-getty@ttyS0".enable = false;
          nix-daemon.serviceConfig = noVsock;
          agent-relay = {
            wantedBy = [ "multi-user.target" ];
            after = [ "local-fs.target" ];
            serviceConfig = {
              ExecStart = pkgs.writeShellScript "agent-guest-relay" ''
                read -r port < /run/agent-session/vsock-port
                exec ${lib.getExe pkgs.socat} TCP4-LISTEN:${toString proxyPort},bind=127.0.0.1,reuseaddr,fork VSOCK-CONNECT:2:"$port"
              '';
              Restart = "on-failure";
            };
          };
          agent-console = {
            wantedBy = [ "multi-user.target" ];
            after = [
              "agent-relay.service"
              "systemd-user-sessions.service"
            ];
            requires = [ "agent-relay.service" ];
            path = [ pkgs.coreutils ];
            serviceConfig = noVsock // {
              Type = "idle";
              ExecStart = pkgs.writeShellScript "agent-guest-console" ''
                set -e
                install -d -m 0755 /run/agent
                cat ${caBundle} /run/agent-session/ca.crt > /run/agent/bundle.crt
                install -d -o agent -g users /home/agent/project
                cp -R --no-preserve=mode,ownership /run/agent-session/project/. /home/agent/project/
                chown -R --no-dereference agent:users /home/agent/project
                exec ${pkgs.util-linux}/bin/runuser -u agent -- ${guestSession}
              '';
              ExecStopPost = pkgs.writeShellScript "agent-guest-finish" ''
                result=1
                if [[ "$EXIT_CODE" == exited ]]; then result=$EXIT_STATUS; fi
                printf '%s\n' "$result" > /run/agent-exit-status
                exec ${pkgs.systemd}/bin/systemctl --no-block start agent-shutdown.service
              '';
              StandardInput = "tty-force";
              StandardOutput = "tty";
              StandardError = "tty";
              TTYPath = "/dev/ttyS0";
              TTYReset = true;
            };
          };
          agent-shutdown.serviceConfig = {
            Type = "oneshot";
            ExecStart = pkgs.writeShellScript "agent-guest-shutdown" ''
              read -r port < /run/agent-session/vsock-result-port
              exec ${lib.getExe pkgs.socat} -u - VSOCK-CONNECT:2:"$port" < /run/agent-exit-status
            '';
            ExecStopPost = "${pkgs.systemd}/bin/systemctl --no-block poweroff";
          };
        };
      })
    ];
  };
  policies = pkgs.writeText "agent-proxy-template.json" (
    builtins.toJSON (import ./proxy.nix { inherit lib services; })
  );
  runner = guest.config.microvm.declaredRunner;
in
assert lib.assertMsg (
  pkgs.stdenv.hostPlatform.system == "x86_64-linux"
) "agent requires x86_64 Linux";
assert lib.all (name: builtins.match "[A-Za-z_][A-Za-z0-9_]*" name != null) (
  lib.attrNames guestEnvironment
);
pkgs.writeShellApplication {
  name = "agent-environment";
  runtimeInputs = [
    pkgs.git
    pkgs.libsecret
    pkgs.openssl
  ];
  text = ''
    export AGENT_CREDENTIAL_COMMAND_PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.libsecret
      ]
    }
    exec ${lib.getExe pkgs.python3} ${./launch.py} \
      ${policies} ${runner}/bin/microvm-run ${lib.getExe ironProxy} \
      ${caBundle} ${lib.escapeShellArg (if upstreamCA == null then "" else toString upstreamCA)} "$@"
  '';
}
