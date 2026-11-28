# OpenAI Codex CLI (binary: codex). Sign-in happens interactively via `codex`
# or through Orca.
{
  llmAgents,
  rtkInit,
  ...
}:
{
  programs.codex = {
    enable = true;
    package = llmAgents.codex;
    mutableSettings = true;
    settings = {
      features.hooks = true;
      # Mobbin design references. Authorise over OAuth once:
      # `codex mcp login mobbin`.
      mcp_servers.mobbin = {
        url = "https://api.mobbin.com/mcp";
      };
      # Paper design files. Paper Desktop installs the CLI at ~/.paper/bin.
      mcp_servers.paper = {
        command = "/home/osdva/.paper/bin/paper";
        args = [ "mcp" ];
      };
    };
    hooks.PreToolUse = [
      {
        matcher = "Bash";
        hooks = [
          {
            type = "command";
            command = "rtk hook codex";
          }
        ];
      }
    ];
  };

  home.file.".codex/AGENTS.md".source = "${rtkInit}/.codex/RTK.md";
}
