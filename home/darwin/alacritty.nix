# Alacritty on macOS (POC alongside kitty). Mirrors home/darwin/kitty.nix:
# same shell pin, Option-as-Alt, font size and opacity. Alacritty has no tabs
# or splits by design, so those live in zellij (home/darwin/zellij.nix).
# No Stylix on this host, so colors come from the catppuccin_mocha theme.
{pkgs, ...}: {
  programs.alacritty = {
    enable = true;
    theme = "catppuccin_mocha";

    settings = {
      window = {
        # Match kitty's macos_option_as_alt yes: Option acts as Alt.
        option_as_alt = "Both";
        padding = {
          x = 8;
          y = 8;
        };
        # Match kitty's 0.90 opacity.
        opacity = 0.90;
      };

      font = {
        normal.family = "JetBrainsMono Nerd Font";
        size = 14;
      };

      scrolling.history = 10000;

      # Pin the shell to the nix zsh with --login, same reason as kitty: a
      # stale GUI launchd session can leave $SHELL on the old login shell.
      terminal.shell = {
        program = "${pkgs.zsh}/bin/zsh";
        args = ["--login"];
      };

      # Terminal-level keys only. Everything multiplexer related stays in
      # zellij under the Ctrl+a prefix, so the layers never share an opening
      # key (same split as kitty + tmux). Mac defaults already cover Command
      # copy/paste; Ctrl+Shift copy/paste mirrors kitty on external keyboards.
      keyboard.bindings = [
        {
          key = "C";
          mods = "Command";
          action = "Copy";
        }
        {
          key = "V";
          mods = "Command";
          action = "Paste";
        }
        {
          key = "C";
          mods = "Control | Shift";
          action = "Copy";
        }
        {
          key = "V";
          mods = "Control | Shift";
          action = "Paste";
        }
      ];
    };
  };
}
