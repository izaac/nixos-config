#!/usr/bin/env python3
"""Render OpenCode host config and agent seat pins from roles.toml.

Usage: render-opencode-config.py [--check] [--profile NAME]

Reads home/ai-agents/opencode/roles.toml and opencode.template.jsonc, then
writes home/ai-agents/opencode/opencode.jsonc and updates model: lines in
home/ai-agents/opencode/agents/*.md for IDs present in the active profile
merged with shared [agents].

The active profile is resolved as: --profile NAME > selector file
(home/ai-agents/opencode/profile.local) > default_profile.

With --check, nothing is written and the exit status is non-zero if any output
is stale.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import TYPE_CHECKING

sys.path.insert(0, str(Path(__file__).resolve().parent))

import opencode_profiles

if TYPE_CHECKING:
    from collections.abc import Sequence

PLACEHOLDER_RE = re.compile(r"__[A-Z0-9_]+__")
FALLBACKS_MARKER = "// __FALLBACKS__"


def fail(message: str) -> None:
    """Print a CLI error line to stderr."""
    print(f"ERROR: {message}", file=sys.stderr)


def model_placeholders(state: opencode_profiles.ProfileState) -> dict[str, str]:
    """Build the placeholder-to-model map for a resolved profile state."""
    opencode_profiles.require(
        opencode_profiles.is_non_empty_string(state.primary_model),
        "profile state must carry a non-empty primary model",
    )
    placeholders: dict[str, str] = {"__PRIMARY_MODEL__": state.primary_model}
    for agent_id, model in state.agents.items():
        opencode_profiles.require(
            opencode_profiles.is_non_empty_string(agent_id)
            and opencode_profiles.is_non_empty_string(model),
            "profile state agents must be non-empty seat IDs and model pins",
        )
        token = "__AGENT_" + re.sub(r"[^A-Za-z0-9]", "_", agent_id).upper() + "_MODEL__"
        placeholders[token] = model
    return placeholders


def render_config(
    template: str,
    state: opencode_profiles.ProfileState,
) -> tuple[str | None, list[str]]:
    """Render the OpenCode JSONC config from template and resolved state."""
    rendered = template

    for token, model in model_placeholders(state).items():
        quoted = json.dumps(token)
        replacement = json.dumps(model)
        rendered = rendered.replace(quoted, replacement)

    lines = rendered.splitlines(keepends=True)
    marker_index: int | None = None
    for index, line in enumerate(lines):
        if line.strip() == FALLBACKS_MARKER:
            if marker_index is not None:
                return None, ["duplicate fallbacks marker in template"]
            marker_index = index
    if marker_index is None:
        return None, [f"template missing fallbacks marker {FALLBACKS_MARKER!r}"]

    marker_line = lines[marker_index]
    indent = marker_line[: len(marker_line) - len(marker_line.lstrip())]
    fallback_lines = [
        f'{indent}{{ "from": {json.dumps(entry.from_model)}, '
        f'"to": {json.dumps(entry.to_model)} }},\n'
        for entry in state.fallbacks
    ]
    lines[marker_index : marker_index + 1] = fallback_lines
    rendered = "".join(lines)

    unresolved = sorted(set(PLACEHOLDER_RE.findall(rendered)))
    if unresolved:
        return None, ["unresolved placeholder(s) in generated config: " + ", ".join(unresolved)]
    opencode_profiles.require(
        FALLBACKS_MARKER not in rendered,
        "rendered config must not retain the fallbacks marker",
    )
    return rendered, []


def render_agent_text(
    text: str,
    path_label: str,
    model: str,
) -> tuple[str | None, str | None]:
    """Render one agent markdown document, preserving frontmatter formatting."""
    lines = text.splitlines(keepends=True)
    if not lines or lines[0].strip() != "---":
        return None, f"{path_label}: missing YAML frontmatter"
    end_index: int | None = None
    for index in range(1, len(lines)):
        if lines[index].strip() == "---":
            end_index = index
            break
    if end_index is None:
        return None, f"{path_label}: unterminated YAML frontmatter"

    model_indexes = [index for index in range(1, end_index) if lines[index].startswith("model:")]
    if len(model_indexes) > 1:
        return None, f"{path_label}: expected at most one model: line in frontmatter"

    if not model_indexes:
        newline = "\r\n" if lines[0].endswith("\r\n") else "\n"
        mode_indexes = [index for index in range(1, end_index) if lines[index].startswith("mode:")]
        insert_at = mode_indexes[0] + 1 if mode_indexes else end_index
        lines.insert(insert_at, f"model: {model}{newline}")
        return "".join(lines), None

    index = model_indexes[0]
    old_line = lines[index]
    newline = "\r\n" if old_line.endswith("\r\n") else "\n"
    lines[index] = f"model: {model}{newline}"
    return "".join(lines), None


def render_agent_file(path: Path, model: str) -> tuple[str | None, str | None]:
    """Render one agent markdown file on disk."""
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as exc:
        return None, f"failed to read {path}: {exc}"
    return render_agent_text(text, str(path), model)


def render_all(
    config_dir: str | Path,
    profile: str | None = None,
) -> tuple[list[tuple[Path, str]], list[str]]:
    """Compute all generated file contents for config_dir and profile."""
    config_path = Path(config_dir)
    roles_path = config_path / "roles.toml"
    template_path = config_path / "opencode.template.jsonc"
    output_path = config_path / "opencode.jsonc"
    agents_dir = config_path / "agents"

    state, errors = opencode_profiles.load_profile_state(config_path, profile_override=profile)
    if errors or state is None:
        return [], errors or ["failed to resolve OpenCode profile state"]

    try:
        template = template_path.read_text(encoding="utf-8")
    except OSError as exc:
        return [], [f"failed to read {template_path}: {exc}"]

    rendered_config, errors = render_config(template, state)
    if errors or rendered_config is None:
        return [], errors

    updates: list[tuple[Path, str]] = [(output_path, rendered_config)]
    errors = []
    if agents_dir.is_dir():
        for agent_path in sorted(agents_dir.glob("*.md")):
            agent_id = agent_path.stem
            if agent_id not in state.agents:
                errors.append(
                    f"{agent_path}: agent ID '{agent_id}' is not defined in "
                    f"{roles_path} profile '{state.profile_name}' agents or "
                    "shared [agents]"
                )
                continue
            rendered_agent, error = render_agent_file(agent_path, state.agents[agent_id])
            if error is not None:
                errors.append(error)
                continue
            if rendered_agent is None:
                errors.append(f"{agent_path}: renderer returned no content")
                continue
            updates.append((agent_path, rendered_agent))
    if errors:
        return [], errors

    return updates, []


def stale_outputs(updates: list[tuple[Path, str]]) -> list[tuple[Path, str]]:
    """Return generated updates whose on-disk content differs or is unreadable."""
    stale: list[tuple[Path, str]] = []
    for path, generated in updates:
        try:
            current: str | None = path.read_text(encoding="utf-8")
        except OSError:
            current = None
        if current != generated:
            stale.append((path, generated))
    return stale


def main(argv: Sequence[str] | None = None) -> int:
    """Run the OpenCode renderer CLI."""
    parser = argparse.ArgumentParser(description="Render OpenCode config from roles.toml.")
    parser.add_argument(
        "--check",
        action="store_true",
        help="verify generated files are up to date without writing",
    )
    parser.add_argument(
        "--profile",
        help="profile name from roles.toml [profiles]; overrides the selector",
    )
    args = parser.parse_args(argv)

    config_dir = Path(__file__).resolve().parent.parent / "home/ai-agents/opencode"
    updates, errors = render_all(config_dir, profile=args.profile)
    if errors:
        for error in errors:
            fail(error)
        return 1

    stale = stale_outputs(updates)
    if args.check:
        if stale:
            for path, _ in stale:
                fail(f"stale generated file: {path}")
            fail("run `just opencode-render` to update generated OpenCode files")
            return 1
        print("OpenCode generated files are up to date")
        return 0

    for path, generated in stale:
        path.write_text(generated, encoding="utf-8")
        print(f"updated {path}")
    if not stale:
        print("OpenCode generated files already up to date")
    return 0


if __name__ == "__main__":
    sys.exit(main())
