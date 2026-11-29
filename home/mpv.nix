# Declarative mpv configuration via Home Manager.
# Keybinds use vim-style hjkl (no modifier) which is safe: mpv captures
# all input when focused, so there is no conflict with niri (Mod+*),
# tmux (C-a), kitty (Ctrl+Shift+*), or LazyVim (only inside nvim).
{pkgs, ...}: {
  programs.mpv = {
    enable = true;
    config = {
      # --- VIDEO ---
      profile = "gpu-hq";
      gpu-api = "vulkan";
      # Explicit VA-API: on the Arc B580 this decodes in hardware through
      # intel-media-driver (iHD). auto-safe worked but also probed CUDA/NVDEC
      # paths and logged "Cannot load libcuda.so.1" on every start.
      hwdec = "vaapi";
      vo = "gpu-next";

      # --- AUDIO ---
      volume = 80;
      volume-max = 150;
      audio-pitch-correction = true;

      # --- OSD ---
      osd-bar = false; # use osc instead of bar
      osd-font-size = 32;
      osd-duration = 2000;

      # --- SUBTITLES ---
      sub-auto = "fuzzy";
      sub-font-size = 40;
      sub-border-size = 2;

      # --- WINDOW ---
      keep-open = true;
      autofit-larger = "90%x90%";
      cursor-autohide = 1000;

      # --- SCREENSHOTS ---
      screenshot-format = "png";
      screenshot-directory = "~/Pictures/Screenshots";
      screenshot-template = "mpv-%F-%P";

      # --- CACHE / PERFORMANCE ---
      cache = true;
      demuxer-max-bytes = "512MiB";
      demuxer-max-back-bytes = "128MiB";
    };

    # mpv has no built-in [fullscreen] section; a profile only fires when it
    # carries profile-cond. This one crops to fill the 21:9 panel whenever the
    # window is fullscreen, and restores the letterboxed values when it isn't.
    # Trade-off: filling a 16:9 frame on a 2.39:1 panel discards ~25% of the
    # picture height, so press F to see the uncropped frame any time.
    profiles.fill = {
      profile-cond = "fullscreen";
      profile-restore = "copy";
      panscan = 1.0;
    };

    bindings = {
      # --- PLAYBACK ---
      "SPACE" = "cycle pause";
      "q" = "quit";
      "Q" = "quit-watch-later";

      # --- SEEK (vim-style: h/l = left/right) ---
      "h" = "seek -5";
      "l" = "seek 5";
      "H" = "seek -30";
      "L" = "seek 30";
      "Ctrl+h" = "seek -60";
      "Ctrl+l" = "seek 60";

      # --- VOLUME (vim-style: j/k = down/up) ---
      "j" = "add volume -2";
      "k" = "add volume 2";
      "m" = "cycle mute";

      # --- CHAPTERS ---
      "." = "playlist-next";
      "," = "playlist-prev";
      ">" = "add chapter 1";
      "<" = "add chapter -1";

      # --- SPEED ---
      "[" = "multiply speed 0.9";
      "]" = "multiply speed 1.1";
      "BS" = "set speed 1.0";

      # --- FILL A 21:9 PANEL WITH 16:9 VIDEO ---
      # The panel is wider than the video, so filling it zooms in until the
      # widths match, which pushes the height past the panel and crops the top
      # and bottom edges (~13% each, ~25% of the picture total). No distortion.
      # Ctrl+F stretches instead: keeps every pixel, distorts geometry.
      # 43:18 is 3440/1440 exactly, so the ratio matches the panel with no bars.
      # The second value must be "no": the old -1 spelling resolves to the same
      # disabled state, which makes the first keypress look like a no-op.
      "F" = "cycle-values panscan 0 1.0";
      "Ctrl+F" = "cycle-values video-aspect-override 43:18 no";

      # --- SUBTITLES ---
      "s" = "cycle sub-visibility";
      "S" = "cycle sub";

      # --- WINDOW & NAVIGATION ---
      "f" = "cycle fullscreen";
      "o" = "show-progress";
      "O" = "script-binding uosc/open-file";
      "Ctrl+o" = "script-binding uosc/open-file";
      "P" = "script-binding uosc/playlist";
      "C" = "script-binding uosc/chapters";
      "menu" = "script-binding uosc/menu";
      "i" = "script-binding stats/display-stats-toggle";

      # --- SCREENSHOTS ---
      "p" = "screenshot";
    };

    scripts = with pkgs.mpvScripts; [
      mpris # MPRIS2 integration (playerctl pause/play from lock screen)
      uosc # Modern minimal UI replacing default OSC
      thumbfast # Thumbnail previews on seek bar
    ];
  };
}
