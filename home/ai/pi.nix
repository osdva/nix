# pi coding agent: settings, providers, MCP servers, and the extensions,
# agents and prompts kept in files/pi/.
{
  pkgs,
  agentSkillsTree,
  llmAgents,
  rbwSecret,
  rtkInit,
  mcp,
  ...
}:
{
  programs.pi-coding-agent = {
    enable = true;
    package = llmAgents.pi;
    # pi installs its `npm:` packages itself and needs these on PATH.
    extraPackages = with pkgs; [
      nodejs
      bun
      rbw
    ];
    # pi writes back things like lastChangelogVersion.
    mutableSettings = true;
    settings = {
      defaultProvider = "opencode-go";
      defaultModel = "deepseek-v4.1-flash";
      defaultThinkingLevel = "max";
      hideThinkingBlock = true;
      theme = "dark";
      packages = [
        "npm:pi-subagents"
        "npm:@antfu/design"
        "npm:pi-elixir"
      ];
    };
    models.providers.opencode-go = {
      baseUrl = "https://opencode.ai/zen/go/v1";
      api = "openai-completions";
      # "!cmd" = pi runs the command and uses its output as the key.
      apiKey = "!${rbwSecret "OPENCODE_API_KEY"}";
      authHeader = true;
    };
  };

  home.file = {
    ".pi/agent/mcp.json".text = builtins.toJSON {
      mcpServers = mcp.toPi "pi";
    };
    ".pi/agent/extensions".source = pkgs.runCommandLocal "pi-extensions" { } ''
      mkdir -p "$out"
      ln -s ${../../files/pi/extensions}/* "$out/"
      ln -s ${rtkInit}/.pi/agent/extensions/rtk.ts "$out/rtk.ts"
    '';
    ".pi/agent/agents".source = ../../files/pi/agents;
    ".pi/agent/prompts".source = ../../files/pi/prompts;
    ".pi/agent/skills".source = agentSkillsTree;
  };

  # pi expands ${VAR} in mcp.json headers and runs !commands at connection time.
  # Hand it the admin token for that one process, like opencode does with
  # CONTEXT7_API_KEY.
  programs.fish.functions.pi = ''
    ${mcp.fishEnvPrefix "pi"} command pi $argv
  '';
}
