{
  config,
  pkgs,
  lib,
  userConfig,
  ...
}: let
  cfg = config.mySystem.core.user;
in {
  options.mySystem.core.user = {
    enable = lib.mkEnableOption "User account and groups configuration";
  };

  config = lib.mkIf cfg.enable {
    # User Account
    users.users.${userConfig.username} = {
      isNormalUser = true;
      description = userConfig.name;
      # kvm: connect to the microvm notify socket
      # (/var/lib/microvms/agentbox/notify.vsock, owned microvm:kvm 0660);
      # /dev/kvm itself is 0666.
      extraGroups = ["wheel" "input" "video" "render" "dialout" "audio" "networkmanager" "gamemode" "uinput" "podman" "kvm"];
      shell = pkgs.zsh;
      linger = true;
    };

    # Enable Zsh system-wide (required for default shell)
    programs.zsh.enable = true;
    programs.bash.enable = true;

    # sudo-rs is enabled via core/system.nix (mkForce).
    # Configure it here for user-facing settings.
    security.sudo-rs = {
      wheelNeedsPassword = lib.mkDefault true;
      extraConfig = ''
        Defaults editor=${pkgs.neovim}/bin/nvim
      '';
    };
  };
}
