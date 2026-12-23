#!/usr/bin/env python3
"""Render OpenCode host config and agent seat pins from roles.toml.

Usage: render-opencode-config.py [--check]

Reads home/ai-agents/opencode/roles.toml and opencode.template.jsonc, then
writes home/ai-agents/opencode/opencode.jsonc and updates model: lines in
home/ai-agents/opencode/agents/*.md for IDs present in roles.toml.

With --check, nothing is written and the exit status is non-zero if any output
is stale.
"""

import argparse
import json
import re
import sys
import tomllib
from pathlib import Path

PLACEHOLDER_RE = re.compile(r"__[A-Z0-9_]+__")
FALLBACKS_MARKER = "// __FALLBACKS__"


def fail(message):
    print(f"ERROR: {message}", file=sys.stderr)


def load_roles(path):
    try:
        data = tomllib.loads(path.read_text(encoding="utf-8"))
    except OSError as exc:
        return None, [f"failed to read {path}: {exc}"]
    except tomllib.TOMLDecodeError as exc:
        return None, [f"failed to parse TOML {path}: {exc}"]

    errors = []
    if not isinstance(data, dict):
        return None, [f"{path}: top-level value must be a table"]

    primary = data.get("primary_model")
    if not isinstance(primary, str) or not primary.strip():
        errors.append(f"{path}: primary_model must be a non-empty string")

    agents = data.get("agents")
    if not isinstance(agents, dict):
        errors.append(f"{path}: [agents] table is required")
        agents = {}
    for agent_id, model in agents.items():
        if not isinstance(agent_id, str) or not agent_id:
            errors.append(f"{path}: agent ID must be a non-empty string")
        if not isinstance(model, str) or not model.strip():
            errors.append(f"{path}: agents.{agent_id} must be a non-empty string")

    fallbacks = data.get("fallbacks")
    if not isinstance(fallbacks, list):
        errors.append(f"{path}: [[fallbacks]] entries are required")
        fallbacks = []
    for index, entry in enumerate(fallbacks):
        if not isinstance(entry, dict):
            errors.append(f"{path}: fallbacks[{index}] must be a table")
            continue
        for key in ("from", "to"):
            value = entry.get(key)
            if not isinstance(value, str) or not value.strip():
                errors.append(
                    f"{path}: fallbacks[{index}].{key} must be a non-empty string"
                )

    if errors:
        return None, errors
    return {
        "primary_model": primary,
        "agents": agents,
        "fallbacks": [{"from": entry["from"], "to": entry["to"]} for entry in fallbacks],
    }, []


def model_placeholders(roles):
    placeholders = {"__PRIMARY_MODEL__": roles["primary_model"]}
    for agent_id, model in roles["agents"].items():
        token = "__AGENT_" + re.sub(r"[^A-Za-z0-9]", "_", agent_id).upper() + "_MODEL__"
        placeholders[token] = model
    return placeholders


def render_config(template, roles):
    rendered = template

    for token, model in model_placeholders(roles).items():
        quoted = json.dumps(token)
        replacement = json.dumps(model)
        rendered = rendered.replace(quoted, replacement)

    lines = rendered.splitlines(keepends=True)
    marker_index = None
    for index, line in enumerate(lines):
        if line.strip() == FALLBACKS_MARKER:
            if marker_index is not None:
                fail_lines = "duplicate fallbacks marker in template"
                return None, [fail_lines]
            marker_index = index
    if marker_index is None:
        return None, [f"template missing fallbacks marker {FALLBACKS_MARKER!r}"]

    marker_line = lines[marker_index]
    indent = marker_line[: len(marker_line) - len(marker_line.lstrip())]
    fallback_lines = []
    for entry in roles["fallbacks"]:
        fallback_lines.append(
            f"{indent}{{ \"from\": {json.dumps(entry['from'])}, "
            f"\"to\": {json.dumps(entry['to'])} }},\n"
        )
    lines[marker_index : marker_index + 1] = fallback_lines
    rendered = "".join(lines)

    unresolved = sorted(set(PLACEHOLDER_RE.findall(rendered)))
    if unresolved:
        return None, [
            "unresolved placeholder(s) in generated config: " + ", ".join(unresolved)
        ]
    return rendered, []


def render_agent_file(path, model):
    text = path.read_text(encoding="utf-8")
    lines = text.splitlines(keepends=True)
    if not lines or lines[0].strip() != "---":
        return None, f"{path}: missing YAML frontmatter"
    end_index = None
    for index in range(1, len(lines)):
        if lines[index].strip() == "---":
            end_index = index
            break
    if end_index is None:
        return None, f"{path}: unterminated YAML frontmatter"

    model_indexes = [
        index
        for index in range(1, end_index)
        if lines[index].startswith("model:")
    ]
    if len(model_indexes) > 1:
        return None, f"{path}: expected at most one model: line in frontmatter"

    if not model_indexes:
        newline = "\r\n" if lines[0].endswith("\r\n") else "\n"
        mode_indexes = [
            index
            for index in range(1, end_index)
            if lines[index].startswith("mode:")
        ]
        if mode_indexes:
            insert_at = mode_indexes[0] + 1
        else:
            insert_at = end_index
        lines.insert(insert_at, f"model: {model}{newline}")
        return "".join(lines), None

    index = model_indexes[0]
    old_line = lines[index]
    newline = "\r\n" if old_line.endswith("\r\n") else "\n"
    lines[index] = f"model: {model}{newline}"
    return "".join(lines), None


def render_all(config_dir):
    roles_path = config_dir / "roles.toml"
    template_path = config_dir / "opencode.template.jsonc"
    output_path = config_dir / "opencode.jsonc"
    agents_dir = config_dir / "agents"

    roles, errors = load_roles(roles_path)
    if errors:
        return [], errors

    try:
        template = template_path.read_text(encoding="utf-8")
    except OSError as exc:
        return [], [f"failed to read {template_path}: {exc}"]

    rendered_config, errors = render_config(template, roles)
    if errors:
        return [], errors

    updates = [(output_path, rendered_config)]
    errors = []
    if agents_dir.is_dir():
        for agent_path in sorted(agents_dir.glob("*.md")):
            agent_id = agent_path.stem
            if agent_id not in roles["agents"]:
                errors.append(
                    f"{agent_path}: agent ID '{agent_id}' is not defined in "
                    f"{roles_path} [agents]"
                )
                continue
            rendered_agent, error = render_agent_file(
                agent_path, roles["agents"][agent_id]
            )
            if error:
                errors.append(error)
                continue
            updates.append((agent_path, rendered_agent))
    if errors:
        return [], errors

    return updates, []


def main():
    parser = argparse.ArgumentParser(
        description="Render OpenCode config from roles.toml."
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="verify generated files are up to date without writing",
    )
    args = parser.parse_args()

    config_dir = Path(__file__).resolve().parent.parent / "home/ai-agents/opencode"
    updates, errors = render_all(config_dir)
    if errors:
        for error in errors:
            fail(error)
        return 1

    stale = []
    for path, generated in updates:
        try:
            current = path.read_text(encoding="utf-8")
        except OSError:
            current = None
        if current != generated:
            stale.append((path, generated))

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
