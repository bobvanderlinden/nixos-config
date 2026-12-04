#!/usr/bin/env bash

export PI_SKIP_VERSION_CHECK="${PI_SKIP_VERSION_CHECK:-1}"
export PI_TELEMETRY="${PI_TELEMETRY:-0}"

case "${1:-}" in
  --host)
    shift
    case "${1:-}" in
      install|remove|uninstall|update) ;;
      *) export PI_OFFLINE="${PI_OFFLINE:-1}" ;;
    esac
    ;;
  *)
    project_directory=$(pwd -P)
    environment_directory=$project_directory
    while :; do
      definition="$environment_directory/.agents/environment/default.nix"
      if [[ -f "$definition" ]]; then
        runtime_directory=$(mktemp --directory "${XDG_RUNTIME_DIR:-/tmp}/agent-build.XXXXXXXX")
        trap 'rm -rf -- "$runtime_directory"' EXIT
        printf 'agent: building %s\n' "$definition" >&2
        nix-build "$definition" --out-link "$runtime_directory/launcher" \
          --arg pkgs "import $AGENT_NIXPKGS { }" \
          --arg agentEnvironment "import $AGENT_ENVIRONMENT_HELPER" \
          --arg pi "builtins.storePath \"$AGENT_PI_PACKAGE\"" >&2
        AGENT_LAUNCH_DIRECTORY="$project_directory" \
          AGENT_DEFINITION_DIRECTORY="$environment_directory" \
          "$runtime_directory/launcher/bin/agent-environment" "$@"
        exit
      fi
      if [[ "$environment_directory" == / ]]; then
        break
      fi
      environment_directory=$(dirname -- "$environment_directory")
    done
    printf '%s\n' 'agent: no .agents/environment/default.nix found; use pi or agent --host to run on the host' >&2
    exit 1
    ;;
esac

exec pi "$@"
