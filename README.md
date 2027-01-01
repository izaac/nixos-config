# NixOS Configuration

Personal flake managing two NixOS hosts (`ninja`, `plex`) and a nix-darwin Mac. Tracks **nixos-26.11
stable**. Custom packages live in a separate [nix-packages](https://github.com/izaac/nix-packages)
repo consumed as a flake input.

## Overview

- **OS:** NixOS 26.11 (stable) + nix-darwin 26.11 (Mac)
- **DM:** [tuigreet](https://github.com/tuigreet/tuigreet) (greetd) with YubiKey U2F
- **Compositor:** [Niri](https://github.com/YaLTeR/niri) (scrollable-tiling Wayland), native nixpkgs
  module
- **Shell of the desktop:** [ashell](https://github.com/MalpenZibo/ashell) on the `ninja` Niri
  desktop (bar, control center, notifications, OSD; Rust + iced), with fuzzel, swaylock, swayidle,
  [stash](https://github.com/NotAShelf/stash) filling the gaps.
- **File manager:** Luciole (+ file-roller, ffmpegthumbnailer)
- **Theme:** App colors are Catppuccin Mocha Blue, system-wide via
  [Stylix](https://github.com/danth/stylix); the desktop shell palette is generated from the current
  wallpaper by [matugen](https://github.com/InioX/matugen)
- **Wallpaper:** [awww](https://codeberg.org/LGFae/awww) daemon, driven by the `set-wallpaper`
  helper
- **Shell:** Zsh + Starship + Atuin + Zoxide (all hosts, Mac included)
- **Terminal:** Kitty + tmux
- **Editor:** LazyVim (Neovim distribution)
- **Security:** dbus-broker, sops-nix + age, YubiKey (U2F), pinned binary caches
- **Gaming:** Steam, Lutris, Bottles, GameMode, sched-ext
- **Kernel (ninja):** stock nixpkgs `linux_latest`, prebuilt from the cache; `linux_testing` and
  XanMod are rollback options only. The older `-march=native` + 1000Hz custom build lives in git
  history, see `hosts/ninja/kernel.nix`

## Structure

```text
flake.nix          # Entry point: defines inputs, hosts, devShells, checks
lib/               # mkSystem helper, user config
hosts/             # Per-host configuration.nix + hardware
modules/           # Reusable NixOS modules (mySystem.* options)
  core/            # Audio, codecs, nix-ld, performance, sops, maintenance
  desktop/         # Niri compositor, tuigreet greeter, Intel Arc GPU baseline
  gaming/          # Steam, GameMode, sched-ext (SCX)
home/              # Home Manager modules (per-app .nix files)
  niri.nix         # Compositor config, power-menu, keybinds
  ashell.nix       # ashell shell + matugen theming + wallpaper
  lock.nix         # swaylock, swayidle
  shell/           # Split shell config (aliases, functions, packages)
users/             # Per-user profile composition
overlays/          # Package overrides
.sops.yaml         # SOPS recipients and creation rules
secrets/
  common.yaml      # SOPS-encrypted shared secrets
  rclone.yaml      # SOPS-encrypted rclone/ul-crypt credentials
docs/              # Human-readable documentation
```

Use **`nix-init`** to bootstrap new package definitions.

## Documentation

- [Hardware (ninja)](docs/hardware.md) | [Hardware (plex)](docs/plex.md)
- [Security & Hardening](docs/security.md) | [Secrets](docs/secrets.md)
- [YubiKey & GPG](docs/yubikey/README.md)
- [Disaster Recovery & Disko](docs/disko-rebuild.md)
- [CLI Tools](docs/cli-tools.md) | [Just Commands](docs/just-commands.md)
- [OpenCode Roles & Provider Switch](docs/opencode-roles.md)
- [Niri Keybindings & UX](docs/niri.md) | [ashell Shell](docs/ashell.md)
- [LazyVim (Neovim)](docs/lazyvim.md)
- [Full Index](docs/README.md)

## Quick Start

To apply changes and switch to the new configuration:

```bash
# Using nh (recommended)
nh os switch .

# Standard Nix
sudo nixos-rebuild switch --flake .

# Update all flake inputs
nix flake update

# Clean old generations
nh clean all
```
