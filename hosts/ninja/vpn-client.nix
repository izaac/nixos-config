# OpenVPN client profile, kept outside git.
# The profile, CA and ta.key live in /etc/openvpn/client (root only), outside
# git and the Nix store. `sudo vpn-up` runs openvpn in the foreground and
# prompts on the terminal for user, password, then the OTP challenge.
# Ctrl-C drops the tunnel.
{pkgs, ...}: let
  dir = "/etc/openvpn/client";
  vpn-up = pkgs.writeShellApplication {
    name = "vpn-up";
    runtimeInputs = [pkgs.openvpn];
    text = ''
      if [ "$(id -u)" -ne 0 ]; then
        echo "run as root: sudo vpn-up" >&2
        exit 1
      fi
      exec openvpn --config ${dir}/config.ovpn --auth-retry interact
    '';
  };
in {
  environment.systemPackages = [vpn-up];
}
