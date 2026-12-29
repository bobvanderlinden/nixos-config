{
  writeShellApplication,
  coreutils,
  diffutils,
  findutils,
  gawk,
  git,
  gnused,
  openssh,
}:
writeShellApplication {
  name = "worktree-clean";
  text = builtins.readFile ./worktree-clean.sh;
  runtimeInputs = [
    coreutils
    diffutils
    findutils
    gawk
    git
    gnused
    openssh
  ];
}
