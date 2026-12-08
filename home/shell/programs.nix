{pkgs, ...}: {
  programs = {
    starship = {
      enable = true;
      package = pkgs.starship;
      settings = {
        command_timeout = 500;
        add_newline = false;
        format = "$directory$hostname$git_branch$git_status$env_var$character";
        character = {
          success_symbol = "[](bold green) ";
          error_symbol = "[](bold red) ";
          vimcmd_symbol = "[](bold yellow) ";
        };
        hostname = {
          ssh_only = true;
          format = "on [$hostname]($style) ";
          style = "bold dimmed white";
          aliases = {
            "ninja" = "󰟀 ninja";
          };
        };
        container.disabled = true;
        env_var.CONTAINER_ID = {
          format = "[⬢ \\[$env_value\\]]($style) ";
          style = "bold yellow";
        };
      };
    };

    atuin = {
      enable = true;
      enableZshIntegration = true;
      enableBashIntegration = false;
      settings = {
        auto_sync = false;
        style = "compact";
        inline_height = 20;
        filter_mode = "global";
        filter_mode_shell_up = "directory";
        search_mode = "fuzzy";
        enter_accept = false;
        workspaces = true;
      };
    };

    zoxide = {
      enable = true;
      enableZshIntegration = true;
      enableBashIntegration = false;
      options = ["--cmd" "cd"];
    };

    yazi = {
      enable = true;
      enableZshIntegration = true;
      enableBashIntegration = false;
      shellWrapperName = "y";
      keymap.mgr.prepend_keymap = [
        {
          on = ["<A-a>"];
          run = "select_all --state=true";
          desc = "Select all (Alt+A, avoids tmux Ctrl+A prefix)";
        }
      ];
    };

    eza = {
      enable = true;
      enableZshIntegration = true;
      enableBashIntegration = false;
      icons = "auto";
      git = true;
    };

    fzf = {
      enable = true;
      enableZshIntegration = true;
      enableBashIntegration = false;
      defaultCommand = "fd --type f";
      fileWidget.command = "fd --type f";
      changeDirWidget.command = "fd --type d";
      # Atuin owns Ctrl-R; empty command disables fzf's history binding.
      historyWidget.command = "";
    };

    bat = {
      enable = true;
      config = {
        style = "plain";
        paging = "never";
      };
    };

    tealdeer = {
      enable = true;
      settings = {
        display = {
          compact = true;
          use_pager = true;
        };
        updates = {
          auto_update = true;
        };
      };
    };

    btop = {
      enable = true;
      settings = {
        theme_background = false;
        update_ms = 500;
        proc_sorting = "cpu lazy";
      };
    };

    nix-index = {
      enable = true;
      enableZshIntegration = true;
      enableBashIntegration = false;
    };

    nix-index-database.comma.enable = true;

    bash = {
      enable = true;
      enableCompletion = true;
    };
  };
}
