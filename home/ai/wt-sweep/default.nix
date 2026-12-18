# `wt-sweep`: removes merged git worktrees across every repo under ~/dev,
# whichever tool made them (agent-cli, paseo, opencode, orca, ...). worktrunk
# decides what is merged; the wrapper adds the multi-repo scan and skips
# worktrees a process is still running in. Dry run unless --yes.
{ pkgs, ... }:
let
  wtSweep = pkgs.writeShellApplication {
    name = "wt-sweep";
    runtimeInputs = with pkgs; [
      coreutils
      git
      gnugrep
      jq
      worktrunk
    ];
    text = builtins.readFile ./wt-sweep.sh;
  };
in
{
  home.packages = [
    pkgs.worktrunk
    wtSweep
  ];
}
