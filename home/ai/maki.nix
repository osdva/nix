# Maki: terminal AI coding agent with a Neovim-style Lua plugin system.
# Shared skills reach it through ~/.agents/skills (home/ai/default.nix), and it
# rewrites bash through rtk when rtk is on PATH.
{
  pkgs,
  llmAgents,
  rbwSecret,
  mcp,
  ...
}:
{
  home.packages = [
    llmAgents.maki
    # maki-claude calls openssl once per login to build the PKCE pair.
    pkgs.openssl
  ];

  # Global config: start every session in YOLO mode (no permission prompts;
  # deny rules still apply) and declare the Claude subscription provider.
  xdg.configFile."maki/init.lua".text = ''
    maki.setup({
      always_yolo = true,
    })

    maki.pack.add({
      { src = "https://github.com/bzzimmy/maki-claude", version = "main" },
    })
  '';

  # Global MCP servers. Maki expands ${VAR} from its environment and fails only
  # the server whose variable is missing. The fish wrapper below fills the
  # Bitwarden-backed names for this process.
  xdg.configFile."maki/mcp.toml".text = mcp.toMaki "maki";

  # Maki reads OpenCode Go's OPENCODE_API_KEY from the environment; hand it the
  # key from Bitwarden for one process. The MCP entries above get LINEAR_API_KEY
  # and ADMIN_MCP_TOKEN the same way.
  programs.fish.functions.maki = ''
    OPENCODE_API_KEY=(${rbwSecret "OPENCODE_API_KEY"} 2>/dev/null) ${mcp.fishEnvPrefix "maki"} command maki $argv
  '';
}
