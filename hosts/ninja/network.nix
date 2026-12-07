{lib, ...}: {
  networking = {
    hostName = "ninja";
    useDHCP = false;
    useNetworkd = true;
    nftables.enable = true;
    networkmanager.enable = lib.mkForce false;

    # --- FIREWALL ---
    firewall = {
      enable = true;
      # Open SSH or Steam ports here if needed
      allowedTCPPorts = [];
      allowedTCPPortRanges = [
        {
          from = 1714;
          to = 1764;
        }
      ];
      allowedUDPPortRanges = [
        {
          from = 1714;
          to = 1764;
        }
      ];
      # Allow container DNS (aardvark-dns) on every Podman/netavark bridge.
      # NixOS only auto-opens port 53 on the default `podman0` bridge, so any
      # additional network (podman1, podman2, k3d-created bridges, ...) has its
      # container->gateway DNS queries silently dropped by the `policy drop`
      # INPUT chain. This breaks container-name resolution (e.g. k3d's serverlb
      # nginx resolving `k3d-<cluster>-server-0`). The `podman*` wildcard covers
      # all current and future netavark bridges.
      extraInputRules = ''
        # CVE-2026-98432: drop IPv4 TCP packets with IP options (hdrlength > 5 words = > 20 bytes)
        ip protocol tcp ip hdrlength > 5 drop

        iifname "podman*" udp dport 53 accept
        iifname "podman*" tcp dport 53 accept
      '';
    };
  };

  # Stop wpa_supplicant and ModemManager from running
  systemd = {
    network = {
      enable = true;

      # Link-level hardware optimizations (Queues)
      links."10-eno1" = {
        matchConfig.Name = "eno1";
        linkConfig = {
          TransmitQueues = 8;
          ReceiveQueues = 8;

          # Keep the I225 firmware out of its wake state. EEE itself is switched
          # off by hosts/ninja/udev-igc-fix.nix, not by this option.
          WakeOnLan = "off";
        };
      };

      networks."40-eno1" = {
        matchConfig.Name = "eno1";

        # DHCP enabled via Pi-hole reservation (192.168.0.10)
        DHCP = "ipv4";
        dns = ["192.168.0.96"];
        # "~." routes ALL DNS through this interface (Pi-hole). "lan" is a
        # search domain: systemd-resolved refuses to forward bare single-label
        # names (ssh plex) to unicast DNS, but with a search domain it retries
        # as plex.lan, which Pi-hole answers.
        domains = ["~." "lan"];

        # Ignore DNS from the router to prevent bypassing Pi-hole
        dhcpV4Config.UseDNS = false;
        dhcpV6Config.UseDNS = false;
        ipv6AcceptRAConfig.UseDNS = false;

        # Networkd has no EEE setting; hosts/ninja/udev-igc-fix.nix turns EEE
        # off with ethtool at link creation. See Intel I225-V/igc known issues.
        networkConfig = {
          IPv6PrivacyExtensions = "kernel";
          MulticastDNS = false;
          LLMNR = false;
        };

        # Additional settings specific to the physical link layer.
        # WakeOnLan=off keeps the I225 firmware out of its sleep state; EEE is
        # switched off separately by hosts/ninja/udev-igc-fix.nix.
        linkConfig = {
          RequiredForOnline = "routable";
        };
      };
    };

    services.wpa_supplicant.enable = false;

    # Only wait for eno1 (Pi-hole DHCP reservation); don't block boot on all
    # interfaces. The I225-V (igc) takes ~6s to gain carrier and finish its
    # DHCPv4 lease, so a 5s timeout races it and fails wait-online spuriously.
    network.wait-online = {
      anyInterface = true;
      timeout = 15;
    };
  };
  programs.nm-applet.enable = false;

  # --- DNS CONFIGURATION ---
  # Using systemd-resolved but DISABLING DNSSEC.
  # Local DNS (Pi-hole) often strips signatures, causing validation hangs.
  #
  # Cache=no-negative: do not cache NXDOMAIN/negative answers. Ephemeral
  # hostnames (cloudflared quick tunnels *.trycloudflare.com, wildcard
  # *.sslip.io, *.qa.rancher.space) are queried the instant they are created,
  # before the upstream record has propagated. A cached negative answer would
  # then persist for the SOA negative TTL and make the name appear permanently
  # unresolvable to getent/NSS even after propagation. Disabling negative
  # caching lets each lookup re-query Pi-hole, which resolves these fine.
  services.resolved = {
    enable = true;
    settings.Resolve = {
      DNSSEC = "no";
      Cache = "no-negative";
      # Fail closed. systemd ships compiled-in fallbacks (1.1.1.1, 8.8.8.8,
      # 9.9.9.9) used when no link DNS remains. On this host that would resolve
      # names around Pi-hole and silently drop the blocklists, so empty it:
      # without eno1 DNS, resolution fails instead of bypassing.
      FallbackDNS = [];
    };
  };
}
