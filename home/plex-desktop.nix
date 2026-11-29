{
  lib,
  pkgs,
  osConfig ? {},
  ...
}:
# Plex Desktop is not just a web wrapper: it links libmpv and plays video
# through it. It does not read ~/.config/mpv/mpv.conf, but it does read
# mpv.conf and input.conf from its own flatpak data directory before every
# playback, as documented in the flatpak's resources/mpv.conf.md.
#
# Plex overrides many mpv options for its own UI, but panscan is explicitly
# left to the user. It matters on this machine: the panel is 3440x1440
# (2.39:1) while most video is 16:9, so without cropping there are roughly
# 440px of black bars on each side.
#
# These MUST be real files written by activation, not home.file store
# symlinks. The flatpak sandbox does not mount /nix/store (Plex's only
# filesystem grant is ~/.themes/adw-gtk3:ro), so a store symlink would dangle
# inside the sandbox and Plex would silently fall back to default aspect
# handling with no error anywhere.
#
# A reinstall that resets app data (flatpak uninstall --delete-data) removes
# these files again. The next home-manager switch writes them back.
let
  confDir = ".var/app/tv.plex.PlexDesktop/data/plex";
  mpvConf = pkgs.writeText "plex-desktop-mpv.conf" ''
    # Fill the 21:9 panel instead of letterboxing. Press F during playback to
    # see the uncropped frame.
    panscan=1.0
  '';
  inputConf = pkgs.writeText "plex-desktop-input.conf" ''
    # Toggle between cropped fill (the startup state) and the original frame.
    F cycle-values panscan 0 1.0
  '';
in
  lib.mkIf (osConfig.services.flatpak.enable or false) {
    home.activation.plexDesktopMpv = lib.hm.dag.entryAfter ["writeBoundary"] ''
      confdir="$HOME/${confDir}"
      $DRY_RUN_CMD mkdir -p "$confdir"
      $DRY_RUN_CMD cp -f ${mpvConf} "$confdir/mpv.conf"
      $DRY_RUN_CMD cp -f ${inputConf} "$confdir/input.conf"
    '';
  }
