# Skills are shared with pi and opencode (files/skills). Claude gets one
# symlink per skill instead of the whole directory, so the entries Claude
# manages itself (~/.claude/skills/synced) stay untouched.
{
  agentSkills,
  llmAgents,
  rtkInit,
  mcp,
  ...
}:
{
  programs.claude-code = {
    enable = true;
    package = llmAgents.claude-code;
    mutableSettings = true;
    settings = {
      theme = "dark-daltonized";
      model = "opus";
      hooks.PreToolUse = [
        {
          matcher = "Bash";
          hooks = [
            {
              type = "command";
              command = "rtk hook claude";
            }
          ];
        }
      ];
    };
    # Linear resolves its key through a headersHelper; the admin token is
    # expanded from the environment, which the fish wrapper below fills from
    # Bitwarden.
    mcpServers = mcp.toClaude "claude-code";
  };

  programs.fish.functions.claude = ''
    ${mcp.fishEnvPrefix "claude-code"} command claude $argv
  '';

  home.file =
    builtins.listToAttrs (
      map (s: {
        name = ".claude/skills/${s.name}";
        value.source = s.source;
      }) agentSkills
    )
    // {
      ".claude/RTK.md".source = "${rtkInit}/.claude/RTK.md";
      ".claude/CLAUDE.md".source = "${rtkInit}/.claude/CLAUDE.md";
    };
}
