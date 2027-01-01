# --- JUNGLE MAGIC COMMANDS ---

# Show available commands
default:
        @just --list

# Build the system for macOS (drb alias)
darwin-build: ensure-builder
        sudo -H darwin-rebuild switch --flake .#Mac

# Build the system (nrb alias); on macOS delegates to darwin-build
build:
        {{ if os() == "macos" { "just darwin-build" } else { "nh os switch ." } }}

# Dry-run build (match old ndr behavior)
dry-build:
        nix build .#nixosConfigurations.$(hostname).config.system.build.toplevel --dry-run

# Build the Travel-Canoe (minimal ISO)
iso:
        nix build .#iso

# Build the Travel-Canoe with niri desktop (live ISO)
iso-niri:
        nix build .#iso-niri -o result-niri

# Run the Magic Eye (Checks)
check:
        nix flake check
        # Caveman protocol guard: the same invariants the flake check asserts.
        grep -q 'You talk \*\*CAVEMAN\*\* to Chief' AGENTS.md
        grep -q 'Max 3 sentences' AGENTS.md
        grep -q 'Chat to Chief is caveman' home/ai-agents/opencode/AGENTS.md
        grep -q 'max 3 sentences' home/ai-agents/opencode/AGENTS.md
        grep -q 'kimi-k3.1-pro' home/ai-agents/opencode/opencode.jsonc
        grep -q 'minimax-m3' home/ai-agents/opencode/roles.toml

# Render opencode.jsonc and agent model lines from the active profile in roles.toml
opencode-render:
        nix run nixpkgs#python3 -- scripts/render-opencode-config.py

# Switch OpenCode provider profile (status, check, reset, or profile name)
opencode-switch *args:
        nix run nixpkgs#python3 -- scripts/switch-opencode-profile.py {{args}}

# Check generated OpenCode files, config invariants, and strict Python lint
opencode-check:
        nix build --no-link ".#checks.$(nix eval --raw --impure --expr builtins.currentSystem).opencode-config"
        nix build --no-link ".#checks.$(nix eval --raw --impure --expr builtins.currentSystem).opencode-lint"

# Run strict ruff and mypy gates for OpenCode Python tooling
opencode-lint:
        nix build --no-link ".#checks.$(nix eval --raw --impure --expr builtins.currentSystem).opencode-lint"

# Run Hypothesis property tests for OpenCode Python tooling
opencode-property:
        nix build --no-link ".#checks.$(nix eval --raw --impure --expr builtins.currentSystem).opencode-property"

# Run OpenCode renderer and validator regression tests
opencode-regression:
        nix build --no-link ".#checks.$(nix eval --raw --impure --expr builtins.currentSystem).opencode-regression"

# Build the SPARK profile core and run the Python equivalence check offline
opencode-spark:
        nix build --no-link ".#checks.$(nix eval --raw --impure --expr builtins.currentSystem).opencode-spark-equivalence"

# Prove the SPARK profile core (x86_64-linux only, e.g. plex; macOS uses CI/plex)
opencode-prove:
        nix shell nixpkgs#gnat15Packages.gnatprove nixpkgs#gnat15Packages.gnat nixpkgs#gnat15Packages.gprbuild nixpkgs#z3 nixpkgs#cvc5 -c gnatprove -P scripts/spark/prove.gpr --level=2 -j8 --timeout=5

# Run treefmt fixture and exclude regression tests
treefmt-regression:
        nix build --no-link ".#checks.$(nix eval --raw --impure --expr builtins.currentSystem).treefmt-regression"

# Run pre-commit hook unit tests with shimmed git and nix
pre-commit-test:
        nix build --no-link ".#checks.$(nix eval --raw --impure --expr builtins.currentSystem).pre-commit-test"

# Leakage audit for every repo; the shared pre-push hook runs the same script
audit:
        "$HOME/repos/scripts/leak-audit.sh"

# Format all stones (treefmt)
fmt:
        nix fmt

# Ghost Cave (VM with Disko)
vm:
        nix build .#nixosConfigurations.ninja.config.system.build.vmWithDisko --print-out-paths
        # To run: ./result/bin/run-ninja-vm

