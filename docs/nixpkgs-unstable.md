# nixpkgs-unstable Usage Reference

This document tracks which packages are pulled from `nixpkgs-unstable` instead of the stable
`nixos-26.05` channel, and why. The goal is to minimize unstable usage and migrate back to stable
when possible.

---

## Current Overlays Using Unstable

### 1. ashell (ashell-unstable.nix)

**Package**: `ashell` **Reason**: Stable 26.05 ships ashell 0.8.0, which lacks:

- IPC socket
- Notification daemon
- OSD (on-screen display)

These are load-bearing features for this config. The overlay also applies two patches:

- `ashell-network-backoff.patch`: Fixes exponential backoff for network service retries (prevents
  17k pointless D-Bus round trips/day on hosts without NetworkManager/iwd)
- `ashell-brightness-step.patch`: Configurable brightness step (upstream hardcodes 5%)

Both patches were rechecked against ashell 0.11.0 and are still required: upstream keeps the flat
five second retry with no give-up, and still hardcodes the brightness step at 5% with no setting to
override it. Neither patch needed a refresh at 0.11.0, both hunks matched with line offsets only.
`State::Active` still carries its third field, so the 0.10.0 refresh held.

**Migration target**: nixpkgs PR #533450 backports 0.9.0 to release-26.05. Drop this overlay once a
stable release carries ashell 0.11.0 or later.

**Pinning**: ashell comes from a dedicated `nixpkgs-ashell` input in `flake.nix`, locked to an
explicit rev (`a322c65b`, ashell 0.11.0) rather than the floating `nixpkgs-unstable`.
`nix flake update` cannot move an input whose URL names a rev, so a routine `just up` can no longer
bump ashell and break the network patch. To bump ashell deliberately: change that rev, rebuild, and
refresh the patch if it stops applying.

**Affects**: All hosts (applied in modules/desktop/default.nix)

---

### 2. opencode (opencode.nix)

