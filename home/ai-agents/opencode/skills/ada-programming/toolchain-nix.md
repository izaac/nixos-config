# Ada toolchain on nix (macOS and NixOS)

Facts verified on the Mac host, December 2026. Packages come from nixpkgs via
home/dev.nix in nixos-config: alire 2.1.1, GNAT 16.2.0, gprbuild 25.0.0.

## Known quirks and their fixes

1. gprconfig cannot find a native Ada toolchain in a user profile.
   Symptom: `gprconfig: can't find a native toolchain for language 'Ada'`.
   Cause: nixpkgs' gprconfig knowledge base (share/gprconfig/nixpkgs-gnat.xml)
   resolves the Ada runtime with
   `readlink -n ${PATH}/../nix-support/gprconfig-gnat-unwrapped`, where ${PATH}
   is the directory where gnatmake was found. In a home-manager/NixOS user
   profile, bin/ is a symlink farm with no sibling nix-support directory.
   Fix (already in nixos-config home/dev.nix): gprbuild is installed as a
   symlinkJoin wrapper that prepends the GNAT wrapper's store bin dir to PATH
   inside gprbuild/gprconfig/gprclean/gprls/gprinstall. If the symptom returns
   after an update, check that wrapper first. In a pinch, prefixing PATH with
   the gnat wrapper store bin dir works for a single command.

2. gnat vs gcc file collision in buildEnv.
   Symptom: `two given paths contain a conflicting subpath ... bin/g++`.
   Cause: the GNAT wrapper ships gcc/g++ too. Fix: install gnat with
   `lib.hiPrio` so the Ada-capable wrapper wins (same GCC version). Already in
   home/dev.nix. gprbuild needs an Ada-enabled gcc, so gnat must win.

3. gprbuild version banner mismatch.
   `gprbuild --version` prints "GPRBUILD Pro 18.0w" although the derivation is
   25.0.0; `alr toolchain` therefore reports gprbuild 18.0.0. Harmless; do not
   try to "fix" the version.

4. alr init demands a TTY.
   Use the global non-interactive flag: `alr -n init --lib <name>`. Piping
   answers into stdin does not work (EOF cancels the prompts).

5. Alire toolchain assistant.
   Disabled globally (`alr settings --global --set toolchain.assistant false`)
   so alr uses the nix-provided GNAT instead of downloading binaries. Downloaded
   toolchains are not the workflow on these hosts.

## Per-project dev shells

For reproducible builds outside the user profile, a project flake devShell with
gnat, gprbuild, and alire avoids quirk 1 entirely: in a devShell, PATH contains
store bin directories directly, so the nix-support lookup succeeds. direnv is
configured on these hosts (use flake).