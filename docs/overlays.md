# Overlay Registry

The 26.11 channel bump removed every unstable pin. `nixos-26.11` stable now ships ashell 0.12.1,
deno 2.9.8, envfs 1.3.0, krunkit 1.3.2, tailscale 1.104.7, smug 0.3.19 and stash-clipboard 0.5.3, so
the old `*-unstable.nix` overlays were dropped. niri also moved to the native nixpkgs module.

Two overlays remain:

| Overlay                 | Purpose                                                                                                      | Applied in                    |
| ----------------------- | ------------------------------------------------------------------------------------------------------------ | ----------------------------- |
| `overlays/opencode.nix` | Pulls opencode from izaac/nix-packages, falling back to the nixpkgs package while the locked rev predates it | `lib/common-nixpkgs.nix`      |
| `overlays/stash.nix`    | Lowers stash-clipboard priority to 10 so wl-clipboard wins the wl-copy/wl-paste collision                    | `modules/desktop/default.nix` |

---

_Last reviewed: 2026-12-05_
