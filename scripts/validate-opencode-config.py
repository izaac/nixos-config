"""Offline structural validation of the tracked OpenCode config.

Usage: validate-opencode-config.py <config-path> <config-dir>
"""

import os
import sys

import json5

EXPECTED_SCHEMA = "https://opencode.ai/config.json"
EXPECTED_REVIEWER_MODEL = "opencode-go/minimax-m3"
EXPECTED_ARBITER_MODEL = "opencode-go/kimi-k3.1-pro"
SYSTEM_AGENTS = ("build", "plan")
CAVEMAN_MARKERS = ("caveman", "max 3 sentences")


def is_non_empty_string(value):
    return isinstance(value, str) and value.strip() != ""


def validate_model_shape(label, model, errors):
    if isinstance(model, str):
        if not is_non_empty_string(model):
            errors.append(f"{label}: model must be a non-empty string")
        return
    if not isinstance(model, dict):
        errors.append(
            f"{label}: model must be a non-empty string or an object with "
            "providerID, model, and optional variant"
        )
        return
    for key in ("providerID", "model"):
        if not is_non_empty_string(model.get(key)):
            errors.append(f"{label}: model.{key} must be a non-empty string")
    if "variant" in model and not is_non_empty_string(model["variant"]):
        errors.append(f"{label}: model.variant must be a non-empty string")


def validate(config_path, config_dir):
    errors = []
    try:
        with open(config_path, "r", encoding="utf-8") as handle:
            config = json5.load(handle)
    except (OSError, ValueError) as exc:
        return [f"failed to parse JSONC config {config_path}: {exc}"]

    if not isinstance(config, dict):
        return [f"{config_path}: top-level value must be an object"]

    if config.get("$schema") != EXPECTED_SCHEMA:
        errors.append(
            f"$schema: expected {EXPECTED_SCHEMA!r}, got {config.get('$schema')!r}"
        )

    if not is_non_empty_string(config.get("model")):
        errors.append("model: top-level default model must be a non-empty string")

    agents = config.get("agents")
    if not isinstance(agents, dict):
        errors.append("agents: must be an object")
        agents = {}

    reviewer = agents.get("reviewer")
    reviewer_model = reviewer.get("model") if isinstance(reviewer, dict) else None
    if reviewer_model != EXPECTED_REVIEWER_MODEL:
        errors.append(
            f"agents.reviewer.model: expected {EXPECTED_REVIEWER_MODEL!r}, "
            f"got {reviewer_model!r}"
        )

    arbiter = agents.get("arbiter")
    arbiter_model = arbiter.get("model") if isinstance(arbiter, dict) else None
    if arbiter_model != EXPECTED_ARBITER_MODEL:
        errors.append(
            f"agents.arbiter.model: expected {EXPECTED_ARBITER_MODEL!r}, "
            f"got {arbiter_model!r}"
        )

    for name in SYSTEM_AGENTS:
        agent = agents.get(name)
        system = agent.get("system") if isinstance(agent, dict) else None
        if not is_non_empty_string(system):
            errors.append(f"agents.{name}.system: must be a non-empty string")
            continue
        lowered = system.lower()
        for marker in CAVEMAN_MARKERS:
            if marker not in lowered:
                errors.append(
                    f"agents.{name}.system: missing required caveman rule "
                    f"marker {marker!r}"
                )

    for name, agent in agents.items():
        if not isinstance(agent, dict):
            errors.append(f"agents.{name}: must be an object")
            continue
        if "model" in agent:
            validate_model_shape(f"agents.{name}.model", agent["model"], errors)

    plugins = config.get("plugins", [])
    if not isinstance(plugins, list):
        errors.append("plugins: must be a list")
        plugins = []
    for index, entry in enumerate(plugins):
        if isinstance(entry, dict):
            package = entry.get("package")
            if not is_non_empty_string(package):
                errors.append(
                    f"plugins[{index}]: package must be a non-empty string"
                )
                continue
        elif isinstance(entry, str):
            package = entry
            if not is_non_empty_string(package):
                errors.append(
                    f"plugins[{index}]: plugin package must be a non-empty string"
                )
                continue
        else:
            errors.append(
                f"plugins[{index}]: plugin entry must be a string or an object "
                "with a non-empty package"
            )
            continue
        if package.startswith("./plugin/"):
            target = os.path.normpath(os.path.join(config_dir, package))
            if not os.path.exists(target):
                errors.append(
                    f"plugins[{index}]: local plugin path {package!r} does not "
                    f"exist at {target}"
                )

    return errors


def main():
    if len(sys.argv) != 3:
        print(
            "usage: validate-opencode-config.py <config-path> <config-dir>",
            file=sys.stderr,
        )
        return 2

    config_path = os.path.abspath(sys.argv[1])
    config_dir = os.path.abspath(sys.argv[2])
    if not os.path.isfile(config_path):
        print(f"ERROR: config file not found: {config_path}", file=sys.stderr)
        return 1
    if not os.path.isdir(config_dir):
        print(f"ERROR: config directory not found: {config_dir}", file=sys.stderr)
        return 1

    errors = validate(config_path, config_dir)
    if errors:
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        return 1
    print(f"OpenCode config OK: {config_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
