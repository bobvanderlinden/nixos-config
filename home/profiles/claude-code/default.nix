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
    plugins.session-status = sessionStatusPlugin;
  };
}
