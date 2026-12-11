# Kernel for ninja (9950X3D, Zen 5).
#
# Stock `linux_latest` (7.3.8), prebuilt from the cache. Replaces Xanmod
# latest after boot-time sysctl and CPU EPP write errors. Earlier history:
# `linux_testing` (7.4.0-rc5), which hung the B580 GPU in Stellar Blade, and
# before that a custom `linux_latest` override (-march=native, HZ=1000,
# RCU/LRU knobs) with no cache hit. See git history, commit ec593cb.
#
# Rollback if the stock kernel misbehaves (all prebuilt):
#   boot.kernelPackages = lib.mkForce pkgs.linuxKernel.packages.linux_testing;
#   boot.kernelPackages = lib.mkForce pkgs.linuxPackages_xanmod_latest;
{
  lib,
  pkgs,
  ...
}: {
  boot.kernelPackages = lib.mkForce pkgs.linuxPackages_latest;

  # nixpkgs keeps PREEMPT_DYNAMIC enabled, so full preemption is a boot flag.
  boot.kernelParams = ["preempt=full"];
}
