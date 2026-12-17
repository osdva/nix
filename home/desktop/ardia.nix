# Ardia browser (https://ardia.dev), packaged from the official Linux tarball
# in overlays/ardia.nix. Zen remains the default browser in ./default.nix.
{ pkgs, ... }:
{
  home.packages = [
    pkgs.ardia
  ];
}
