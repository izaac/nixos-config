# nixos-init LUKS root VM test

Two NixOS VM tests for booting a LUKS2-encrypted root with and without `nixos-init`. They are a
standalone flake so the main flake stays untouched. The nixpkgs input is pinned to the same rev as
the repo `flake.lock`; bump both together.

## What it tests

Both tests share one machine setup: a normal VM boot disk (`vda`) with systemd-boot on the ESP, plus
a blank second disk (`vdb`) that becomes the encrypted root. That mirrors the host layout in
`hosts/ninja`.

1. First boot: the test formats `vdb` as LUKS2 with a throwaway keyfile, opens it, makes an ext4
   filesystem, points the bootloader at a specialisation that uses the encrypted root, and reboots.
2. Second boot: the initrd unlocks the LUKS root with the keyfile and switches root.

- `baseline`: classic bash stage 1. Asserts the system booted the LUKS root and that
  `/run/booted-system/prepare-root` still exists.
- `withNixosInit`: `nixos-init`, `etc.overlay`, and `userborn`. Asserts the bash `prepare-root` is
  gone, the expected stage-1 log lines are in the journal, the initrd switched root, the normal user
  exists, `/etc` is the initrd overlay mount, and `systemd-analyze` shows `(initrd)`.

## Run

From the repository root:

```bash
nix build path:./tests/vm/nixos-init#tests.baseline
nix build path:./tests/vm/nixos-init#tests.withNixosInit
```

Both at once, or via the just recipe:

```bash
just vm-nixos-init
```

The `path:` prefix keeps the local flake usable while the test directory is untracked. From inside
`tests/vm/nixos-init`, `nix build .#tests...` works once the files are committed.

## Pass criteria

Each build exits 0 and its test driver report is green. On failure,
`nix log path:./tests/vm/nixos-init#tests.withNixosInit` shows the VM console and the assertion that
failed.

## Caveats

- `nixos-init` does not run activation scripts, so anything that relies on `activate` side effects
  is out of scope here.
- `systemd-sysusers` cannot create normal users, so the user test uses `userborn`. Do not swap it
  for sysusers when adding normal users.
- Stage 1 is roughly one second slower than the bash baseline; this test checks correctness, not
  boot time.
