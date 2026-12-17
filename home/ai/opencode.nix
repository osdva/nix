# opencode only reads {env:...} from its config, so the fish wrapper below
# hands it the Context7 key, the admin MCP token and the Linear API key for
# that one process.
{
  opencodeCli,
  rtkInit,
  mcp,
  ...
}:
{
  programs.opencode = {
    enable = true;
    # OpenCode 2, exposed as `opencode` (see home/ai/default.nix).
    package = opencodeCli;
    # Shared skills reach opencode through ~/.agents/skills (home/ai/default.nix).
    settings = {
      default_agent = "coordinator";
      agent = {
        plan = {
          model = "openai/gpt-5.5";
          reasoningEffort = "high";
        };
        build.model = "opencode-go/kimi-k2.6";
        explore.model = "opencode-go/deepseek-v4.1-flash#max";
        general.model = "opencode-go/deepseek-v4.1-flash#max";
      };
      enabled_providers = [
        "openai"
        "opencode-go"
      ];
      mcp = mcp.toOpencode "opencode";
    };
  };

  programs.fish = {
    functions.opencode = ''
      ${mcp.fishEnvPrefix "opencode"} command opencode $argv
    '';
    shellAliases.oc = "OPENCODE_EXPERIMENTAL=true opencode";
  };

  # Local tools (herdr, paseo) live in ~/.local/bin.
  home.sessionPath = [ "$HOME/.local/bin" ];

  # The coordinator, developer and verifier agents are available to every
  # project; their model pins live in the files themselves.
  xdg.configFile = {
    "opencode/agents/coordinator.md".source = ../../files/opencode/agents/coordinator.md;
    "opencode/agents/developer.md".source = ../../files/opencode/agents/developer.md;
    "opencode/agents/verifier.md".source = ../../files/opencode/agents/verifier.md;
    # Reads the admin MCP token from Bitwarden at startup, since OpenCode cannot
    # fetch a secret from configuration. See the file for the entry it reads.
    "opencode/plugins/baratorama-admin-token/index.js".source =
      ../../files/opencode/plugins/baratorama-admin-token/index.js;
    # Reads LINEAR_API_KEY from Bitwarden and injects the Linear MCP header.
    "opencode/plugins/linear-token/index.js".source =
      ../../files/opencode/plugins/linear-token/index.js;
    "opencode/plugins/rtk.ts".source = "${rtkInit}/.config/opencode/plugins/rtk.ts";
  };
}
