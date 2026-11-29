# Take envfs from nixos-unstable.
#
# 26.05 ships envfs 1.1.0, whose `serve_fs()` daemonises before the FUSE mount
# lands in mountinfo, so systemd's usr-bin.mount reports "Mount process finished,
# but there is no mount" / result 'protocol' on every boot and only then flips to
# active (Mic92/envfs#206, fixed in 1.2.0 by PR #212, a fork + pipe handshake).
# Unstable 1.3.0 has the fix and its build is in cache.nixos.org.
#
# Drop this overlay once 26.05 ships envfs >= 1.2.0.
inputs: final: _prev: {
  envfs = inputs.nixpkgs-unstable.legacyPackages.${final.stdenv.hostPlatform.system}.envfs;
}
