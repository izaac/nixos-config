{
  lib,
  pkgs,
  osConfig ? {},
  ...
}:
# Follow the system-level switch rather than naming hosts: the nix-flatpak home
# module needs services.flatpak on the host, and its weekly update timer is
# pointless where flatpak is not installed at all.
lib.mkIf (osConfig.services.flatpak.enable or false) {
  services.flatpak = {
    enable = true;
    remotes = [
      {
        name = "flathub";
        location = "https://dl.flathub.org/repo/flathub.flatpakrepo";
      }
    ];
    update.auto = {
      enable = true;
      onCalendar = "weekly";
    };
  };

  # The host Qt environment must not leak into flatpak sandboxes. home/qt.nix
  # sets QT_STYLE_OVERRIDE=kvantum and QT_QPA_PLATFORMTHEME=kvantum session
  # wide, and nixpkgs exports a long QT_PLUGIN_PATH; flatpak passes those
  # through. Inside the sandbox none of those paths exist, so Qt WebEngine
  # aborts at QML load with `module "kvantum" is not installed` before it ever
  # maps a window. Plex Desktop, ZapZap, Moonlight and Sober are all Qt-based
  # and all failed this way with no visible error from the launcher.
  # --unset-env merges into the existing global overrides file rather than
  # replacing it, so the stylix GTK_THEME settings there survive.
  home.activation.flatpakQtEnv = lib.hm.dag.entryAfter ["writeBoundary"] ''
    if [ -x ${pkgs.flatpak}/bin/flatpak ]; then
      $DRY_RUN_CMD ${pkgs.flatpak}/bin/flatpak override --user \
        --unset-env=QT_STYLE_OVERRIDE \
        --unset-env=QT_QPA_PLATFORMTHEME \
        --unset-env=QT_PLUGIN_PATH
    fi
  '';
}
