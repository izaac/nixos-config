# CLI Tools and Command Integration

This repository integrates several modern, Rust-based CLI utilities designed to improve performance
and safety compared to traditional GNU coreutils.

## The Comma Utility (`,`)

The `comma` tool (a wrapper for `nix-index`) allows for the execution of software without requiring
a permanent installation in the user environment. This is ideal for one-off tasks or testing new
packages.

### Usage

Prepend any command with a comma to execute it via Nix:

```bash
, cowsay "Hello from Nix"
```

**Mechanism:** `comma` queries the Nix package index to identify the correct package for the
requested binary, downloads it to the Nix store temporarily, executes the command, and ensures the
environment remains uncluttered.

### Pre-generated Index Database (`nix-index-database`)

Generating `nix-index` locally from scratch evaluates tens of thousands of Hydra narinfo files and
writes a large SQLite database. On low-power hardware like the Intel N100 on `plex`, building the
index locally takes 15 to 25 minutes and pegs CPU at 100%.

To avoid local builds, this repository integrates `github:nix-community/nix-index-database`. It
provides weekly pre-compiled binary databases through Home Manager:

- `programs.nix-index-database.comma.enable = true` wraps `comma` with the pre-indexed database
  (`comma-with-db`).
- `programs.nix-index.enable = true` symlinks `~/.cache/nix-index/files` to the pre-built store
  path, making `nix-locate` and command-not-found work immediately without running `nix-index`.

## Core Utility Replacements

The following tools are installed. Aliases are noted where they exist:

- **`rip` (rm-improved):** Installed but not aliased. `rm` keeps its normal behavior: on Linux it is
  the system `rm`, and on Darwin it is aliased to coreutils `rm`, so neither routes deletes through
  `rip`. Run `rip` explicitly when you want recoverable deletion.
- **`bat`:** Installed but not aliased. `cat` is unchanged; run `bat` directly for syntax
  highlighting and Git integration.
- **`eza`:** Installed; `l`, `ll`, `la`, and `lt` are aliased to eza, and `ls` keeps color and
  directory grouping.
- **`zoxide` (`cd`):** A smart directory jumper that learns your most-used paths to enable rapid
  navigation. Configured with `--cmd cd`, so it replaces the `cd` command.
- **`btop`:** Installed; `top` is aliased to btop for real-time CPU, memory, and network usage.
- **`yazi` (`y`):** A terminal-based file manager with high-performance image previews and intuitive
  navigation, exposed through the `y` shell wrapper.

## Nix Package Maintenance

### nix-update

Automatically bumps package versions and hashes for packages defined in a flake. Works with standard
`callPackage` packages in `nix-packages`.

```bash
cd ~/nix-packages

# Auto-detect latest version and update
nix-update --flake brush-shell

# Pin to a specific version
nix-update --flake --version=0.4.0 brush-shell
```

**Limitations:** Does not work with inline overlays (e.g., custom patches in `overlays/`). Only
works with packages that have a discoverable upstream (GitHub releases, PyPI, etc.).

### nurl

Generates Nix fetcher calls (with hashes) from repository URLs. Useful when adding new packages or
manually updating overlays.

```bash
# Generate fetchFromGitHub expression
nurl https://github.com/reubeno/brush v0.3.1

# Generate fetchurl hash for a release tarball
nurl https://github.com/ivaaaan/smug/archive/refs/tags/v0.3.5.tar.gz
```

**Workflow for overlay updates:**

1. Get the new hash: `nurl <source-url> <new-version>`
2. Update version and hash in the overlay file manually
3. Rebuild: `just build`

## Shell Configuration Validation

Shell configuration is modularized in `home/shell/*.nix`. The main interactive shell is Zsh:
`home/shell/zsh.nix` sets `programs.zsh.initContent`, and `home/shell/functions.nix` appends the
shell functions. To ensure changes do not introduce syntax errors that could break the login shell,
use the following validation command:

```bash
nix eval ".#nixosConfigurations.$(hostname).config.home-manager.users.$USER.programs.zsh.initContent" \
  --extra-experimental-features dynamic-derivations --raw | zsh -n
```

This command evaluates the Nix expression, extracts the raw Zsh content, and pipes it through
`zsh -n` to perform a syntax check without executing the code.
