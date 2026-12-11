{
  config,
  lib,
  ...
}: let
  cfg = config.mySystem.core.system;
in {
  options.mySystem.core.system = {
    enable = lib.mkEnableOption "Core system basics (Time, Locales, Nix settings)";
  };

  config = lib.mkIf cfg.enable {
    time.timeZone = "America/Phoenix";
    i18n.defaultLocale = "en_US.UTF-8";

    # Adopt the 26.11 default early; we don't use ZFS root, so safe.
    boot.zfs.forceImportRoot = false;

    # --- RUST SYSTEM SPIRITS ---
    # mkForce both: NixOS defaults enable C sudo. We replace it with sudo-rs
    # (memory-safe Rust port) globally, so override the default precedence.
    security = {
      sudo.enable = lib.mkForce false;
      sudo-rs.enable = lib.mkForce true;

      # Distrust roots associated with leaked eMudhra intermediate CA private keys
      # https://emudhra.we-have-a-problem.com/
      pki.caCertificateBlacklist = [
        "Comodo AAA Services root"
        "emSign Root CA - G1"
      ];
    };

    # Nix Maintenance & Settings
    nix = {
      optimise.automatic = false; # Replaced by auto-optimise-store (dedup on write)
      settings = {
        experimental-features = ["nix-command" "flakes"];
        trusted-users = ["root" "@wheel"];
        keep-derivations = true;
        keep-outputs = true;
        auto-optimise-store = true;
        # false (default): third-party flakes must not inject their own
        # substituters/keys — that would bypass the pinned lists below.
        accept-flake-config = false;
        # Explicitly lock substituters to prevent rogue cache injection.
        # Order matters: nixos first (fastest CDN), then third-party caches.
        substituters = [
          "https://cache.nixos.org"
          "https://izaac-nix.cachix.org"
          "https://noctalia.cachix.org"
        ];
        trusted-public-keys = [
          "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
          "izaac-nix.cachix.org-1:ff3lZcS/eWO6i3+BXAds6MbSnEzDe2HMWvTY2bcoXDk="
          "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
        ];
        # Harden against slow or dead third-party caches
        connect-timeout = 5;
        download-attempts = 3;
        fallback = true;
        # Ensure sandbox is on (default, but explicit)
        sandbox = true;
      };
    };

    # Common Services
    services = {
      # Replace systemd-timesyncd with ntpd-rs (memory-safe Rust NTP daemon).
      # mkForce both because timesyncd is enabled by default upstream.
      ntpd-rs.enable = lib.mkForce true;
      timesyncd.enable = lib.mkForce false;

      # mkDefault so hosts re-enable with a plain `enable = true` (no mkForce).
      openssh.enable = lib.mkDefault false;

      fstrim.enable = true;
      # Power management is handled by TLP (laptop profile) or scx_lavd (ninja);
      # mkForce off because some desktop modules pull in this daemon by default.
      power-profiles-daemon.enable = lib.mkForce false;

      # Limit journal size to prevent unbounded /var/log growth
      journald.settings.Journal = {
        SystemMaxUse = "2G";
        MaxRetentionSec = "1month";
      };
    };

    # Start ntpd-rs in the background at multi-user, not on time-sync.target, so
    # it syncs without delaying the graphical session.
    systemd.services.ntpd-rs.wantedBy = lib.mkForce ["multi-user.target"];

    # Auto-purge /tmp files older than 7 days
    systemd.tmpfiles.rules = [
      "q /tmp 1777 root root 7d"
    ];
  };
}
