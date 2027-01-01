"""Shared profile loader and resolver for the OpenCode config tooling.

roles.toml holds provider-independent shared seats ([agents], local Bedrock)
and one [profiles.<name>] table per provider profile. The active profile is
resolved in this order:

1. an explicit --profile NAME override,
2. the selector file home/ai-agents/opencode/profile.local,
3. roles.toml default_profile.
"""

import sys
import tomllib
from pathlib import Path

SELECTOR_FILENAME = "profile.local"

SHARED_SEATS = ("bedrock", "bedrock-haiku", "bedrock-opus")
PROFILE_SEATS = (
    "title",
    "explore",
    "general",
    "reviewer",
    "arbiter",
    "architect",
    "evidence-vision",
    "lite-assistant",
    "reader",
)


def fail(message):
    print(f"ERROR: {message}", file=sys.stderr)


def _is_non_empty_string(value):
    return isinstance(value, str) and value.strip() != ""


def _validate_fallback_cycle(profile_name, fallbacks, errors):
    edges = {}
    for entry in fallbacks:
        edges.setdefault(entry["from"], []).append(entry["to"])
    state = {}

    def visit(node):
        mark = state.get(node)
        if mark == 1:
            return True
        if mark == 2:
            return False
        state[node] = 1
        for nxt in edges.get(node, []):
            if visit(nxt):
                return True
        state[node] = 2
        return False

    for node in list(edges):
        if visit(node):
            errors.append(
                f"profiles.{profile_name}.fallbacks: fallback chain contains a cycle"
            )
            return


def load_roles(path):
    """Load and validate roles.toml. Returns (normalized, errors)."""
    path = Path(path)
    try:
        data = tomllib.loads(path.read_text(encoding="utf-8"))
    except OSError as exc:
        return None, [f"failed to read {path}: {exc}"]
    except tomllib.TOMLDecodeError as exc:
        return None, [f"failed to parse TOML {path}: {exc}"]

    if not isinstance(data, dict):
        return None, [f"{path}: top-level value must be a table"]

    errors = []

    default_profile = data.get("default_profile")
    if not _is_non_empty_string(default_profile):
        errors.append(f"{path}: default_profile must be a non-empty string")
        default_profile = ""

    shared = data.get("agents")
    if not isinstance(shared, dict):
        errors.append(f"{path}: [agents] table is required")
        shared = {}
    shared_agents = {}
    for seat, model in shared.items():
        if not isinstance(seat, str) or not seat:
            errors.append(f"{path}: shared agent ID must be a non-empty string")
            continue
        if not _is_non_empty_string(model):
            errors.append(f"{path}: agents.{seat} must be a non-empty string")
            continue
        shared_agents[seat] = model
    missing_shared = sorted(set(SHARED_SEATS) - set(shared_agents))
    extra_shared = sorted(set(shared_agents) - set(SHARED_SEATS))
    if missing_shared:
        errors.append(
            f"{path}: [agents] missing shared seat(s): {', '.join(missing_shared)}"
        )
    if extra_shared:
        errors.append(
            f"{path}: [agents] must only pin shared seats "
            f"({', '.join(SHARED_SEATS)}); unexpected: {', '.join(extra_shared)}"
        )

    validation_data = data.get("validation")
    validation = {}
    if not isinstance(validation_data, dict):
        errors.append(f"{path}: [validation] table is required")
        validation_data = {}

    expected_schema = validation_data.get("expected_schema")
    if not _is_non_empty_string(expected_schema):
        errors.append(
            f"{path}: validation.expected_schema must be a non-empty string"
        )

    system_agents = validation_data.get("system_agents")
    if (
        not isinstance(system_agents, list)
        or not system_agents
        or not all(_is_non_empty_string(name) for name in system_agents)
    ):
        errors.append(
            f"{path}: validation.system_agents must be a non-empty list of strings"
        )
        system_agents = []

    caveman_markers = validation_data.get("caveman_markers")
    if (
        not isinstance(caveman_markers, list)
        or not caveman_markers
        or not all(_is_non_empty_string(marker) for marker in caveman_markers)
    ):
        errors.append(
            f"{path}: validation.caveman_markers must be a non-empty list of strings"
        )
        caveman_markers = []
    validation = {
        "expected_schema": expected_schema,
        "system_agents": system_agents,
        "caveman_markers": caveman_markers,
    }

    raw_profiles = data.get("profiles")
    if not isinstance(raw_profiles, dict) or not raw_profiles:
        errors.append(f"{path}: [profiles] table must be non-empty")
        raw_profiles = {}

    profiles = {}
    providers = []
    for name, raw in raw_profiles.items():
        if not isinstance(name, str) or not name:
            errors.append(f"{path}: profile name must be a non-empty string")
            continue
        if not isinstance(raw, dict):
            errors.append(f"{path}: profiles.{name} must be a table")
            continue
        provider = raw.get("provider")
        if not _is_non_empty_string(provider):
            errors.append(
                f"{path}: profiles.{name}.provider must be a non-empty string"
            )
            provider = ""
        else:
            providers.append(provider)
        prefix = f"{provider}/" if provider else ""

        primary = raw.get("primary_model")
        if not _is_non_empty_string(primary):
            errors.append(
                f"{path}: profiles.{name}.primary_model must be a non-empty string"
            )
        elif provider and not primary.startswith(prefix):
            errors.append(
                f"{path}: profiles.{name}.primary_model {primary!r} must start "
                f"with {prefix!r}"
            )

        raw_agents = raw.get("agents")
        if not isinstance(raw_agents, dict):
            errors.append(f"{path}: profiles.{name}.agents table is required")
            raw_agents = {}
        agents = {}
        for seat, model in raw_agents.items():
            if not isinstance(seat, str) or not seat:
                errors.append(
                    f"{path}: profiles.{name} agent ID must be a non-empty string"
                )
                continue
            if not _is_non_empty_string(model):
                errors.append(
                    f"{path}: profiles.{name}.agents.{seat} must be a non-empty string"
                )
                continue
            if provider and not model.startswith(prefix):
                errors.append(
                    f"{path}: profiles.{name}.agents.{seat} pin {model!r} must "
                    f"start with {prefix!r}"
                )
            agents[seat] = model
        missing_seats = sorted(set(PROFILE_SEATS) - set(agents))
        extra_seats = sorted(set(agents) - set(PROFILE_SEATS))
        if missing_seats:
            errors.append(
                f"{path}: profiles.{name}.agents missing seat(s): "
                f"{', '.join(missing_seats)}"
            )
        if extra_seats:
            errors.append(
                f"{path}: profiles.{name}.agents has unexpected seat(s): "
                f"{', '.join(extra_seats)}"
            )

        raw_fallbacks = raw.get("fallbacks")
        if not isinstance(raw_fallbacks, list) or not raw_fallbacks:
            errors.append(
                f"{path}: profiles.{name} [[fallbacks]] entries must be non-empty"
            )
            raw_fallbacks = []
        fallbacks = []
        for index, entry in enumerate(raw_fallbacks):
            if not isinstance(entry, dict):
                errors.append(
                    f"{path}: profiles.{name}.fallbacks[{index}] must be a table"
                )
                continue
            entry_ok = True
            for key in ("from", "to"):
                value = entry.get(key)
                if not _is_non_empty_string(value):
                    errors.append(
                        f"{path}: profiles.{name}.fallbacks[{index}].{key} must "
                        "be a non-empty string"
                    )
                    entry_ok = False
                elif provider and not value.startswith(prefix):
                    errors.append(
                        f"{path}: profiles.{name}.fallbacks[{index}].{key} "
                        f"{value!r} must start with {prefix!r}"
                    )
                    entry_ok = False
            if entry_ok:
                fallbacks.append({"from": entry["from"], "to": entry["to"]})
        if fallbacks:
            _validate_fallback_cycle(name, fallbacks, errors)

        profiles[name] = {
            "provider": provider,
            "primary_model": primary,
            "agents": agents,
            "fallbacks": fallbacks,
        }

    for seat, model in shared_agents.items():
        for provider in sorted(set(providers)):
            if provider and model.startswith(f"{provider}/"):
                errors.append(
                    f"{path}: shared agents.{seat} pin {model!r} must not use "
                    f"profile provider prefix {provider + '/'!r}"
                )

    if default_profile and profiles and default_profile not in profiles:
        errors.append(
            f"{path}: default_profile {default_profile!r} is not defined in "
            f"[profiles]; valid profiles: {', '.join(sorted(profiles))}"
        )

    if errors:
        return None, errors
    return {
        "default_profile": default_profile,
        "shared_agents": shared_agents,
        "profiles": profiles,
        "validation": validation,
    }, []


