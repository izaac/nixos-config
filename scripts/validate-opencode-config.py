"""Offline structural validation of the tracked OpenCode config.

Usage: validate-opencode-config.py [--profile NAME] <config-path> <config-dir>

Expected primary/agent models, fallbacks, schema URL, system agent IDs, and
caveman markers come from roles.toml in <config-dir>, using the active profile
merged with shared [agents]. The active profile is resolved as: --profile NAME
> selector file (profile.local) > default_profile.

The validator is total on untrusted config input: validation failures are
returned as error strings, never raised.
"""

from __future__ import annotations

import argparse
import importlib
import json
import re
import sys
from pathlib import Path
from typing import Protocol, cast

sys.path.insert(0, str(Path(__file__).resolve().parent))

import opencode_profiles


class _Json5Loader(Protocol):
    """Narrow protocol for the optional json5 loader."""

    def loads(self, text: str) -> object:
        """Parse a JSON5 document into a Python object."""


def _load_json5() -> _Json5Loader | None:
    """Import json5 when available, else return None for the strict fallback."""
    try:
        module = importlib.import_module("json5")
    except ImportError:
        # Plain nix python used by the switch script has no json5; the local
        # JSONC stripper below keeps validation working there.
        return None
    return cast("_Json5Loader", module)


_JSON5 = _load_json5()


def is_non_empty_string(value: object) -> bool:
    """Return True when value is a string containing non-whitespace text."""
    return opencode_profiles.is_non_empty_string(value)


def validate_model_shape(label: str, model: object, errors: list[str]) -> None:
    """Validate a model pin as either a string or {providerID, model, variant}."""
    if isinstance(model, str):
        if not is_non_empty_string(model):
            errors.append(f"{label}: model must be a non-empty string")
        return
    model_map = opencode_profiles.object_dict(model)
    if model_map is None:
        errors.append(
            f"{label}: model must be a non-empty string or an object with "
            "providerID, model, and optional variant"
        )
        return
    errors.extend(
        f"{label}: model.{key} must be a non-empty string"
        for key in ("providerID", "model")
        if not is_non_empty_string(model_map.get(key))
    )
    if "variant" in model_map and not is_non_empty_string(model_map["variant"]):
        errors.append(f"{label}: model.variant must be a non-empty string")


def _strip_jsonc(text: str) -> str:
    """Strip // and /* */ comments outside strings, then trailing commas."""
    out: list[str] = []
    index = 0
    length = len(text)
    in_string = False
    quote: str | None = None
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
        if char in {'"', "'"}:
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


def load_jsonc(text: str) -> object:
    """Parse JSONC with json5 when available, else strict stripped-JSON parsing."""
    if _JSON5 is not None:
        return _JSON5.loads(text)
    return cast("object", json.loads(_strip_jsonc(text)))


def normalize_fallbacks(value: object) -> tuple[opencode_profiles.Fallback, ...] | None:
    """Normalize a fallback array into validated Fallback entries, or None."""
    items = opencode_profiles.object_list(value)
    if items is None:
        return None
    normalized: list[opencode_profiles.Fallback] = []
    for item in items:
        item_map = opencode_profiles.object_dict(item)
        if item_map is None:
            return None
        from_value = item_map.get("from")
        to_value = item_map.get("to")
        if not is_non_empty_string(from_value) or not is_non_empty_string(to_value):
            return None
        normalized.append(
            opencode_profiles.Fallback(
                from_model=cast("str", from_value),
                to_model=cast("str", to_value),
            )
        )
    return tuple(normalized)


def _validate_expected_pins(
    agents: dict[object, object],
    config_root: Path,
    state: opencode_profiles.ProfileState,
    errors: list[str],
) -> None:
    """Validate expected role pins or fallback agent markdown files."""
    agents_dir = config_root / "agents"
    for role_id, expected_model in state.agents.items():
        agent = agents.get(role_id)
        agent_map = opencode_profiles.object_dict(agent)
        if agent_map is not None:
            actual_model = agent_map.get("model")
            if actual_model != expected_model:
                errors.append(
                    f"agents.{role_id}.model: expected {expected_model!r} "
                    f"from roles.toml profile {state.profile_name!r}, "
                    f"got {actual_model!r}"
                )
        elif not (agents_dir / f"{role_id}.md").is_file():
            errors.append(
                f"agents.{role_id}: role from roles.toml missing from config "
                f"and {agents_dir}/{role_id}.md"
            )


def _validate_system_prompts(
    agents: dict[object, object],
    state: opencode_profiles.ProfileState,
    errors: list[str],
) -> None:
    """Validate required system agent prompts contain caveman markers."""
    for name in state.validation.system_agents:
        agent = agents.get(name)
        agent_map = opencode_profiles.object_dict(agent)
        system = agent_map.get("system") if agent_map is not None else None
        if not is_non_empty_string(system):
            errors.append(f"agents.{name}.system: must be a non-empty string")
            continue
        lowered = cast("str", system).lower()
        errors.extend(
            f"agents.{name}.system: missing required caveman rule marker {marker!r}"
            for marker in state.validation.caveman_markers
            if marker.lower() not in lowered
        )


