# Security & System Hardening

This document outlines the security measures and system hardening techniques implemented in this
NixOS configuration.

## Disk Encryption (LUKS & FileVault)

Workstation hosts use encrypted root volumes for data-at-rest protection:

- **Linux Workstation** (`ninja`): initrd-unlocked LUKS device
  - `hosts/ninja/disko.nix`: `disko.devices.disk.main` defines the LUKS device
    `luks-782b8c84-7a71-4244-8a98-c884f7678b96`
- **Mac**: macOS FileVault whole-disk encryption.
- **plex**: Unencrypted ext4 root via disko (headless server; media payload protected client-side
  via encrypted rclone remote `ul-crypt`).

## Secrets Management (sops-nix + age)

Secrets are encrypted in-repo (`secrets/common.yaml`) and decrypted at activation/runtime by
`sops-nix`.

- Module: `modules/core/sops.nix`
- Boot decryption uses a dedicated post-quantum age identity at `/var/lib/sops-nix/key.txt`
  (root-only, outside the Nix store), with `age.sshKeyPaths = []`
- Current managed secrets:
  - `sshHost`

## SSH and Privilege Defaults

`modules/core/system.nix` disables sshd by default
(`services.openssh.enable = lib.mkDefault false`); each host opts in and hardens it in its own
`ssh.nix`:

- `hosts/ninja/ssh.nix` / `hosts/plex/ssh.nix`:
  - `services.openssh.enable = true`
  - `PasswordAuthentication = false`
  - `KbdInteractiveAuthentication = false`
  - `PermitRootLogin = "no"`
  - `X11Forwarding = false`, `MaxAuthTries = 3`, `LoginGraceTime = "30s"`

Authorized keys are not inlined per host. They live in `lib/user.nix` under `sshKeys`, so rotating a
key is a single edit that every host picks up.

The `canoe` installer ISO (`hosts/canoe/base.nix`) is the deliberate exception: it keeps
`PasswordAuthentication = true` and `PermitRootLogin = "prohibit-password"` with an empty initial
console password, because it is a short-lived recovery image driven over the LAN.

Privilege escalation uses the memory-safe Rust `sudo-rs` (C `sudo` is `mkForce`-disabled in
`modules/core/system.nix`):

- `modules/core/system.nix`: `security.sudo-rs.enable = lib.mkForce true`
- `modules/core/user.nix`: `security.sudo-rs.wheelNeedsPassword = lib.mkDefault true`

The `mkDefault` lets headless hosts opt out. `plex` and `canoe` set
`security.sudo-rs.wheelNeedsPassword = false`: neither has an interactive console login path (plex
locks the local password with `hashedPassword = "!"` and is ssh-key only), so a sudo prompt would
only block unattended jobs without adding a barrier.

## Firewall and Network Exposure

Host firewall policy on ninja is enabled in `hosts/ninja/network.nix`:

- `networking.firewall.enable = true`
- SSH `22`, scoped per interface in `hosts/ninja/ssh.nix` (`eno1` and `tailscale0`), with
  `services.openssh.openFirewall = false`
- KDE Connect range `1714-1764` (TCP/UDP)
- `extraInputRules` holds the CVE-2026-98432 IPv4 TCP-options drop, container DNS accepts on
  `podman*` bridges, and the agentbox bridge rules: accepts for TCP 22 (AWS broker) and TCP 8765
  (Bedrock signing proxy) from the guest address to the host address on `br-agentbox`, then a drop
  for everything else arriving on `br-agentbox`

There is no trusted-host exception. A former `ip saddr 192.168.0.173 accept` rule, labelled
NAS/Plex, sat on an address dhcpcd had long since moved. It was removed because the repo defines
neither an NFS client nor an NFS server, and Plex serves media over HTTP only, so nothing needed
inbound from that host.

## D-Bus Broker

Desktop message bus uses `dbus-broker` (`modules/core/performance.nix`):

```nix
services.dbus.implementation = "broker";
```

Benefits:

- Lower desktop IPC latency
- Better resource handling
- Aligns with modern GNOME/Fedora defaults

## Memory and Kernel Runtime Defaults

Performance-sensitive defaults with security relevance:

- ZRAM enabled with `zstd` (high-priority compressed swap)
- `vm.swappiness = 180` (optimized for zram-backed swap on fast NVMe systems)
- `net.ipv4.tcp_congestion_control = "bbr"`

These are tuned for responsiveness and may be adjusted per-host if threat model or workload changes.

## Operational Guidance

- Rotate/reencrypt secrets when adding/removing machines: `sops updatekeys secrets/common.yaml`
- Keep SSH keys and age identities outside the repository
- Review open firewall ports whenever enabling new services
- Reassess performance-oriented kernel/network tuning after major NixOS upgrades
