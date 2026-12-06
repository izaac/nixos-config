{
  config,
  inputs,
  lib,
  userConfig,
  ...
}: let
  cfg = config.mySystem.core.sops;
in {
  options.mySystem.core.sops = {
    enable = lib.mkEnableOption "SOPS secrets management";
  };

  imports = [inputs.sops-nix.nixosModules.sops];

  config = lib.mkIf cfg.enable (let
    inherit (config.users.users.${userConfig.username}) home;
  in {
    sops = {
      defaultSopsFile = ../../secrets/common.yaml;
      defaultSopsFormat = "yaml";
      # Host post-quantum age identity for boot-time decryption. The sops CLI
      # finds the editor key natively via XDG_CONFIG_HOME, so no keyFile is
      # needed for editing. This file lives outside the Nix store, root-only,
      # on the neededForBoot root filesystem, provisioned out of band.
      age.keyFile = "/var/lib/sops-nix/key.txt";
      # Stop sops-nix auto-importing the ed25519 (age) and RSA (gnupg) host
      # keys. The retained classical &host_ninja recipient still decrypts these
      # files until the Phase 3 cutover; this only removes the auto-import path.
      age.sshKeyPaths = [];
      gnupg.sshKeyPaths = [];

      secrets = {
        sshHost = {
          owner = userConfig.username;
          mode = "0400";
        };
      };
    };

    # Lock the editor age key to 0600 / dir to 0700, and the host PQ identity
    # to root-only, every boot. `d` creates the sops-nix dir if missing; `z`
    # adjusts mode + ownership of an existing path without creating it, so we
    # don't overwrite the out-of-band provisioned key. Catches drift if
    # anything ever loosens the perms.
    systemd.tmpfiles.rules = [
      "z ${home}/.config/sops/age 0700 ${userConfig.username} users -"
      "z ${home}/.config/sops/age/keys.txt 0600 ${userConfig.username} users -"
      "d /var/lib/sops-nix 0700 root root -"
      "z /var/lib/sops-nix/key.txt 0600 root root -"
    ];
  });
}
