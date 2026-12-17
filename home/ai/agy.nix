# Antigravity CLI (binary: agy). Google sign-in happens once per machine.
{
  agentSkillsTree,
  llmAgents,
  rtkInit,
  mcp,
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
    mcpServers = mcp.toAgy "agy";
  };

  home.file.".gemini/config/plugins/rtk".source = "${rtkInit}/.gemini/config/plugins/rtk";
}
