{
  description = "VM test: NixOS 26.11 with nixos-init on a LUKS root";

  # Pinned to the same nixpkgs rev as the repo flake.lock so the test runs
  # standalone, without adding inputs to the main flake. Keep both in sync
  # with `just sync-vm-test`; the root `vm-nixpkgs-pin` check enforces it.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/cdaea047fcab9e534ffff5011e32872ec500665d";

  outputs = {nixpkgs, ...}: let
    system = "x86_64-linux";
    pkgs = nixpkgs.legacyPackages.${system};
    testing = import (nixpkgs + "/nixos/lib/testing-python.nix") {
      inherit system pkgs;
    };
    inherit (testing) runTest;

    # Shared machine config: an ordinary VM boot disk (vda) with the NixOS
    # systemd-boot ESP, plus a second blank disk (vdb) that becomes the
    # LUKS-encrypted root. The first boot stages the encrypted root, then
    # the machine reboots into it through the bootloader, mirroring the
    # host layout (ESP /boot + LUKS partition with ext4 root inside).
    common = {
      lib,
      pkgs,
      ...
    }: let
      keyfile = pkgs.writeText "luks-keyfile" ''
        vmtest-only-luks-passphrase
      '';
    in {
      virtualisation = {
        memorySize = 2048;
        cores = 2;
        emptyDiskImages = [2048];
        useBootLoader = true;
        useEFIBoot = true;
        mountHostNixStore = true;
      };
      boot.loader.systemd-boot.enable = true;
      boot.initrd.systemd.emergencyAccess = true;
      environment.systemPackages = [pkgs.cryptsetup];
      # Same passphrase the initrd keyfile carries, visible in stage 2 so
      # the test itself can luksFormat/luksOpen the second disk.
      environment.etc."luks-test-key".source = keyfile;

      specialisation.luks.configuration = {
        boot.initrd.luks.devices = lib.mkVMOverride {
          cryptroot = {
            device = "/dev/vdb";
            keyFile = "/etc/cryptroot.key";
          };
        };
        virtualisation.rootDevice = lib.mkVMOverride "/dev/mapper/cryptroot";
        boot.initrd.secrets."/etc/cryptroot.key" = keyfile;
        # Mirror hosts/ninja/hardware.nix. mkVMOverride is required only
        # because qemu-vm.nix raises the test root filesystems to VM
        # priority; the resulting option value is the same.
        fileSystems = lib.mkVMOverride {
          "/".neededForBoot = lib.mkForce true;
        };
      };

      system.stateVersion = "26.11";
    };

    # Baseline: LUKS root boot with the classic bash activation.
    baseline = runTest {
      name = "luks-root-baseline";
      nodes.machine = common;
      testScript = {nodes}: let
        luksSystem = nodes.machine.specialisation.luks.configuration.system.build.toplevel;
      in ''
        machine.start()
        machine.wait_for_unit("multi-user.target")

        # Stage the encrypted root on /dev/vdb.
        machine.succeed("cryptsetup luksFormat -q --iter-time=1 -d /etc/luks-test-key /dev/vdb")
        machine.succeed("cryptsetup luksOpen --key-file /etc/luks-test-key /dev/vdb cryptroot")
        machine.succeed("mkfs.ext4 -q /dev/mapper/cryptroot")

        # Point the bootloader at the LUKS-root specialisation.
        machine.succeed("${luksSystem}/bin/switch-to-configuration boot")
        machine.succeed("sync")
        machine.crash()

        # Second boot: unlock LUKS root via the initrd keyfile.
        machine.wait_for_unit("multi-user.target")
        mount = machine.succeed("mount")
        assert "/dev/mapper/cryptroot on / type ext4" in mount, mount
        booted = machine.succeed("readlink /run/booted-system").strip()
        assert booted == "${luksSystem}", f"booted {booted}"
        # Baseline still has the bash prepare-root in the toplevel.
        machine.succeed("test -x /run/booted-system/prepare-root")
      '';
    };

    # Full: same LUKS root, plus nixos-init. userborn is used instead of
    # systemd-sysusers because the host has a normal user and sysusers
    # cannot create normal users (see hosts/ninja/nixos-init.nix).
    withNixosInit = runTest {
      name = "luks-root-nixos-init";
      nodes.machine = {...}: {
        imports = [common];
        system.etc.overlay.enable = true;
        services.userborn.enable = true;
        system.nixos-init.enable = true;
        users.users.testuser = {
          isNormalUser = true;
          extraGroups = ["wheel"];
        };
      };
      testScript = {nodes}: let
        luksSystem = nodes.machine.specialisation.luks.configuration.system.build.toplevel;
      in ''
        machine.start()
        machine.wait_for_unit("multi-user.target")

        machine.succeed("cryptsetup luksFormat -q --iter-time=1 -d /etc/luks-test-key /dev/vdb")
        machine.succeed("cryptsetup luksOpen --key-file /etc/luks-test-key /dev/vdb cryptroot")
        machine.succeed("mkfs.ext4 -q /dev/mapper/cryptroot")

        machine.succeed("${luksSystem}/bin/switch-to-configuration boot")
        machine.succeed("sync")
        machine.crash()

        machine.wait_for_unit("multi-user.target")
        mount = machine.succeed("mount")
        assert "/dev/mapper/cryptroot on / type ext4" in mount, mount
        booted = machine.succeed("readlink /run/booted-system").strip()
        assert booted == "${luksSystem}", f"booted {booted}"

        # nixos-init replaces the bash prepare-root entirely.
        machine.succeed("test ! -e /run/booted-system/prepare-root")

        # Stage-1 evidence: nixos-init logs come from initrd-init.
        journal = machine.succeed("journalctl -b --no-pager")
        for needle in (
            "Initializing NixOS...",
            "Activating the system...",
            "Setting up /run/current-system...",
            "Switching root to /sysroot...",
            "Using built-in systemd as init.",
        ):
            assert needle in journal, f"missing stage-1 log line: {needle}\n" + journal[-4000:]

        # The initrd switched root via initrd-init.
        machine.succeed("journalctl -b --no-pager | grep -q 'initrd-switch-root'")

        # userborn created the normal user, /etc is the initrd overlay.
        machine.succeed("getent passwd testuser")
        machine.succeed("id testuser")
        machine.succeed("mount | grep -q ' on /etc '")

        # Stage-1 systemd handed the boot over to stage 2.
        analyze = machine.succeed("systemd-analyze")
        assert "(initrd)" in analyze, analyze
      '';
    };
  in {
    tests = {
      inherit baseline withNixosInit;
      default = withNixosInit;
    };
  };
}
