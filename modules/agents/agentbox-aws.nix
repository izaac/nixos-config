# agentbox-aws: host-side forced-command broker for the agentbox guest.
# The guest runs an ssh-only "aws" wrapper (see ./agentbox-guest.nix) that
# carries no AWS credential. This module reuses ninja's main sshd
# (hosts/ninja/ssh.nix): the agentbox-aws account has one key, pinned
# with restrict, from the guest address only, and a forced command.
# sshd runs the broker as agentbox-aws with the client's command in
# SSH_ORIGINAL_COMMAND; the broker allowlists the verb and flags, then
# runs the real aws CLI on the host with credentials read here. AWS
# secret material never enters the guest or the Nix store. Because
# awscli2 expands file://, fileb://, http:// and https:// parameter
# values, the broker rejects all four schemes, case-insensitively, in
# every argument before flag parsing.
#
# Audit: one sanitized line per call (verb, arg count, start/stop
# instance ids, rc, ms, or REJECT reason) goes to stderr, which under
# sshd returns to the guest, and also to syslog (LOG_DAEMON, ident
# agentbox-aws-broker), which journald stores as the durable copy.
# Records never contain credentials or aws output.
#
# Credentials are provisioned by hand with sudo, never by this module:
#   sudo install -d -m 0710 -o root -g agentbox-aws /var/lib/agentbox-aws
#   sudo install -m 0400 -o agentbox-aws -g agentbox-aws \
#     /dev/stdin /var/lib/agentbox-aws/credentials
# with lines of the form KEY=VALUE for the standard AWS access key id
# and secret access key variables, plus optionally the session token
# (temporary credentials) and AWS_DEFAULT_REGION.
# The tmpfiles rule below creates the directory on activation too, but
# deliberately does not create or populate the file. Rotate by
# replacing the file; no rebuild is needed.
#
# The guest ssh private key for this broker lives host-side, outside
# the store, at /var/lib/agentbox-secrets/aws_broker_ed25519 (0400,
# owned by the host user) and is shared read-only with the guest at
# /mnt/secrets/aws_broker_ed25519, the same share that carries gh_pat.
# That key by itself only reaches the forced command below, from the
# guest address, with the flags allowlisted here. Only the public key
# is embedded in this module. It is the OpenSSH hybrid type
# ssh-mldsa44-ed25519, generated with the pinned openssh 10.6p2
# ssh-keygen -t mldsa44-ed25519. The file name stays
# aws_broker_ed25519 for the existing guest wrapper path.
{
  pkgs,
  siteConfig,
  ...
}: let
  # Body lives in ./scripts/agentbox-aws-broker.py; @awsBin@ is the
  # real aws binary path. The shell wrapper only execs python3 on
  # that file, so no credential or command handling stays in Nix.
  brokerPy = pkgs.writeText "agentbox-aws-broker.py" (
    builtins.readFile (pkgs.replaceVars ./scripts/agentbox-aws-broker.py {
      awsBin = "${pkgs.awscli2}/bin/aws";
    })
  );
  broker = pkgs.writeShellApplication {
    name = "agentbox-aws-broker";
    runtimeInputs = [
      pkgs.python3
      pkgs.awscli2
      pkgs.coreutils
    ];
    text = ''
      exec python3 ${brokerPy}
    '';
  };
