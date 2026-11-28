# Helium (https://helium.computer) from amaanq/helium-flake.
#
# The flake ships only packages; its derivation repacks the official upstream
# tar.xz and wraps the binary with a shell wrapper, so the Wayland flags expand
# at launch. Zen remains the default browser in ./default.nix.
{ inputs, pkgs, ... }:
{
  home.packages = [
    inputs.helium.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];

  # Chromium only selects the native Wayland backend when this is set; the
  # wrapper turns it into --ozone-platform-hint=auto, WaylandWindowDecorations
  # and --enable-wayland-ime. niri runs under the systemd user manager.
  systemd.user.sessionVariables.NIXOS_OZONE_WL = "1";
}
