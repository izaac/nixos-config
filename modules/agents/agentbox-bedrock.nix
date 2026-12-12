# agentbox-bedrock: host SigV4 signing proxy for the agentbox guest.
# The guest has no AWS credentials and must never get any: its
# local-bedrock provider is pointed at this proxy with dummy
# credentials (./agentbox-guest.nix), and this service re-signs every
# request with the host user's own credentials before forwarding it
# to Bedrock. The guest can reach it only from the agentbox segment
# (10.99.0.1:8765, nft accept in hosts/ninja/network.nix), and the
# proxy allowlists only Bedrock Converse/invoke POST paths.
#
# SSO refresh: the proxy runs as the normal user and loads fresh
# botocore credentials for every request from ~/.aws, so when the
# 12-hour SSO session expires, refresh it on the host with:
#   aws sso login --profile bedrock
# No restart is needed; the next guest request picks the new token
# up. Profile "bedrock" and region us-east-1 are fixed here.
#
# Start with converse-stream and converse (the paths the amazon-bedrock
# provider in OpenCode 2.4.5 uses); invoke is in the allowlist for
# completeness. Only the three approved model IDs from the shared
# local-bedrock config pass; every other model gets 403. Resource
# bounds: semaphore-capped concurrency and a per-minute POST cap in
# the proxy, plus TasksMax/MemoryMax/LimitNOFILE below. Request bodies
# and auth headers are never logged: exactly one sanitized completion
# line per request (verb, allowlisted path or "-", status, ms) goes
# to stderr/journald.
{
  config,
  pkgs,
  userConfig,
  siteConfig,
  ...
}: let
  inherit (userConfig) username;
  userHome = config.users.users.${username}.home;
  proxyPython = pkgs.python3.withPackages (ps: [ps.botocore]);
  proxyScript = pkgs.writeText "agentbox-bedrock-proxy.py" (
    builtins.readFile ./agentbox-bedrock-proxy.py
  );
  proxy = pkgs.writeShellApplication {
    name = "agentbox-bedrock-proxy";
    runtimeInputs = [proxyPython];
    text = ''
      exec python3 ${proxyScript} "$@"
    '';
  };
in {
  # Targeted exception to ProtectHome=read-only below: botocore
  # renews the SSO token and writes ~/.aws/sso/cache in the last
  # minutes before expiry, so that one directory must stay writable.
  # tmpfiles creates it 0700 owned by the host user if needed.
  systemd.tmpfiles.rules = [
    "d ${userHome}/.aws/sso/cache 0700 ${username} users - -"
  ];

  systemd.services.agentbox-bedrock = {
    description = "agentbox Bedrock SigV4 signing proxy";
    wantedBy = ["multi-user.target"];
    after = ["network-online.target"];
    wants = ["network-online.target"];
    serviceConfig = {
      # Normal user, so the service can read the host ~/.aws SSO cache
      # and picked-up refreshes need no sudo and no restart.
      User = username;
      Group = "users";
      Environment = [
        "HOME=${userHome}"
        "AWS_PROFILE=bedrock"
        "AWS_REGION=us-east-1"
        "AGENTBOX_BEDROCK_BIND=${siteConfig.agentboxHostAddress}"
        "AGENTBOX_BEDROCK_PORT=8765"
      ];
      ExecStart = "${proxy}/bin/agentbox-bedrock-proxy";
      # Bounds for the threaded proxy: at most 64 tasks (threads), half
      # a gigabyte of RAM, and 256 open files. The proxy itself also
      # semaphore-caps concurrent handlers (default 4).
      TasksMax = 64;
      MemoryMax = "512M";
      LimitNOFILE = 256;
      Restart = "on-failure";
      RestartSec = 5;
      PrivateTmp = true;
      NoNewPrivileges = true;
      # Credentials are read from HOME only; nothing else on the host
      # needs to be writable or visible beyond a read-only home.
      # The SSO cache is the one exception: botocore writes a renewed
      # token there shortly before expiry (see tmpfiles rule above).
      ProtectHome = "read-only";
      ReadWritePaths = ["${userHome}/.aws/sso/cache"];
      ProtectSystem = "strict";
    };
  };
}
