# Autolith: Common Lisp AI agent. Shared skills reach it through
# ~/.agents/skills (home/ai/default.nix). Sign in once with
# `autolith auth <provider>`, or let the wrapper below supply OpenCode Go's key
# from Bitwarden.
{
  lib,
  llmAgents,
  rbwSecret,
  mcp,
  ...
}:
{
  home.packages = [
    llmAgents.autolith
  ];

  # Global MCP servers. Autolith reads credentials from the environment only
  # for operations that need them; the fish wrapper below fills the
  # Bitwarden-backed variables for this process. Missing optional servers do not
  # prevent startup.
  xdg.configFile."autolith/mcp.sexp".text = mcp.toAutolith "autolith";

  # Autolith reads OPENCODE_API_KEY from the environment when no saved OpenCode
  # Go credential exists. The MCP headers need full `Bearer ...` values, so the
  # wrapper builds them from the Bitwarden fields for this process only.
  programs.fish.functions.autolith = ''
    set -l opencode (${rbwSecret "OPENCODE_API_KEY"} 2>/dev/null)
    set -lx OPENCODE_API_KEY $opencode
    ${lib.concatStringsSep "\n" (
      lib.mapAttrsToList (env: secret: ''
        set -l value (${rbwSecret secret} 2>/dev/null)
        if test -n "$value"
          set -lx ${env} "Bearer $value"
        end
      '') (mcp.autolithAuthEnv "autolith")
    )}
    command autolith $argv
  '';
}
