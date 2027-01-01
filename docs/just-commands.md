# Just: The Jungle Magic Stick

The `just` command runner provides a simplified interface for common repository tasks. Instead of
remembering complex Nix or NH commands, use these short-codes.

## Usage

Run any command from the root of the repository:

```bash
just <command>
```

## Available Commands

| Command                                 | Description                                     | Equivalent Action                                                                                                                                                                                    |
| :-------------------------------------- | :---------------------------------------------- | :--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `just build`                            | Rebuild and switch (darwin-aware)               | `nh os switch .` (Linux) / `just darwin-build` (macOS)                                                                                                                                               |
| `just darwin-build`                     | Rebuild and switch Mac (auto-starts builder)    | `just ensure-builder && sudo -H darwin-rebuild switch --flake .#Mac`                                                                                                                                 |
| `just ensure-builder`                   | Guard: ensure linux-builder VM runs (Mac)       | Check launchctl status; start if stopped                                                                                                                                                             |
| `just dry-build`                        | Eval current host's closure, no build           | `nix build .#nixosConfigurations.$(hostname)...toplevel --dry-run`                                                                                                                                   |
| `just iso`                              | Build the Travel-Canoe (minimal ISO)            | `nix build .#iso`                                                                                                                                                                                    |
| `just iso-niri`                         | Build the niri desktop ISO                      | `nix build .#iso-niri`                                                                                                                                                                               |
| `just check`                            | Run flake checks (treefmt) and caveman guard    | `nix flake check` plus caveman guard greps on AGENTS.md, opencode.jsonc, and roles.toml                                                                                                              |
| `just audit`                            | Run the shared leakage audit                    | `"$HOME/repos/scripts/leak-audit.sh"` (same script the pre-push hook runs)                                                                                                                           |
| `just opencode-render`                  | Render OpenCode config from active profile      | `nix run nixpkgs#python3 -- scripts/render-opencode-config.py`                                                                                                                                       |
| `just opencode-switch [args]`           | Switch or inspect OpenCode provider profile     | `nix run nixpkgs#python3 -- scripts/switch-opencode-profile.py <status\|check\|reset\|name>`                                                                                                         |
| `just opencode-check`                   | Check OpenCode config, invariants, and lint     | `nix build .#checks.<system>.opencode-config` plus `opencode-lint`                                                                                                                                   |
| `just opencode-lint`                    | Run strict ruff and mypy gate                   | `nix build .#checks.<system>.opencode-lint`                                                                                                                                                          |
| `just opencode-property`                | Run Hypothesis property tests                   | `nix build .#checks.<system>.opencode-property`                                                                                                                                                      |
| `just opencode-regression`              | Run OpenCode renderer and validator tests       | `nix build .#checks.<system>.opencode-regression`                                                                                                                                                    |
| `just opencode-spark`                   | Build SPARK core and run equivalence check      | `nix build .#checks.<system>.opencode-spark-equivalence`                                                                                                                                             |
| `just opencode-prove`                   | Prove SPARK core (x86_64-linux only)            | `nix shell ... gnatprove -P scripts/spark/prove.gpr --level=2 -j8 --timeout=5` (Linux/plex; macOS uses CI)                                                                                           |
| `just treefmt-regression`               | Run treefmt fixture and exclude tests           | `nix build .#checks.<system>.treefmt-regression`                                                                                                                                                     |
| `just pre-commit-test`                  | Run pre-commit hook unit tests                  | `nix build .#checks.<system>.pre-commit-test`                                                                                                                                                        |
| `just fmt`                              | Format all files (treefmt)                      | `nix fmt`                                                                                                                                                                                            |
| `nix develop`                           | Local dev shell (Ada + Python tooling)          | `gnat`, `gprbuild`, `alire`, `ruff`, `mypy`, `hypothesis`, `json5`, `treefmt`; Linux adds `gnatprove`, `z3`, `cvc5`                                                                                  |
| `just vm`                               | Build and prep the Ghost-Cave                   | `nix build .#nixosConfigurations.ninja.config.system.build.vmWithDisko --print-out-paths` (creates `./result`)                                                                                       |
| `just vm-nixos-init`                    | Run the LUKS-root + nixos-init VM tests         | `nix build path:./tests/vm/nixos-init#tests.<name>`                                                                                                                                                  |
| `just sync-vm-test`                     | Sync VM test nixpkgs pin to root lock + re-lock | `perl -pi` url rewrite in `tests/vm/nixos-init/flake.nix` then `nix flake lock ./tests/vm/nixos-init`                                                                                                |
| `just clean`                            | Remove old system generations                   | `nh clean all --keep 5`                                                                                                                                                                              |
| `just up`                               | Update all flake inputs and switch              | `nix flake update && just sync-vm-test && just gcroots && nh os switch .` (Linux) / `nix flake update && just sync-vm-test && just gcroots && just ensure-builder && nh darwin switch .#Mac` (macOS) |
| `just up-nixpkgs`                       | Update only nixpkgs (full channel) + switch     | `nix flake update nixpkgs && just sync-vm-test && just gcroots && nh os switch .`                                                                                                                    |
| `just gcroots`                          | Root pinned flake inputs against GC             | `nix build .#gcroots --out-link ~/.local/state/nix/gcroots/...`                                                                                                                                      |
| `just setup-hooks`                      | Activate git pre-commit hooks                   | `git config core.hooksPath .githooks`                                                                                                                                                                |
| `just validate-sudo`                    | Check sudo-readonly ruleset                     | `scripts/validate-sudo.sh`                                                                                                                                                                           |
| `just road-on / road-off / road-status` | Hostile-network lockdown toggle                 | `scripts/road-mode.sh on/off/status` (on/off exit nonzero if the Tailscale exit node does not come up / clear)                                                                                       |
| `just road-test`                        | Run road-mode unit tests                        | `scripts/tests/road-mode-test.sh`                                                                                                                                                                    |
| `just deploy-ninja <ip>`                | Install NixOS on remote machine                 | `nix run github:nix-community/nixos-anywhere`                                                                                                                                                        |
| `just test-host <host>`                 | Build a host's closure, no apply                | `nix build .#nixosConfigurations.<host>.config.system.build.toplevel`                                                                                                                                |
| `just deploy <host>`                    | Deploy a host remotely over SSH                 | `nixos-rebuild switch --flake .#<host> --target-host <host>`                                                                                                                                         |
| `just builder-info`                     | Show offload build machines                     | `cat /etc/nix/machines`                                                                                                                                                                              |
| `just builder-start`                    | Start Mac Linux builder VM (Mac)                | Guarded check & launchctl bootstrap                                                                                                                                                                  |
| `just builder-stop`                     | Stop Mac Linux builder VM (Mac)                 | `launchctl disable + bootout` (frees ~1G RAM)                                                                                                                                                        |
| `just builder-status`                   | Check if Mac Linux builder runs (Mac)           | `launchctl print system/org.nixos.linux-builder`                                                                                                                                                     |
| `just builder-reset`                    | Recreate Mac builder VM disk (Mac)              | `launchctl bootout/bootstrap + rm nixos.qcow2`                                                                                                                                                       |

