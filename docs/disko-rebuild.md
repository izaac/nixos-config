# System Rebuild: Ninja Recovery with Disko

Complete disaster-recovery guide for the `ninja` workstation, from building the rescue ISO to a
fully working system.

## 1. Build the Recovery ISO

The flake includes a minimal recovery image called **canoe**. It has NetworkManager (with iwd for
WiFi), firmware blobs, disk tools, and your user account, no desktop environment.

```bash
# From any machine with Nix installed
nix build github:izaac/nixos-config#iso

# Or from a local checkout
nix build .#iso
```

The resulting ISO is at `result/iso/nixos-*.iso`. Flash it to a USB drive:

```bash
sudo dd if=result/iso/nixos-*.iso of=/dev/sdX bs=4M status=progress oflag=sync
```

## 2. Boot and Connect

1. Boot the target machine from the USB drive (UEFI mode, Secure Boot off).

2. Log in as your user, the ISO includes your account from `users/izaac/`.

3. Network should auto-connect via DHCP on Ethernet.

4. For WiFi:

   ```bash
   nmcli device wifi list
   nmcli device wifi connect "SSID" --ask
   ```

5. Verify connectivity:

   ```bash
   ping -c 3 github.com
   ```

### Remote Access (SSH)

The canoe ISO runs sshd with the firewall open, so the whole install can be done from another
machine:

- Your user and `root` both have pre-authorized keys from `ninja` and `mac`
  (`hosts/canoe/base.nix`).
- Root login is key-only (`PermitRootLogin prohibit-password`); your user also allows password auth,
  and the initial console password is empty.
- `sudo-rs` is passwordless for the `wheel` group.

```bash
ssh <user>@<target-ip>   # or root@<target-ip> from ninja/mac
```

## 3. Partition with Disko

The `disko` configuration uses stable `/dev/disk/by-id/` paths, so it targets the correct drives
regardless of boot order.

### Dry-Run (Verification)

Preview what disko will do without touching any disks:

```bash
nix run github:nix-community/disko -- --dry-run --flake github:izaac/nixos-config#ninja
```

### Execute

**Warning: This destroys all data on the target disks.**

```bash
nix run github:nix-community/disko -- --mode destroy,format,mount --flake github:izaac/nixos-config#ninja
```

You will be prompted for a LUKS passphrase. This command will:

- Partition the primary NVMe (Crucial T705 1TB) with a 1GB ESP and a LUKS-encrypted EXT4 root.
- Partition the secondary NVMe (WD BLACK SN850X 4TB) as unencrypted EXT4 for `/mnt/data`.
- Mount everything under `/mnt`.

### Verify Mounts

```bash
lsblk
# Expected:
# nvme0n1       (Crucial T705)
# ├─nvme0n1p1   /mnt/boot  (vfat, 1G)
# └─nvme0n1p2   LUKS
#   └─luks-...  /mnt       (ext4)
# nvme1n1       (WD BLACK SN850X)
# └─nvme1n1p1   /mnt/mnt/data (ext4)
```

## 4. Install NixOS

```bash
nixos-install --flake github:izaac/nixos-config#ninja --no-root-password
```

This pulls the full `ninja` configuration from GitHub including the Intel Arc (Xe) GPU stack, the
niri desktop, all packages, and Home Manager config. Set the user password when prompted.

Before rebooting, install the host PQ age key so the first boot can decrypt secrets. The target root
is still mounted at `/mnt`:

```bash
sudo install -D -m 600 -o root -g root /path/to/host-ninja-pq.key /mnt/var/lib/sops-nix/key.txt
```

## 5. Post-Installation

1. Reboot and remove the USB drive.
2. Enter your LUKS passphrase at the boot prompt.
3. Log in to the niri desktop.

### Restore Editor and Break-Glass Keys

The host PQ age identity was installed before the first reboot. Now restore the keys for editing and
break-glass:

```bash
# Editor PQ age identity (for running `sops` on this machine)
mkdir -p ~/.config/sops/age
# Copy your editor identity from backup to ~/.config/sops/age/keys.txt

# Break-glass: offline copy of a PQ age identity from the offline backups
# Boot decryption does not use the YubiKey; the card is only for Git signing.
SOPS_AGE_KEY_FILE=/path/to/offline-pq-key sops -d secrets/common.yaml > /dev/null
```

The offline PQ age identity is the break-glass path. The old PGP break-glass design is historical
and recorded in [YubiKey SOPS Break-Glass](yubikey/sops-break-glass.md).

Verify secrets are working:

```bash
sudo test -s /run/secrets/sshHost && echo OK  # non-empty means decryption worked
```

