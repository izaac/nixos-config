{
  config,
  lib,
  siteConfig,
  userConfig,
  ...
}: let
  opencodePort = toString siteConfig.agentboxOpencodePort;
  hostUid = toString config.users.users.${userConfig.username}.uid;
in {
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
      # agentbox guest gets no host services: drop everything arriving
      # on br-agentbox in input, except ssh from the guest address to
      # the host address for the forced-command AWS broker
      # (modules/agents/agentbox-aws.nix) and tcp 8765 to the host
      # address for the Bedrock SigV4 signing proxy on 10.99.0.1 only
      # (modules/agents/agentbox-bedrock.nix). The same accepts are
      # repeated in the agentbox-fw input-guard below. Guest forward
      # traffic is handled below.
      extraInputRules = ''
        # CVE-2026-98432: drop IPv4 TCP packets with IP options (hdrlength > 5 words = > 20 bytes)
        ip protocol tcp ip hdrlength > 5 drop

        iifname "podman*" udp dport 53 accept
        iifname "podman*" tcp dport 53 accept

        iifname "br-agentbox" ip saddr ${siteConfig.agentboxGuestAddress} ip daddr ${siteConfig.agentboxHostAddress} tcp dport 22 accept comment "agentbox-aws broker"
        iifname "br-agentbox" ip saddr ${siteConfig.agentboxGuestAddress} ip daddr ${siteConfig.agentboxHostAddress} tcp dport 8765 accept comment "agentbox-bedrock proxy"
        iifname "br-agentbox" drop
      '';

      # No extraForwardRules here: the nftables firewall only emits its
      # forward chain when firewall.filterForward is true (default
      # false), and turning that on host-wide would subject podman and
      # k3d forwarded traffic to its policy drop. The agentbox-fw table
      # below enforces the guest forward policy instead, scoped to the
      # guest segment only. For the same reason the forward accept that
      # networking.nat would inject sits behind filterForward too and
      # stays inert; only its masquerade table is emitted.
    };

    # Guest segment reaches WAN only, masqueraded out of eno1.
    nat = {
      enable = true;
      externalInterface = "eno1";
      internalInterfaces = ["br-agentbox"];
    };

    # agentbox-fw: drop-only guard chains at a priority ahead of the
    # nixos-fw chains, so guest restrictions win over every accept the
    # firewall or NAT modules emit later. Policy accept lets anything
    # not matched here fall through untouched, so podman, k3d and other
    # forwarded traffic on this host is unaffected.
    nftables.tables."agentbox-fw" = {
      family = "inet";
      content = ''
        chain input-guard {
          type filter hook input priority filter - 10; policy accept;
          iifname "br-agentbox" ip saddr ${siteConfig.agentboxGuestAddress} ip daddr ${siteConfig.agentboxHostAddress} tcp dport 22 accept comment "agentbox-aws broker"
          iifname "br-agentbox" ip saddr ${siteConfig.agentboxGuestAddress} ip daddr ${siteConfig.agentboxHostAddress} tcp dport 8765 accept comment "agentbox-bedrock proxy"
          iifname "br-agentbox" drop comment "agentbox: no host services"
        }

        chain forward-guard {
          type filter hook forward priority filter - 10; policy accept;
          iifname "br-agentbox" ip saddr != ${siteConfig.agentboxGuestAddress} drop comment "agentbox: spoofed source"
          iifname "br-agentbox" meta nfproto ipv6 drop comment "agentbox: IPv4 only"
          iifname "br-agentbox" ip daddr { ${siteConfig.subnet}, ${siteConfig.tailscaleCgnat}, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 127.0.0.0/8 } drop comment "agentbox: no LAN, no tailnet, no private ranges"
          iifname "br-agentbox" oifname != "eno1" drop comment "agentbox: WAN via eno1 only"
          oifname "br-agentbox" ct state established,related accept comment "agentbox: replies to guest flows"
          oifname "br-agentbox" drop comment "agentbox: no inbound to guest"
        }

        # agentbox-serve forwards the guest opencode server to host
        # loopback, and that server has no API auth. Only the host
        # user's uid may connect to the forwarded port; other local
        # users and system services get dropped. Local connects pass
        # the output hook, where meta skuid is the connecting socket.
        chain output-guard {
          type filter hook output priority filter - 10; policy accept;
          oifname "lo" tcp dport ${opencodePort} meta skuid != ${hostUid} drop comment "agentbox: opencode server owner only"
        }
      '';
    };
  };

  # Forwarding for the guest segment. rp_filter stays at the host's
  # strict default: the guest subnet is directly connected on
  # br-agentbox, so both the guest's egress (source 10.99.0.2) and the
  # de-NATed replies (ingress eno1, source WAN) pass a strict reverse
  # path check. Revisit only if first-boot NAT testing shows drops.
  boot.kernel.sysctl = {
    "net.ipv4.ip_forward" = 1;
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

      # agentbox segment: bridge for the guest tap, host address is the
      # guest default gateway. No IPv6 on this segment.
      netdevs."10-br-agentbox" = {
        netdevConfig = {
          Kind = "bridge";
          Name = "br-agentbox";
        };
      };

      networks."50-br-agentbox" = {
        matchConfig.Name = "br-agentbox";
        address = ["${siteConfig.agentboxHostAddress}/24"];
        networkConfig.IPv6AcceptRA = false;
        # Give the bridge its address before the VM tap joins, so the
        # Bedrock proxy bind to 10.99.0.1 does not fail-loop waiting
        # for carrier on a bridge with no member yet.
        networkConfig.ConfigureWithoutCarrier = true;
      };

      # Enslave the guest tap into the bridge when the VM starts it.
      networks."60-agentbox0" = {
        matchConfig.Name = "agentbox0";
        networkConfig.Bridge = "br-agentbox";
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
