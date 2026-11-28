# Antigravity CLI (binary: agy). Google sign-in happens once per machine.
{
  agentSkillsTree,
  llmAgents,
  rtkInit,
  ...
}:
{
  programs.antigravity-cli = {
    enable = true;
    package = llmAgents.antigravity-cli;
    # Same skills as opencode, pi and Claude Code.
    skills = agentSkillsTree;
    # Merge into the app-managed config files instead of replacing them.
    mutableSettings = true;
    # Mobbin design references. Authorise over OAuth once via `/mcp`.
    mcpServers.mobbin = {
      serverUrl = "https://api.mobbin.com/mcp";
    };
    # Paper design files. Paper Desktop installs the CLI at ~/.paper/bin.
    mcpServers.paper = {
      command = "/home/osdva/.paper/bin/paper";
      args = [ "mcp" ];
    };
  };

  home.file.".gemini/config/plugins/rtk".source = "${rtkInit}/.gemini/config/plugins/rtk";
}