# Run the standalone LUKS-root + nixos-init VM tests
vm-nixos-init:
        nix build --no-link path:./tests/vm/nixos-init#tests.baseline path:./tests/vm/nixos-init#tests.withNixosInit

# Clear the jungle (Cleanup)
clean:
        nh clean all --keep 5

# Sync the standalone VM test flake nixpkgs pin to the root flake.lock and re-lock it
sync-vm-test:
        #!/usr/bin/env bash
        set -euo pipefail
        dir="tests/vm/nixos-init"
        rev="$(nix eval --raw --impure --expr '(builtins.fromJSON (builtins.readFile ./flake.lock)).nodes.nixpkgs.locked.rev')"
        if [ -z "$rev" ] || [ "$rev" = "null" ]; then
            echo "sync-vm-test: flake.lock has no nixpkgs rev" >&2
            exit 1
        fi
        backup="$(mktemp -d)"
        cp "$dir/flake.nix" "$backup/flake.nix"
        if [ -f "$dir/flake.lock" ]; then
            cp "$dir/flake.lock" "$backup/flake.lock"
        fi
        cleanup() {
            status=$?
            if [ "$status" -ne 0 ]; then
                cp "$backup/flake.nix" "$dir/flake.nix"
                if [ -f "$backup/flake.lock" ]; then
                    cp "$backup/flake.lock" "$dir/flake.lock"
                fi
            fi
            rm -rf "$backup"
        }
        trap cleanup EXIT
        perl -pi -e "s|github:NixOS/nixpkgs/[0-9a-f]+|github:NixOS/nixpkgs/${rev}|g" "$dir/flake.nix"
        nix flake lock "./$dir"

# Update the whole jungle (Flake Update)
up:
        nix flake update
        just sync-vm-test
        just gcroots
        {{ if os() == "macos" { "just ensure-builder && nh darwin switch .#Mac" } else { "nh os switch ." } }}

# Update only the nixpkgs input (full channel bump) and switch
up-nixpkgs:
        nix flake update nixpkgs
        just sync-vm-test
        just gcroots
        {{ if os() == "macos" { "just ensure-builder && nh darwin switch .#Mac" } else { "nh os switch ." } }}

# Root the pinned flake inputs so GC can't delete eval-time sources
gcroots:
        mkdir -p ~/.local/state/nix/gcroots
        nix build .#gcroots --out-link ~/.local/state/nix/gcroots/flake-inputs

# Activate git pre-commit hooks
setup-hooks:
        git config core.hooksPath .githooks
        @echo "Git hooks activated (.githooks/pre-commit)"

# Deploy Ninja brain to a remote IP via SSH (WIPES DISK!)
deploy-ninja ip:
        nix run github:nix-community/nixos-anywhere -- --flake .#ninja root@{{ip}}

# Test-build a host's full closure WITHOUT applying — validates eval + build.
# On the Mac this offloads the Linux build to the linux-builder VM.
test-host host:
        {{ if os() == "macos" { "just ensure-builder" } else { "" } }}
        nix build .#nixosConfigurations.{{host}}.config.system.build.toplevel --no-link --print-out-paths

# Deploy a host configuration remotely over SSH (builds locally, switches remotely)
deploy host:
        nixos-rebuild switch --flake .#{{host}} --target-host {{host}} --use-remote-sudo

# Show the build machines this host can offload to (Mac: the linux-builder)
builder-info:
        @cat /etc/nix/machines 2>/dev/null || echo "No /etc/nix/machines — no remote/linux builder configured."

# Recreate the Mac linux-builder VM disk to apply nix.linux-builder.config changes (Mac-only)
builder-reset:
        sudo launchctl bootout system/org.nixos.linux-builder || true
        sudo rm -f /var/lib/linux-builder/nixos.qcow2
        sudo launchctl bootstrap system /Library/LaunchDaemons/org.nixos.linux-builder.plist
        @echo "Builder disk recreated — it reseeds from the image on next build."

# Lock down for hostile networks: firewall stealth+block-all, Bluetooth off, Tailscale exit-node on
road-on:
        @scripts/road-mode.sh on

