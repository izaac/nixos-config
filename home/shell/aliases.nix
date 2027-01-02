{
  pkgs,
  lib,
  ...
}: {
  programs.zsh.shellAliases =
    {
      # --- CORE OVERRIDES ---
      ls = "ls --group-directories-first --color=auto";
      l = "_smart_eza -lb --git --group-directories-first";
      ll = "_smart_eza -l --group-directories-first";
      la = "_smart_eza -la --group-directories-first";
      lt = "_smart_eza --tree --level=2";

      # --- VIEWERS & DATA ---
      sg = "ast-grep";
      hex = "hexyl";
      md = "mdcat";

      # --- DISK USAGE ---
      tdu = "tui_du";

      # --- NETWORK ---
      mtr = "trip";
      ping = "tui_ping";
      dig = "doggo";

      # --- SYSTEM & MONITORING ---
      top = "btop";
      ttop = "tui_top";

      # --- NAVIGATION & FILE OPS ---
      cpv = "rsync -ahP --size-only";
      rcp = "rclone sync --progress --fast-list --drive-chunk-size 64M --transfers 8 --checkers 16 --size-only";

      # --- GIT ---
      gco = "git checkout";

      # --- NIX MANAGEMENT ---
      ncl = "nh clean all --keep 10 --nogc";

      # --- TERMINAL FIXES & SECURITY ---
      ssh = "env TERM=xterm-256color ssh";

      # --- AUDIO ---
      pw-lowlat = "PIPEWIRE_LATENCY='512/48000' ";
    }
    // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
      # --- SYSTEM & MONITORING ---
      sysls = "systemctl --type=service --state=running";

      # --- NIX MANAGEMENT ---
      nv-boot = "nvd diff /run/booted-system /run/current-system";
    }
    // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
      ls = "${pkgs.coreutils}/bin/ls --group-directories-first --color=auto";
      sed = "${pkgs.gnused}/bin/sed";
      grep = "${pkgs.gnugrep}/bin/grep --color=auto";
      egrep = "${pkgs.gnugrep}/bin/grep -E --color=auto";
      fgrep = "${pkgs.gnugrep}/bin/grep -F --color=auto";
      awk = "${pkgs.gawk}/bin/awk";
      find = "${pkgs.findutils}/bin/find";
      xargs = "${pkgs.findutils}/bin/xargs";
      make = "${pkgs.gnumake}/bin/make";
      readlink = "${pkgs.coreutils}/bin/readlink";
      date = "${pkgs.coreutils}/bin/date";
      du = "${pkgs.coreutils}/bin/du";
      df = "${pkgs.coreutils}/bin/df";
      stat = "${pkgs.coreutils}/bin/stat";
      cp = "${pkgs.coreutils}/bin/cp";
      mv = "${pkgs.coreutils}/bin/mv";
      rm = "${pkgs.coreutils}/bin/rm";
      wl-copy = "pbcopy";
      wl-paste = "pbpaste";
      xdg-open = "open";
    };
}
