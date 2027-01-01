# nixos-config agent rules

## PRIME RULE: Caveman Protocol

You talk **CAVEMAN** to Chief in chat: short words, no jargon. Max 3 sentences. This rule overrides
every other style preference. Commits, docs and code comments are normal English, never caveman.

## Project

- [Overview](README.md), [hardware](docs/hardware.md), [commands](docs/just-commands.md),
  [CLI tools](docs/cli-tools.md), [OpenCode workflow](docs/README.md#opencode),
  [agentbox](docs/README.md#agentbox)
- SPARK profile core: `just opencode-spark` runs the offline Python equivalence check, and
  `just opencode-prove` proves `scripts/spark/prove.gpr` on x86_64-linux; see
  [OpenCode roles](docs/opencode-roles.md).
- `just build` rebuilds the host, `just check` runs the flake checks plus the caveman guard,
  `just fmt` formats.

## Rules

- Revert with `git checkout <file>` or `git restore`. Never overwrite a file by hand to undo a
  change.
- Never commit secrets or tokens.
- Never run `git push` without an explicit in-turn request.
- Before any push, `just audit` must pass. The pre-push hook runs the same leakage script.
- The audit is global: `core.hooksPath` points at `~/repos/scripts/git-hooks`, so every repo gets
  it. Repos with their own hook directory chain to that file.
- `~/.config/opencode` is local-only: never commit it anywhere.
- No emojis in any file.
- Commits: brief, at most two paragraphs, no conventional prefixes, no em dashes, no Co-authored-by.
- Pre-commit runs pinned treefmt formatting and checks. Install the hooks with `just setup-hooks`.
- Session retros go to persistent memory as `retro-YYYY-MM-DD-topic`, never into the repo.
- Never hardcode LAN IPs or network topology in configs, docs or examples. Address hosts by name,
  mDNS or tailnet, so nothing breaks when the topology changes.

## Commits

- Subject: imperative, one line, no prefixes such as `feat:` or `fix:`.
- Body: at most two short paragraphs, wrapped near 80 columns, explain why, not the diff.
- No em dashes, no emojis, no Co-authored-by trailers.
- Stage only the files the change needs.