# Revert road-on (firewall defaults, Bluetooth on, exit-node cleared)
road-off:
        @scripts/road-mode.sh off

# Show current road-mode posture (firewall / Bluetooth / Tailscale exit-node)
road-status:
        @scripts/road-mode.sh status

# Fixture-based unit tests for road-mode helpers (offline, no sudo)
road-test:
        @bash scripts/tests/road-mode-test.sh

# Offline round-trip test for agentbox-apply/agentbox-diff; builds both
# scripts from this flake first, then runs the guest/host exchange
# against a temp tree (no VM, no switch)
agentbox-test:
        #!/usr/bin/env bash
        set -euo pipefail
        apply_drv="$(nix eval --raw .#nixosConfigurations.ninja.config.environment.systemPackages --apply 'ps: (builtins.head (builtins.filter (p: (p.name or "") == "agentbox-apply") ps)).drvPath')"
        diff_drv="$(nix eval --raw .#nixosConfigurations.ninja.config.microvm.vms.agentbox.config.config.environment.systemPackages --apply 'ps: (builtins.head (builtins.filter (p: (p.name or "") == "agentbox-diff") ps)).drvPath')"
        safe_drv="$(nix eval --raw .#nixosConfigurations.ninja.config.environment.systemPackages --apply 'ps: (builtins.head (builtins.filter (p: (p.name or "") == "opencode-safe") ps)).drvPath')"
        apply_out="$(nix-store --realise "$apply_drv" 2>/dev/null)"
        diff_out="$(nix-store --realise "$diff_drv" 2>/dev/null)"
        safe_out="$(nix-store --realise "$safe_drv" 2>/dev/null)"
        rsync_out="$(nix build --no-link --print-out-paths .#nixosConfigurations.ninja.pkgs.rsync 2>/dev/null)"
        # Render the real exclude list by finding it in the stage service script
        stage_script="$(nix eval --raw .#nixosConfigurations.ninja.config.systemd.services.agentbox-stage.script)"
        excl_path="$(printf '%s' "$stage_script" | grep -o '/nix/store/[^ <>"]*agentbox-stage-excludes' | head -n1)"
        excl_out="$(nix-store --realise "$excl_path" 2>/dev/null)"
        AGENTBOX_EXCLUDES="$excl_out" AGENTBOX_RSYNC="$rsync_out/bin/rsync" AGENTBOX_APPLY="$apply_out/bin/agentbox-apply" AGENTBOX_DIFF="$diff_out/bin/agentbox-diff" AGENTBOX_OR_HOST="$safe_out/bin/opencode-safe" bash modules/agents/tests/agentbox-roundtrip.sh

# Verify NOPASSWD sudo set: inert tools + locked wrappers only, no dangerous commands
validate-sudo:
        @bash scripts/validate-sudo.sh

# Ensure the Linux builder VM is running on macOS (idempotent guard)
ensure-builder:
        @if [ "$(uname)" = "Darwin" ] && [ -f /Library/LaunchDaemons/org.nixos.linux-builder.plist ]; then \
            if ! sudo launchctl print system/org.nixos.linux-builder 2>/dev/null | grep -q "state = running"; then \
                echo "Starting linux-builder..."; \
                sudo launchctl enable system/org.nixos.linux-builder 2>/dev/null || true; \
                sudo launchctl bootstrap system /Library/LaunchDaemons/org.nixos.linux-builder.plist 2>/dev/null || \
                sudo launchctl kickstart -k system/org.nixos.linux-builder 2>/dev/null || true; \
            fi; \
        fi

# Start the Linux builder VM (needed only to build Linux derivations)
builder-start: ensure-builder
        @echo "linux-builder ready"

# Stop the Linux builder VM (frees ~1G RAM and idle CPU)
builder-stop:
        @sudo launchctl disable system/org.nixos.linux-builder
        @sudo launchctl bootout system/org.nixos.linux-builder 2>/dev/null || true
        @echo "linux-builder stopped"

# Is the Linux builder running?
builder-status:
        @sudo launchctl print system/org.nixos.linux-builder 2>/dev/null | grep -E "^\s+state = " || echo "not loaded (stopped)"
