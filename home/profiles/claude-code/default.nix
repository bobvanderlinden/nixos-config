{ pkgs, ... }:
let
  # Patch the hook script's shebang so it does not depend on python3 being on PATH.
  sessionStatusPlugin = pkgs.runCommand "claude-code-session-status" {
    nativeBuildInputs = [ pkgs.python3 ];
  } ''
    cp -r ${./plugins/session-status} $out
    chmod -R u+w $out
    patchShebangs $out/session-status.py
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
      # Experimental: Claude writes JavaScript that makes several tool calls in one step.
      # Only read from user settings, not project settings.
      # https://code.claude.com/docs/en/code-mode
      env.CLAUDE_CODE_EXPERIMENTAL_CODE_MODE = "1";
    };
    plugins.session-status = sessionStatusPlugin;
  };
}
