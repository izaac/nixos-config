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

      # --- FILE & TEXT SEARCH ---
      fd
      ripgrep
      ast-grep

      # --- DISK & FILE USAGE ---
      dust
      gdu # diskonaut not in nixpkgs; gdu kept
      duf

      # --- VIEWERS & PAGERS ---
      viddy
      hexyl
      mdcat
      glow
      man-db

      # --- NETWORK & DIAGNOSTICS ---
      trippy
      gping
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
      opencode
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
