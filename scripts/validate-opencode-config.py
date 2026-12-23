"""Offline structural validation of the tracked OpenCode config.

Usage: validate-opencode-config.py <config-path> <config-dir>

Expected primary/agent models, fallbacks, schema URL, system agent IDs, and
caveman markers come from roles.toml in <config-dir>.
"""

import os
import sys
import tomllib

import json5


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


def load_roles(config_dir):
    roles_path = os.path.join(config_dir, "roles.toml")
    try:
        with open(roles_path, "rb") as handle:
            roles = tomllib.load(handle)
    except OSError as exc:
        return None, [f"failed to read roles file {roles_path}: {exc}"]
    except tomllib.TOMLDecodeError as exc:
        return None, [f"failed to parse roles file {roles_path}: {exc}"]

    errors = []
    if not isinstance(roles, dict):
        return None, [f"{roles_path}: top-level value must be a table"]

    if not is_non_empty_string(roles.get("primary_model")):
        errors.append(f"{roles_path}: primary_model must be a non-empty string")

    agents = roles.get("agents")
    if not isinstance(agents, dict) or not agents:
        errors.append(f"{roles_path}: [agents] table must be non-empty")
        agents = {}
    for agent_id, model in agents.items():
        if not isinstance(agent_id, str) or not agent_id:
            errors.append(f"{roles_path}: agent ID must be a non-empty string")
        if not isinstance(model, str) or not model.strip():
            errors.append(f"{roles_path}: agents.{agent_id} must be a non-empty string")

    fallbacks = roles.get("fallbacks")
    normalized_fallbacks = []
    if not isinstance(fallbacks, list) or not fallbacks:
        errors.append(f"{roles_path}: [[fallbacks]] entries must be non-empty")
        fallbacks = []
    for index, entry in enumerate(fallbacks):
        if not isinstance(entry, dict):
            errors.append(f"{roles_path}: fallbacks[{index}] must be a table")
            continue
        if not all(is_non_empty_string(entry.get(key)) for key in ("from", "to")):
            errors.append(
                f"{roles_path}: fallbacks[{index}] needs non-empty from and to strings"
            )
            continue
        normalized_fallbacks.append(
            {"from": entry["from"], "to": entry["to"]}
        )

    validation = roles.get("validation")
    if not isinstance(validation, dict):
        errors.append(f"{roles_path}: [validation] table is required")
        validation = {}

    expected_schema = validation.get("expected_schema")
    if not is_non_empty_string(expected_schema):
        errors.append(
            f"{roles_path}: validation.expected_schema must be a non-empty string"
        )

    system_agents = validation.get("system_agents")
    if (
        not isinstance(system_agents, list)
        or not system_agents
        or not all(is_non_empty_string(name) for name in system_agents)
    ):
        errors.append(
            f"{roles_path}: validation.system_agents must be a non-empty list of strings"
        )
        system_agents = []

    caveman_markers = validation.get("caveman_markers")
    if (
        not isinstance(caveman_markers, list)
        or not caveman_markers
        or not all(is_non_empty_string(marker) for marker in caveman_markers)
    ):
        errors.append(
            f"{roles_path}: validation.caveman_markers must be a non-empty list of strings"
        )
        caveman_markers = []

    if errors:
        return None, errors
    return {
        "primary_model": roles["primary_model"],
        "agents": agents,
        "fallbacks": normalized_fallbacks,
        "expected_schema": expected_schema,
        "system_agents": system_agents,
        "caveman_markers": caveman_markers,
    }, []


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


def validate(config_path, config_dir):
    errors = []
    roles, role_errors = load_roles(config_dir)
    if role_errors:
        return role_errors

    try:
        with open(config_path, "r", encoding="utf-8") as handle:
            config = json5.load(handle)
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
            f"model: expected {expected_primary!r} from roles.toml, "
            f"got {primary_model!r}"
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
                    f"from roles.toml, got {actual_model!r}"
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
                    f"agents.{name}.model: agent is not pinned in roles.toml [agents]"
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
                    "roles.toml [[fallbacks]]"
                )

    if not fallback_plugin_found:
        errors.append("plugins: ./plugin/model-fallback entry is required")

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