def _validate_agent_models(
    agents: dict[object, object],
    state: opencode_profiles.ProfileState,
    errors: list[str],
) -> None:
    """Validate all agent entries are objects with pinned model shapes."""
    for name, agent in agents.items():
        agent_map = opencode_profiles.object_dict(agent)
        if agent_map is None:
            errors.append(f"agents.{name}: must be an object")
            continue
        if "model" in agent_map:
            validate_model_shape(f"agents.{name}.model", agent_map["model"], errors)
            if name not in state.agents:
                errors.append(
                    f"agents.{name}.model: agent is not pinned in roles.toml "
                    f"profile {state.profile_name!r} agents or shared [agents]"
                )


def _plugin_package(
    entry: object,
    index: int,
    errors: list[str],
) -> tuple[str | None, dict[object, object] | None]:
    """Extract a plugin package name and object table, recording shape errors."""
    entry_map = opencode_profiles.object_dict(entry)
    if entry_map is not None:
        raw_package = entry_map.get("package")
        if not is_non_empty_string(raw_package):
            errors.append(f"plugins[{index}]: package must be a non-empty string")
            return None, entry_map
        return cast("str", raw_package), entry_map
    if isinstance(entry, str):
        if not is_non_empty_string(entry):
            errors.append(f"plugins[{index}]: plugin package must be a non-empty string")
            return None, None
        return entry, None
    errors.append(
        f"plugins[{index}]: plugin entry must be a string or an object with a non-empty package"
    )
    return None, None


def _validate_fallback_plugin(
    entry_map: dict[object, object] | None,
    index: int,
    state: opencode_profiles.ProfileState,
    errors: list[str],
) -> None:
    """Validate model-fallback plugin options against active profile fallbacks."""
    options = entry_map.get("options") if entry_map is not None else None
    options_map = opencode_profiles.object_dict(options)
    fallbacks = options_map.get("fallbacks") if options_map is not None else None
    actual_fallbacks = normalize_fallbacks(fallbacks)
    if actual_fallbacks is None:
        errors.append(
            f"plugins[{index}]: model-fallback options.fallbacks must be "
            "a list of {from, to} string objects"
        )
    elif actual_fallbacks != state.fallbacks:
        errors.append(
            f"plugins[{index}]: model-fallback fallbacks do not match "
            f"roles.toml profile {state.profile_name!r} fallbacks"
        )


def _validate_plugins(
    config_map: dict[object, object],
    config_root: Path,
    state: opencode_profiles.ProfileState,
    errors: list[str],
) -> None:
    """Validate plugin entries, local plugin paths, and model-fallback options."""
    plugins = opencode_profiles.object_list(config_map.get("plugins", []))
    if plugins is None:
        errors.append("plugins: must be a list")
        plugins = []
    fallback_plugin_found = False
    for index, entry in enumerate(plugins):
        package, entry_map = _plugin_package(entry, index, errors)
        if package is None:
            continue
        if package.startswith("./plugin/") and not (config_root / package).exists():
            errors.append(
                f"plugins[{index}]: local plugin path {package!r} does not "
                f"exist at {config_root / package}"
            )
        if package == "./plugin/model-fallback":
            fallback_plugin_found = True
            _validate_fallback_plugin(entry_map, index, state, errors)

    if not fallback_plugin_found:
        errors.append("plugins: ./plugin/model-fallback entry is required")


def validate(
    config_path: str | Path,
    config_dir: str | Path,
    profile: str | None = None,
) -> list[str]:
    """Validate a generated config against roles.toml, returning all errors."""
    config_file = Path(config_path)
    config_root = Path(config_dir)
    errors: list[str] = []
    state, state_errors = opencode_profiles.load_profile_state(
        config_root, profile_override=profile
    )
    if state_errors:
        return state_errors
    if state is None:
        return ["failed to resolve OpenCode profile state"]

    try:
        config = load_jsonc(config_file.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        return [f"failed to parse JSONC config {config_path}: {exc}"]

    config_map = opencode_profiles.object_dict(config)
    if config_map is None:
        return [f"{config_path}: top-level value must be an object"]

    expected_schema = state.validation.expected_schema
    if config_map.get("$schema") != expected_schema:
        errors.append(f"$schema: expected {expected_schema!r}, got {config_map.get('$schema')!r}")

    expected_primary = state.primary_model
    primary_model = config_map.get("model")
    if not is_non_empty_string(primary_model):
        errors.append("model: top-level default model must be a non-empty string")
    elif primary_model != expected_primary:
        errors.append(
            f"model: expected {expected_primary!r} from roles.toml "
            f"profile {state.profile_name!r}, got {primary_model!r}"
        )

    agents = opencode_profiles.object_dict(config_map.get("agents"))
    if agents is None:
        errors.append("agents: must be an object")
        agents = {}

    _validate_expected_pins(agents, config_root, state, errors)
    _validate_system_prompts(agents, state, errors)
    _validate_agent_models(agents, state, errors)
    _validate_plugins(config_map, config_root, state, errors)

    return errors


def main() -> int:
    """Run the OpenCode config validator CLI."""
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
            "usage: validate-opencode-config.py [--profile NAME] <config-path> <config-dir>",
            file=sys.stderr,
        )
        return 2

    config_path = Path(args.config_path).resolve()
    config_dir = Path(args.config_dir).resolve()
    if not config_path.is_file():
        print(f"ERROR: config file not found: {config_path}", file=sys.stderr)
        return 1
    if not config_dir.is_dir():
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
