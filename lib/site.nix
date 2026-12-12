# Site-wide constants shared by every host on the LAN. Unlike per-host
# settings (hostname, network interface, disko layout) which live under
# hosts/, these describe the network the machines plug into.
{
  # LAN subnet, advertised by the Tailscale subnet router.
  subnet = "192.168.0.0/24";

  # Canon LBP113/LBP913 network laser printer on LAN.
  # Fixed IP avoids mDNS (.local) resolution failures with systemd-resolved.
  printerAddress = "192.168.0.168";

  # agentbox microvm segment: guest gets WAN only via host NAT, never LAN,
  # tailnet or host services (hosts/ninja/network.nix, modules/agents/).
  agentboxSubnet = "10.99.0.0/24";
  agentboxHostAddress = "10.99.0.1";
  agentboxGuestAddress = "10.99.0.2";
  agentboxMac = "02:00:00:00:00:03";
  # Headless opencode server in the guest, bound to guest loopback and
  # forwarded to host loopback by agentbox-serve (modules/agents/).
  agentboxOpencodePort = 4097;

  # Host repos the agentbox guest may read. Single source of truth for
  # both sides of the share: the host staging service in
  # modules/agents/agentbox.nix copies each source into a sanitized
  # snapshot under /var/lib/agentbox-stage/<name>, and the guest in
  # modules/agents/agentbox-guest.nix mounts that snapshot read-only.
  # The guest never sees the live trees, so files the staging exclude
  # list drops (for example .env files) cannot be read from the guest.
  # A source is relative to the host user's home, or absolute.
  agentboxRepos = [
    {
      name = "ui-qa-plans";
      source = "Documents/ui-qa-plans";
    }
    {
      name = "dashboard-e2e-pw";
      source = "repos/dashboard-e2e-pw";
    }
    {
      name = "dashboard";
      source = "repos/dashboard";
    }
    {
      name = "muster";
      source = "repos/muster";
    }
    {
      name = "nixos-config";
      source = "nixos-config";
    }
    {
      name = "scripts";
      source = "repos/scripts";
    }
  ];

  # Optional notes dir for the basic-memory MCP, relative to the host
  # user's home or absolute. null (or absent): no share, MCP disabled.
  # Mounted read-only at /mnt/notes in the guest.
  agentboxNotesDir = "basic-memory";

  # Tailscale CGNAT range, denied as a guest destination on the host.
  tailscaleCgnat = "100.64.0.0/10";
}
