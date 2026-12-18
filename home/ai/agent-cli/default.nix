# `agent-cli`: runs a task in its own git worktree, in an agent started as an
# hc child of the calling terminal (see herdr.nix), and gets its report back
# with hc send. It knows no agent and no tracker: profiles below are argv
# templates where "{task}" becomes the task text, and the orchestrator reads
# and closes beads itself.
{ pkgs, ... }:
let
  agentCli = pkgs.writeShellApplication {
    name = "agent-cli";
    runtimeInputs = with pkgs; [
      coreutils
      git
      gnugrep
      gnused
      herdr-core
      jq
      util-linux
    ];
    text = builtins.readFile ./agent-cli.sh;
  };

  config = {
    default_profile = "pi";
    # Herdr app pane for each worker: auto | right | down | tab | none.
    default_pane = "auto";
    profiles = {
      pi.argv = [
        "pi"
        "--model"
        "opencode-go/deepseek-v4.1-flash:max"
        "{task}"
      ];
      pi-muse.argv = [
        "pi"
        "--model"
        "opencode-go/muse-ember-1.1:max"
        "{task}"
      ];
      pi-low.argv = [
        "pi"
        "--model"
        "opencode-go/deepseek-v4.1-flash:low"
        "{task}"
      ];
      # Interactive opencode only takes its first message through --prompt;
      # its model comes from its own config.
      opencode.argv = [
        "opencode"
        "--prompt"
        "{task}"
      ];
      # A new worktree shows Claude's trust dialog first; answer it with
      # `hc keys <t> down enter`.
      claude.argv = [
        "claude"
        "{task}"
      ];
    };
  };
in
{
  home.packages = [ agentCli ];
  xdg.configFile."agent-cli/config.json".text = builtins.toJSON config;
}
