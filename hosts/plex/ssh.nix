{userConfig, ...}: {
  # Key-only sshd, matching ninja. core/system.nix defaults openssh off
  # (mkDefault), so a plain enable here wins without mkForce.
  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      X11Forwarding = false;
      MaxAuthTries = 3;
      LoginGraceTime = "30s";
    };
  };

  users.users.${userConfig.username}.openssh.authorizedKeys.keys = [
    userConfig.sshKeys.ninja
    userConfig.sshKeys.ninjaPQ
    userConfig.sshKeys.mac
    userConfig.sshKeys.macPQ
    userConfig.sshKeys.snail
    userConfig.sshKeys.snailPQ
  ];
}