def selector_path(config_dir):
    return Path(config_dir) / SELECTOR_FILENAME


def resolve_profile(roles, config_dir, profile_override=None):
    """Resolve the active profile name and its source.

    Returns (name, source, errors). source is one of: flag, selector, default.
    """
    profiles = roles["profiles"]
    valid = ", ".join(sorted(profiles))

    if profile_override is not None:
        if profile_override not in profiles:
            return None, None, [
                f"unknown --profile {profile_override!r}; valid profiles: {valid}"
            ]
        return profile_override, "flag", []

    path = selector_path(config_dir)
    if path.exists():
        try:
            selected = path.read_text(encoding="utf-8").strip()
        except OSError as exc:
            return None, None, [
                (
                    f"failed to read OpenCode profile selector {path}: {exc}; "
                    "run `just opencode-switch reset` to return to default"
                )
            ]
        if selected not in profiles:
            return None, None, [
                (
                    f"unknown OpenCode profile {selected!r} in selector {path}; "
                    f"valid profiles: {valid}; run `just opencode-switch reset` "
                    "to return to default profile"
                )
            ]
        return selected, "selector", []

    return roles["default_profile"], "default", []


def merged_agents(roles, profile_name):
    agents = dict(roles["shared_agents"])
    agents.update(roles["profiles"][profile_name]["agents"])
    return agents


def load_profile_state(config_dir, profile_override=None):
    """Load roles, resolve the active profile, and return merged state.

    Returns (state, errors).
    """
    config_dir = Path(config_dir)
    roles, errors = load_roles(config_dir / "roles.toml")
    if errors:
        return None, errors
    name, source, errors = resolve_profile(
        roles, config_dir, profile_override=profile_override
    )
    if errors:
        return None, errors
    profile = roles["profiles"][name]
    return {
        "roles": roles,
        "profile_name": name,
        "profile_source": source,
        "provider": profile["provider"],
        "primary_model": profile["primary_model"],
        "agents": merged_agents(roles, name),
        "fallbacks": profile["fallbacks"],
        "validation": roles["validation"],
    }, []
