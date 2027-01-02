{
  config,
  lib,
  pkgs,
  userConfig,
  osConfig ? {},
  ...
}: let
  isWorkstation = (osConfig.mySystem.desktop.enable or false) || pkgs.stdenv.hostPlatform.isDarwin;

  # gpg-agent runs as a systemd user service that inherits the graphical
  # session environment, so WAYLAND_DISPLAY is always set from its point of
  # view. A pinentry chosen from that environment therefore always opens a
  # GUI dialog, even when the caller is a tmux pane on a different workspace,
  # where the dialog goes unnoticed and eventually times out.
  #
  # gpg forwards PINENTRY_USER_DATA from the calling process to the agent,
  # which re-exports it for pinentry, so the caller is the only reliable
  # source of truth. home/shell/gpg-tty.sh sets it for every interactive
  # shell; callers that leave it unset have no terminal to draw on either,
  # so the GUI dialog is the correct default.
  pinentry-auto = pkgs.writeShellScriptBin "pinentry" ''
    case "''${PINENTRY_USER_DATA:-}" in
      *curses*) exec ${lib.getExe pkgs.pinentry-curses} "$@" ;;
    esac

    ${
      if isWorkstation
      then "exec ${lib.getExe pkgs.pinentry-gnome3} \"$@\""
      else "exec ${lib.getExe pkgs.pinentry-curses} \"$@\""
    }
  '';
  # nixpkgs' gprconfig knowledge base locates the Ada runtime through
  # ../nix-support/gprconfig-gnat-unwrapped relative to the directory where
  # gnatmake is found on PATH. In a user profile (a symlink farm) that
  # sibling directory does not exist, so gprconfig reports no native Ada
  # toolchain. Prepending the GNAT wrapper's store bin dir inside the gpr
  # tools makes the lookup succeed regardless of how PATH is assembled.
  gprbuildNixFixed = pkgs.symlinkJoin {
    name = "gprbuild-nixfix-${pkgs.gprbuild.version}";
    paths = [pkgs.gprbuild];
    postBuild = ''
      # wrapProgram's exec -a "$0" segfaults Linux gprbuild, so replace the
      # tools with plain wrappers that only prepend the GNAT bin dir.
      for tool in gprbuild gprconfig gprclean gprls gprinstall; do
        if [ -e "$out/bin/$tool" ]; then
          target=$(readlink -f "$out/bin/$tool")
          rm -f "$out/bin/$tool"
          cat > "$out/bin/$tool" <<EOF
      #!/bin/sh
      export PATH='${pkgs.gnat}/bin':"\$PATH"
      exec "$target" "\$@"
      EOF
          chmod +x "$out/bin/$tool"
        fi
      done
    '';
  };
  # Ada Language Server's embedded GPR2 has its own compiler knowledge base
  # that does not know nixpkgs' wrapped GNAT, so loading any library project
  # fails with "libraries are not supported on this platform". Generate the
  # toolchain configuration project with our gprconfig (nixpkgs-gnat KB) and
  # point ALS at it via ~/.config/als/config.json.
  alsGprConfig = pkgs.runCommand "als-gpr-toolchain.cgpr" {} ''
    # Prepend the gnat wrapper store bin so gprconfig's KB finds nix-support.
    export PATH="${pkgs.gprbuild}/bin:${pkgs.gnat}/bin:$PATH"
    gprconfig --batch --config=Ada
    mkdir -p "$out"
    cp default.cgpr "$out/default.cgpr"
  '';
