# OpenCode Roles and Generated Config

The OpenCode host config is data-driven from two tracked files under `home/ai-agents/opencode/`:

- `roles.toml` is the edit point for provider profiles, model pins, fallback chains, and validator
  metadata.
- `opencode.template.jsonc` holds the structural config, comments, policies, plugins, and prompts,
  with placeholders for model pins and fallbacks.

## Quick Switch

To change models or provider temporarily, switch the whole seat set with one command:

```bash
just opencode-switch status   # active profile, source, and seats
just opencode-switch vercel   # token-pass (default), vercel, or opencode-go
just opencode-switch reset    # remove the temporary selector, back to default
```

Restart OpenCode after switching: the running session keeps its model, new sessions use the profile.
Details, rollback, and adding providers follow.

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

The switch commands are listed in Quick Switch; with no argument it opens a numbered menu on a TTY
(or lists profiles and the active one elsewhere), and `just opencode-switch check` re-runs the
renderer check and validator honoring the selector. Switching writes the selector, renders, and
checks; if rendering or validation fails, the selector is removed, the default profile is rendered
again, and the command exits non-zero. A successful switch prints the active profile, changed seats,
and a reminder that model pins are fixed at session start, so restart OpenCode and expect the change
on new sessions only. No NixOS rebuild is needed: the host files are live-linked from the working
tree.

To render manually after editing `roles.toml`:

```bash
just opencode-render
```

The renderer (`scripts/render-opencode-config.py`) merges shared `[agents]` with the active
profile's agents and writes:

- `home/ai-agents/opencode/opencode.jsonc`, replacing the model placeholders and fallback marker.
- The `model:` line in each `home/ai-agents/opencode/agents/*.md` frontmatter whose ID appears in
  the merged agent set.

Do not hand-edit the generated `opencode.jsonc` or the generated agent `model:` lines. The renderer
fails on unresolved placeholders, missing profiles, or agent markdown IDs that are not defined in
the merged seat set.

## Check Gate

`just opencode-check` builds the flake `opencode-config` check and the `opencode-lint` check. The
config check runs the renderer with `--check` and then `scripts/validate-opencode-config.py`. It
fails if generated files are stale, if the config schema URL, system agent caveman markers, or
plugin paths are wrong, or if pins and fallbacks drift from the active profile in `roles.toml`. The
validator also checks shared `[agents]` pins for profile provider prefixes, profile seat-set
mismatches, wrong provider prefixes in pins and fallbacks, and fallback cycles. Both scripts accept
`--profile NAME` to override the selector for one run.

## Hardening and Strict Gate

The Python tooling in `scripts/*.py` and `scripts/tests/*.py` is hardened SPARK-style and gated by
`scripts/pyproject.toml`:

- Typed data structures (`dataclasses` for validated roles, profiles, fallbacks, and resolved state)
  replace loose dicts. Validation entry points are total on untrusted input and return error lists
  instead of raising. Internal preconditions and postconditions use explicit checks that raise
  `ContractViolationError`, never `assert`, so checks survive `-O`.
- `ruff` selects `ALL` with only documented, justified ignores, line length 100, target `py311`, and
  isort plus `ruff format` formatting. `ruff format --check` is part of the gate.
- `mypy` runs in strict mode with `warn_unreachable`, `warn_unused_ignores`, `no_implicit_reexport`,
  `disallow_any_generics`, `strict_equality`, `extra_checks`, `disallow_untyped_defs`,
  `disallow_incomplete_defs`, `check_untyped_defs`, `no_implicit_optional`, `warn_redundant_casts`,
  and extra error codes. `Any` stays out of signatures.
- `scripts/tests/opencode-profiles-property.py` uses deterministic Hypothesis settings
  (`derandomize=True`, `deadline=None`, no example database) to test validation totality on
  arbitrary objects and maps, seat-set and provider-prefix rejection, shared provider-prefix
  rejection, fallback cycle detection against an independent oracle, profile resolution precedence
  and selector errors, renderer idempotence and `--check` stability on generated profile sets, agent
  frontmatter rendering idempotence, seat-change symmetry, merged-agent invariants, and validator
  helper totality.
- Flake checks: `opencode-config`, `opencode-lint`, `opencode-property`, `opencode-regression`. The
  checks never depend on the untracked `profile.local` selector, so CI validates `default_profile`.

Run the gates locally:

```bash
just opencode-check      # config render/validate check plus strict lint gate
just opencode-lint       # ruff check, ruff format --check, mypy strict
just opencode-property   # Hypothesis property suite
just opencode-regression # renderer/validator/switch regression suite
```

Or inside the dev shell: `nix develop` gives `git`, `just`, `treefmt`, the Ada toolchain (`gnat`,
`gprbuild`, `alire`), the strict Python tooling (`ruff`, `mypy`, `hypothesis`, `json5`), and on
x86_64-linux `gnatprove` with `z3` and `cvc5`. From `scripts/`, run `ruff check .`,
`ruff format --check .`, and `mypy --config-file pyproject.toml .`.

