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
  piSettings = jsonFormat.generate "pi-nono-settings.json" {
    defaultProvider = "openai";
    defaultModel = "gpt-6.2-sol";
    enableAnalytics = false;
    enableInstallTelemetry = false;
  };
  startPi = pkgs.writeShellApplication {
    name = "start-sandboxed-pi";
    text = ''
      if [[ "''${1:-}" == --exec ]]; then
        shift
        exec "$@"
      fi
      proxyUrl="''${OPENAI_BASE_URL:?nono did not configure the OpenAI proxy}"
      [[ "$proxyUrl" == http://127.0.0.1:* ]] || exit 1
      ${lib.getExe pkgs.jq} --null-input --arg url "''${proxyUrl%/}/v1" \
        '{providers: {openai: {baseUrl: $url, apiKey: "$OPENAI_API_KEY"}}}' \
        > "$PI_CODING_AGENT_DIR/models.json"
      exec ${lib.getExe config.programs.pi-coding-agent.package} --no-extensions "$@"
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
      export PI_CODING_AGENT_DIR="$state"

      grants=()
      directory="$workspace"
      while true; do
        for resource in "$directory/.agents/skills" "$directory/AGENTS.md" "$directory/CLAUDE.md"; do
          if [[ -d "$resource" ]]; then
            grants+=(--read "$resource")
          elif [[ -f "$resource" ]]; then
            grants+=(--read-file "$resource")
          fi
        done
        [[ "$directory" == / ]] && break
        directory="$(dirname "$directory")"
      done
      if [[ -d "$HOME/.agents/skills" ]]; then
        grants+=(--read "$HOME/.agents/skills")
      fi

      # Only the supervisor receives the real value. The child gets a phantom key.
      if ! PI_NONO_OPENAI_KEY="$(${pkgs.libsecret}/bin/secret-tool lookup application pi host ${openAiHost} service openai)" \
        || [[ -z "$PI_NONO_OPENAI_KEY" ]]; then
        echo "Missing the Pi OpenAI EU key in the desktop keyring." >&2
        exit 1
      fi
      export PI_NONO_OPENAI_KEY
      ${lib.getExe cfg.package} run --profile ${profile} --allow-cwd --allow "$state" \
        "''${grants[@]}" -- ${lib.getExe startPi} "$@"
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
          XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:?}" \
          DBUS_SESSION_BUS_ADDRESS="''${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}" \
          ${lib.getExe supervise} "$@"
      '';
    };
    home.packages = [ cfg.launcher ];
    xdg.configFile."nono/profiles/pi.json".source = profile;
  };
}
