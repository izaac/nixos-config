# Stage 1 of the nixos-init rollout, ninja only.
#
# nixos-init replaces the bash activation script with a declarative boot path.
# It requires two prerequisites: an overlay-mounted /etc and a declarative
# user/group manager instead of the perl update-users-groups.pl script. Enable
# them here first and validate on metal before stage 2 flips the init system
# itself.
_: {
  # Enabled after the /.rw-etc migration was run on metal (see below). Keep the
  # migration block: it documents how to rebuild the upperdir if it ever goes
  # stale again. Cutover must always go through boot plus reboot, never switch.
  system.etc.overlay.enable = true;

  # Metal migration for the etc overlay. Do all of it before the first boot
  # that has system.etc.overlay.enable set.
  #
  # The overlay upperdir root is the root of /etc. /.rw-etc/upper is /etc, so
  # /etc/passwd belongs at /.rw-etc/upper/passwd. There is no etc/ level
  # beneath the upperdir.
  #
  # a. Wipe the stale overlay upper and work directories:
  #
  #      sudo rm -rf /.rw-etc/upper /.rw-etc/work
  #
  #    Then seed the new upper from the live /etc. Copy only non-symlink
  #    mutable files that Nix does not manage, preserving owner, group and
  #    mode. Run from the /etc root:
  #
  #      sudo install -d -m 0755 /.rw-etc/upper
  #      sudo rsync -a --no-links /etc/ /.rw-etc/upper/
  #
  #    --no-links skips the /nix/store symlinks; Nix regenerates those and they
  #    must not be copied. Prefer rsync because uutils cp has a --parents bug
  #    and this host runs uutils coreutils hiPrio.
  #
  #    Alternative, an explicit file list copied from /etc:
  #
  #      cd /etc && sudo cp -a passwd group shadow subuid subgid machine-id \
  #        /.rw-etc/upper/
  #      cd /etc && sudo cp -a ssh/ssh_host_* nixos/samba-creds \
  #        /.rw-etc/upper/
  #      cd /etc && sudo cp -a NetworkManager/system-connections \
  #        containers/networks kernel/entry-token /.rw-etc/upper/
  #
  #    WARNING: never use `cp -a --parents /etc/... /.rw-etc/upper/`. --parents
  #    keeps the leading etc/ and nests everything one level too deep, so
  #    /etc/passwd lands at /.rw-etc/upper/etc/passwd. The next activation then
  #    finds no shadow, machine-id or ssh host keys and silently regenerates
  #    them: locked passwords, a new machine-id, new ssh host keys. This broke
  #    a real boot once. The repair was copying /etc/etc/* back over /etc/*
  #    through the overlay view.
  #
  # b. Cut over with boot plus reboot, never switch:
  #
  #      nh os boot . --hostname ninja
  #      sudo reboot
  #
  #    nh os switch is unsafe here: it runs update-users-groups.pl against the
  #    underlying /etc before the etc activation mounts the overlay, so the
  #    users and groups get written to the wrong place. Only a boot into the
  #    new generation mounts the overlay before activation runs.
  #
  # c. After the first overlay boot, verify:
  #
  #      mount | grep /etc          # an overlay mount on /etc is present
  #      diff /etc/passwd /.rw-etc/upper/passwd
  #      diff /etc/shadow /.rw-etc/upper/shadow
  #      cat /etc/machine-id        # matches the value from before the boot
  #      ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
  #                                 # fingerprint unchanged from before boot
  #      nmcli connection show      # NetworkManager connections still load
  #      sudo test -r /etc/nixos/samba-creds && echo ok
  #
  #    Passwd and shadow must match the seeded copies, machine-id and the ssh
  #    host key fingerprint must be the pre-boot values, and the network
  #    connections and samba credentials must still work.

  # BLOCKED: systemd.sysusers cannot manage normal users on 26.11. Enabling it
  # fails eval with "izaac is a normal user. systemd-sysusers doesn't create
  # normal users, only system users", independent of users.mutableUsers. The
  # compatible manager is userborn (handles normal users and mutable users);
  # enabling it is a one-line swap, but it changes user management behaviour,
  # so it needs an explicit decision.
  #
  # When userborn is enabled, sops-nix automatically switches to systemd
  # activation instead of the old activation script, so no extra work is
  # needed for secrets.
  # systemd.sysusers.enable = true;
  # services.userborn.enable = true;

  # Stage 2, enable only after stage 1 is validated on metal:
  # system.nixos-init.enable = true;
}
