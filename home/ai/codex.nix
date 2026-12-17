# OpenAI Codex CLI (binary: codex). Sign-in happens interactively via `codex`
# or through Orca.
{
  lib,
  pkgs,
  rbwSecret,
  llmAgents,
  rtkInit,
  mcp,
  ...
}:
let
  # Codex is often launched outside the fish wrapper, so the MCP env vars the
  # fish functions export are not available to it. Wrap the binary to load
  # BARATORAMA_V2_MCP_KEY from Bitwarden for every launch, so toCodex's
  # bearer_token_env_var works outside fish too (same pattern as bd in
  # home/development/default.nix).
  codexWithMcpKeys = pkgs.symlinkJoin {
    name = "codex-${lib.getVersion llmAgents.codex}";
    paths = [ llmAgents.codex ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/codex \
        --prefix PATH : ${lib.makeBinPath [ pkgs.rbw ]} \
        --run 'if key="$(${rbwSecret "BARATORAMA_V2_MCP_KEY"} 2>/dev/null)" && [ -n "$key" ]; then export BARATORAMA_V2_MCP_KEY="$key"; fi'
    '';
  };
in
{
  programs.codex = {
    enable = true;
    package = codexWithMcpKeys;
    mutableSettings = true;
    settings = {
      features.hooks = true;
      mcp_servers = mcp.toCodex "codex";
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
