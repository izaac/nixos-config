# Core modules default off via mkEnableOption. This canonical list (kept in
# sync by core-modules-sync) plus core-profile-coverage force every profile
# to decide each module, so a forgotten one is an eval failure, not a silent
# missing feature. Add one here and in every profile; tailscale is hostManaged.
let
  all = [
    "adb"
    "audio"
    "bluetooth"
    "codecs"
    "home-manager"
    "known-hosts"
    "maintenance"
    "nix-ld"
    "performance"
    "printing"
    "sops"
    "sudo-readonly"
    "system"
    "tailscale"
    "theme"
    "usb-fixes"
    "usb-hang-watchdog"
    "user"
    "virtualization"
    "yubikey"
  ];
  # Decided per host, not in shared workstation/server profiles.
  hostManaged = ["tailscale"];
in {
  inherit all hostManaged;
  profileManaged = builtins.filter (name: !(builtins.elem name hostManaged)) all;
}