> **`just vm` result path:** `just vm` creates the `./result` symlink. Start the VM with
> `./result/bin/run-ninja-vm`.
>
> **`test-host` + the Mac builder:** running `just test-host ninja` on the Mac builds ninja's whole
> closure and offloads the Linux build to the [linux-builder](linux-builder.md). A green build means
> the config evaluates and every package compiles, safe to apply on ninja. See the builder doc for
> the when/why and the disk-recreation gotcha behind `builder-reset`.

## Remote Installation (nixos-anywhere)

The `deploy-ninja` command uses `nixos-anywhere` to bootstrap a new machine over SSH.

- **Requirement**: The target machine must have an existing Linux install with SSH access as `root`.
- **Warning**: This command will **entirely wipe the destination disk** using the `disko`
  configuration.
- **RAM**: The target needs at least 1.5GB of RAM to host the temporary installer.

## Remote Deployment

`just deploy <host>` pushes an existing host configuration to a machine that is already running
NixOS. Unlike `deploy-ninja`, it does not repartition or wipe anything.

- **Build**: the closure is built locally on the workstation, so the remote box only has to fetch
  the finished store paths over SSH.
- **Switch**: `nixos-rebuild switch --flake .#<host> --target-host <host> --use-remote-sudo` copies
  the closure, then activates the new generation remotely. Passwordless sudo on the target supplies
  the privileges for the remote switch.
- **Requirement**: SSH access to the host by name, and that host must already appear in
  `nixosConfigurations`.

Because activation happens on the remote machine, `just deploy` does not restart long-running
services for you; restart anything whose config or wrapper changed (see [plex.md](plex.md)).

To add more commands, edit the `justfile` in the repository root. Remember to use tabs for
indentation, as `just` follows `make` syntax.