### Rebuild to Apply Secrets

```bash
cd ~/nixos-config  # or clone: git clone git@github.com:izaac/nixos-config.git
just build  # or nh os switch .
```

## Testing with vmWithDisko

Before touching real hardware, validate the entire disko layout in a virtual machine. This builds
disk images in a VM, formats them with disko, and produces a bootable QEMU script.

### Build the VM

```bash
nix build .#nixosConfigurations.ninja.config.system.build.vmWithDisko
```

This creates virtual disk images matching the disko layout (LUKS, ESP, game drive) and a runner
script.

### Run the VM

```bash
result/bin/run-ninja-vm
```

The VM will:

1. Create virtual disks mimicking your NVMe layout.
2. Run the full disko destroy → format → mount sequence.
3. Boot into the resulting NixOS system.

> **Note**: The VM gets a neutral GPU stack via `virtualisation.vmVariant` in `configuration.nix`
> (`modesetting` driver, empty `hardware.graphics.extraPackages`), so the VM uses software
> rendering. This is expected.

### What to Verify

- LUKS prompt appears and accepts the passphrase.
- System boots to login.
- `lsblk` shows the expected partition layout.
- `mount | grep -E "/ |/boot|/mnt/data"` shows correct mount options.

### Clean Up

The VM creates disk images in the current directory. Remove them after testing:

```bash
rm -f ninja.qcow2
```

## Disk Layout Reference

| Disk            | Device ID                                  | Size | Partition   | Format | Mount       | Encrypted |
| --------------- | ------------------------------------------ | ---- | ----------- | ------ | ----------- | --------- |
| Crucial T705    | `nvme-CT1000T705SSD3_2404E8929D13`         | 1TB  | ESP (1G)    | vfat   | `/boot`     | No        |
|                 |                                            |      | Root (rest) | ext4   | `/`         | LUKS      |
| WD BLACK SN850X | `nvme-WD_BLACK_SN850X_4000GB_24032G801549` | 4TB  | Data (100%) | ext4   | `/mnt/data` | No        |

## How It Works

Disko owns all local disk mounts (`/`, `/boot`, `/mnt/data`). The `hardware.nix` file only declares
hardware modules (kernel modules, microcode, kernel params). Disko is always the single source of
truth for local disk layout.

### neededForBoot Workaround

Disko does **not** set `neededForBoot = true` on the root filesystem. Without this flag the initrd
generates no `/etc/fstab` entry for `/`, so systemd-in-initrd successfully decrypts the LUKS volume
but then **hangs indefinitely** because it never mounts `/sysroot`.

The fix lives in `hosts/ninja/hardware.nix`:

```nix
fileSystems."/".neededForBoot = true;
```

If this line is ever removed the system will appear to freeze immediately after entering the LUKS
passphrase. Re-add it and rebuild to recover (from a live USB or `nixos-enter`).

## Remote Install with nixos-anywhere

[nixos-anywhere](https://github.com/nix-community/nixos-anywhere) can install NixOS on a remote
machine over SSH, no USB drive needed. The target just needs to be booted into any Linux with SSH
access (e.g., a rescue system from your hosting provider, or a live USB on another machine).

### Different Disk Layout

Each machine needs its own disko config because disk paths differ. To deploy to a machine with
different disks:

1. Create a new host directory (auto-discovered, no flake.nix edit needed):

   ```text
   hosts/newbox/
   ├── system.nix          # required: "x86_64-linux" or "aarch64-darwin"
   ├── configuration.nix   # system config for the new machine
   ├── disko.nix           # disk layout matching the target's drives
   └── hardware.nix        # hardware modules, kernel config
   ```

   See [Adding a New Host](adding-a-host.md) for the full guide.

2. Find the target machine's disk IDs (over SSH):

   ```bash
   ssh root@target ls -l /dev/disk/by-id/
   ```

3. Write `disko.nix` using those disk IDs. The structure is the same as `hosts/ninja/disko.nix` but
   with different device paths, partition sizes, and labels.

4. Run nixos-anywhere:

   ```bash
   nix run github:nix-community/nixos-anywhere -- \
     --flake .#newbox \
     root@target-ip
   ```

   This will SSH into the target, run disko to partition and format the disks, install NixOS with
   the `newbox` config, and reboot.

### Requirements

- Target machine must have SSH access as root (or a user with sudo).
- Target must be booted into a Linux environment (any distro works, even a rescue shell).
- Target must have enough RAM to hold the NixOS installer in a tmpfs (2GB+ recommended).
- Your local machine needs Nix installed to run the nixos-anywhere command.
