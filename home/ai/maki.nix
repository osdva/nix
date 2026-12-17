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

  # Global config and Lua plugins live in ./maki, laid out like ~/.config/maki.
  # Files are linked one by one because maki writes its own files there
  # (pack-lock.json, permissions.toml). Any new lua/<name>.lua is linked
  # automatically; load it with require("<name>") in init.lua.
  xdg.configFile."maki/init.lua".source = ./maki/init.lua;
  xdg.configFile."maki/plugin.toml".source = ./maki/plugin.toml;
  xdg.configFile."maki/providers.toml".source = ./maki/providers.toml;
  xdg.configFile."maki/lua" = {
    source = ./maki/lua;
    recursive = true;
  };
  # Hand-placed packages: maki grants each one exactly what its own plugin.toml
  # requests, without the global plugin.toml or an approval prompt.
  xdg.dataFile."maki/site/pack/nix/start/maki-dispatch".source = ./maki/packages/maki-dispatch;

  # A theme here with a built-in name replaces that built-in.
  xdg.configFile."maki/themes" = {
    source = ./maki/themes;
    recursive = true;
  };

  # Global MCP servers. Maki expands ${VAR} from its environment and fails only
  # the server whose variable is missing. The fish wrapper below fills the
  # Bitwarden-backed names for this process.
  xdg.configFile."maki/mcp.toml".text = mcp.toMaki "maki";

  # Maki reads OpenCode Go's OPENCODE_API_KEY from the environment; hand it the
  # key from Bitwarden for one process. The MCP entries above get LINEAR_API_KEY
  # the same way.
  programs.fish.functions.maki = ''
    OPENCODE_API_KEY=(${rbwSecret "OPENCODE_API_KEY"} 2>/dev/null) ${mcp.fishEnvPrefix "maki"} command maki $argv
  '';
}