in {
  home = {
    # Credential hardening that applies on NixOS and macOS alike. The agent
    # config can deny reads, but only file modes stop other users and processes.
    activation.credential-perms = lib.hm.dag.entryAfter ["writeBoundary"] ''
      run mkdir -p "$HOME/.ssh" "$HOME/.gnupg" "$HOME/.config/secrets"
      run chmod 700 "$HOME/.ssh" "$HOME/.gnupg" "$HOME/.config/secrets"
      find "$HOME/.ssh" -maxdepth 1 -type f ! -name '*.pub' -exec chmod 600 {} + 2>/dev/null || true
      find "$HOME/.gnupg" -maxdepth 1 -type f -name '*.conf' -exec chmod 600 {} + 2>/dev/null || true
      find "$HOME/.config/secrets" -maxdepth 1 -type f -exec chmod 600 {} + 2>/dev/null || true
    '';

    packages = with pkgs;
      [
        # --- DATA & FORMATTING ---
        sqlite
      ]
      ++ lib.optionals isWorkstation [
        # --- CORE DEPENDENCIES ---
        gcc
        gnumake
        tree-sitter

        # --- LANGUAGES & TOOLCHAINS ---
        docker-compose
        nodejs
        python3
        uv # Python toolchain manager; drives the basic-memory MCP via uvx

        # Ada toolchain: Alire crate manager with nixpkgs GNAT and GPRbuild.
        # Alire's toolchain assistant stays disabled so it uses these instead
        # of downloading its own compiler binaries.
        alire
        # hiPrio: the GNAT wrapper also ships gcc/g++, which conflicts with the
        # plain gcc wrapper above. Both are the same GCC version, so let the
        # Ada-capable one win; gprbuild needs an Ada-enabled gcc on PATH.
        (lib.hiPrio gnat)
        gprbuildNixFixed

        # --- LSPs & LINTERS ---
        bash-language-server
        shellcheck
        luajitPackages.lua-lsp
        nixd # Nix LSP (eval-aware; supersedes the older nil)
        # alejandra lives in home/shell/packages.nix under NIX TOOLS
        gopls # Go LSP
        typescript-language-server # JS/TS LSP
        taplo # TOML LSP + formatter
      ]
      ++ lib.optionals (isWorkstation && !pkgs.stdenv.hostPlatform.isDarwin) [
        # Ada debugger on Linux; macOS uses lldb (gdb needs codesigning there).
        gdb
      ];

    file = {
      ".gnupg/common.conf".text = "use-keyboxd";
      ".pam-gnupg".text = ''
        558F90AD0CFA39DB14CF2E9370073BF860AE0A2A
        9FE9496B3FF98EED829F2FD4BE0A07C5C64AA998
        841969EBFACD2E9E45FF7349BE991D37D7079FBF
      '';

      # Devshell stdenv prepends GNU coreutils to PATH, burying user
      # profile tools (rm-improved, etc.).
      # Wraps use_flake to re-prepend user profile after devshell PATH.
      ".config/direnv/lib/zz-user-path.sh".text = ''
        eval "_original_$(declare -f use_flake)"
        use_flake() {
          _original_use_flake "$@"
          local ret=$?
          PATH_add ${
          if pkgs.stdenv.hostPlatform.isDarwin
          then "/run/current-system/sw/bin"
          else "/etc/profiles/per-user/$USER/bin"
        }
          return $ret
        }
      '';

      # Host-agnostic flake-template selector for shared project .envrc files.
      # The dotfiles checkout path differs per host (lib/user.nix), so bake the
      # correct path here per-host; a shared .envrc just calls
      # `use_dotflake <template>` and resolves right on whichever host opens it.
      ".config/direnv/lib/use_dotflake.sh".text = ''
        use_dotflake() {
          use flake "${userConfig.dotfilesDirFor pkgs}/templates#''${1:?use_dotflake: template name required}"
        }
      '';
    };
  };

  # Point ALS (Helix, Neovim, Zed) at the generated nix toolchain config.
  xdg.configFile."als/config.json".text = builtins.toJSON {
    gprConfigurationFile = "${alsGprConfig}/default.cgpr";
  };

  # --- GIT CONFIGURATION (25.11 FIXED) ---
  programs = {
    git = {
      enable = true;
      package = pkgs.git;
      lfs.enable = true;

      # Signing remains a top-level attribute in Home Manager for now
      signing = {
        key = userConfig.gitKey;
        signByDefault = true;
      };

      # Ada projects use a personal email; work repos keep the global identity.
      includes = [
        {
          condition = "gitdir:~/repos/tui/";
          contents = {
            user.email = "izaac@linux.com";
          };
        }
        {
          condition = "gitdir:~/repos/tui-ping/";
          contents = {
            user.email = "izaac@linux.com";
          };
        }
        {
          condition = "gitdir:~/repos/tui-du/";
          contents = {
            user.email = "izaac@linux.com";
          };
        }
        {
          condition = "gitdir:~/repos/tui-top/";
          contents = {
            user.email = "izaac@linux.com";
          };
        }
      ];

      # Everything else moves into 'settings'
      settings = {
        # Shared hooks directory: every repo without its own hooksPath gets the
        # pre-push leakage audit. Repos with local hooks chain to the same file.
        core.hooksPath = "${config.home.homeDirectory}/repos/scripts/git-hooks";

        user = {
          inherit (userConfig) name;
          inherit (userConfig) email;
        };

        init.defaultBranch = "main";
        credential.helper =
          if pkgs.stdenv.hostPlatform.isDarwin
          then "osxkeychain"
          else "libsecret";
        safe.directory = userConfig.dotfilesDirFor pkgs;

        # Note the singular 'alias' key under settings
        alias = {
          quickserve = "daemon --verbose --export-all --base-path=.git --reuseaddr --strict-paths .git/";
          logline = "log --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(%cr) %C(bold blue)<%an>%Creset' --abbrev-commit";
          wip = "commit -am 'WIP'";
          rlast = "reset --hard HEAD~1";
          incoming = "log HEAD..origin/main --oneline";
          outgoing = "log origin/main..HEAD --oneline";
          unstage = "reset HEAD --";
        };
      };
    };

    # --- DELTA (Diff Tool) ---
    delta = {
      enable = true;
      package = pkgs.delta;
      enableGitIntegration = true;
      options = {
        navigate = true;
        side-by-side = true;
        line-numbers = true;
      };
    };

    # --- GITUI ---
    gitui.enable = true;

    # --- GPG ---
    gpg = {
      enable = true;
      package = pkgs.gnupg;
      mutableKeys = true;
      mutableTrust = true;
      # Let PC/SC (pcscd) own the YubiKey CCID interface. GnuPG's builtin
      # libusb driver and pcscd otherwise fight over the reader and scdaemon
      # reports "No such device".
      scdaemonSettings = {
        disable-ccid = true;
      };
    };

    # --- GITHUB CLI ---
    gh = {
      enable = true;
      settings = {
        git_protocol = "ssh";
        editor = "nvim";
      };
      gitCredentialHelper.enable = true;
    };

    # --- DIRENV ---
    direnv = {
      enable = true;
      package = pkgs.direnv;
      nix-direnv.enable = true;
      # TOML configuration to surgically silence the export list.
      config = {
        global = {
          hide_env_diff = true;
        };
      };
    };
  };

  services.gpg-agent = {
    enable = true;
    enableSshSupport = false;
    pinentry.package =
      if pkgs.stdenv.hostPlatform.isDarwin
      then pkgs.pinentry_mac
      else pinentry-auto;
    defaultCacheTtl = 3600;
    # Grabbing the keyboard and mouse breaks the curses prompt that tmux
    # sessions fall back to, and offers nothing for the GUI dialog here.
    grabKeyboardAndMouse = false;
    extraConfig = ''
      allow-preset-passphrase
    '';
  };
}