**Package**: `opencode` **Reason**: Track upstream OpenCode v2 releases (standalone Bun binaries
published on opencode.ai's update manifest). nixpkgs stable and unstable both lag upstream by days;
nixos-26.05 may not carry v2 at all.

**Pinning**: The derivation lives in `izaac/nix-packages` (`pkgs/opencode`) with a per-package
`update.sh` that tracks `https://opencode.ai/update/api/latest`; the weekly auto-update workflow in
that repo opens bump PRs. The overlay prefers `inputs.nix-packages.packages.<system>.opencode` and
lazily falls back to `nixpkgs-unstable` while flake.lock predates the package. Push nix-packages,
then `nix flake update nix-packages` to activate the local derivation.

**Migration target**: None. The fallback is dead code once the lock rev carries the package.

---

### 3. stash-clipboard (stash-unstable.nix)

**Package**: `stash-clipboard` **Reason**: Package was merged after 26.05 branch cut; stable channel
has no such attribute (nixpkgs `stash` is stashapp, an unrelated media organizer).

Pins to `nixpkgs-unstable`, whose locked rev ships `v0.5.2`. Upstream is at `v0.5.3` on the
`nixos-unstable` head; take that at the next deliberate `nix flake update nixpkgs-unstable` rather
than bumping the whole unstable pin for one clipboard tool.

**Migration target**: Once `stash-clipboard` lands in nixpkgs stable, drop the overlay.

**Affects**: Linux hosts (applied in `modules/desktop/default.nix`)

---

### 4. tailscale (tailscale-unstable.nix)

**Package**: `tailscale` **Reason**: The release branch only receives backports, so it sat on
`1.98.10` while upstream shipped `1.102.3`. Tailscale releases roughly fortnightly and the client is
expected to track the coordination server, so drifting several minor versions behind on a release
branch is the steady state here, not a one-off.

Safe to take from unstable: a single static Go binary with no kernel module, and
`modules/core/tailscale.nix` uses only `services.tailscale` options, so nothing depends on package
internals.

**Migration target**: Keep. The release-branch policy that causes the drift does not change within a
release, so this is not a temporary gap waiting to close. Re-evaluate at the next channel bump.

**Affects**: All hosts (applied in `lib/common-nixpkgs.nix`)

---

### 5. smug (smug-unstable.nix)

**Package**: `smug` **Reason**: Track latest version from nixos-unstable ahead of nixos-26.05 stable
release.

**Migration target**: When nixos-26.05 updates smug or at next channel bump.

**Affects**: All hosts (applied in `lib/common-nixpkgs.nix`)

---

### 6. krunkit (krunkit-unstable.nix)

**Package**: `krunkit` **Reason**: `podman machine` on the Mac uses the libkrun provider, which
shells out to a `krunkit` binary on PATH. Homebrew's podman formula ships gvproxy and vfkit but not
krunkit, so `podman machine start` fails with `exec: krunkit: executable file not found in $PATH`
unless something else provides it.

Stable 26.05 has `1.2.1`, which boots the VM but leaves the rootful podman API socket dead:
`podman info` fails with `ssh: rejected: connect failed` and only the rootless sockets under
`/run/user` exist. Measured by starting the same machine with each binary in turn. `1.3.2` from
unstable comes up with `/run/podman/podman.sock` present.

**Migration target**: Drop the overlay once krunkit >= 1.3.2 reaches stable.

**Affects**: Mac only (applied in `lib/mkDarwin.nix`); krunkit has no other platform.

---

### 7. deno (deno-unstable.nix)

**Package**: `deno` **Reason**: The stable 26.05 deno cannot be built. Its `rusty-v8` 150.4.0 runs
`gn gen`, which aborts with `Assignment had no effect` at `build/toolchain/gcc_toolchain.gni:413`
because nixpkgs' `gn_inputs_fix.patch` does not cover the `alink` tool's `inputs` assignment in v8's
`build/` submodule. The failure happens at configure time, so nothing is compiled, but the whole
`deno` output is unavailable.

deno is a runtime dependency of `yt-dlp` since 2025.11.12 (JavaScript runtime for YouTube support),
which reaches ninja through `mpv-with-scripts`, `clapper-enhancers` and `monophony`. The unstable
build of the same 2.9.8 release is in cache.nixos.org, so the overlay costs one fetch and no
compile.

**Migration target**: Drop the overlay once the 26.05 deno builds and is cached again, or once
yt-dlp in stable accepts another prebuilt runtime by default.

**Affects**: Linux hosts (applied in `lib/mkSystem.nix`)

---

### 8. envfs (envfs-unstable.nix)

**Package**: `envfs` **Reason**: 26.05 ships envfs 1.1.0, whose `serve_fs()` daemonises before the
FUSE mount is registered in mountinfo. systemd's `usr-bin.mount` therefore reports
`Mount process finished, but there is no mount` and fails with result `protocol` on every boot, then
the orphaned daemon finishes the mount and the unit turns active in the same second. The visible
effect is one misleading failure block per boot; `/bin` and `/usr/bin/env` work.

Upstream fixed it in 1.2.0 with a fork plus pipe handshake (Mic92/envfs#206, PR #212); unstable
ships 1.3.0. The NixOS module is identical between the branches, so no configuration changes are
needed.

**Migration target**: Drop the overlay once 26.05 ships envfs >= 1.2.0.

**Affects**: Linux hosts (applied in `lib/mkSystem.nix`)

---

## Overlay Application

| Overlay                | Applied In                  | Hosts      | Source                                       |
| ---------------------- | --------------------------- | ---------- | -------------------------------------------- |
| ashell-unstable.nix    | modules/desktop/default.nix | ninja      | `nixpkgs-ashell` (pinned rev)                |
| deno-unstable.nix      | lib/mkSystem.nix            | Linux      | `nixpkgs-unstable` (floating)                |
| envfs-unstable.nix     | lib/mkSystem.nix            | Linux      | `nixpkgs-unstable` (floating)                |
| krunkit-unstable.nix   | lib/mkDarwin.nix            | Mac        | `nixpkgs-unstable` (floating)                |
| opencode.nix           | lib/common-nixpkgs.nix      | ninja, Mac | `nix-packages` (fallback `nixpkgs-unstable`) |
| smug-unstable.nix      | lib/common-nixpkgs.nix      | all hosts  | `nixpkgs-unstable` (floating)                |
| stash-unstable.nix     | modules/desktop/default.nix | ninja      | `nixpkgs-unstable` (floating)                |
| tailscale-unstable.nix | lib/common-nixpkgs.nix      | all hosts  | `nixpkgs-unstable` (floating)                |

---

## What NOT to Put in Overlays

Do **NOT** add overlays for:

1. Packages available in stable with acceptable versions
2. System packages that affect large dependency graphs without justification
3. Complex packages that might cause build failures or mass rebuilds

---

## Checklist for Adding an Unstable Package

Before adding a new overlay, ensure:

1. **Not in stable**: Package genuinely missing from `nixos-26.05`
2. **No alternative**: Cannot use `nixpkgs-unstable` package via `nix-shell`, `nix run`, or
   home-manager overlay
3. **Documented**: Reason, migration target, and affected hosts recorded here
4. **Minimal scope**: Only the specific package, not entire subsystems
5. **Re-evaluation date**: Set a reminder to check at next channel bump

---

## Re-evaluation Checklist (per channel bump)

- [ ] ashell 0.11.0+ in new stable
- [ ] opencode: no longer needs re-evaluation, tracked upstream via izaac/nix-packages
- [ ] stash-clipboard in new stable
- [ ] Remove overlays that are no longer needed
- [ ] Update this document

---

## Pinning Strategy

Currently `nixpkgs-unstable` tracks the `nixos-unstable` branch (floating). For reproducibility,
consider pinning to a specific commit:

```nix
nixpkgs-unstable.url = "github:nixos/nixpkgs/<commit-hash>";
```

Update the commit hash when re-evaluating. This prevents unexpected breakage from upstream changes.

---

_Last reviewed: 2026-10-24_
