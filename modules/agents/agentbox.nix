# agentbox: microvm.nix guest declared from the ninja host.
# The guest config lives in ./agentbox-guest.nix and is pulled in via
# extraModules; setting config (even empty) is what makes this a
# fully declarative VM that the host builds alongside itself.
# The host module already includes the microvm module in the guest eval,
# so extraModules only carries our own guest config.
#
# The guest never shares the live host trees. agentbox-stage rsyncs each
# repo in siteConfig.agentboxRepos into a sanitized snapshot under
# /var/lib/agentbox-stage/<name> first, and the guest mounts only those
# snapshots read-only. readOnly on a live tree would block writes but
# not reads, and the guest agent uid is 1000, the same as the host user,
# so any secret file in a live tree (for example a .env file) would be
# readable from inside the guest.
#
# Writes back go through the drop instead: the guest mounts only
# the pending inbox (/var/lib/agentbox-drop/pending) read-write at
# /mnt/drop and agentbox-diff leaves a patch request dir there.
# Lock, applied and rejected archives, failure reasons and the
# reviewed request snapshot live host-only under
# /var/lib/agentbox-push/, which the guest cannot reach at all.
# agentbox-apply show prints a combined request digest, check
# (given that exact digest) snapshots the inbox request once into
# host-only reviewed/<id>/ storage, and apply reads only that
# reviewed copy, never the inbox again, so a guest swap of the
# patch or meta.json after check cannot reach a live tree. The
# guest never writes a live tree, and no GitHub credential is
# needed for the apply step.
{
  config,
  inputs,
  lib,
  pkgs,
  userConfig,
  siteConfig,
  ...
}: let
  inherit (userConfig) username;
  # The host user's home; a site path that is not absolute is relative to it.
  userHome = config.users.users.${username}.home;
  resolveHome = path:
    if lib.hasPrefix "/" path
    then path
    else "${userHome}/${path}";
  repoSource = repo: resolveHome repo.source;
  opencodePort = toString siteConfig.agentboxOpencodePort;
  stageRoot = "/var/lib/agentbox-stage";
  # Files dropped from every snapshot. Patterns without a slash match at
  # any depth, so a stray .env in a subdirectory is dropped too.
  excludes = [
    ".env"
    ".env.*"
    ".envrc"
    "settings.local.json"
    "*.pem"
    "*.key"
    "*.p12"
    "*.pfx"
    "id_rsa*"
    "id_ed25519*"
    # Common credential files and dirs, name-only so the guest diff and the
    # apply validator match them too. Kept narrow where a broad glob would
    # drop tracked sources (kubeconfig-list.po.ts, credentials.vue, secrets.md).
    ".npmrc"
    ".netrc"
    ".pgpass"
    ".pypirc"
    ".git-credentials"
    ".vault-token"
    "id_ecdsa*"
    "id_dsa*"
    "*.kdbx"
    "*.jks"
    "*.keystore"
    "*.tfvars"
    "*.tfstate"
    "*.tfstate.*"
    "*.token"
    "*.kubeconfig"
    "kubeconfig"
    "kubeconfig.yaml"
    "kubeconfig.yml"
    "credentials"
    "credentials.json"
    "credentials.yaml"
    "credentials.yml"
    "secrets.json"
    "secrets.yaml"
    "secrets.yml"
    "secrets.env"
    ".kube/"
    ".docker/"
    ".terraform/"
    ".ssh/"
    ".gnupg/"
    ".git/"
    ".direnv/"
    ".devenv/"
    ".aws/"
    "node_modules/"
    ".auth/"
    "test-results/"
    "playwright-report/"
    "result"
    "result-*"
  ];
  excludeFile = pkgs.writeText "agentbox-stage-excludes" (
    lib.concatStringsSep "\n" excludes + "\n"
  );
  # Repo entries for the agentbox-stage loop in
  # ./scripts/agentbox-stage.sh, as shell-quoted name=source pairs
  # generated from the single source of truth in lib/site.nix.
  # The notes (agentboxNotesDir, if set) use the same loop under the
  # stage name basic-memory-notes.
  notesStageName = "basic-memory-notes";
  notesDir = siteConfig.agentboxNotesDir or null;
  notesEntries = lib.optional (notesDir != null) {
    name = notesStageName;
    source = notesDir;
  };
  repoStages =
    lib.concatMapStringsSep " " (
      repo: lib.escapeShellArg "${repo.name}=${repoSource repo}"
    )
    (siteConfig.agentboxRepos ++ notesEntries);
  # Widen the vsock notify socket after the VM starts. The runner creates
  # it 0700 microvm:kvm, so the host user cannot connect even with the kvm group.
  vsockPerm = pkgs.writeShellApplication {
    name = "agentbox-vsock-perm";
    runtimeInputs = [pkgs.coreutils];
    # Body lives in ./scripts/agentbox-vsock-perm.sh (no shebang; this
    # wrapper adds it).
    text = builtins.readFile ./scripts/agentbox-vsock-perm.sh;
  };
  # Repo name to live source path, baked into agentbox-apply as case
  # arms generated from the single source of truth in lib/site.nix.
  repoCases =
    lib.concatMapStrings (repo: ''
      ${repo.name}) printf %s ${lib.escapeShellArg (repoSource repo)} ;;
    '')
    siteConfig.agentboxRepos;
  # The one exclude policy, shared by the staging rsync above, the
  # guest agentbox-diff (passed via specialArgs below), and the
  # agentbox-apply path validation. Patterns are baked into the
  # apply script as a python list literal.
  validatorPats =
    lib.concatMapStringsSep ", " (
      pat: builtins.toJSON (lib.removeSuffix "/" pat)
    )
    excludes;
  # Inbox caps, mirrored in the guest agentbox-diff (./agentbox-guest.nix):
  # a request whose meta.json + changes.patch exceed 10 MiB is refused,
  # and check/show refuse while more than 20 pending request dirs
  # exist (list and reject stay available to clean the inbox; apply
  # reads only the reviewed copy and does not consult this cap).
  maxRequestBytes = 10 * 1024 * 1024;
  maxPendingRequests = 20;
  # Public half of the persistent guest host key. The private half is
  # placed by hand at /var/lib/agentbox-secrets/guest_host_ed25519
  # (mode 0400) and shared read-only to the guest at /mnt/secrets; it
  # never enters the store. Rotate by generating a new keypair,
  # replacing the private file, updating this key and rebuilding the
  # host, then restarting the VM.
  guestHostPub = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHKhqhijrZ2X+WSlMSurDThjk4TyXc9romBTQhJZXxcG agentbox-guest";
  # Apply one guest patch request at a time from the host side, for
  # the host user or the host agent, never blindly and never all
  # pending at once. The flow is list, show, check --sha256, then
  # apply or reject one explicit id. show prints request_sha256
  # over meta.json then changes.patch (length-prefixed, see
  # request_sha256 below). check requires that exact digest,
  # refuses and clears any previous reviewed copy on mismatch,
  # and on success after validation stores a host-only copy of
  # both files under reviewed/<id>/. apply requires that copy,
  # re-verifies its digest, and applies only those bytes; it
  # never reads the inbox, so a patch or meta.repo swapped in
  # after check cannot apply until show and check run again with
  # the new digest. Between show and check the host side may edit
  # pending/<id>/changes.patch or meta.json (or the target files,
  # which apply re-validates); after check only target-file edits
  # matter. Applying touches the working tree
  # only: no index, no commit, no push, so the result gets reviewed
  # and committed by hand. AGENTBOX_* overrides exist for offline
  # tests against a temp repo and are harmless here because the
  # person running the script controls the environment and the
  # script never runs privileged.
  agentboxApply = pkgs.writeShellApplication {
    name = "agentbox-apply";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
      pkgs.python3
      pkgs.util-linux
    ];
    # Body lives in ./scripts/agentbox-apply.sh (no shebang; this
    # wrapper adds it). replaceVars (the successor of the removed
    # substituteAll, same @name@ syntax) substitutes the Nix-computed
    # values; the .sh file is a template and is not runnable as-is.
    text = builtins.readFile (pkgs.replaceVars ./scripts/agentbox-apply.sh {
      inherit repoCases validatorPats;
      maxRequestBytes = toString maxRequestBytes;
      maxPendingRequests = toString maxPendingRequests;
    });
  };
  # ssh into the guest over vsock, equivalent to the pinned
  # `microvm -s agentbox` (pkgs/microvm-command.nix, ssh case) for
  # cloud-hypervisor: ssh vsock-mux//var/lib/microvms/agentbox/notify.vsock.
  # That command hardcodes -o StrictHostKeyChecking=no,
  # -o UserKnownHostsFile=/dev/null and a default -l root, and its
  # command-line options override ~/.ssh/config, so a Host block cannot
  # pin host checking or the user for it. This wrapper keeps the same
  # target but pins checking to the guest host key in
  # /etc/ssh/agentbox_known_hosts (below) and logs in as agent. Extra
  # arguments are passed through as the remote command.
  agentboxSsh = pkgs.writeShellApplication {
    name = "agentbox-ssh";
    runtimeInputs = [pkgs.openssh];
    text = ''
      notify_socket=/var/lib/microvms/agentbox/notify.vsock
      if [[ ! -S "$notify_socket" ]]; then
        printf "agentbox-ssh: %s not present; is microvm@agentbox running?\n" "$notify_socket" >&2
        exit 1
      fi
      exec ssh -l agent \
        -o StrictHostKeyChecking=yes \
        -o UserKnownHostsFile=/etc/ssh/agentbox_known_hosts \
        -o GlobalKnownHostsFile=/dev/null \
        -o HostKeyAlias=agentbox \
        -o IdentitiesOnly=yes \
        -i ${userHome}/.ssh/id_ed25519 \
        "vsock-mux/$notify_socket" \
        "$@"
    '';
  };
  # Forward the guest's loopback-only opencode server
  # (agentbox-opencode-serve in ./agentbox-guest.nix) to host loopback
  # over the same pinned vsock ssh as agentbox-ssh. -N runs no remote
  # command, and ExitOnForwardFailure makes a busy host port fail fast
  # instead of leaving an ssh session with no tunnel. The host port is
  # restricted to the host user's uid by the agentbox-fw output-guard
  # chain (hosts/ninja/network.nix). Extra arguments go to ssh.
  agentboxServe = pkgs.writeShellApplication {
    name = "agentbox-serve";
    # Body lives in ./scripts/agentbox-serve.sh (no shebang; this
    # wrapper adds it). @agentboxSsh@ is the agentbox-ssh wrapper path
    # and @opencodePort@ the guest server port.
    text = builtins.readFile (pkgs.replaceVars ./scripts/agentbox-serve.sh {
      agentboxSsh = "${agentboxSsh}";
      inherit opencodePort;
    });
  };
  # Client for the guest headless server: same tunnel target, plus the
  # stable server password from the secrets share. Run agentbox-serve in
  # another terminal first.
  agentboxOpencode = pkgs.writeShellApplication {
    name = "agentbox-opencode";
    # Body lives in ./scripts/agentbox-opencode.sh (no shebang; this
    # wrapper adds it). @opencode@ is the opencode package path and
    # @opencodePort@ the guest server port.
    text = builtins.readFile (pkgs.replaceVars ./scripts/agentbox-opencode.sh {
      inherit opencodePort;
      opencode = "${pkgs.opencode}";
    });
  };
  # Interactive entry point that prefers the box. Decides once at launch:
  # VM unit active, agentbox-ssh true, guest server active, tunnel up
  # (started and torn down by the wrapper if absent), then runs
  # agentbox-opencode. Otherwise warns loudly and runs plain host
  # opencode, or exits 1 when AGENTBOX_REQUIRE=1. It never shadows the
  # real opencode binary; alias that yourself if wanted. Same kvm group
  # requirement as agentbox-ssh.
  opencodeSafe = pkgs.writeShellApplication {
    name = "opencode-safe";
    runtimeInputs = [pkgs.coreutils];
    # Body lives in ./scripts/agentbox-or-host.sh (no shebang; this
    # wrapper adds it). The placeholders are the sibling wrapper paths,
    # systemd for systemctl, the real opencode and the guest server port.
    text = builtins.readFile (pkgs.replaceVars ./scripts/agentbox-or-host.sh {
      inherit opencodePort agentboxSsh agentboxServe agentboxOpencode;
      systemd = "${pkgs.systemd}";
      opencode = "${pkgs.opencode}";
    });
  };
