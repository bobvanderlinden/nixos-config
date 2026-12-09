{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.nono.pi;
  jsonFormat = pkgs.formats.json { };
  profile = jsonFormat.generate "nono-pi.json" cfg.settings;
  openAiHost = "eu.api.openai.com";
  extensionDirectory = ../../profiles/pi/extensions;
  extensionFiles = with lib.fileset; toSource {
    root = extensionDirectory;
    fileset = unions [
      (extensionDirectory + "/direnv.ts")
      (extensionDirectory + "/nix-session.ts")
      (extensionDirectory + "/parent-agent-skills.ts")
      (extensionDirectory + "/process.ts")
      (extensionDirectory + "/secret-filter.ts")
      (extensionDirectory + "/session-status.ts")
      (extensionDirectory + "/subagent")
    ];
  };
  piWithoutMcp = pkgs.writeShellApplication {
    name = "pi-nono-no-mcp";
    text = ''
      exec ${lib.getExe config.programs.pi-coding-agent.package} --no-mcp "$@"
    '';
  };
  subagentSettings = jsonFormat.generate "pi-nono-subagent.json" {
    executable = lib.getExe piWithoutMcp;
  };
  uiSettingNames = [
    "autocompleteMaxVisible"
    "collapseChangelog"
    "defaultThinkingLevel"
    "doubleEscapeAction"
    "editorPaddingX"
    "fullscreenCopyOnSelect"
    "fullscreenExitOutput"
    "fullscreenScrollbar"
    "fullscreenWheelScrollLines"
    "hideThinkingBlock"
    "markdown"
    "outputPad"
    "quietStartup"
    "showHardwareCursor"
    "terminal"
    "theme"
    "tuiMode"
  ];
  piSettings = jsonFormat.generate "pi-nono-settings.json" (
    lib.filterAttrs (
      name: _: builtins.elem name uiSettingNames
    ) config.programs.pi-coding-agent.settings
    // {
      defaultProvider = "openai";
      defaultModel = "gpt-6.2-sol";
      enableAnalytics = false;
      enableInstallTelemetry = false;
    }
  );
  startPi = pkgs.writeShellApplication {
    name = "start-sandboxed-pi";
    text = ''
      proxyUrl="''${OPENAI_BASE_URL:?nono did not configure the OpenAI proxy}"
      [[ "$proxyUrl" == http://127.0.0.1:* ]] || exit 1
      ${lib.getExe pkgs.jq} --null-input --arg url "''${proxyUrl%/}/v1" \
        '{providers: {openai: {baseUrl: $url, apiKey: "$OPENAI_API_KEY"}}}' \
        > "$PI_CODING_AGENT_DIR/models.json"
      export XDG_CACHE_HOME="$PI_CODING_AGENT_DIR/cache"
      export XDG_CONFIG_HOME="$PI_CODING_AGENT_DIR/config"
      export XDG_DATA_HOME="$PI_CODING_AGENT_DIR/data"
      export XDG_STATE_HOME="$PI_CODING_AGENT_DIR/state"
      exec ${lib.getExe piWithoutMcp} --approve \
        --extension ${extensionFiles}/direnv.ts \
        --extension ${extensionFiles}/nix-session.ts \
        --extension ${extensionFiles}/parent-agent-skills.ts \
        --extension ${extensionFiles}/process.ts \
        --extension ${extensionFiles}/secret-filter.ts \
        --extension ${extensionFiles}/session-status.ts \
        --extension ${extensionFiles}/subagent/index.ts "$@"
    '';
  };
  supervise = pkgs.writeShellApplication {
    name = "supervise-pi-nono";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      workspace="$(pwd -P)"
      case "$workspace" in
        /|/home|"$HOME"|"$HOME/projects")
          echo "Start Pi inside a project, not $workspace." >&2
          exit 1
          ;;
      esac

      umask 077
      mkdir --parents "${config.xdg.stateHome}/pi-nono"
      state="$(mktemp --directory "${config.xdg.stateHome}/pi-nono/session.XXXXXXXX")"
      trap 'rm -rf -- "$state"' EXIT
      cp ${piSettings} "$state/settings.json"
      cp ${subagentSettings} "$state/subagent.json"
      export PI_CODING_AGENT_DIR="$state"

      grants=()
      statebusSocket="/run/user/$UID/statebus-pub.sock"
      if [[ -S "$statebusSocket" ]]; then
        grants+=(--allow-unix-socket "$statebusSocket")
      fi
      skills=()
      instructions=()
      contextFiles=(AGENTS.override.md AGENTS.md AGENTS.MD CLAUDE.md CLAUDE.MD)
      homeVisited=false
      directory="$workspace"
      while true; do
        [[ "$directory" != "$HOME" ]] || homeVisited=true
        if [[ -d "$directory/.agents/skills" ]]; then
          grants+=(--read "$directory/.agents/skills")
          skills+=(--skill "$directory/.agents/skills")
        fi
        # Pi discovers these context files from its working directory.
        for filename in "''${contextFiles[@]}"; do
          if [[ -f "$directory/$filename" ]]; then
            grants+=(--read-file "$directory/$filename")
          fi
        done
        # Pi doesn't discover context files under .agents itself.
        if [[ -f "$directory/.agents/AGENTS.md" ]]; then
          grants+=(--read-file "$directory/.agents/AGENTS.md")
          instructions=(--append-system-prompt "$directory/.agents/AGENTS.md" "''${instructions[@]}")
        fi
        [[ "$directory" == / ]] && break
        directory="$(dirname "$directory")"
      done
      if [[ "$homeVisited" == false ]]; then
        if [[ -d "$HOME/.agents/skills" ]]; then
          grants+=(--read "$HOME/.agents/skills")
          skills+=(--skill "$HOME/.agents/skills")
        fi
        if [[ -f "$HOME/.agents/AGENTS.md" ]]; then
          grants+=(--read-file "$HOME/.agents/AGENTS.md")
          instructions=(--append-system-prompt "$HOME/.agents/AGENTS.md" "''${instructions[@]}")
        fi
        for filename in "''${contextFiles[@]}"; do
          if [[ -f "$HOME/$filename" ]]; then
            grants+=(--read-file "$HOME/$filename")
            instructions=(--append-system-prompt "$HOME/$filename" "''${instructions[@]}")
            break
          fi
        done
      fi
      for filename in "''${contextFiles[@]}"; do
        resource="${config.programs.pi-coding-agent.configDir}/$filename"
        if [[ "$resource" != /* ]]; then
          resource="$HOME/$resource"
        fi
        if [[ -f "$resource" ]]; then
          grants+=(--read-file "$resource")
          ln -s "$resource" "$state/$filename"
          break
        fi
      done

      if [[ "''${1:-}" == --exec ]]; then
        shift
        command=("$@")
      else
        command=(${lib.getExe startPi} "''${skills[@]}" "''${instructions[@]}" "$@")
      fi

      # Only the supervisor receives the real value. The child gets a phantom key.
      if ! PI_NONO_OPENAI_KEY="$(${pkgs.libsecret}/bin/secret-tool lookup application pi host ${openAiHost} service openai)" \
        || [[ -z "$PI_NONO_OPENAI_KEY" ]]; then
        echo "Missing the Pi OpenAI EU key in the desktop keyring." >&2
        exit 1
      fi
      export PI_NONO_OPENAI_KEY
      ${lib.getExe cfg.package} run --profile ${profile} --allow-cwd --allow "$state" \
        --suppress-save-prompt /run/nscd/socket \
        "''${grants[@]}" -- "''${command[@]}"
    '';
  };
  toolPath = lib.makeBinPath config.programs.pi-coding-agent.extraPackages;
in
{
  options.programs.nono.pi = {
    enable = lib.mkEnableOption "the opt-in pi-nono launcher";
    package = lib.mkPackageOption pkgs "nono" { };
    launcher = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      description = "Pi launcher that runs inside nono.";
    };
    settings = lib.mkOption {
      inherit (jsonFormat) type;
      description = "Nono profile used by pi-nono.";
      default = {
        extends = "default";
        meta = {
          name = "pi";
          description = "Pi with a writable project, Nix, and proxied OpenAI";
        };
        workdir.access = "readwrite";
        linux.af_unix_mediation = "pathname";
        filesystem = {
          read = [
            "/etc/nix"
            "/etc/static"
            "/etc/profiles/per-user"
            "/nix/store"
            "/run/current-system/sw"
          ];
          unix_socket = [ "/nix/var/nix/daemon-socket/socket" ];
        };
        environment = {
          allow_vars = [
            "HOME"
            "USER"
            "LOGNAME"
            "TERM"
            "COLORTERM"
            "LANG"
            "PATH"
            "PI_CODING_AGENT_DIR"
            "HYPR_WINDOW_ADDRESS"
          ];
          set_vars = {
            NIX_REMOTE = "daemon";
            PI_OFFLINE = "1";
            PI_TELEMETRY = "0";
          };
        };
        network = {
          network_profile = "minimal";
          # Landlock matches TCP destination ports, not destination addresses.
          connect_port = [
            5432
            8888
          ];
          no_proxy = [
            "localhost"
            "127.0.0.1"
            "::1"
          ];
          credentials = [ "openai" ];
          custom_credentials.openai = {
            upstream = "https://${openAiHost}";
            credential_key = "env://PI_NONO_OPENAI_KEY";
            env_var = "OPENAI_API_KEY";
          };
        };
      };
    };
  };

  config = lib.mkIf cfg.enable {
    programs.nono.pi.launcher = pkgs.writeShellApplication {
      name = "pi-nono";
      text = ''
        exec ${pkgs.coreutils}/bin/env -i \
          HOME="$HOME" USER="$USER" LOGNAME="$USER" \
          PATH="${toolPath}:/run/current-system/sw/bin" \
          TERM="''${TERM:-xterm-256color}" COLORTERM="''${COLORTERM:-}" LANG="''${LANG:-C.UTF-8}" \
          HYPR_WINDOW_ADDRESS="''${HYPR_WINDOW_ADDRESS:-}" \
          XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:?}" \
          DBUS_SESSION_BUS_ADDRESS="''${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}" \
          ${lib.getExe supervise} "$@"
      '';
    };
    home.packages = [ cfg.launcher ];
    xdg.configFile."nono/profiles/pi.json".source = profile;
  };
}
