# Documentation Index

## Project

- [Adding a New Host](adding-a-host.md)
- [Hardware Configuration (ninja)](hardware.md)
- [Hardware Configuration (plex)](plex.md)
- [Host Configuration (Mac)](mac.md)
- [Overlay Registry](overlays.md)
- [Security & Hardening](security.md)
- [Secret Management](secrets.md)
- [GitHub SSH Host Key Pinning](known-hosts.md)
- [System Recovery with Disko (ninja)](disko-rebuild.md)

## YubiKey

- [YubiKey & OpenPGP Overview](yubikey/README.md)
- [OpenPGP Applet Anatomy](yubikey/gpg-applet.md)
- [Host Configuration (ninja, Mac, snail)](yubikey/hosts.md)
- [Git Commit & Tag Signing](yubikey/git-signing.md)
- [SOPS Break-Glass Decryption (current PQ status, historical PGP runbook)](yubikey/sops-break-glass.md)
- [Backup, Paperkey & Master Key Strip](yubikey/backup-recovery.md)
- [SSH Keys on Hardware](yubikey/ssh-keys.md)

## Architecture & Host Role Profiles

The system uses modular host role profiles (`modules/profiles/`):

- **Workstation** (`modules/profiles/workstation.nix`): Full desktop stack, dev tooling, audio,
  gaming, and sops secrets (`ninja`).
- **Server** (`modules/profiles/server.nix`): Minimal headless server footprint, tailscale subnet
  router, no GUI packages (`plex`).
- **Laptop** (`modules/profiles/laptop.nix`): Shared power management, TLP, thermald, battery
  thresholds, and backlight controls (no host currently uses it).

Adding a new host requires a `hosts/<name>/` directory with both `system.nix` and
`configuration.nix`. See [Adding a New Host](adding-a-host.md) for the full guide.

## Tools & Workflows

- [Just Command Guide](just-commands.md)
- [CLI Tools and Comma Integration](cli-tools.md)
- [Linux Builder (Mac)](linux-builder.md)
- [Niri Compositor](niri.md)
- [ashell Desktop Shell](ashell.md)
- [Kitty Terminal](kitty.md)
- [Yazi Keybindings](yazi.md)
- [tmux (terminal multiplexer)](tmux.md)
- [Kitty + tmux integration](kitty-tmux.md)
- [Alacritty + Zellij (Mac POC)](alacritty-zellij.md)
- [zsh keymaps and keybindings](zsh.md)
- [LazyVim (Neovim)](lazyvim.md)
- [Helix (Mac)](helix.md)
- [mpv Media Player](mpv.md)
- [Zathura PDF Viewer](zathura.md)
- [Transmission VPN](transmission-vpn.md)
- [Shared Drive on snail (rclone)](snail-rclone.md)
- [snail Desktop Session (SDDM, Plasma, Flatpak)](snail-desktop.md)
- [Development Environment Templates](../templates/README.md)

## OpenCode

- [OpenCode Roles and Generated Config](opencode-roles.md)
- [Token Optimization Playbook](agent-token-shield.md)
- [Agent Troubleshooting](agent-troubleshooting.md)

## agentbox

- [agentbox (sandboxed agent microvm on ninja)](agentbox.md)
- [agentbox credentials (mechanisms, exposure, limits)](agentbox-auth-flow.md)
