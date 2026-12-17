# herdr-core (`hc`): runs coding agents in terminals that outlive their
# window, tracks which agent started which, and carries reports from a
# helper back into its parent's input. Claude Code orchestrates; pi and
# opencode workers run as its hc children.
#
# The Herdr app is not packaged; it finds this hc on PATH.
{ pkgs, ... }:
{
  home.packages = [ pkgs.herdr-core ];
}
