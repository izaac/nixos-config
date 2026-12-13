{
  config,
  pkgs,
  lib,
  osConfig ? {},
  ...
}: let
  # Upstream 0.8.3 from nixpkgs. The local popup-focus patch is gone; see
  # docs/niri.md for what that costs.
  xwaylandSatellite = pkgs.xwayland-satellite;
  screenRecord = pkgs.writeShellApplication {
    name = "screen-record";
    runtimeInputs = with pkgs; [wf-recorder slurp libnotify coreutils procps];
    text = ''
      mode="''${1:-region}"
      outdir="$HOME/Videos"
      mkdir -p "$outdir"
      if pgrep -x wf-recorder > /dev/null; then
        pkill -INT -x wf-recorder
        notify-send "Screen recording" "Stopped"
        exit 0
      fi
      out="$outdir/rec-$(date +%Y%m%d-%H%M%S).mp4"
      case "$mode" in
        region)
          geom=$(slurp) || exit 0
          notify-send "Screen recording" "Started (region) → $out"
          wf-recorder -g "$geom" -f "$out"
          ;;
        screen)
          notify-send "Screen recording" "Started (screen) → $out"
          wf-recorder -f "$out"
          ;;
      esac
    '';
  };
  audioSinkMenu = pkgs.writeShellApplication {
    name = "audio-sink-menu";
    runtimeInputs = with pkgs; [pulseaudio fuzzel gawk coreutils];
    text = ''
      sel=$(pactl list sinks | awk '
        /^Sink #/      { id=$2; sub("#","",id) }
        /Description:/ { sub(/^[[:space:]]*Description: /,""); print id"\t"$0 }
      ' | fuzzel --dmenu --prompt "Audio: ")
      [ -n "$sel" ] && pactl set-default-sink "$(echo "$sel" | cut -f1)"
    '';
  };
  # Keep a bind active while a client holds the keyboard-shortcuts-inhibit
  # protocol (RustDesk, a VM viewer). niri lets the client swallow every Mod
  # chord by default, which traps the keyboard inside the remote pane.
  keepDuringInhibit = action:
    {
      _props.allow-inhibiting = false;
    }
    // action;
  niri = osConfig.programs.niri.package or pkgs.niri;
  powerMenu = pkgs.writeShellApplication {
    name = "power-menu";
    runtimeInputs = with pkgs; [fuzzel coreutils systemd niri];
    text = ''
      entries="Lock\nLogout\nReboot\nShutdown"

      selected=$(printf '%b\n' "$entries" | fuzzel --dmenu --prompt "Power: " --lines 4 \
        --width 18)
      case "$selected" in
        Lock) lock-now ;;
        Logout) niri msg action quit --skip-confirmation ;;
        Reboot) systemctl reboot ;;
        Shutdown) systemctl poweroff ;;
      esac
    '';
  };
