{
  pkgs,
  userConfig,
  inputs,
  ...
}: {
  users.users.${userConfig.username} = {
    home = "/Users/${userConfig.username}";
    # zsh is the primary shell repo-wide; all aliases and tool integrations
    # (atuin, zoxide, fzf, eza) live in the Home Manager zsh config.
    shell = pkgs.zsh;
    openssh.authorizedKeys.keys = [
      # Inbound only, so ed25519 only: Apple's sshd is 10.2 and rejects the
      # ML-DSA type. The Mac's outbound PQ client is the Nix openssh below.
      userConfig.sshKeys.ninja
      userConfig.sshKeys.plex
      userConfig.sshKeys.snail
      # Legacy ninja key kept until both sides are confirmed on the current one.
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKsLkTQ0VLpDXXQV3bLXouWWdBbhmkY01s2s6uvJYlBV izaac 2.0"
    ];
  };

  environment = {
    # macOS doesn't export LANG over SSH (Terminal.app sets it locally only),
    # so shell integrations warn on every remote login. Export a UTF-8 locale
    # system-wide so non-interactive and SSH shells get it too.
    variables = {
      LANG = "en_US.UTF-8";
      LC_ALL = "en_US.UTF-8";
    };

    shells = [pkgs.zsh pkgs.bashInteractive];

    # krunkit looks for its EFI firmware at ../share/krunkit relative to the
    # binary, which resolves inside this profile rather than the store path.
    # The nix-darwin default only links share/info and share/man, so without
    # this krunkit starts and immediately exits with "can't find a firmware
    # to load" and `podman machine start` reports exit code 1.
    pathsToLink = ["/share/krunkit"];

    # System profile holds only Mac-specific tools. Shared CLI tooling (git,
    # jq, eza, fzf, kubectl, …) and the GNU userland (coreutils, findutils,
    # gawk, gnused, gnutar, gnugrep) come from home/shell/packages.nix —
    # single source, not duplicated here.
    systemPackages = with pkgs; [
      ansifilter
      bashInteractive
      blueutil
      bottom
      broot
      cheat
      chezmoi
      curlie
      emacs
      indent
      govc
      # Apple's /usr/bin/ssh is 10.2 and has no ML-DSA, and remote login still
      # runs Apple's sshd either way. This Nix OpenSSH only supplies the client
      # (PATH picks /run/current-system/sw/bin before /usr/bin), so outbound
      # connections to the Linux hosts can use the PQ hybrid key.
      openssh
      # `podman machine` shells out to this; Homebrew's podman does not ship it.
      krunkit
      lazygit
      lld
      mcfly
      nh
      pipenv
      python3
      shfmt
      terraform
      tmuxinator
      tree
      vim
      wimlib
      yamllint
      yarn
      yt-dlp
    ];
  };

  # Enable Touch ID for sudo (New syntax for nix-darwin).
  # reattach loads pam_reattach so Touch ID also works inside tmux/screen.
  security.pam.services.sudo_local = {
    touchIdAuth = true;
    reattach = true;
  };

  # Distrust roots associated with leaked eMudhra intermediate CA private keys
  # https://emudhra.we-have-a-problem.com/
  security.pki.caCertificateBlacklist = [
    "Comodo AAA Services root"
    "emSign Root CA - G1"
  ];

  nix = {
    settings = {
      experimental-features = ["nix-command" "flakes"];
      trusted-users = ["root" userConfig.username];
      # Same pinned cache list as the Linux hosts (modules/core/system.nix);
      # the flake itself carries no nixConfig.
      substituters = [
        "https://cache.nixos.org"
        "https://izaac-nix.cachix.org"
      ];
      trusted-public-keys = [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "izaac-nix.cachix.org-1:ff3lZcS/eWO6i3+BXAds6MbSnEzDe2HMWvTY2bcoXDk="
      ];
    };

    # nix-darwin has no programs.nh module, so install the CLI directly and
    # let the daemon handle scheduled GC + dedup (nh clean is run by hand).
    gc = {
      automatic = true;
      options = "--delete-older-than 30d";
    };
    optimise.automatic = true;

    # Local Linux build VM (via Apple Virtualization). Lets this arm64 Mac
    # build Linux closures without a remote builder; it registers itself in
    # nix.buildMachines automatically. binfmt adds QEMU user-mode emulation so
    # it can also build x86_64-linux (for ninja / plex) — correct but slow,
    # and the VM disk grows with x86_64 store paths as they are built.
    linux-builder = {
      enable = true;
      maxJobs = 6;
      # binfmt teaches the guest VM to *run* x86_64 via QEMU; systems
      # advertises x86_64-linux in /etc/nix/machines so the Mac's nix actually
      # offloads those builds to it (binfmt alone is necessary but not
      # sufficient).
      systems = ["aarch64-linux" "x86_64-linux"];
      config = {
        virtualisation = {
          cores = 6;
          darwin-builder = {
            diskSize = 50 * 1024;
            memorySize = 8 * 1024;
          };
        };
        boot.binfmt.emulatedSystems = ["x86_64-linux"];
      };
    };
  };

  # zsh is the login shell; /etc/zshrc gets the nix-darwin environment hooks.
  # bash stays enabled for scripts and as a fallback shell.
  programs = {
    zsh.enable = true;
    bash.enable = true;
  };

  fonts.packages = with pkgs; [
    nerd-fonts.jetbrains-mono
  ];

  # Tailscale: use the native macOS app (Network Extension) instead of the CLI
  # daemon. The GUI app properly handles exit-node routing via Apple's NEX
  # framework — the CLI-only tailscaled cannot install the /1+/1 split-tunnel
  # routes needed for exit nodes on macOS. The CLI binary from the app bundle
  # is symlinked into PATH automatically.
  services.tailscale.enable = false;

  system = {
    # Required by current nix-darwin for user-scoped options (Touch ID, etc.).
    primaryUser = userConfig.username;

    # Used for backwards compatibility
    stateVersion = 5;

    # Silence the boot chime — no startup bong on power-on.
    startup.chime = false;

    # Declarative macOS preferences. Only the keys listed here are managed;
    # every other System Settings value is left as-is. This writes `defaults`,
    # it never touches application data — Tunnelblick et al. are unaffected.
    defaults = {
      NSGlobalDomain = {
        AppleInterfaceStyle = "Dark"; # match the Catppuccin-dark theme on the other hosts
        AppleShowAllExtensions = true;
        ApplePressAndHoldEnabled = false; # hold key = repeat, not the accent popup
        InitialKeyRepeat = 15;
        KeyRepeat = 2;
        NSAutomaticCapitalizationEnabled = false;
        NSAutomaticSpellingCorrectionEnabled = false;
        NSNavPanelExpandedStateForSaveMode = true; # expanded save dialogs by default

        # Snappier UI — strip window/focus animations and make resizes near-instant.
        NSAutomaticWindowAnimationsEnabled = false;
        NSWindowResizeTime = 0.001;
        NSUseAnimatedFocusRing = false;
        "com.apple.springing.delay" = 0.0; # no delay before folders spring open

        # Scroll direction matches Windows/Linux mouse convention — content
        # follows finger movement instead of macOS "natural" inversion.
        "com.apple.swipescrolldirection" = false;
        AppleShowScrollBars = "Always"; # persistent scrollbars, not auto-hide
        AppleMeasurementUnits = "Centimeters";
        AppleMetricUnits = 1;
        AppleTemperatureUnit = "Celsius";
        AppleICUForce24HourTime = true;
      };
      menuExtraClock = {
        Show24Hour = true;
        ShowDate = 1; # 0=when space allows, 1=always, 2=never
        ShowDayOfWeek = true;
        ShowSeconds = false;
      };
      spaces.spans-displays = false; # each monitor has its own Spaces
      finder = {
        AppleShowAllFiles = true; # show dotfiles
        ShowPathbar = true;
        ShowStatusBar = true;
        FXPreferredViewStyle = "Nlsv"; # list view
        _FXShowPosixPathInTitle = true;
        FXEnableExtensionChangeWarning = false;
        CreateDesktop = false; # hide desktop icons
        FXDefaultSearchScope = "SCcf"; # search current folder by default, not whole Mac
        # NewWindowTarget = "Other" is required whenever NewWindowTargetPath is set;
        # "Home" alone would also work, but the explicit path survives a username change.
        NewWindowTarget = "Other";
        NewWindowTargetPath = "file:///Users/${userConfig.username}/";
      };
      dock = {
        autohide = true;
        autohide-delay = 0.0; # Dock appears the instant the cursor hits the edge
        autohide-time-modifier = 0.0; # no slide animation on show/hide
        launchanim = false; # no bouncing icon when launching apps
        expose-animation-duration = 0.1; # faster Mission Control transition
        minimize-to-application = true; # minimized windows fold into the app icon
        show-recents = false;
        mru-spaces = false; # don't auto-rearrange Spaces
        tilesize = 48;
        orientation = "bottom";
        mineffect = "scale"; # cheaper than the default genie warp
        # Hot corners: 1=disabled, 2=Mission Control, 3=App Windows, 4=Desktop,
        # 5=Start Screen Saver, 6=Disable Screen Saver, 10=Sleep Display,
        # 11=Launchpad, 12=Notification Center, 13=Lock Screen, 14=Quick Note.
        wvous-tl-corner = 1; # disabled
        wvous-tr-corner = 1; # disabled
        wvous-bl-corner = 1;
        wvous-br-corner = 1;
      };
      screencapture = {
        location = "/Users/${userConfig.username}/Screenshots";
        type = "png";
        disable-shadow = true; # no drop-shadow border on window screenshots
      };
      trackpad = {
        Clicking = true; # tap to click
        TrackpadThreeFingerDrag = false; # off so 3-finger swipe triggers Mission Control
      };
      loginwindow.GuestEnabled = false;

      # Universal Access — reduceTransparency / reduceMotion would help here,
      # but writing com.apple.universalaccess via `defaults` is TCC-gated:
      # darwin-rebuild fails unless the terminal running it has Full Disk
      # Access. Skipped to keep `just darwin-build` runnable without that
      # manual grant; toggle in System Settings → Accessibility → Display if
      # wanted (or grant FDA to kitty and re-enable here).

      CustomUserPreferences = {
        # Hot corner modifiers — require Ctrl (262144) so corners don't
        # trigger from accidental bumps. nix-darwin dock module lacks
        # these keys, so we set them here.
        "com.apple.dock" = {
          wvous-tl-corner-modifier = 0;
          wvous-tr-corner-modifier = 0;
          wvous-bl-corner-modifier = 0;
          wvous-br-corner-modifier = 0;
        };
      };
    };
  };

  # macOS Application Firewall — governs INBOUND connections only.
  # blockAllIncoming = false keeps Remote Login (SSH) reachable, and outbound
  # VPN tunnels (Tunnelblick/OpenVPN) are unaffected. Stealth mode stays off so
  # it does not drop the ICMP/diagnostic traffic VPN tooling relies on.
  networking.applicationFirewall = {
    enable = true;
    allowSigned = true;
    allowSignedApp = true;
    blockAllIncoming = false;
    enableStealthMode = false;
  };

  # Idle sleep. nix-darwin's power.sleep.* writes a single value for every
  # power source, and has no Power Nap option at all, so both are set here with
  # pmset's per-source flags instead.
  #
  # The defaults on this machine were `sleep 0` on battery *and* AC, meaning the
  # display slept after 10 minutes but the machine itself stayed awake
  # indefinitely.
  #
  # Power Nap wakes the machine during sleep to poll mail, updates and Time
  # Machine. Off on battery, where that costs charge for little benefit, and
  # left on when plugged in, where it costs nothing.
  #
  # displaysleep is left alone; it was already sensible at 10 minutes.
  system.activationScripts.postActivation.text = ''
    echo "configuring idle sleep and Power Nap..." >&2
    # -b battery, -c AC (charger)
    /usr/bin/pmset -b sleep 15 powernap 0
    /usr/bin/pmset -c sleep 30
  '';

  # nix-darwin module only *drives* an existing brew install (run the official
  # installer once first). cleanup = "none" means it NEVER removes anything not
  # listed here, so manually-installed apps stay put. Add casks/masApps to taste.
  homebrew = {
    enable = true;
    onActivation = {
      autoUpdate = true;
      upgrade = true;
      cleanup = "none";
    };
    taps = [
      "mediosz/tap"
    ];
    casks = [
      "cyberduck"
      "google-chrome"
      "gpg-suite-no-mail"
      "iterm2"
      "keka"
      "macfuse"
      "microsoft-edge"
      "plex"
      "plexamp"
      "podman-desktop"
      "protonvpn"
      "slack"
      "telegram"
      "tailscale-app"
      "vivaldi"
      "vlc"
      "windows-app"
      "zed"
    ];
    brews = [
      "awscli"
      "git"
      "marksman"
      "podman"
    ];
    masApps = {};
  };

  # Use Home Manager
  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    # Same suffix as the Linux hosts (modules/core/home-manager.nix).
    backupFileExtension = "hm-backup";
    extraSpecialArgs = {inherit inputs userConfig;};
    users.${userConfig.username} = {
      imports = [
        ../../home/core.nix

        ../../home/darwin/alacritty.nix
        ../../home/darwin/helix.nix
        ../../home/darwin/kitty.nix
        ../../home/darwin/rclone-mount.nix
        ../../home/darwin/zellij.nix
        ../../home/darwin/screenshots.nix
        ../../home/lazyvim.nix
        ../../home/zed.nix
        inputs.stylix.homeModules.stylix
        inputs.nix-index-database.homeModules.nix-index
      ];
      # stylix.enable is off on this host, so the Darwin module never injects
      # the useGlobalPkgs override that disables the overlay. Without
      # stylix.enable the HM module still defaults overlays.enable to true and
      # sets nixpkgs.overlays, which useGlobalPkgs ignores and warns about.
      # Disable it explicitly (matches stylix's own useGlobalPkgs handling).
      stylix.overlays.enable = false;
      # homeDirectory and stateVersion come from users.users + home/core.nix.
    };
  };
}
