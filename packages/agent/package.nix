{
  pkgs,
  writeShellApplication,
  nix,
  pi,
}:
let
  environmentHelper = pkgs.writeText "agent-environment-helper.nix" ''
    arguments:
    import ${./sandbox} (arguments // {
      ironProxy = arguments.ironProxy or (arguments.pkgs.callPackage ${../iron-proxy}/package.nix { });
    })
  '';
in
writeShellApplication {
  name = "agent";
  text = ''
    AGENT_NIXPKGS=${pkgs.path}
    AGENT_ENVIRONMENT_HELPER=${environmentHelper}
    AGENT_PI_PACKAGE=${pi}
    ${builtins.readFile ./agent.sh}
  '';
  runtimeInputs = [
    nix
    pi
  ];
}
