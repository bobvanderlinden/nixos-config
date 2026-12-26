{
  config,
  lib,
  pkgs,
  ...
}:
let
  vinput = pkgs.fcitx5-vinput;
  defaults = builtins.fromJSON (builtins.readFile "${vinput.src}/data/default-config.json");
  models = {
    qwen3 = {
      archive = "sherpa-onnx-qwen3-asr-0.6B-int8-2026-03-25";
      sha256 = "393f8a14e2f5fb96746aaab342997a40641001fbd5bf9592a080a8329178ee96";
      family = "qwen3_asr";
      files.qwen3_asr = {
        conv_frontend = "conv_frontend.onnx";
        encoder = "encoder.int8.onnx";
        decoder = "decoder.int8.onnx";
        tokenizer = "tokenizer";
      };
    };
    parakeet = {
      archive = "sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8";
      sha256 = "45894326b0394a80b928be7f80dad937e94275acd0ebbd8de356c95f4d539f9d";
      family = "nemo_transducer";
      preview = {
        enabled = true;
        interval_ms = 500;
        window_secs = 10;
      };
      files = {
        tokens = "tokens.txt";
        nemo_transducer = {
          encoder = "encoder.int8.onnx";
          decoder = "decoder.int8.onnx";
          joiner = "joiner.int8.onnx";
        };
      };
    };
  };
  installModel =
    name: model:
    let
      archive = pkgs.fetchurl {
        url = "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/${model.archive}.tar.bz2";
        inherit (model) sha256;
      };
      manifest = pkgs.writeText "vinput-model.json" (
        builtins.toJSON {
          inherit (model) family;
          backend = "sherpa-offline";
          runtime = "offline";
          language = "multilingual";
          recognizer = {
            decoding_method = "greedy_search";
          }
          // lib.optionalAttrs (model ? preview) {
            simulated_streaming = model.preview;
          };
          model = model.files // {
            provider = "cpu";
            num_threads = 4;
          };
        }
      );
    in
    lib.nameValuePair "vinput/models/sherpa-onnx/${name}" {
      # Keep model files together: Vinput rejects paths outside the model directory.
      source = pkgs.runCommand "vinput-${name}" { } ''
        mkdir -p "$out"
        tar -xjf ${archive} --strip-components=1 -C "$out"
        cp ${manifest} "$out/vinput-model.json"
      '';
    };
in
{
  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";
    fcitx5 = {
      waylandFrontend = true;
      addons = [ vinput ];
    };
  };

  # Hyprland handles push-to-talk. Leave right Alt, Ctrl and Shift alone.
  xdg.configFile."fcitx5/conf/vinput.conf".text = ''
    InlinePreview=True
    TriggerKey=
    CommandKeys=
    MenuKey=
  '';

  xdg.dataFile = lib.mapAttrs' installModel models;
  xdg.configFile."vinput/defaults.json" = {
    source = (pkgs.formats.json { }).generate "vinput-config.json" {
      version = defaults.version;
      asr = {
        active_provider = "parakeet";
        vad.enabled = false;
        providers = lib.mapAttrsToList (name: model: {
          id = name;
          type = "local";
          model = "model.sherpa-onnx.${name}";
          timeout_ms = 60000;
        }) models;
      };
      scenes = defaults.scenes;
    };
    # Vinput rewrites config.json when switching providers from the CLI.
    onChange = ''
      ${pkgs.coreutils}/bin/install -m600 ${config.xdg.configHome}/vinput/{defaults,config}.json
      ${lib.getExe' pkgs.systemd "systemctl"} --user try-restart vinput-daemon.service
    '';
  };

  systemd.user.services.vinput-daemon = {
    Unit = {
      Description = "Vinput voice dictation";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
    };
    Service = {
      Type = "dbus";
      BusName = "org.vinput.Daemon";
      ExecStart = lib.getExe' vinput "vinput-daemon";
      Restart = "on-failure";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