`just opencode-regression` runs the flake `opencode-regression` check, which executes
`scripts/tests/opencode-config-regression.py` against temporary copies of `scripts/` and
`home/ai-agents/opencode/`. It covers all profiles rendering and validating, stale roles, generated
config, and agent model drift, profile seat mismatches, provider-prefix and shared-pin errors,
selector precedence, unknown selector errors, switch/reset/rollback behavior, and validator failures
for broken reviewer, arbiter, fallback, and validation metadata.

## SPARK Profile Core

The pure profile validation and resolution rules from `scripts/opencode_profiles.py` have a
SPARK-proof core in `scripts/spark/`: `opencode_profiles_core.ads`, `opencode_profiles_core.adb`,
`opencode_profiles_core_cli.adb`, `opencode_profiles_core.gpr`, and `prove.gpr`. The core is not a
runtime dependency. Python still owns TOML and JSONC parsing, selector and file I/O, rendering,
unmodeled metadata validation, and profile switching. The Ada core is a proved, independently
cross-checked oracle for the pure validation and resolution rules only; its CLI driver is compiled
with `SPARK_Mode Off` and only parses the line protocol and prints deterministic results.

What is proved: the pure validation and resolution rules only. `gnatprove --level=2 -j8 --timeout=5`
reports 24 checks (18 flow checks and 6 proof checks), 0 unproved, 0 justified, and no `Assume`
statements. The breakdown is 2 initialization, 2 run-time, 2 assertion, 1 contract, and 17
termination checks, and the run takes about 12 seconds on plex.

Abstract model assumptions: a non-empty provider is a single token without `/`; seat names map to
the shared and profile seat enums; providers, leading model prefixes, and fallback model strings are
interned into bounded token and node IDs per profile; profile names, `default_profile`, selector,
and flag map to profile indices. Bounds are `Max_Name` 64, `Max_Model` 128, `Max_Profiles` 8,
`Max_Seats` 16, `Max_Fallbacks` 16, `Max_Nodes` 32, and `Max_Tokens` 16. The CLI line protocol uses
`DEFAULT`, `SHARED`, `PROFILE`, `PRIMARY`, `PIN`, `FALLBACK`, `SELECTOR`, `FLAG`, and `END`, with
`~` for present blank values and `none` for an absent selector or flag. Output is `VALID 1` followed
by `ACTIVE <name> <source>` or `RESOLVE_ERROR <category>`, or `VALID 0` followed by `ERROR`
categories in canonical order (`SHARED_SEATS`, `PROFILE_SEATS`, `PREFIX`, `SHARED_PREFIX`, `CYCLE`,
`DEFAULT`, `EMPTY`). Protocol violations and over-limit inputs print `ERROR BOUNDS`; a slash
provider is rejected as `BOUNDS`.

Run locally: inside `nix develop`, build the core with
`gprbuild -p -P scripts/spark/opencode_profiles_core.gpr` on macOS or Linux. `just opencode-prove`
runs `gnatprove -P scripts/spark/prove.gpr --level=2 -j8 --timeout=5` through `nix shell` on
x86_64-linux, such as plex; macOS proof runs in `.github/workflows/opencode-prove.yml` or on the
Linux host. `just opencode-spark` builds the `opencode-spark-equivalence` flake check, which
compiles the Ada core derivation `opencode-spark-core` and runs the Python equivalence harness
offline without the untracked selector.

The equivalence harness is `scripts/tests/opencode-spark-equivalence.py --core PATH`. It is
deterministic, stdlib-only Python with a subprocess timeout: it encodes abstract roles inputs into
the CLI protocol, runs the core binary, parses the output, and compares validity, error categories,
and resolution against `validate_roles_data` plus `resolve_profile` on equivalent roles dicts. It
covers `roles.toml` with all profiles, custom multi-profile data, explicit invalid cases for shared
and profile seats (missing and extra), provider prefixes in primary, pins, and fallbacks, shared
prefix leaks, direct, self, and long fallback cycles plus acyclic graphs, blank and unknown default
profiles, empty inputs, resolution precedence (flag over selector over default), unknown and blank
selectors, unknown and blank flags, and a bounded deterministic generated matrix. Parity cases stay
inside the abstract model assumptions above.

## Adding a Provider Profile

Add a new `[profiles.<name>]` table to `roles.toml` with `provider = "<prefix>"`, a prefixed
`primary_model`, all nine prefixed seats under `[profiles.<name>.agents]`, and an acyclic list of
`[[profiles.<name>.fallbacks]]` with prefixed `from`/`to`. If the template's provider allow-list
does not permit the new provider, add it to `policies` in `opencode.template.jsonc`. Test with
`just opencode-switch <name>`, then run `just opencode-switch reset`; commit only the
`default_profile` render of the generated files.

## Scope

The live links in `home/ai-agents/opencode.nix` still point at the tracked working-tree files. The
agentbox guest overlay keeps its own seat overrides and is intentionally separate from this host
render path.
