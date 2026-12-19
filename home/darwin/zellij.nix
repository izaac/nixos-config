# Zellij on macOS (POC alongside tmux). Mirrors home/tmux.nix: Ctrl+a
# prefix, tmux mode, vim-style focus, and seamless Ctrl+HJKL navigation with
# Neovim. The tmux layer in home/core.nix is untouched; zellij has no shell
# auto-start so it only runs when launched explicitly.
{pkgs, ...}: {
  programs.zellij = {
    enable = true;
    package = pkgs.zellij;

    # vim-zellij-navigator routes Ctrl+HJKL between shell panes and Neovim;
    # autolock (needs Zellij >= 0.45, nixpkgs ships 0.46) switches to locked
    # mode while Neovim is focused so Zellij's modal keys get out of the
    # editor's way, then unlocks on exit.
    plugins = with pkgs.zellijPlugins; [
      vim-zellij-navigator
      autolock
    ];

    settings = {
      theme = "catppuccin-mocha";
      default_layout = "compact";
      pane_frames = false;
      auto_layout = true;
      mouse_mode = true;
      copy_on_select = true;
      session_serialization = true;
      show_startup_tips = false;
      default_shell = "${pkgs.zsh}/bin/zsh";

      # Autolock runs only while an editor is in the foreground. Allowlist
      # instead of the plugin's lock-everything default so normal shells and
      # TUIs keep Zellij's keys.
      plugins.autolock._children = [
        {lock_regex = "^(nvim|vim)$";}
      ];
    };

    # Raw KDL keybindings, matching the tmux docs layout: every multiplexer
    # bind goes through the Ctrl+a prefix, never through a chord Neovim owns.
    extraConfig = ''
      keybinds {
        shared_except "tmux" "locked" {
          bind "Ctrl a" { SwitchToMode "Tmux"; }
        }

        // Drop zellij's default Ctrl+b tmux prefix; Ctrl+a replaces it. Scope
        // it away from scroll/search so page-up keeps its default Ctrl+b.
        shared_except "tmux" "locked" "scroll" "search" {
          unbind "Ctrl b"
        }

        // Seamless navigation across shell panes and Neovim splits. While
        // Neovim runs, autolock is in locked mode and passes Ctrl+HJKL
        // straight to zellij-nav.nvim; at the shell prompt this plugin moves
        // focus between panes. Move mode keeps its own Ctrl+h exit key.
        shared_except "move" "locked" {
          bind "Ctrl h" {
            MessagePlugin "vim-zellij-navigator" {
              name "move_focus_or_tab";
              payload "left";
            };
          }
          bind "Ctrl j" {
            MessagePlugin "vim-zellij-navigator" {
              name "move_focus";
              payload "down";
            };
          }
          bind "Ctrl k" {
            MessagePlugin "vim-zellij-navigator" {
              name "move_focus";
              payload "up";
            };
          }
          bind "Ctrl l" {
            MessagePlugin "vim-zellij-navigator" {
              name "move_focus_or_tab";
              payload "right";
            };
          }
        }

        // Additions on top of zellij's default tmux mode. The defaults already
        // cover %, ", h/j/k/l and arrows, z, x, c, ",", n, p, [, d, o, Space.
        tmux {
          bind "\\" { NewPane "Right"; SwitchToMode "Normal"; }
          bind "v" { NewPane "Down"; SwitchToMode "Normal"; }
          bind "1" { GoToTab 1; SwitchToMode "Normal"; }
          bind "2" { GoToTab 2; SwitchToMode "Normal"; }
          bind "3" { GoToTab 3; SwitchToMode "Normal"; }
          bind "4" { GoToTab 4; SwitchToMode "Normal"; }
          bind "&" { CloseTab; SwitchToMode "Normal"; }
          bind "Ctrl a" { ToggleTab; SwitchToMode "Normal"; }
          bind "a" { Write 1; SwitchToMode "Normal"; }
        }
      }
    '';
  };
}
