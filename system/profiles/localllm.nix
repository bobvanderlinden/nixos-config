{ config, pkgs, ... }:
let
  backendPort = "18080";
  modelFile = "Qwen4-35B-A3B-NVFP4.basalt";
  modelRevision = "da34314f3b2adb042f78c7292c0d8166aa8786a2";
  modelUrl = "https://huggingface.co/jesdga/Qwen4-35B-A3B-Basalt/resolve/${modelRevision}/${modelFile}";
  modelSha256 = "40f7b2c0449eef1bc0d4002776a88d307df57a3ed9e11b0bddf198e9a153dee9";
  modelSize = "46176601478";

  basaltQwenServer = pkgs.writeShellApplication {
    name = "basalt-qwen-server";
    runtimeInputs = [
      pkgs.basalt
      pkgs.coreutils
      pkgs.curl
      config.hardware.nvidia.package
    ];
    text = ''
      export HOME="$STATE_DIRECTORY"
      export XDG_CACHE_HOME="$STATE_DIRECTORY/cache"
      model="$STATE_DIRECTORY/${modelFile}"
      partial="$model.partial"

      # Keep the model outside the Nix store and resume interrupted downloads.
      if [[ ! -f "$model" ]]; then
        if [[ ! -f "$partial" ]] || [[ "$(stat --format=%s "$partial")" != "${modelSize}" ]]; then
          curl --fail --location --retry 3 --continue-at - --output "$partial" '${modelUrl}'
        fi
        if ! printf '%s  %s\n' '${modelSha256}' "$partial" | sha256sum --check --status; then
          rm -- "$partial"
          echo "Basalt model checksum mismatch" >&2
          exit 1
        fi
        mv -- "$partial" "$model"
      fi

      # Use two fixed caches to avoid elastic KV errors and bound GPU memory use.
      exec basalt serve "$model" \
        --no-kv-pool --max-running 2 \
        --alias qwen4-35b-a3b \
        --host 127.0.0.1 --port ${backendPort} \
        --kv int8 --max-context 32768 --fit-max-tokens --reasoning-effort none
    '';
  };

  basaltQwenReady = pkgs.writeShellApplication {
    name = "basalt-qwen-ready";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      until curl --noproxy '*' --fail --silent --max-time 2 http://127.0.0.1:${backendPort}/health \
        | jq --exit-status '.loaded == true' > /dev/null; do
        kill -0 "$MAINPID" || exit 1
        sleep 1
      done
    '';
  };
in
{
  systemd.sockets.basalt-qwen-proxy = {
    description = "On-demand listener for Basalt";
    wantedBy = [ "sockets.target" ];
    socketConfig.ListenStream = "127.0.0.1:8080";
  };

  # Keep the first connection queued until Basalt has loaded the model.
  systemd.services.basalt-qwen-proxy = {
    description = "Forward local connections to Basalt";
    after = [
      "basalt-qwen-backend.service"
      "basalt-qwen-proxy.socket"
    ];
    bindsTo = [ "basalt-qwen-backend.service" ];
    requires = [ "basalt-qwen-proxy.socket" ];
    serviceConfig = {
      Type = "notify";
      DynamicUser = true;
      ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd --exit-idle-time=1h 127.0.0.1:${backendPort}";
    };
  };

  systemd.services.basalt-qwen-backend = {
    description = "Basalt server for Qwen4-35B-A3B NVFP4";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    unitConfig.StopWhenUnneeded = true;
    environment = {
      PYTHONUNBUFFERED = "1";
      LD_LIBRARY_PATH = "/run/opengl-driver/lib";
    };

    serviceConfig = {
      Type = "exec";
      DynamicUser = true;
      ExecStart = "${basaltQwenServer}/bin/basalt-qwen-server";
      ExecStartPost = "${basaltQwenReady}/bin/basalt-qwen-ready";
      StateDirectory = "basalt-qwen";
      LimitMEMLOCK = "infinity";
      TimeoutStartSec = "infinity";
      TimeoutStopSec = "120s";
    };
  };
}
