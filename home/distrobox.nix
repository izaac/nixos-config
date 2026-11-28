{
  config,
  pkgs,
  lib,
  osConfig ? {},
  ...
}:
# distrobox drives rootless Podman, so this whole module is dead weight on a
# host that does not run Podman: the user socket would point at nothing and the
# `docker` shim in DOCKER_HOST would dangle. Follow the system-level switch
# (mySystem.core.virtualization) rather than naming hosts here.
lib.mkIf (osConfig.virtualisation.podman.enable or false) (let
  # Last hook: privileged clients lose the forwarded TERMINFO, so they need the
  # entry present in the container's own database. The kitty terminfo output is
  # readable inside the container because distrobox bind-mounts /nix/store.
  initHooks = "sh ${config.home.homeDirectory}/.config/distrobox/sudo-fix.sh && sh ${config.home.homeDirectory}/.config/distrobox/tz-sync.sh && sh ${config.home.homeDirectory}/.config/distrobox/xdg-open-bridge.sh && sh ${config.home.homeDirectory}/.config/distrobox/cli-tools-setup.sh && sh ${config.home.homeDirectory}/.config/distrobox/kitty-terminfo.sh ${pkgs.kitty.terminfo}/share/terminfo/x/xterm-kitty";
in {
  home = {
    packages = [pkgs.distrobox];

    # --- Distrobox: GC Survival ---
    # Link stable host-side paths so exported helpers survive profile updates and garbage collection.
    sessionVariables = {
      # Don't pull the image on every `distrobox enter` — saves seconds +
      # bandwidth per shell. Use `db-up` (distrobox assemble) for explicit
      # refreshes when an image needs updating.
      DBX_CONTAINER_ALWAYS_PULL = "0";
      DBX_NON_INTERACTIVE = "1";
      # Pin the runtime to Podman (distrobox's reference manager) so the
      # docker-compat shim is never auto-selected.
      DBX_CONTAINER_MANAGER = "podman";
      # Point the `docker` CLI / docker-compose / lazydocker at the rootless
      # Podman user socket (enabled below) instead of a rootful system socket.
      DOCKER_HOST = "unix://$XDG_RUNTIME_DIR/podman/podman.sock";
    };

    # Host-visible wrappers belong in ~/.local/bin.
    file = {
      ".local/bin/distrobox-init" = {
        source = "${pkgs.distrobox}/bin/distrobox-init";
        executable = true;
      };
      ".local/bin/distrobox-export" = {
        source = "${pkgs.distrobox}/bin/distrobox-export";
        executable = true;
      };
      ".local/bin/distrobox-host-exec" = {
        source = "${pkgs.distrobox}/bin/distrobox-host-exec";
        executable = true;
      };
    };
  };

  # Container init-hook helper scripts and the declarative distrobox.ini.
  xdg.configFile = {
    "distrobox/sudo-fix.sh" = {
      source = ./distrobox/sudo-fix.sh;
      executable = true;
    };
    "distrobox/tz-sync.sh" = {
      source = ./distrobox/tz-sync.sh;
      executable = true;
    };
    "distrobox/xdg-open-bridge.sh" = {
      source = ./distrobox/xdg-open-bridge.sh;
      executable = true;
    };
    "distrobox/cli-tools-setup.sh" = {
      source = ./distrobox/cli-tools-setup.sh;
      executable = true;
    };
    "distrobox/kitty-terminfo.sh" = {
      source = ./distrobox/kitty-terminfo.sh;
      executable = true;
    };

    # Declarative Distrobox Configuration
    # Run 'distrobox assemble create --file ~/.config/distrobox/distrobox.ini' to build these.
    "distrobox/distrobox.ini".text = ''
      # === openSUSE Leap 16.1 ===
      [suse]
      image=registry.opensuse.org/opensuse/leap:16.1
      pull=true
      # neovim is installed from the official release tarball into /usr/local
      # (see pre_init_hooks) to avoid clashing with the slower zypper package.
      additional_packages="git curl wget zsh ripgrep fastfetch terminfo wl-clipboard libpulse0 pulseaudio-utils alsa-plugins-pulse fzf zoxide eza bat fd jq direnv starship btop"
      init=false
      shell=/bin/bash
      pre_init_hooks="zypper ref && zypper -n install -y bash-completion bc bzip2 curl diffutils findutils glibc-locale glibc-locale-base gnupg hostname iputils keyutils less lsof shadow tar terminfo wl-clipboard fzf zoxide eza bat fd jq direnv starship btop || true; test -f /usr/local/bin/nvim || (curl -fsSL https://github.com/neovim/neovim/releases/latest/download/nvim-linux-x86_64.tar.gz | tar -xz -C /usr/local --strip-components=1) || true"
      init_hooks="${initHooks}"

      # === Slackware Distrobox ===
      # Clean CLI base with pulseaudio, slackpkg, and full host integration.
      # The image ships no xterm-kitty entry, so TERM=xterm-kitty resolves
      # only via the host TERMINFO that distrobox forwards; the kitty-terminfo
      # init hook covers the privileged clients that lose it.
      [slack]
      image=ghcr.io/izaac/slackware-distrobox:latest
      pull=true
      init=false
      shell=/bin/bash
      init_hooks="${initHooks}"

      # === Chimera Linux ===
      # musl + apk + dinit + BSD userland. Chimera publishes no OCI image, so
      # this tag is built from the official rootfs by ~/repos/chimera-distrobox.
      # apk 3.x has no `install` verb (it is `apk add`), and `apk update` needs
      # root, hence the pre-init refresh and the sudo-backed hooks.
      [chimera]
      image=ghcr.io/izaac/chimera-distrobox:latest
      pull=true
      init=false
      shell=/bin/zsh
      # podman's default seccomp profile kills Firefox's content processes on
      # musl ("Exiting due to channel error", blank window, profile looks
      # unloaded even though it is the right one). Seccomp unconfined fixes it,
      # and distrobox already runs with --ipc host, so shm-size cannot be set.
      additional_flags="--security-opt seccomp=unconfined"
      additional_packages="git curl wget2 zsh ripgrep fzf jq btop starship zoxide bat fd eza fastfetch less"
      pre_init_hooks="apk update || true"
      init_hooks="${initHooks}"
    '';
  };

  # Launcher for the container Firefox. It gets its own profile: sharing the
  # host profile makes each install rewrite compatibility.ini and the browser
  # resets state on every switch. --no-remote stops the launch being handed to
  # an already running instance (which would ignore -profile silently).
  xdg.desktopEntries.chimera-firefox = {
    name = "Firefox (chimera)";
    genericName = "Web Browser";
    comment = "Firefox from the Chimera distrobox, separate profile";
    exec = "distrobox enter chimera -- firefox --no-remote -profile ${config.home.homeDirectory}/.mozilla/firefox-chimera";
    icon = "firefox";
    categories = ["Network" "WebBrowser"];
    terminal = false;
    startupNotify = true;
  };

  # Host directories & systemd user services for Podman/Distrobox
  systemd.user = {
    tmpfiles.rules = [
      "d %h/.local/share/distrobox/bin 0755 - - - -"
      # Container Firefox profile lives outside ${config.home.homeDirectory}/.mozilla/firefox
      # so it never collides with the host profile bookkeeping.
      "d %h/.mozilla/firefox-chimera 0700 - - -"
    ];

    # Rootless Podman API socket (Docker-compatible) for docker-compose /
    # oxker. Socket-activated: connecting starts the user service on demand.
    sockets.podman = {
      Unit.Description = "Podman API socket (rootless, docker-compatible)";
      Socket = {
        ListenStream = "%t/podman/podman.sock";
        SocketMode = "0660";
      };
      Install.WantedBy = ["sockets.target"];
    };

    services.podman = {
      Unit = {
        Description = "Podman API service (rootless)";
        Requires = ["podman.socket"];
        After = ["podman.socket"];
        Documentation = ["man:podman-system-service(1)"];
      };
      Service = {
        Type = "exec";
        KillMode = "process";
        Environment = [
          "PATH=/run/wrappers/bin:/run/current-system/sw/bin"
        ];
        ExecStart = "${pkgs.podman}/bin/podman system service --time=0";
      };
      Install.Also = ["podman.socket"];
    };
  };

  # Aliases to manage these containers. db-rm is the destructive one: it
  # removes the containers, so anything installed inside them is gone.
  # db-stop and db-restart keep the filesystems intact.
  home.shellAliases = {
    db-up = "distrobox assemble create --file ${config.home.homeDirectory}/.config/distrobox/distrobox.ini";
    db-rm = "distrobox assemble rm --file ${config.home.homeDirectory}/.config/distrobox/distrobox.ini";
    # Stop and keep. --all covers every distrobox container.
    db-stop = "distrobox stop --yes --all";
    # Real restart, no removal, no image pull. Note that podman re-runs the
    # init hook chain baked into the container when it was created, so this
    # re-applies existing hooks rather than adding new ones from distrobox.ini.
    # Names match distrobox.ini.
    db-restart = "podman restart suse slack chimera";
    db-suse = "distrobox enter suse -- zsh";
    db-slack = "distrobox enter slack -- zsh";
    db-chimera = "distrobox enter chimera";
  };
})
