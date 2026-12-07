{
  osConfig,
  userConfig,
  pkgs,
  ...
}: {
  programs.ssh = {
    enable = true;

    enableDefaultConfig = false;

    settings = {
      "*" = {
        AddKeysToAgent = "yes";
        # Only offer the configured key, never every key the agent holds — stops
        # leaking unrelated public keys to each host probed.
        IdentitiesOnly = "yes";
        HashKnownHosts = "yes";
        PreferredAuthentications = "publickey,keyboard-interactive,password";
        ServerAliveInterval = 60;
        ServerAliveCountMax = 2;
        StrictHostKeyChecking = "accept-new";
        # Performance & security optimization
        Ciphers = "aes128-gcm@openssh.com,chacha20-poly1305@openssh.com,aes256-gcm@openssh.com";
        MACs = "hmac-sha2-256-etm@openssh.com,hmac-sha2-512-etm@openssh.com,umac-128-etm@openssh.com";
      };
      # ML-DSA-44 + Ed25519 hybrid first, plain ed25519 second, everywhere
      # except github. IdentityFile accumulates across every matching block
      # (IdentitiesOnly only restricts to files named in config), so both the
      # alias and the literal hostname are excluded: git reaches github.com
      # directly, which would otherwise match `*` and get the software keys.
      # Apple ssh 10.2 warns about the unknown type and moves on, and the Mac
      # gets a real PQ client from the Nix openssh in its system profile.
      "* !github !github.com !*.github.com !github.com." = {
        IdentityFile = ["~/.ssh/id_mldsa44_ed25519" "~/.ssh/id_ed25519"];
      };
      # Linux peers accept the ML-DSA type, so constrain the pubkey algorithm
      # instead of playing with the agent: an ssh-agent offers keys in insertion
      # order, and a classical key loaded earlier would otherwise authenticate
      # first. This makes ssh skip those offers. Escape hatch if the PQ key is
      # ever lost: `ssh -o PubkeyAcceptedAlgorithms=ssh-ed25519 <host>`.
      # mac/fancy stays out on purpose; Apple sshd cannot accept ML-DSA, so it
      # needs the ed25519 fallback.
      "ninja ninja.* plex plex.* snail snail.* 192.168.0.* 100.*" = {
        PubkeyAcceptedAlgorithms = "ssh-mldsa44-ed25519";
      };
      # GitHub over the FIDO2 security key on workstations. The private half
      # lives on the YubiKey, so a push costs one touch (PIN not required,
      # verify-required is deliberately not set). github.com does not accept
      # ML-DSA keys, so this is the only identity offered there. Both the alias
      # and the literal hostname are matched so `ssh github` and
      # `git@github.com:` behave alike. Headless servers (plex) have no sk key
      # and nobody present to touch one, so they fall back to the software
      # ed25519 key, same as the Mac.
      "github github.com ssh.github.com github.com." = {
        HostName = "github.com";
        User = "git";
        IdentityFile =
          if
            (osConfig.mySystem.desktop.enable or false)
            && !pkgs.stdenv.hostPlatform.isDarwin
          then ["~/.ssh/id_ed25519_sk"]
          else ["~/.ssh/id_ed25519"];
      };
      # Travel alias: `ssh ninja` / `mosh ninja` / git over SSH.
      # No HostName: Mac resolves via Tailscale MagicDNS on the road and via
      # LAN mDNS at home, both reach the same box without exposing IPs in
      # this repo. ForwardAgent lets ninja authenticate outward (e.g. git
      # push to GitHub) using the local SSH agent during the session.
      ninja = {
        User = userConfig.username;
        ForwardAgent = "yes";
      };
      # Mac alias, same rule: name only, no address. `fancy.local` resolves over
      # LAN mDNS, and the bare Tailscale name `fancy` works off the LAN through
      # MagicDNS with no entry here. Apple sshd cannot accept the ML-DSA type,
      # so this host offers ed25519 only instead of warning and falling back.
      Mac = {
        HostName = "fancy.local";
        User = userConfig.username;
        PubkeyAcceptedAlgorithms = "ssh-ed25519";
      };
    };
  };
}
