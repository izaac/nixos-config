{
  config,
  pkgs,
  lib,
  osConfig ? {},
  ...
}: let
  isWorkstation = (osConfig.mySystem.desktop.enable or false) || pkgs.stdenv.hostPlatform.isDarwin;
  # systemd user units are Linux-only, so the janitor timer is guarded.
  withJanitor = isWorkstation && !pkgs.stdenv.hostPlatform.isDarwin;

  # Live-linked to the repo working tree: edits apply with no rebuild.
  # Clone location differs per host: bare dir on Linux, ~/repos on macOS.
  repoDir =
    if pkgs.stdenv.hostPlatform.isDarwin
    then "${config.home.homeDirectory}/repos/nixos-config"
    else "${config.home.homeDirectory}/nixos-config";
  opencodeRepoDir = "${repoDir}/home/ai-agents/opencode";
  # Standalone scripts repo, usable outside Nix too.
  scriptsDir = "${config.home.homeDirectory}/repos/scripts";
  liveLink = rel: {
    source = config.lib.file.mkOutOfStoreSymlink "${opencodeRepoDir}/${rel}";
  };
in {
  # Packaged mcp-nixos from nixpkgs (in the user profile on workstations) for
  # fast startup, instead of the slow `nix run` from GitHub.
  home.packages = lib.optionals isWorkstation [pkgs.mcp-nixos];

  xdg.configFile = lib.optionalAttrs isWorkstation {
    "opencode/opencode.jsonc" = liveLink "opencode.jsonc";
    "opencode/AGENTS.md" = liveLink "AGENTS.md";
    # Local Bedrock/QA protocol, injected via "instructions" in opencode.jsonc.
    # force replaces the hand-made symlink left from the pre-nix setup.
    "opencode/local-protocol.md" = liveLink "local-protocol.md" // {force = true;};
    # Generic subagent defs live in the repo; ffta-* stay hand-managed.
    "opencode/agents/lite-assistant.md" = liveLink "agents/lite-assistant.md";
    "opencode/agents/reader.md" = liveLink "agents/reader.md";
    "opencode/agents/reviewer.md" = liveLink "agents/reviewer.md";
    "opencode/agents/evidence-vision.md" = liveLink "agents/evidence-vision.md";
    "opencode/agents/architect.md" = liveLink "agents/architect.md";
    # Repo-owned skills (agentbox). The agentbox guest links the same dir
    # from its snapshot and denies the skill by default (opencode-wrapper.sh).
    "opencode/skills" = liveLink "skills";
    # V2 loads local plugin directories via their index.ts entrypoint; each of
    # these directories holds its plugin in that file, no separate impl module.
    # Retry-hook fallback chain between the Go seats.
    "opencode/plugin/model-fallback" = liveLink "plugin/model-fallback";
    # Shell guard: no tracing near credential paths.
    "opencode/plugin/no-trace-guard" = liveLink "plugin/no-trace-guard";
    # Prompt guard: per-call caveman/delegation reminder plus output cap.
    "opencode/plugin/protocol-guard" = liveLink "plugin/protocol-guard";
  };

  # Storage janitor. Session history, logs and tool-output spill grow without
  # bound otherwise; the script prunes by age and count, then vacuums only when
  # enough pages are free to justify the rewrite. The script lives in the
  # scripts repo; this is only a thin wrapper, because pairing an out-of-store
  # symlink with executable = true makes home-manager try to copy a path that
  # never exists in the store.
  home.file = lib.optionalAttrs withJanitor {
    ".local/bin/opencode-prune".source = pkgs.writeShellScript "opencode-prune" ''
      exec ${scriptsDir}/opencode-prune.sh "$@"
    '';
  };

  systemd.user.services = lib.optionalAttrs withJanitor {
    opencode-prune = {
      Unit.Description = "Prune OpenCode session database, logs and tool output";
      Service = {
        Type = "oneshot";
        ExecStart = "${config.home.homeDirectory}/.local/bin/opencode-prune";
        UMask = "0077";
      };
    };
  };

  systemd.user.timers = lib.optionalAttrs withJanitor {
    opencode-prune = {
      Unit.Description = "Daily OpenCode storage prune";
      Timer = {
        OnCalendar = "*-*-* 04:15:00";
        Persistent = true;
        RandomizedDelaySec = 600;
      };
      Install.WantedBy = ["timers.target"];
    };
  };
}
