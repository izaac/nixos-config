{
  pkgs,
  lib,
  inputs,
  osConfig ? {},
  ...
}: let
  system = pkgs.stdenv.hostPlatform.system;
  isWorkstation = (osConfig.mySystem.desktop.enable or false) || pkgs.stdenv.hostPlatform.isDarwin;
  hasBluetooth = osConfig.mySystem.core.bluetooth.enable or false;

  # AWS credential variables that outrank the SSO profile used by the
  # local-bedrock provider. The opencode background server keeps the
  # environment of whichever shell started it, so scrub them on every start.
  awsCredVars = [
    "AWS_BEARER_TOKEN_BEDROCK"
    "AWS_ACCESS_KEY_ID"
    "AWS_SECRET_ACCESS_KEY"
    "AWS_SESSION_TOKEN"
  ];

  opencodeClean = pkgs.symlinkJoin {
    name = "opencode-clean-aws-env";
    paths = [pkgs.opencode];
    nativeBuildInputs = [pkgs.makeWrapper];
    postBuild = ''
      wrapProgram $out/bin/opencode \
        ${lib.concatMapStringsSep " " (v: "--unset ${v}") awsCredVars}
    '';
  };

  # Safety net: print only variable NAMES from the running service
  # environment, and fail if any AWS credential variable is present.
  opencodeEnvcheck = pkgs.writeShellApplication {
    name = "opencode-envcheck";
    runtimeInputs = [pkgs.procps pkgs.coreutils pkgs.gnugrep];
    text = builtins.readFile (pkgs.replaceVars ./opencode-envcheck.sh {
      awsCredRegex = lib.concatStringsSep "|" awsCredVars;
    });
  };
in {
  home.packages = with pkgs;
    [
      # --- CORE CLI UTILS ---
      jq
      sd
      choose
      rm-improved
      procs
      pv
      bc
      just

      # --- SYSTEM & MONITORING ---
      tui-top # Ada read-only system/process monitor (github:izaac/tui-top); ttop alias

      # --- FILE & TEXT SEARCH ---
      fd
      ripgrep
      ast-grep

      # --- EDITORS & LSP ---
      # Ada Language Server from izaac/nix-packages (prebuilt, GPL-3.0);
      # used by Helix and Neovim via ada_ls. Also gets the Ada toolchain.
      inputs.nix-packages.packages.${system}."ada-language-server"

      # --- DISK & FILE USAGE ---
      dust
      gdu # diskonaut not in nixpkgs; gdu kept
      duf
      tui-du # Ada dust-style disk usage viewer (github:izaac/tui-du); tdu alias

      # --- VIEWERS & PAGERS ---
      viddy
      hexyl
      mdcat
      glow
      man-db

      # --- NETWORK & DIAGNOSTICS ---
      trippy
      tui-ping # Ada ping monitor (github:izaac/tui-ping), replaces gping
      doggo # dog (rust) removed from nixpkgs as unmaintained+insecure
      lftp
      mosh

      # --- BENCHMARKING ---
      hyperfine

      # --- CLOUD & CONTAINERS ---
      rclone
      rsync

      # --- NIX TOOLS ---
      alejandra
      nvd

      # --- SECURITY ---
      sops
      age
      lynis # system hardening audit (host + config checks)
      vulnix # NixOS store vulnerability scanner

      # --- COMPRESSION & ARCHIVING ---
      ouch
      zip
      unzip
      (symlinkJoin {
        name = "7zz-with-7z-alias";
        paths = [_7zz];
        postBuild = ''
          ln -s 7zz $out/bin/7z
          ln -s 7zz $out/bin/7za
          ln -s 7zz $out/bin/7zr
        '';
      })
      unrar
      xz
      zstd
      lz4
      gnutar
      gzip
      bzip2
      libarchive
    ]
    ++ lib.optionals isWorkstation [
      # --- CLOUD & CONTAINERS ---
      kubernetes-helm
      kubectl
      k9s # kdash removed from nixpkgs 26.11 (unstable upstream tags)
      k3d
      (oxker.overrideAttrs (_old: {doCheck = !pkgs.stdenv.hostPlatform.isDarwin;})) # macOS snapshot tests are broken
      skopeo

      # --- NIX DEV TOOLS ---
      deadnix
      statix
      nix-tree
      nix-init
      nix-melt
      nix-output-monitor
      nix-update
      nurl

      # --- TUI / WIDGETS ---
      ticker
      tenki

      # --- AI TOOLS ---
      cloudflared
      opencodeClean
      opencodeEnvcheck
    ]
    ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
      fuse3
    ]
    ++ lib.optionals (pkgs.stdenv.hostPlatform.isLinux && isWorkstation) [
      appimage-run
      wl-clipboard
      dwarfs
    ]
    ++ lib.optionals (pkgs.stdenv.hostPlatform.isLinux && hasBluetooth) [
      bluetuith
    ]
    ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
      # GNU userland for Linux-parity in interactive shell.
      # Aliased (not PATH-prepended) so scripts using BSD defaults stay intact.
      coreutils
      findutils
      gnused
      gnugrep
      gawk
      gnumake
      moreutils
      watch
      pstree
      lsof
    ]
    ++ [
      inputs.nix-packages.packages.${system}.proton-drive-cli
      inputs.nix-packages.packages.${system}.pd
    ];
}
