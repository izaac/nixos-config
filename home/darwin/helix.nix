{pkgs, ...}: let
  # Tools are split by source: nixd, gopls, taplo and alejandra stay on the
  # shared user PATH; gofumpt, vtsls, pyright, ruff and prettier are bundled
  # into the Helix wrapper via extraPackages; marksman is Homebrew-only to
  # avoid building the .NET SDK.
  prettierFormatter = {
    command = "prettier";
    args = ["--stdin-filepath" "%{buffer_name}"];
  };

  ruffFormatter = {
    command = "ruff";
    args = ["format" "-"];
  };

  gofumptFormatter = {
    command = "gofumpt";
    args = [];
  };

  alejandraFormatter = {
    command = "alejandra";
    args = ["-"];
  };

  taploFormatter = {
    command = "taplo";
    args = ["format" "-"];
  };
in {
  programs.helix = {
    enable = true;
    defaultEditor = false;

    extraPackages = with pkgs; [
      gofumpt
      vtsls
      pyright
      ruff
      prettier
    ];

    settings = {
      theme = "catppuccin_mocha";

      editor = {
        line-number = "relative";
        cursorline = true;
        color-modes = true;
        bufferline = "multiple";
        default-yank-register = "+";
        end-of-line-diagnostics = "hint";

        cursor-shape = {
          insert = "bar";
          normal = "block";
          select = "underline";
        };

        indent-guides.render = true;
        lsp.display-inlay-hints = true;
        inline-diagnostics.cursor-line = "warning";
      };

      # Keep native Helix bindings. Only add +/- beside native C-a/C-x.
      keys.normal = {
        "+" = "increment";
        "-" = "decrement";
      };
      keys.select = {
        "+" = "increment";
        "-" = "decrement";
      };
    };

    languages = {
      language-server.vtsls = {
        command = "vtsls";
        args = ["--stdio"];
      };

      language = [
        {
          name = "nix";
          language-servers = ["nixd"];
          formatter = alejandraFormatter;
          auto-format = true;
        }
        {
          name = "go";
          language-servers = ["gopls"];
          formatter = gofumptFormatter;
          auto-format = true;
        }
        {
          name = "javascript";
          language-servers = ["vtsls"];
          formatter = prettierFormatter;
          auto-format = true;
        }
        {
          name = "typescript";
          language-servers = ["vtsls"];
          formatter = prettierFormatter;
          auto-format = true;
        }
        {
          name = "jsx";
          language-servers = ["vtsls"];
          formatter = prettierFormatter;
          auto-format = true;
        }
        {
          name = "tsx";
          language-servers = ["vtsls"];
          formatter = prettierFormatter;
          auto-format = true;
        }
        {
          name = "python";
          language-servers = ["pyright" "ruff"];
          formatter = ruffFormatter;
          auto-format = true;
        }
        {
          name = "markdown";
          language-servers = ["marksman"];
          formatter = prettierFormatter;
          auto-format = true;
        }
        {
          name = "toml";
          language-servers = ["taplo"];
          formatter = taploFormatter;
          auto-format = true;
        }
      ];
    };
  };
}
