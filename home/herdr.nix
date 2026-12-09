# Herdr: agent multiplexer and runner.
#
# Three pieces from nixpkgs unstable:
#   herdr-core    - persistent terminal/agent backend, survives app close
#   herdr         - TUI multiplexer
#   herdr-desktop - GUI app that talks to herdr-core
{pkgs, ...}: {
  home.packages = with pkgs; [
    herdr-core
    herdr
    herdr-desktop
  ];
}