in {
  home.packages = with pkgs; [
    # wl-clipboard lives in home/shell/packages.nix
    powerMenu
    grim # Screenshot tool (Wayland)
    slurp # Region picker (screen recorder)
    swappy # Screenshot editor with blur/pixelate for masking IPs
    wf-recorder # Screen recorder (Wayland; Intel Arc B580 does VA-API hardware encode/decode via iHD)
    libnotify # notify-send for screen-record feedback
  ];

  programs.fuzzel.enable = true;
  programs.fuzzel.settings.main.icon-theme = "Papirus-Dark";

  wayland.windowManager.niri = {
    enable = true;
    package = niri;
    settings = {
      prefer-no-csd = {};

      # niri inherits its environment from whatever launched the session, so a
      # variable changed in home.sessionVariables keeps leaking its old value
      # into every spawned child until the next logout. Re-asserting them here
      # overrides the stale inherited values on a live config reload, which
      # keeps xdg-open and any $BROWSER/$TERMINAL consumer in sync.
      environment = {
        BROWSER = config.home.sessionVariables.BROWSER;
        TERMINAL = config.home.sessionVariables.TERMINAL;
      };

      # Screenshots land in a single dated folder instead of niri's default
      # scatter pattern. Path is expanded by niri itself; ~ → $HOME.
      screenshot-path = "~/Pictures/Screenshots/Screenshot %Y-%m-%d %H-%M-%S.png";

      # The compositor's own root cursor (clients use XCURSOR_* env instead).
      cursor = {
        xcursor-theme = config.stylix.cursor.name;
        xcursor-size = config.stylix.cursor.size;
      };

      # Top-level repeated nodes: outputs first, then window rules.
      _children = [
        # LG UltraGear 34" (3440x1440, 21:9). Both entries are intentional: niri
        # only applies the block for the connector that is actually plugged in,
        # so moving from HDMI to DisplayPort needs no edit here.
        # HDMI tops this panel out at 85Hz; DisplayPort unlocks 143.923Hz.
        {
          output = {
            _args = ["HDMI-A-3"];
            mode = "3440x1440@85";
            position._props = {
              x = 0;
              y = 0;
            };
          };
        }
        {
          output = {
            _args = ["DP-1"];
            mode = "3440x1440@143.923";
            position._props = {
              x = 0;
              y = 0;
            };
          };
        }

        # Picture-in-Picture: float by default (Firefox + Chromium-based)
        {
          window-rule._children = [
            {
              match._props = {
                app-id = "firefox$";
                title = "^Picture-in-Picture$";
              };
            }
            {
              match._props = {
                app-id = "^(google-chrome|brave-browser|brave-origin|chromium)$";
                title = "^Picture in picture$";
              };
            }
            {open-floating = true;}
          ];
        }
        # Quick notes: small floats
        {
          window-rule._children = [
            {
              match._props = {app-id = "^quick-notes$";};
            }
            {open-floating = true;}
          ];
        }
        # Steam: float all sub-dialogs (Friends, Settings, popups); main library tiles.
        {
          window-rule._children = [
            {
              match._props = {app-id = "^[Ss]team$";};
            }
            {
              exclude._props = {title = "^Steam$";};
            }
            {open-floating = true;}
          ];
        }
        # Games: auto-fullscreen so they own the whole output (no niri chrome),
        # which also keeps screencast capture from picking up the bar.
        #
        # Each rule matches the Proton app-id and falls back to the title, since
        # niri ORs the entries in `matches`. The title on its own is not enough
        # to identify the game: Steam's own dialogs (properties, launch options)
        # carry the game name as their title but keep app-id "steam", so they
        # match the fallback and get fullscreened too. Excluding that app-id
        # leaves them to the float rule above, where they belong.
        #
        # Elden Ring.
        {
          window-rule._children = [
            {
              match._props = {app-id = "^steam_app_1245620$";};
            }
            {
              match._props = {title = "^ELDEN RING.*";};
            }
            {
              exclude._props = {app-id = "^[Ss]team$";};
            }
            {open-fullscreen = true;}
          ];
        }
        # SILENT HILL f: Steam/Proton sometimes opens tiled under niri.
        {
          window-rule._children = [
            {
              match._props = {app-id = "^steam_app_2947440$";};
            }
            {
              match._props = {title = "^SILENT HILL f.*";};
            }
            {
              exclude._props = {app-id = "^[Ss]team$";};
            }
            {open-fullscreen = true;}
          ];
        }
        # Lords of the Fallen: opens windowed/tiled under niri; force fullscreen
        # so it owns the whole output.
        {
          window-rule._children = [
            {
              match._props = {app-id = "^steam_app_1501750$";};
            }
            {
              match._props = {title = "^Lords of the Fallen.*";};
            }
            {
              exclude._props = {app-id = "^[Ss]team$";};
            }
            {open-fullscreen = true;}
          ];
        }
        # Aliens: Fireteam Elite: opens tiled under niri; force fullscreen.
        {
          window-rule._children = [
            {
              match._props = {app-id = "^steam_app_1549970$";};
            }
            {
              match._props = {title = "^Aliens: Fireteam Elite.*";};
            }
            {
              exclude._props = {app-id = "^[Ss]team$";};
            }
            {open-fullscreen = true;}
          ];
        }
        # GTA V (Legacy and Enhanced, Wine): both report app-id "steam_proton"
        # and a "Grand Theft Auto V*" title. Tiled/floating dialogs otherwise.
        {
          window-rule._children = [
            {
              match._props = {
                app-id = "^steam_proton$";
                title = "^Grand Theft Auto V.*";
              };
            }
            {open-fullscreen = true;}
          ];
        }
        # SPICE Viewer (virt-viewer, spicy) and Remmina session: open wider than default
        {
          window-rule._children = [
            {
              match._props = {app-id = "^(remote-viewer|spicy)$";};
            }
            {
              match._props = {app-id = "^org\\.remmina\\.Remmina$";};
            }
            {
              exclude._props = {title = "^Remmina Remote Desktop Client$";};
            }
            {default-column-width = {proportion = 3.0 / 4.0;};}
          ];
        }
        # Remmina main menu: open narrow
        {
          window-rule._children = [
            {
              match._props = {
                app-id = "^org\\.remmina\\.Remmina$";
                title = "^Remmina Remote Desktop Client$";
              };
            }
            {default-column-width = {proportion = 1.0 / 3.0;};}
          ];
        }
      ];

      # X11 app compatibility: niri spawns xwayland-satellite when the path is
      # set, on demand for X11 clients.
      xwayland-satellite.path = lib.getExe xwaylandSatellite;

      input = {
        keyboard.xkb = {
          layout = "us";
        };
        touchpad = {
          tap = {};
          dwt = {}; # Disable touchpad while typing (prevents palm clicks)
          natural-scroll = {};
          accel-profile = "flat";
        };
        mouse.accel-profile = "flat";
        # warp-mouse-to-focus and focus-follows-mouse stay off (niri default):
        # on kernel 7.4.0-rc5 the cursor plane can stop following the warped
        # pointer, which leaves the drawn cursor and the real pointer in
        # different places. See docs/niri.md.
      };

      layout = {
        gaps = 8;
        center-focused-column = "on-overflow";
        preset-column-widths._children = [
          {proportion = 1.0 / 3.0;}
          {proportion = 0.5;}
          {proportion = 2.0 / 3.0;}
        ];
        default-column-width = {proportion = 0.5;};
        # Border instead of focus ring, colored by Stylix (base0D active,
        # base03 inactive). The focus ring stays off.
        focus-ring.off = {};
        border = {
          width = 2;
          active-color = config.lib.stylix.colors.withHashtag.base0D;
          inactive-color = config.lib.stylix.colors.withHashtag.base03;
        };
      };

      hotkey-overlay.skip-at-startup = {};

      # spawn-at-startup and the shell-specific binds live in the shell module
      # (home/ashell.nix) so this file stays shared.

      binds = {
        # --- Apps ---
        "Mod+Return".spawn = ["kitty"];
        "Mod+N".spawn = [
          "kitty"
          "--app-id"
          "quick-notes"
          "-o"
          "remember_window_size=no"
          "-o"
          "initial_window_width=900"
          "-o"
          "initial_window_height=600"
          "-d"
          "${config.home.homeDirectory}/Documents"
          "nvim"
          "notes.md"
        ];
        "Mod+E".spawn = ["luciole"];
        "Mod+B".spawn = ["firefox"];
        "Mod+Shift+S".spawn = [(lib.getExe audioSinkMenu)];

        # --- Direct power actions (skip menu) ---
        "Mod+Ctrl+Shift+S".spawn = ["systemctl" "suspend"];
        "Mod+Ctrl+Shift+R".spawn = ["systemctl" "reboot"];
        "Mod+Ctrl+Shift+Q".spawn = ["systemctl" "poweroff"];

        # --- Window/session ---
        "Mod+Q".close-window = {};
        "Mod+Shift+E".quit = {};

        # --- Keyboard shortcut inhibit (remote desktop clients, VMs) ---
        # Always reaches niri, even while RustDesk holds the inhibit: press it
        # to release or re-capture the client's keyboard grab.
        "Mod+Escape" = keepDuringInhibit {
          toggle-keyboard-shortcuts-inhibit = {};
        };

        # --- Focus ---
        "Mod+Left" = keepDuringInhibit {focus-column-left = {};};
        "Mod+Right" = keepDuringInhibit {focus-column-right = {};};
        "Mod+Down" = keepDuringInhibit {focus-window-down = {};};
        "Mod+Up" = keepDuringInhibit {focus-window-up = {};};
        "Mod+H" = keepDuringInhibit {focus-column-left = {};};
        "Mod+J" = keepDuringInhibit {focus-window-down = {};};
        "Mod+K" = keepDuringInhibit {focus-window-up = {};};
        "Mod+L" = keepDuringInhibit {focus-column-right = {};};

        # --- Move ---
        "Mod+Shift+Left".move-column-left = {};
        "Mod+Shift+Right".move-column-right = {};
        "Mod+Shift+Down".move-window-down = {};
        "Mod+Shift+Up".move-window-up = {};
        "Mod+Shift+H".move-column-left = {};
        "Mod+Shift+J".move-window-down = {};
        "Mod+Shift+K".move-window-up = {};
        "Mod+Shift+L".move-column-right = {};

        # --- Workspaces ---
        # Switching stays reachable while a remote desktop holds the inhibit;
        # moving columns (Mod+Shift+*) is left to the client.
        "Mod+1" = keepDuringInhibit {focus-workspace = 1;};
        "Mod+2" = keepDuringInhibit {focus-workspace = 2;};
        "Mod+3" = keepDuringInhibit {focus-workspace = 3;};
        "Mod+4" = keepDuringInhibit {focus-workspace = 4;};
        "Mod+5" = keepDuringInhibit {focus-workspace = 5;};
        "Mod+6" = keepDuringInhibit {focus-workspace = 6;};
        "Mod+7" = keepDuringInhibit {focus-workspace = 7;};
        "Mod+8" = keepDuringInhibit {focus-workspace = 8;};
        "Mod+9" = keepDuringInhibit {focus-workspace = 9;};
        "Mod+Shift+1".move-column-to-workspace = 1;
        "Mod+Shift+2".move-column-to-workspace = 2;
        "Mod+Shift+3".move-column-to-workspace = 3;
        "Mod+Shift+4".move-column-to-workspace = 4;
        "Mod+Shift+5".move-column-to-workspace = 5;
        "Mod+Shift+6".move-column-to-workspace = 6;
        "Mod+Shift+7".move-column-to-workspace = 7;
        "Mod+Shift+8".move-column-to-workspace = 8;
        "Mod+Shift+9".move-column-to-workspace = 9;
        "Mod+Page_Down" = keepDuringInhibit {focus-workspace-down = {};};
        "Mod+Page_Up" = keepDuringInhibit {focus-workspace-up = {};};
        "Mod+Shift+Page_Down".move-column-to-workspace-down = {};
        "Mod+Shift+Page_Up".move-column-to-workspace-up = {};

        # --- Mouse wheel focus column ---
        "Mod+WheelScrollDown" = {
          focus-column-right = {};
          _props.cooldown-ms = 150;
        };
        "Mod+WheelScrollUp" = {
          focus-column-left = {};
          _props.cooldown-ms = 150;
        };

        # --- Layout ---
        "Mod+R".switch-preset-column-width = {};
        "Mod+F".maximize-column = {};
        "Mod+Shift+F".fullscreen-window = {};
        "Mod+Minus".set-column-width = "-10%";
        "Mod+Equal".set-column-width = "+10%";
        "Mod+Shift+Minus".set-window-height = "-10%";
        "Mod+Shift+Equal".set-window-height = "+10%";
        "Mod+C".center-column = {};

        # --- Column management ---
        "Mod+Comma".consume-or-expel-window-left = {};
        "Mod+Period".consume-or-expel-window-right = {};

        # --- Floating ---
        "Mod+Shift+Space".toggle-window-floating = {};
        "Mod+Shift+Tab".switch-focus-between-floating-and-tiling = {};

        # --- Screenshots (niri defaults) ---
        "Print".screenshot = {};
        "Ctrl+Print".screenshot-screen = {};
        "Alt+Print".screenshot-window = {};

        # --- Screen recording (toggle: press to start, press again to stop) ---
        "Shift+Print".spawn = [(lib.getExe screenRecord) "region"];
        "Ctrl+Shift+Print".spawn = [(lib.getExe screenRecord) "screen"];

        # --- Compact-keyboard fallbacks (no Print key) ---
        # Mod+F4..F7 (mic and media transport) belong to the shell module.
        "Mod+F8".screenshot = {};
        "Mod+F9".screenshot-screen = {};
        "Mod+F10".screenshot-window = {};
        "Mod+F11".spawn = [(lib.getExe screenRecord) "region"];
        "Mod+F12".spawn = [(lib.getExe screenRecord) "screen"];
      };
    };
  };
}
