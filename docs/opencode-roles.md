# OpenCode Roles and Generated Config

The OpenCode host config is data-driven from two tracked files under `home/ai-agents/opencode/`:

- `roles.toml` is the edit point for model pins, fallback chain, and validator metadata. Edit
  `primary_model`, `[agents]`, `[[fallbacks]]`, or `[validation]` here.
- `opencode.template.jsonc` holds the structural config, comments, policies, plugins, and prompts,
  with placeholders for model pins and fallbacks.

## Render

After editing `roles.toml`, regenerate the outputs:

```bash
just opencode-render
```

The renderer (`scripts/render-opencode-config.py`) writes:

- `home/ai-agents/opencode/opencode.jsonc`, replacing the model placeholders and fallback marker
  from `roles.toml`.
- The `model:` line in each `home/ai-agents/opencode/agents/*.md` frontmatter whose ID appears in
  the `[agents]` table.

Do not hand-edit the generated `opencode.jsonc` or the generated agent `model:` lines. The renderer
fails on unresolved placeholders or missing roles.

## Check Gate

`just opencode-check` runs the renderer with `--check` and then
`scripts/validate-opencode-config.py`. The same pair runs in the flake `opencode-config` check. The
check fails if generated files are stale, if the config schema URL, system agent caveman markers, or
plugin paths are wrong, or if pins and fallbacks drift from `roles.toml`.

`just opencode-regression` runs the flake `opencode-regression` check, which executes
`scripts/tests/opencode-config-regression.py` against temporary copies of `scripts/` and
`home/ai-agents/opencode/`. It covers stale roles, generated config, and agent model drift, unknown
agent markdown files, missing model line insertion, and validator failures for broken reviewer,
arbiter, fallback, and validation metadata.

## Scope

The live links in `home/ai-agents/opencode.nix` still point at the tracked working-tree files. The
agentbox guest overlay keeps its own seat overrides and is intentionally separate from this host
render path.