in {
  # System account that sshd runs the forced command as. No home shell
  # access beyond the forced command: the single authorized key carries
  # restrict plus the command option, so there is no interactive login.
  users.users.agentbox-aws = {
    isSystemUser = true;
    group = "agentbox-aws";
    home = "/var/lib/agentbox-aws-broker";
    shell = pkgs.bash;
    openssh.authorizedKeys.keys = [
      ''restrict,from="${siteConfig.agentboxGuestAddress}",command="${broker}/bin/agentbox-aws-broker" ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAM3FUPGOXZGCI0eUxCeuUw9uJzV4S8X3f2rRR675Bfd2wlg/Q/XzJPBw2P4TRInwlYhe9nAzmYMAQ54IN3IYfAewaGRPRIe0PQT/zVb/SfKrOUacpBUeFfv8zuedqm8cQdtd/SQShKvl/RIdlzNiski59twulhmb3snmuajnkEEFkst6afbjO7RzGxTZ3wc8FPAHASsUiNGZe+NeGMHXiQxes1p0Cdjcrb8cV5hQnBZbBRfs/mtHaHELKR0gGiWxFlr4oQpGkQ2NzXSnneufz6T8vwZHCCpD9gNxrCV7KRlhmXh5Xf/qXArEY6uWS+Diap0RekbAhe48lIe3MLjJLT+ZCI7pE2sv4dOIUF1f1/Mjt1y06fTY7LgU39bKUQ4bXnBDgKT24eBHwHFzUdb7s06CaN9XbVqFVuxcQW7WVJ5F91LdJfysF+aPEV/nhLeQl6HT9i+C2sr1modLmMFIul59k8XBKkH7BohdGC2nOnXyDBAiubkw/b73NXuii6cCjKjnyMaVSVxJqNSBNytF1Y7Hnl68T9kDnKeOhwDuVVu5EFADM+7Iq38i4/+asnsCSP/TLP3GIFx8Ci8RyAUPYpd4tWCwcbdWWVHKJnswLRZSv7sacmNuGtNYquPVoVqfg02Pedfvrj0ix3QyRumhKYi8fODzXHdH/sJtm8cn+mZ1TyKBWk3ckutsPWFaoWQRzGgXZp+JNhlFaufZv+/EKr1tQu1mzWvwDJVbf/D0lCl9uYjluTT2jcrJcwatioynNyd+D9Nugkvoe8oAKdsNqEuhb87RcWdDRZvZ9idc5SWlwvIg93AXLObmqWXKa/LO6V/8G5jenHuy+PYD35GxxXnPSeel7H7AUiEdUIFigvQglAophEyy54gXXyfhtDru37qKCjQNXReqBrklIEmxG+PFUZQlR2AmU/mbIVi7UYYPd/ObuFHXUjLv0SABxirg1dQkCN1OmaKSNazwfnNtBF6oLy93q4O+kvUGoWi4ZXw9GZ8/2YePpnOuNqT7CB8k93WE6mlEKjBhcfbHYcncgYQdsTtZzIXqwKPfJ+RZIPELc2VXoyQ3BKQZQUe1pmzlKa5fVvs4edZ6rBEeykcZxDBYw/62ZjRVcmVhpHQB2O30570nd05wYgbmUxoTzF1fJ3+UE/mvCoWxB+6w8WWvrV+4u/XloDOUAVQfz1gcTh0BZ5sHIcc4i/E2Ire6c04mdLLoGltc/Qprymsq7vh+7+HLDAwhsFV6jIg4SxAgcNvFhj24ZV4IrJljbLdvd5cofXfCsAWegMyStrNUYADsck+4zqlEQXAZqgJeMfhf1B0arbQFw50NldWSkkdVT5XYzqimku0JPZGRb7xpJA32bWmD+v7OPh/wHRI7ndQy7yPxTZ2rxyQZH8CRFkVEF5NCFmhQ4m4kg/79GmWkJpvbARFwcc2nzJaL7p037fo1sIofyx/TUVLGknajj5dM+zhN4X7Tfth2Qfi/WmEbZNnBXoO7P/d5t4F43iszGCrRFLv9oAXz1hle+ErZplzW1CVCZhq+NahFHIB/r+f/wmWKnBVsEvpVm0jjhHpGxsdEI5OPB3wheYSL2Vm7jyzfGigmiL5YnSzI3Wx0md7kcLC6Aar/4A7lRlHLrOoorS6n+zNvzEsG5ZRCWxjt4cCIyGIrZzbPLDGPis1l8TAHNOG+aJhbeQDONypFXnve67OuT9tY/IOSUFphbx1+b9pVMipTKY+gvtDdlZ5kNp4WLqGjiAIDGINFAuVqMKgKSIOHLV3eSAhq/O4mfcFTuAerZMYQd agentbox-aws''
    ];
  };
  users.groups.agentbox-aws = {};

  # /var/lib/agentbox-aws holds only the hand-provisioned credentials
  # file (0400, owned by agentbox-aws). The directory itself is root
  # owned with traverse-only access for the broker group (0710): root
  # creates and replaces the file with sudo, the broker can reach the
  # known file name but cannot list or write the directory. A 0700
  # root-owned directory would lock the broker out of its own file.
  systemd.tmpfiles.rules = [
    "d /var/lib/agentbox-aws 0710 root agentbox-aws - -"
    "d /var/lib/agentbox-aws-broker 0750 agentbox-aws agentbox-aws - -"
  ];
}
