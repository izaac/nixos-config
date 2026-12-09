{
  config,
  pkgs,
  lib,
  ...
}: let
  glyphIconTheme =
    pkgs.runCommand "glyph-icon-theme" {
      nativeBuildInputs = [(pkgs.python3.withPackages (ps: [ps.fonttools]))];
    } ''
      python3 ${./luciole-icons.py} ${pkgs.nerd-fonts.jetbrains-mono} $out
    '';
in {
  # Stylix handles standard theming now.
  # Manual overrides go here.

  config = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    home = {
      # Papirus stays installed as the fallback for icons the glyph theme
      # does not define (Inherits=Papirus-Dark).
      packages = [pkgs.papirus-icon-theme];
      # Set custom icon for Games folder
      activation.setGamesIcon = lib.hm.dag.entryAfter ["writeBoundary"] ''
        $DRY_RUN_CMD ${pkgs.glib}/bin/gio set -t string ${config.home.homeDirectory}/Games metadata::gvfs.extra-icon folder-cat-mocha-blue-games || true
      '';
    };

    gtk = {
      enable = true;
      iconTheme = {
        name = "Glyph-Dark";
        package = glyphIconTheme;
      };
      gtk4 = {
        extraConfig.gtk-application-prefer-dark-theme = 1;
      };
      gtk3.extraConfig.gtk-application-prefer-dark-theme = 1;
      gtk3.bookmarks = [
        "file://${config.home.homeDirectory}/Documents Documents"
        "file://${config.home.homeDirectory}/Downloads Downloads"
        "file://${config.home.homeDirectory}/Music Music"
        "file://${config.home.homeDirectory}/Pictures Pictures"
        "file://${config.home.homeDirectory}/Videos Videos"
        "file://${config.home.homeDirectory}/repos repos"
        "file://${config.home.homeDirectory}/Games Games"
        "file:///mnt/data data"
      ];
    };

    dconf.settings = {
      "org/gnome/desktop/interface" = {
        color-scheme = "prefer-dark";
      };
    };

    stylix = {
      targets = {
        qt.enable = false; # Handled by kvantum manually
      };
    };
  };
}
