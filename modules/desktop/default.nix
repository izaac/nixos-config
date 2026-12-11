{
  config,
  pkgs,
  lib,
  ...
}: let
  cfg = config.mySystem.desktop;
in {
  imports = [
    ./intel.nix
  ];

  options.mySystem.desktop = {
    enable = lib.mkEnableOption "Desktop Environment configuration";
  };

  config = lib.mkIf cfg.enable {
    nixpkgs.overlays = [
      (import ../../overlays/stash.nix)
    ];

    programs = {
      # --- Niri (scrollable-tiling Wayland compositor) ---
      # Native nixpkgs module; the package defaults to pkgs.niri (26.04).
      # nautilus is excluded below, so don't pull it in for the portal.
      niri = {
        enable = true;
        useNautilus = false;
      };

      # Cross-platform LAN file transfer (auto-opens firewall port 53317).
      localsend.enable = true;
    };

    # --- Display Manager: tuigreet on greetd ---
    services.greetd = {
      enable = true;
      # tuigreet is a TUI: let the module own tty1 and deallocate it so
      # systemd/kernel boot messages ("waiting for the network...") do not
      # print over the greeter.
      useTextGreeter = true;
      settings = {
        default_session = {
          command = builtins.concatStringsSep " " [
            "${pkgs.tuigreet}/bin/tuigreet"
            "--time"
            "--asterisks"
            "--remember"
            "--remember-user-session"
            "--sessions ${config.services.displayManager.sessionData.desktops}/share/wayland-sessions"
            "--cmd niri-session"
            "--power-shutdown '${pkgs.systemd}/bin/systemctl poweroff'"
            "--power-reboot '${pkgs.systemd}/bin/systemctl reboot'"
          ];
          user = "greeter";
        };
      };
    };

    # Ensure pam_systemd registers the greeter session as type 'wayland'.
    systemd.services.greetd.environment.XDG_SESSION_TYPE = "wayland";

    # Do NOT enable xserver — niri runs Wayland natively; xwayland-satellite
    # is launched per-user from home/niri.nix for X11 app compatibility.

    # GPG agent is owned by home-manager (services.gpg-agent in home/dev.nix);
    # do not also declare programs.gnupg.agent here or two managers fight over
    # the same socket. SSH auth is owned by gnome-keyring (below), matching
    # home-manager's services.gpg-agent.enableSshSupport = false.

    services = {
      # Auto-mount removable media (USB drives, optical) for udiskie + Nemo.
      udisks2.enable = true;

      # MTP support (Android phones over USB) needs the gvfs user daemon on
      # D-Bus plus libmtp udev rules. Without this, "File transfer" mode shows
      # nothing in Nemo because gvfsd-mtp is never activated.
      gvfs.enable = true;

      # Battery and power widgets read UPower over D-Bus.
      upower.enable = true;
    };

    security.pam.services = {
      greetd.enableGnomeKeyring = true;
      login.enableGnomeKeyring = true;
    };

    # Portals: the native programs.niri module enables xdg-desktop-portal-gnome
    # and, with useNautilus=false, prefers the GTK portal for FileChooser.
    # Chromium/Brave/Electron file dialogs need the GTK portal too.
    xdg.portal.extraPortals = [pkgs.xdg-desktop-portal-gtk];

    # Polkit agent for privileged GUI prompts. polkit_gnome's XDG autostart
    # entry fires correctly in 26.11 (OnlyShowIn is commented out upstream), so
    # no explicit service is needed.
    security.polkit.enable = true;

    environment = {
      gnome.excludePackages = with pkgs; [
        nautilus
        gnome-settings-daemon
        gnome-online-accounts
      ];
      systemPackages = with pkgs; [
        adwaita-icon-theme
        libgnome-keyring
        seahorse # GPG/SSH key management
        gcr_4 # Graphical prompts (GPG, etc.)
        pam_gnupg # GPG unlocking
        polkit_gnome
        gparted
      ];
    };
  };
}
