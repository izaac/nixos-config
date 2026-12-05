{
  pkgs,
  lib,
  inputs,
  osConfig ? {},
  ...
}: let
  isWorkstation = (osConfig.mySystem.desktop.enable or false) || pkgs.stdenv.hostPlatform.isDarwin;

  cavemanSrc = pkgs.fetchFromGitHub {
    owner = "JuliusBrussee";
    repo = "caveman";
    rev = "754795ada42dea54adf061d42a61e560caa4f9ce";
    hash = "sha256-fT5eFkqZVp1fgwM6iO0d2ER42XaPtLqHlO+TG9cHB74=";
  };

  claudeSkills = [
    "caveman"
    "caveman-commit"
    "caveman-compress"
    "caveman-help"
    "caveman-review"
    "caveman-stats"
    "cavecrew"
  ];
  skillFiles = lib.listToAttrs (map (s: {
      name = ".claude/skills/${s}";
      value = {source = "${cavemanSrc}/skills/${s}";};
    })
    claudeSkills);

  # Own skills, private repo pinned in flake.lock.
  ownSkills = [
    "pw-local-runner"
    "pw-failure-triage"
    "nixos-managing"
    "rancher-qa-plan"
    "rancher-cross-version-perf"
  ];
  ownSkillFiles = lib.listToAttrs (map (s: {
      name = ".claude/skills/${s}";
      value = {source = "${inputs.claude-skills}/skills/${s}";};
    })
    ownSkills);
in {
  imports = [./opencode.nix];

  home = {
    file =
      (lib.optionalAttrs isWorkstation (
        skillFiles
        // ownSkillFiles
      ))
      // {
        # Caveman skill default mode
        ".config/caveman/config.json".text = builtins.toJSON {
          defaultMode = "ultra";
        };
      };
  };
}
