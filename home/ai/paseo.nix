# Paseo: daemon/CLI and desktop app for orchestrating coding agents.
#
# ~/.paseo/config.json belongs to Paseo: the app writes terminal profiles,
# plugins and provider toggles to it. Rebuilds only deep-merge the settings
# below into it, and then `paseo reload` applies them to a running daemon.
#
# Usage cards come from Paseo's built-in usage sources. There is no Antigravity
# card: Paseo 0.17.6 removed the source that ran `agy -p /usage` in the
# background, because Google's consumer terms forbid third-party apps from
# driving headless `agy -p` (getpaseo/paseo#10953). Run it directly instead.
# OpenCode Go reads the key from OpenCode 2's ~/.local/share/opencode/opencode.db;
# that needs Paseo >= 0.17, so restart a daemon left on an older version.
# Command Code usage comes from the local plugin in files/paseo/command-code-usage.
{
  config,
  lib,
  pkgs,
  llmAgents,
  ...
}:
let
  # The plugin reads COMMAND_CODE_API_KEY from Bitwarden; bake in rbw's path
  # because the daemon's PATH depends on how it was started.
  commandCodeUsagePlugin = pkgs.runCommandLocal "paseo-command-code-usage" { } ''
    cp -r ${../../files/paseo/command-code-usage} $out
    chmod -R u+w $out
    substituteInPlace $out/server/usage.ts \
      --replace-fail '"@rbw@"' '"${lib.getExe config.programs.rbw.package}"'
  '';

  paseoSettings = {
    plugins.command-code-usage = {
      source = "directory";
      path = "${commandCodeUsagePlugin}";
      enabled = true;
    };
    agents.providers = {
      # Command Code speaks ACP over stdio (`cmd acp`). `command-code` is the
      # wrapper from orca.nix that adds the Bitwarden API key.
      command-code = {
        extends = "acp";
        label = "Command Code";
        command = [
          "command-code"
          "acp"
        ];
      };
    };
  };

  applyPaseoSettings = pkgs.writeShellScript "paseo-apply-settings" ''
    set -eu
    file="$HOME/.paseo/config.json"
    if [ ! -s "$file" ]; then
      # First run: let Paseo create its own config.
      exit 0
    fi
    tmp="$(mktemp "$file.XXXXXX")"
    ${lib.getExe pkgs.jq} -s '.[0] * .[1]' "$file" ${pkgs.writeText "paseo.json" (builtins.toJSON paseoSettings)} > "$tmp"
    chmod 600 "$tmp"
    mv "$tmp" "$file"
    # Apply to a running daemon; no-op when none is running.
    ${lib.getExe llmAgents.paseo} reload >/dev/null 2>&1 || true
  '';
in
{
  home.packages = [
    llmAgents.paseo
    llmAgents.paseo-desktop
  ];

  home.activation.paseoSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${applyPaseoSettings}
  '';
}
