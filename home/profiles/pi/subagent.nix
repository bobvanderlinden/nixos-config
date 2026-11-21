{
  config,
  lib,
  pkgs,
  ...
}:
let
  piConfig = config.programs.pi-coding-agent;
in
{
  config = lib.mkIf piConfig.enable {
    home.file."${piConfig.configDir}/subagents.json".text = builtins.toJSON {
      executable = "${piConfig.package}/bin/pi";
      nodeExecutable = "${pkgs.nodejs}/bin/node";
      worktreeExecutable = "${pkgs.worktree}/bin/worktree";
      maxConcurrent = 4;
    };
  };
}
