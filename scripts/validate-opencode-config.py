"""Offline structural validation of the tracked OpenCode config.

Usage: validate-opencode-config.py [--profile NAME] <config-path> <config-dir>

Expected primary/agent models, fallbacks, schema URL, system agent IDs, and
caveman markers come from roles.toml in <config-dir>, using the active profile
merged with shared [agents]. The active profile is resolved as: --profile NAME
> selector file (profile.local) > default_profile.
"""

import argparse
import json
import os
import re
import sys

try:
    import json5
except ImportError:
    json5 = None

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import opencode_profiles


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


def _strip_jsonc(text):
    """Strip // and /* */ comments outside strings, then trailing commas."""
    out = []
    index = 0
    length = len(text)
    in_string = False
    quote = None
    while index < length:
        char = text[index]
        if in_string:
            out.append(char)
            if char == "\\" and index + 1 < length:
                out.append(text[index + 1])
                index += 2
                continue
            if char == quote:
                in_string = False
            index += 1
            continue
        if char in ('"', "'"):
            in_string = True
            quote = char
            out.append(char)
            index += 1
            continue
        if char == "/" and index + 1 < length and text[index + 1] == "/":
            newline = text.find("\n", index)
            if newline == -1:
                break
            out.append("\n")
            index = newline + 1
            continue
        if char == "/" and index + 1 < length and text[index + 1] == "*":
            end = text.find("*/", index + 2)
            if end == -1:
                break
            index = end + 2
            continue
        out.append(char)
        index += 1
    return re.sub(r",(\s*[}\]])", r"\1", "".join(out))


def load_jsonc(text):
    if json5 is not None:
        return json5.loads(text)
    return json.loads(_strip_jsonc(text))


def normalize_fallbacks(value):
    if not isinstance(value, list):
        return None
    normalized = []
    for item in value:
        if not isinstance(item, dict):
            return None
        if not all(is_non_empty_string(item.get(key)) for key in ("from", "to")):
            return None
        normalized.append({"from": item["from"], "to": item["to"]})
    return normalized


def validate(config_path, config_dir, profile=None):
    errors = []
    state, state_errors = opencode_profiles.load_profile_state(
        config_dir, profile_override=profile
    )
    if state_errors:
        return state_errors

    roles = {
        "primary_model": state["primary_model"],
        "agents": state["agents"],
        "fallbacks": state["fallbacks"],
        "expected_schema": state["validation"]["expected_schema"],
        "system_agents": state["validation"]["system_agents"],
        "caveman_markers": state["validation"]["caveman_markers"],
    }

    try:
        with open(config_path, "r", encoding="utf-8") as handle:
            config = load_jsonc(handle.read())
    except (OSError, ValueError) as exc:
        return [f"failed to parse JSONC config {config_path}: {exc}"]

    if not isinstance(config, dict):
        return [f"{config_path}: top-level value must be an object"]

    expected_schema = roles["expected_schema"]
    if config.get("$schema") != expected_schema:
        errors.append(
            f"$schema: expected {expected_schema!r}, got {config.get('$schema')!r}"
        )

    expected_primary = roles["primary_model"]
    primary_model = config.get("model")
    if not is_non_empty_string(primary_model):
        errors.append("model: top-level default model must be a non-empty string")
    elif primary_model != expected_primary:
        errors.append(
            f"model: expected {expected_primary!r} from roles.toml "
            f"profile {state['profile_name']!r}, got {primary_model!r}"
        )

    agents = config.get("agents")
    if not isinstance(agents, dict):
        errors.append("agents: must be an object")
        agents = {}

    agents_dir = os.path.join(config_dir, "agents")
    for role_id, expected_model in roles["agents"].items():
        agent = agents.get(role_id)
        if isinstance(agent, dict):
            actual_model = agent.get("model")
            if actual_model != expected_model:
                errors.append(
                    f"agents.{role_id}.model: expected {expected_model!r} "
                    f"from roles.toml profile {state['profile_name']!r}, "
                    f"got {actual_model!r}"
                )
        elif not os.path.isfile(os.path.join(agents_dir, f"{role_id}.md")):
            errors.append(
                f"agents.{role_id}: role from roles.toml missing from config "
                f"and {agents_dir}/{role_id}.md"
            )

    for name in roles["system_agents"]:
        agent = agents.get(name)
        system = agent.get("system") if isinstance(agent, dict) else None
        if not is_non_empty_string(system):
            errors.append(f"agents.{name}.system: must be a non-empty string")
            continue
        lowered = system.lower()
        for marker in roles["caveman_markers"]:
            if marker.lower() not in lowered:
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
            if name not in roles["agents"]:
                errors.append(
                    f"agents.{name}.model: agent is not pinned in roles.toml "
                    f"profile {state['profile_name']!r} agents or shared [agents]"
                )

    plugins = config.get("plugins", [])
    if not isinstance(plugins, list):
        errors.append("plugins: must be a list")
        plugins = []
    fallback_plugin_found = False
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
        if package == "./plugin/model-fallback":
            fallback_plugin_found = True
            options = entry.get("options") if isinstance(entry, dict) else None
            fallbacks = options.get("fallbacks") if isinstance(options, dict) else None
            actual_fallbacks = normalize_fallbacks(fallbacks)
            if actual_fallbacks is None:
                errors.append(
                    f"plugins[{index}]: model-fallback options.fallbacks must be "
                    "a list of {from, to} string objects"
                )
            elif actual_fallbacks != roles["fallbacks"]:
                errors.append(
                    f"plugins[{index}]: model-fallback fallbacks do not match "
                    f"roles.toml profile {state['profile_name']!r} fallbacks"
                )

    if not fallback_plugin_found:
        errors.append("plugins: ./plugin/model-fallback entry is required")

    return errors


def main():
    parser = argparse.ArgumentParser(
        description="Validate a generated OpenCode config against roles.toml."
    )
    parser.add_argument("--profile", help="profile name from roles.toml [profiles]")
    parser.add_argument("config_path")
    parser.add_argument("config_dir")
    try:
        args = parser.parse_args()
    except SystemExit:
        print(
            "usage: validate-opencode-config.py [--profile NAME] "
            "<config-path> <config-dir>",
            file=sys.stderr,
        )
        return 2

    config_path = os.path.abspath(args.config_path)
    config_dir = os.path.abspath(args.config_dir)
    if not os.path.isfile(config_path):
        print(f"ERROR: config file not found: {config_path}", file=sys.stderr)
        return 1
    if not os.path.isdir(config_dir):
        print(f"ERROR: config directory not found: {config_dir}", file=sys.stderr)
        return 1

    errors = validate(config_path, config_dir, profile=args.profile)
    if errors:
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        return 1
    print(f"OpenCode config OK: {config_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
