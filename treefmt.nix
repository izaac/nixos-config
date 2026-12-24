_: {
  projectRootFile = "flake.nix";
  settings.global.excludes = [
    "secrets/*.yaml"
    "secrets/*.yml"
  ];
  programs = {
    alejandra.enable = true;
    prettier = {
      enable = true;
      includes = [
        "*.md"
        "*.json"
        "*.jsonc"
      ];
      settings = {
        proseWrap = "always";
        printWidth = 100;
        singleQuote = true;
        tabWidth = 2;
      };
    };
    statix.enable = true;
    deadnix.enable = true;
    shfmt = {
      enable = true;
      indent_size = 2;
    };
    taplo.enable = true;
    yamlfmt.enable = true;
    rumdl-check.enable = true;
  };
  settings.formatter = {
    shfmt = {
      options = ["-ci" "-bn"];
      includes = ["*.sh" "*.bash" "*.envrc" "*.envrc.*" ".githooks/pre-commit"];
      # agentbox script bodies are replaceVars templates: shell cannot
      # parse the @placeholder@ tokens until Nix substitutes them.
      excludes = ["modules/agents/scripts/*.sh"];
    };
    taplo = {
      includes = ["*.toml"];
    };
    yamlfmt = {
      includes = ["*.yaml" "*.yml"];
      excludes = ["secrets/*.yaml" "secrets/*.yml"];
    };
  };
}
