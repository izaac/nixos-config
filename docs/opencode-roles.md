# OpenCode Roles and Generated Config

The OpenCode host config is data-driven from two tracked files under `home/ai-agents/opencode/`:

- `roles.toml` is the edit point for provider profiles, model pins, fallback chains, and validator
  metadata.
- `opencode.template.jsonc` holds the structural config, comments, policies, plugins, and prompts,
  with placeholders for model pins and fallbacks.

## Profiles

`roles.toml` declares `default_profile = "token-pass"` and three provider profiles:

- `token-pass` (default, provider `vercel`): savings-first Vercel AI Gateway seats, DeepSeek
  workers, GLM reviewer/architect/title/low-cost seats, Kimi arbiter and vision.
- `vercel` (provider `vercel`): mixed Vercel AI Gateway seats (SubQ primary, MiniMax reviewer and
  architect, GPT vision, hy4-flash low-cost seats).
- `opencode-go` (provider `opencode-go`): the original OpenCode Go seat pins.

Shared provider-independent seats live once in `[agents]` and are never duplicated per profile:
`bedrock = "local-bedrock/claude-sonnet"`, `bedrock-haiku = "local-bedrock/claude-haiku"`, and
`bedrock-opus = "local-bedrock/claude-opus"`. These local Bedrock seats are fixed across every
profile and must not carry a profile provider prefix.

Each `[profiles.<name>]` table defines `provider`, `primary_model`, the nine profile seats under
`[profiles.<name>.agents]` (`title`, `explore`, `general`, `reviewer`, `arbiter`, `architect`,
`evidence-vision`, `lite-assistant`, `reader`), and `[[profiles.<name>.fallbacks]]` entries. All
profiles must define the same seat set; a missing or extra seat is a hard error. Every profile pin
and every fallback `from`/`to` must start with `<provider>/`. Fallback chains must be acyclic.

## Active Profile Selector

The active profile is resolved in this order:

1. `--profile NAME` on the renderer or validator.
2. `home/ai-agents/opencode/profile.local` (one line, profile name), untracked and gitignored.
3. `default_profile` in `roles.toml`.

There is no environment variable override. An unknown or empty selector profile is a hard error that
lists the valid profiles and the reset hint `just opencode-switch reset`. Because the selector is
untracked and excluded from the Nix flake source, CI and `just opencode-check` always validate
`default_profile`.

## Switch and Render

Use the switch command to change profiles:

```bash
just opencode-switch              # numbered menu on a TTY, else list profiles and current
just opencode-switch status       # active profile, source, seats
just opencode-switch vercel       # write selector, render, and validate
just opencode-switch check        # renderer --check plus validator honoring the selector
just opencode-switch reset        # remove selector, render and validate default_profile
```

Switching writes the selector, renders, and checks. If rendering or validation fails, the selector
is removed, the default profile is rendered again, and the command exits non-zero. A successful
switch prints the active profile, changed seats, and a reminder that model pins are fixed at session
start, so restart OpenCode and expect the change on new sessions only. No NixOS rebuild is needed:
the host files are live-linked from the working tree.

To render manually after editing `roles.toml`:

```bash
just opencode-render
```

The renderer (`scripts/render-opencode-config.py`) merges shared `[agents]` with the active
profile's agents and writes:

- `home/ai-agents/opencode/opencode.jsonc`, replacing the model placeholders and fallback marker.
- The `model:` line in each `home/ai-agents/opencode/agents/*.md` frontmatter whose ID appears in the
  merged agent set.

Do not hand-edit the generated `opencode.jsonc` or the generated agent `model:` lines. The renderer
fails on unresolved placeholders, missing profiles, or agent markdown IDs that are not defined in
the merged seat set.

## Check Gate

`just opencode-check` runs the renderer with `--check` and then
`scripts/validate-opencode-config.py`. The same pair runs in the flake `opencode-config` check. The
check fails if generated files are stale, if the config schema URL, system agent caveman markers, or
plugin paths are wrong, or if pins and fallbacks drift from the active profile in `roles.toml`. The
validator also checks shared `[agents]` pins for profile provider prefixes, profile seat-set
mismatches, wrong provider prefixes in pins and fallbacks, and fallback cycles. Both scripts accept
`--profile NAME` to override the selector for one run.

`just opencode-regression` runs the flake `opencode-regression` check, which executes
`scripts/tests/opencode-config-regression.py` against temporary copies of `scripts/` and
`home/ai-agents/opencode/`. It covers all profiles rendering and validating, stale roles, generated
config, and agent model drift, profile seat mismatches, provider-prefix and shared-pin errors,
selector precedence, unknown selector errors, switch/reset/rollback behavior, and validator
failures for broken reviewer, arbiter, fallback, and validation metadata.

## Adding a Provider Profile

Add a new `[profiles.<name>]` table to `roles.toml` with `provider = "<prefix>"`, a prefixed
`primary_model`, all nine prefixed seats under `[profiles.<name>.agents]`, and an acyclic list of
`[[profiles.<name>.fallbacks]]` with prefixed `from`/`to`. If the template's provider allow-list
does not permit the new provider, add it to `policies` in `opencode.template.jsonc`. Run
`just opencode-switch <name>`, then `just opencode-switch check`, then `just opencode-switch reset`
before committing generated files (the committed files must be rendered from `default_profile`).

## Scope

The live links in `home/ai-agents/opencode.nix` still point at the tracked working-tree files. The
agentbox guest overlay keeps its own seat overrides and is intentionally separate from this host
render path.