in {
  imports = [inputs.microvm.nixosModules.host];

  environment.systemPackages = [agentboxApply agentboxSsh agentboxServe agentboxOpencode opencodeSafe];

  # Pin the host user's uid. virtiofs passthrough already relies on it
  # matching the guest agent (uid 1000), and the agentbox-fw
  # output-guard rule for the opencode tunnel port needs a concrete
  # uid at eval time (the default leaves uid null, auto-allocated).
  users.users.${username}.uid = 1000;

  # Pinned public half of the persistent guest host key, for
  # agentbox-ssh only (HostKeyAlias=agentbox there). The private half
  # stays in /var/lib/agentbox-secrets (see the secrets note below).
  environment.etc."ssh/agentbox_known_hosts".text = "agentbox ${guestHostPub}\n";

  microvm.vms.agentbox = {
    config = {};
    # Start the guest with the graphical session target (after greetd
    # shows the login screen), not at bare multi-user boot, so the
    # desktop comes up first. Not using microvm autostart, which pins
    # the VM to multi-user.target; see the wantedBy on the
    # microvm@agentbox unit below. Cost: the guest holds its configured
    # 8 GiB / 6 vcpu even when idle. Manual start still works with
    # `systemctl start microvm@agentbox.service`.
    autostart = false;
    extraModules = [
      ./agentbox-guest.nix
    ];
    # Pass the user keys so the guest authorized key has a single source
    # of truth (lib/user.nix) instead of a literal copy. siteConfig carries
    # the guest address and MAC from the same single source (lib/site.nix).
    specialArgs = {
      inherit (userConfig) sshKeys;
      inherit siteConfig;
      agentboxExcludes = excludes;
    };
  };

  # Stage directories owned by the normal user, so the snapshots match
  # the guest agent uid (1000) over virtiofs passthrough.
  # /var/lib/agentbox-secrets/gh_pat holds the fine-grained GitHub PAT
  # (Issues: Read-only, Metadata: Read-only, named repos, 90-day
  # expiry) that the guest agentbox-gh service reads over a
  # read-only virtiofs share, so the token never enters the Nix store.
  # The expiry date is not stored in the repo (it drifts); check it in
  # GitHub settings and mint the next PAT 30 days before it lapses.
  # The user places it at
  # /var/lib/agentbox-secrets/gh_pat (mode 0400, owned by the user):
  #   install -m 0400 /dev/stdin /var/lib/agentbox-secrets/gh_pat
  # The file must be owned by uid 1000 (the host user): virtiofs
  # passthrough maps owners by uid, so a file owned by any other uid
  # with mode 0400 would be unreadable by the guest agent (also uid
  # 1000). Every uid-1000 process on the host can read it too, not only
  # the guest: same trust domain as the token owner, accepted.
  # The guest holds a read-only Issues credential by design, in two
  # plaintext copies: /mnt/secrets/gh_pat and
  # /home/agent/.config/gh/hosts.yml (0600). Never put AWS keys here:
  # they go through the allowlist-only forced-command broker in
  # ./agentbox-aws.nix, not a guest-readable file. Only the broker ssh
  # private key (aws_broker_ed25519, placed by hand mode 0400) also
  # lives here; its public half is pinned to that forced command.
  # The persistent guest SSH host key (guest_host_ed25519, also placed
  # by hand mode 0400) lives here too; its public half is pinned in
  # /etc/ssh/agentbox_known_hosts above for agentbox-ssh, and guest
  # sshd reads the private half from /mnt/secrets (./agentbox-guest.nix).
  # Do not point sops at this path: sops-nix exposes secrets as a
  # symlink into /run/secrets.d (root:keys 0750), which uid 1000 cannot
  # read. Rotate the PAT by replacing the file on the host, then either
  # restart the VM from the host (systemctl restart microvm@agentbox)
  # or, as agent in the guest (no sudo there, so agentbox-gh cannot be
  # restarted by hand), run:
  #   gh auth login --hostname github.com --git-protocol https --with-token < /mnt/secrets/gh_pat
  # No rebuild is needed for a PAT rotation.
  # Optional guest opencode provider keys live in the same secrets
  # dir as /var/lib/agentbox-secrets/opencode_env (mode 0400, owned
  # by the host user): KEY=VALUE lines the guest opencode wrapper sources
  # from /mnt/secrets/opencode_env when readable. The file is
  # placed by hand, never created by Nix, and no key enters the
  # store. See opencodeWrapper in ./agentbox-guest.nix.
  # Patch inbox between guest and host. Only pending/ is shared with
  # the guest (source in agentbox-guest.nix), group users plus mode
  # 0770 lets the guest agent (uid 1000, group users) write request
  # dirs there. Everything else (lock, applied, rejected, results,
  # snapshots) lives under /var/lib/agentbox-push/, mode 0700 and
  # never shared, so the guest cannot forge archives, hold the lock,
  # or plant symlinks where the host writes reasons. See
  # agentboxApply above.
  systemd.tmpfiles.rules =
    [
      "d ${stageRoot} 0755 ${username} users - -"
      "d /var/lib/agentbox-secrets 0700 ${username} users - -"
      "d /var/lib/agentbox-drop 0770 ${username} users - -"
      "d /var/lib/agentbox-drop/pending 0770 ${username} users - -"
      "d /var/lib/agentbox-push 0700 ${username} users - -"
      "d /var/lib/agentbox-push/applied 0700 ${username} users - -"
      "d /var/lib/agentbox-push/rejected 0700 ${username} users - -"
      "d /var/lib/agentbox-push/results 0700 ${username} users - -"
      "d /var/lib/agentbox-push/reviewed 0700 ${username} users - -"
    ]
    ++ (
      map (entry: "d ${stageRoot}/${entry.name} 0755 ${username} users - -")
      (siteConfig.agentboxRepos ++ notesEntries)
    );

  # Refresh every snapshot from the live trees. Manual refresh after
  # editing a repo:
  #   systemctl restart agentbox-stage
  # The VM service is microvm@agentbox.service (verified by evaluating
  # systemd.services keys on ninja). agentbox-stage runs before it, and
  # before microvm-virtiofsd@agentbox.service because that unit is the
  # one that actually exposes the share directories to the guest.
  systemd.services.agentbox-stage = {
    description = "Stage sanitized repo snapshots for the agentbox VM";
    before = [
      "microvm@agentbox.service"
      "microvm-virtiofsd@agentbox.service"
    ];
    after = ["systemd-tmpfiles-setup.service"];
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      Type = "oneshot";
      # Run as the normal user: it can read its own trees and write the
      # stage dirs tmpfiles created for it, so staged files are owned by
      # that user with no root ownership preservation to reason about.
      User = username;
    };
    # --delete-excluded alongside --delete, so a file that a later edit
    # to the exclude list newly drops cannot linger in an old snapshot.
    # --safe-links drops out-of-tree absolute symlinks (for example
    # dashboard-e2e-pw/muster -> <home>/repos/muster) from the
    # snapshot, so the guest diff never rejects them as absolute.
    # Body lives in ./scripts/agentbox-stage.sh; @repoStages@ is the
    # shell-quoted name=source list defined above.
    script = builtins.readFile (pkgs.replaceVars ./scripts/agentbox-stage.sh {
      inherit repoStages stageRoot;
      excludeFile = "${excludeFile}";
      rsync = "${pkgs.rsync}";
      git = "${pkgs.git}";
    });
  };

  # Pull the staging service in when the VM is started by hand, and
  # complete it before the VM (and its virtiofsd) can start.
  systemd.services."microvm@agentbox" = {
    wants = ["agentbox-stage.service"];
    after = ["agentbox-stage.service" "greetd.service" "display-manager.service"];
    wantedBy = ["graphical.target"];
    # The notify socket is created 0700 microvm:kvm, so even a kvm-group
    # user cannot open it. The runner owns it; widen it to group rw.
    serviceConfig.ExecStartPost = ["${vsockPerm}/bin/agentbox-vsock-perm"];
  };

  # Stable password for the guest headless opencode server (see
  # opencodeServe in ./agentbox-guest.nix). Without it the server
  # generates a random password per boot and prints it to the journal.
  # The file is host-user 0400 and shared read-only into the guest.
  systemd.services.agentbox-server-password = {
    description = "Ensure the agentbox opencode server password exists";
    wantedBy = ["multi-user.target"];
    before = ["microvm@agentbox.service"];
    serviceConfig = {
      Type = "oneshot";
      User = username;
      Group = "users";
    };
    # Body lives in ./scripts/agentbox-server-password.sh;
    # @openssl@ is substituted below.
    script = builtins.readFile (pkgs.replaceVars ./scripts/agentbox-server-password.sh {
      openssl = "${pkgs.openssl}";
    });
  };
}
