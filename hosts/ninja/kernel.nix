# Kernel for ninja (9950X3D, Zen 5).
#
# TRIAL: stock nixpkgs `linux_testing`, prebuilt, so the cache covers it and no
# kernel compiles locally. It replaces a custom `linux_latest` override
# (-march=native, HZ=1000, RCU/LRU knobs) that had no cache hit and rebuilt
# ~20-35 min on every kernel bump. Previous version: git history, commit ec593cb.
#
# Rollback if the RC misbehaves after reboot (also prebuilt, xanmod 7.3.5):
#   boot.kernelPackages = lib.mkForce pkgs.linuxPackages_xanmod_latest;
{
  lib,
  pkgs,
  ...
}: {
  boot.kernelPackages = lib.mkForce pkgs.linuxKernel.packages.linux_testing;

  # nixpkgs keeps PREEMPT_DYNAMIC enabled, so full preemption is a boot flag.
  boot.kernelParams = ["preempt=full"];
}
