{ pkgs, ... }:
let
  # Patch the plugin scripts' shebangs so they do not depend on python3 being on PATH.
  pythonPlugin =
    name: source: script:
    pkgs.runCommand "claude-code-${name}" { nativeBuildInputs = [ pkgs.python3 ]; } ''
      cp -r ${source} $out
      chmod -R u+w $out
      patchShebangs $out/${script}
    '';
in
{
  programs.claude-code = {
    enable = true;
    # Merge these into ~/.claude/settings.json on activation instead of linking a read-only
    # file, so Claude Code can still write its own settings (/config, permission approvals).
    mutableSettings = true;
    settings = {
      theme = "auto";
      model = "claude-opus-5-6";
      # Experimental: Claude writes JavaScript that makes several tool calls in one step.
      # Only read from user settings, not project settings.
      # https://code.claude.com/docs/en/code-mode
      env.CLAUDE_CODE_EXPERIMENTAL_CODE_MODE = "1";
    };
    plugins = {
      session-status = pythonPlugin "session-status" ./plugins/session-status "session-status.py";
      nix-session = pythonPlugin "nix-session" ./plugins/nix-session "bin/nix-session";
    };
  };
}
