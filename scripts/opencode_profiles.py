"""Shared profile loader and resolver for the OpenCode config tooling.

roles.toml holds provider-independent shared seats ([agents], local Bedrock)
and one [profiles.<name>] table per provider profile. The active profile is
resolved in this order:

1. an explicit --profile NAME override,
2. the selector file home/ai-agents/opencode/profile.local,
3. roles.toml default_profile.

Validation functions are total on untrusted input: they return ``(None,
errors)`` instead of raising for malformed TOML data. Internal callers enforce
preconditions and postconditions with explicit checks, never ``assert``.
"""

from __future__ import annotations

import sys
import tomllib
from collections import deque
from dataclasses import dataclass
from pathlib import Path
from typing import TYPE_CHECKING, Literal, cast

if TYPE_CHECKING:
    from collections.abc import Sequence

SELECTOR_FILENAME = "profile.local"

SHARED_SEATS: tuple[str, ...] = ("bedrock", "bedrock-haiku", "bedrock-opus")
PROFILE_SEATS: tuple[str, ...] = (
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

ProfileSource = Literal["flag", "selector", "default"]


class ContractViolationError(RuntimeError):
    """Raised when an internal precondition or postcondition is violated."""


class UnknownProfileError(LookupError):
    """Raised when a profile name is absent from validated roles."""


@dataclass(frozen=True, slots=True)
class Fallback:
    """One validated model fallback edge."""

    from_model: str
    to_model: str


@dataclass(frozen=True, slots=True)
class Validation:
    """Validator metadata loaded from the [validation] table."""

    expected_schema: str
    system_agents: tuple[str, ...]
    caveman_markers: tuple[str, ...]


@dataclass(frozen=True, slots=True)
class Profile:
    """One validated provider profile."""

    provider: str
    primary_model: str
    agents: dict[str, str]
    fallbacks: tuple[Fallback, ...]


@dataclass(frozen=True, slots=True)
class Roles:
    """Validated roles.toml contents."""

    default_profile: str
    shared_agents: dict[str, str]
    profiles: dict[str, Profile]
    validation: Validation


@dataclass(frozen=True, slots=True)
class ProfileState:
    """Resolved active profile with shared and profile seats merged."""

    roles: Roles
    profile_name: str
    profile_source: ProfileSource
    provider: str
    primary_model: str
    agents: dict[str, str]
    fallbacks: tuple[Fallback, ...]
    validation: Validation


def require(condition: bool, message: str) -> None:
    """Enforce an internal contract with a clear, typed failure."""
    if not condition:
        raise ContractViolationError(message)


def fail(message: str) -> None:
    """Print a CLI error line to stderr."""
    print(f"ERROR: {message}", file=sys.stderr)


def is_non_empty_string(value: object) -> bool:
    """Return True when value is a string containing non-whitespace text."""
    return isinstance(value, str) and value.strip() != ""


def object_dict(value: object) -> dict[object, object] | None:
    """Return value as an object-keyed dict when it is a dict, else None."""
    if isinstance(value, dict):
        return cast("dict[object, object]", value)
    return None


def object_list(value: object) -> list[object] | None:
    """Return value as an object list when it is a list, else None."""
    if isinstance(value, list):
        return cast("list[object]", value)
    return None


def _non_empty_string_list(value: object, message: str, errors: list[str]) -> tuple[str, ...]:
    """Validate a non-empty list of non-empty strings or record one error."""
    items = object_list(value)
    if items is None or not items:
        errors.append(message)
        return ()
    validated: list[str] = []
    for item in items:
        if not is_non_empty_string(item):
            errors.append(message)
            return ()
        validated.append(cast("str", item))
    return tuple(validated)


def fallback_graph_has_cycle(fallbacks: Sequence[Fallback]) -> bool:
    """Return True when the directed fallback graph contains a cycle."""
    nodes: set[str] = set()
    adjacency: dict[str, list[str]] = {}
    indegree: dict[str, int] = {}
    for fallback in fallbacks:
        nodes.add(fallback.from_model)
        nodes.add(fallback.to_model)
        adjacency.setdefault(fallback.from_model, []).append(fallback.to_model)
        indegree.setdefault(fallback.from_model, 0)
        indegree[fallback.to_model] = indegree.get(fallback.to_model, 0) + 1
    for node in nodes:
        indegree.setdefault(node, 0)
    queue = deque(node for node in sorted(nodes) if indegree[node] == 0)
    visited = 0
    while queue:
        node = queue.popleft()
        visited += 1
        for next_node in adjacency.get(node, []):
            indegree[next_node] -= 1
            if indegree[next_node] == 0:
                queue.append(next_node)
    return visited != len(nodes)


def _validate_shared_agents(raw: object, path: str, errors: list[str]) -> dict[str, str]:
    """Validate the [agents] shared seat table."""
    table = object_dict(raw)
    if table is None:
        errors.append(f"{path}: [agents] table is required")
        table = {}
    shared_agents: dict[str, str] = {}
    for seat, model in table.items():
        if not isinstance(seat, str) or not seat:
            errors.append(f"{path}: shared agent ID must be a non-empty string")
            continue
        if not is_non_empty_string(model):
            errors.append(f"{path}: agents.{seat} must be a non-empty string")
            continue
        shared_agents[seat] = cast("str", model)
    missing_shared = sorted(set(SHARED_SEATS) - set(shared_agents))
    extra_shared = sorted(set(shared_agents) - set(SHARED_SEATS))
    if missing_shared:
        errors.append(f"{path}: [agents] missing shared seat(s): {', '.join(missing_shared)}")
    if extra_shared:
        errors.append(
            f"{path}: [agents] must only pin shared seats "
            f"({', '.join(SHARED_SEATS)}); unexpected: {', '.join(extra_shared)}"
        )
    return shared_agents


def _validate_validation_table(raw: object, path: str, errors: list[str]) -> Validation:
    """Validate the [validation] metadata table."""
    table = object_dict(raw)
    if table is None:
        errors.append(f"{path}: [validation] table is required")
        table = {}
    expected_schema = table.get("expected_schema")
    if not is_non_empty_string(expected_schema):
        errors.append(f"{path}: validation.expected_schema must be a non-empty string")
        expected_schema_value = ""
    else:
        expected_schema_value = cast("str", expected_schema)
    system_agents = _non_empty_string_list(
        table.get("system_agents"),
        f"{path}: validation.system_agents must be a non-empty list of strings",
        errors,
    )
    caveman_markers = _non_empty_string_list(
        table.get("caveman_markers"),
        f"{path}: validation.caveman_markers must be a non-empty list of strings",
        errors,
    )
    return Validation(
        expected_schema=expected_schema_value,
        system_agents=system_agents,
        caveman_markers=caveman_markers,
    )


def _validate_profile_agents(
    raw: object,
    profile_name: str,
    provider: str,
    path: str,
    errors: list[str],
) -> dict[str, str]:
    """Validate one profile's [profiles.<name>.agents] seat table."""
    prefix = f"{provider}/" if provider else ""
    table = object_dict(raw)
    if table is None:
        errors.append(f"{path}: profiles.{profile_name}.agents table is required")
        table = {}
    agents: dict[str, str] = {}
    for seat, model in table.items():
        if not isinstance(seat, str) or not seat:
            errors.append(f"{path}: profiles.{profile_name} agent ID must be a non-empty string")
            continue
        if not is_non_empty_string(model):
            errors.append(
                f"{path}: profiles.{profile_name}.agents.{seat} must be a non-empty string"
            )
            continue
        model_value = cast("str", model)
        if provider and not model_value.startswith(prefix):
            errors.append(
                f"{path}: profiles.{profile_name}.agents.{seat} pin {model_value!r} must "
                f"start with {prefix!r}"
            )
        agents[seat] = model_value
    missing_seats = sorted(set(PROFILE_SEATS) - set(agents))
    extra_seats = sorted(set(agents) - set(PROFILE_SEATS))
    if missing_seats:
        errors.append(
            f"{path}: profiles.{profile_name}.agents missing seat(s): {', '.join(missing_seats)}"
        )
    if extra_seats:
        errors.append(
            f"{path}: profiles.{profile_name}.agents has unexpected seat(s): "
            f"{', '.join(extra_seats)}"
        )
    return agents


def _validate_fallbacks(
    raw: object,
    profile_name: str,
    provider: str,
    path: str,
    errors: list[str],
) -> tuple[Fallback, ...]:
    """Validate one profile's [[profiles.<name>.fallbacks]] entries."""
    prefix = f"{provider}/" if provider else ""
    raw_fallbacks = object_list(raw)
    if raw_fallbacks is None or not raw_fallbacks:
        errors.append(f"{path}: profiles.{profile_name} [[fallbacks]] entries must be non-empty")
        raw_fallbacks = []
    fallbacks: list[Fallback] = []
    for index, entry in enumerate(raw_fallbacks):
        entry_map = object_dict(entry)
        if entry_map is None:
            errors.append(f"{path}: profiles.{profile_name}.fallbacks[{index}] must be a table")
            continue
        entry_ok = True
        from_value = entry_map.get("from")
        to_value = entry_map.get("to")
        for key, value in (("from", from_value), ("to", to_value)):
            if not is_non_empty_string(value):
                errors.append(
                    f"{path}: profiles.{profile_name}.fallbacks[{index}].{key} must "
                    "be a non-empty string"
                )
                entry_ok = False
            elif provider and not cast("str", value).startswith(prefix):
                errors.append(
                    f"{path}: profiles.{profile_name}.fallbacks[{index}].{key} "
                    f"{value!r} must start with {prefix!r}"
                )
                entry_ok = False
        if entry_ok:
            fallbacks.append(
                Fallback(
                    from_model=cast("str", from_value),
                    to_model=cast("str", to_value),
                )
            )
    if fallbacks and fallback_graph_has_cycle(fallbacks):
        errors.append(f"profiles.{profile_name}.fallbacks: fallback chain contains a cycle")
    return tuple(fallbacks)


def _validate_profile(
    profile_name: str,
    raw: dict[object, object],
    path: str,
    errors: list[str],
) -> Profile:
    """Validate one [profiles.<name>] table."""
    provider = raw.get("provider")
    if not is_non_empty_string(provider):
        errors.append(f"{path}: profiles.{profile_name}.provider must be a non-empty string")
        provider_value = ""
    else:
        provider_value = cast("str", provider)
    prefix = f"{provider_value}/" if provider_value else ""

    primary = raw.get("primary_model")
    if not is_non_empty_string(primary):
        errors.append(f"{path}: profiles.{profile_name}.primary_model must be a non-empty string")
        primary_value = ""
    else:
        primary_value = cast("str", primary)
        if provider_value and not primary_value.startswith(prefix):
            errors.append(
                f"{path}: profiles.{profile_name}.primary_model {primary_value!r} must start "
                f"with {prefix!r}"
            )

    agents = _validate_profile_agents(raw.get("agents"), profile_name, provider_value, path, errors)
    fallbacks = _validate_fallbacks(
        raw.get("fallbacks"), profile_name, provider_value, path, errors
    )
    return Profile(
        provider=provider_value,
        primary_model=primary_value,
        agents=agents,
        fallbacks=fallbacks,
    )


def _validate_default_profile(raw: object, path: str, errors: list[str]) -> str:
    """Validate default_profile and return its string value or an empty marker."""
    if not is_non_empty_string(raw):
        errors.append(f"{path}: default_profile must be a non-empty string")
        return ""
    return cast("str", raw)


def _shared_prefix_errors(
    path: str,
    shared_agents: dict[str, str],
    profiles: dict[str, Profile],
) -> list[str]:
    """Return errors for shared seats carrying a profile provider prefix."""
    providers = sorted({profile.provider for profile in profiles.values() if profile.provider})
    errors: list[str] = []
    for seat, model in shared_agents.items():
        errors.extend(
            f"{path}: shared agents.{seat} pin {model!r} must not use "
            f"profile provider prefix {provider + '/'!r}"
            for provider in providers
            if model.startswith(f"{provider}/")
        )
    return errors


def validate_roles_data(data: object, source: Path | str) -> tuple[Roles | None, list[str]]:
    """Validate arbitrary parsed roles data, returning (roles, errors) without raising."""
    path = str(source)
    data_map = object_dict(data)
    if data_map is None:
        return None, [f"{path}: top-level value must be a table"]

    errors: list[str] = []
    default_profile_value = _validate_default_profile(data_map.get("default_profile"), path, errors)
    shared_agents = _validate_shared_agents(data_map.get("agents"), path, errors)
    validation = _validate_validation_table(data_map.get("validation"), path, errors)

    raw_profiles = object_dict(data_map.get("profiles"))
    if raw_profiles is None or not raw_profiles:
        errors.append(f"{path}: [profiles] table must be non-empty")
        raw_profiles = {}

    profiles: dict[str, Profile] = {}
    for name, raw in raw_profiles.items():
        if not isinstance(name, str) or not name:
            errors.append(f"{path}: profile name must be a non-empty string")
            continue
        raw_map = object_dict(raw)
        if raw_map is None:
            errors.append(f"{path}: profiles.{name} must be a table")
            continue
        profiles[name] = _validate_profile(name, raw_map, path, errors)

    errors.extend(_shared_prefix_errors(path, shared_agents, profiles))

    if default_profile_value and profiles and default_profile_value not in profiles:
        errors.append(
            f"{path}: default_profile {default_profile_value!r} is not defined in "
            f"[profiles]; valid profiles: {', '.join(sorted(profiles))}"
        )

    if errors:
        return None, errors
    return (
        Roles(
            default_profile=default_profile_value,
            shared_agents=shared_agents,
            profiles=profiles,
            validation=validation,
        ),
        [],
    )


def load_roles(path: str | Path) -> tuple[Roles | None, list[str]]:
    """Load and validate roles.toml. Returns (normalized, errors)."""
    roles_path = Path(path)
    try:
        text = roles_path.read_text(encoding="utf-8")
    except OSError as exc:
        return None, [f"failed to read {roles_path}: {exc}"]
    try:
        data: object = tomllib.loads(text)
    except tomllib.TOMLDecodeError as exc:
        return None, [f"failed to parse TOML {roles_path}: {exc}"]
    return validate_roles_data(data, roles_path)


def selector_path(config_dir: str | Path) -> Path:
    """Return the untracked profile selector path under config_dir."""
    return Path(config_dir) / SELECTOR_FILENAME


def _read_selector(
    config_dir: str | Path,
    profiles: dict[str, Profile],
    valid: str,
) -> tuple[str | None, list[str]]:
    """Read and validate the optional selector file; None means absent."""
    path = selector_path(config_dir)
    if not path.exists():
        return None, []
    try:
        selected = path.read_text(encoding="utf-8").strip()
    except OSError as exc:
        return (
            None,
            [
                (
                    f"failed to read OpenCode profile selector {path}: {exc}; "
                    "run `just opencode-switch reset` to return to default"
                )
            ],
        )
    if selected not in profiles:
        return (
            None,
            [
                (
                    f"unknown OpenCode profile {selected!r} in selector {path}; "
                    f"valid profiles: {valid}; run `just opencode-switch reset` "
                    "to return to default profile"
                )
            ],
        )
    return selected, []


def resolve_profile(
    roles: Roles,
    config_dir: str | Path,
    profile_override: str | None = None,
) -> tuple[str | None, ProfileSource | None, list[str]]:
    """Resolve the active profile name and its source.

    Returns (name, source, errors). source is one of: flag, selector, default.
    Precedence is --profile NAME > selector file > default_profile.
    """
    profiles = roles.profiles
    require(bool(profiles), "roles must define at least one profile")
    valid = ", ".join(sorted(profiles))

    if profile_override is not None:
        if profile_override not in profiles:
            return None, None, [f"unknown --profile {profile_override!r}; valid profiles: {valid}"]
        return profile_override, "flag", []

    selected, selector_errors = _read_selector(config_dir, profiles, valid)
    if selector_errors:
        return None, None, selector_errors
    if selected is not None:
        return selected, "selector", []

    if roles.default_profile not in profiles:
        message = (
            f"default_profile {roles.default_profile!r} is not defined in "
            f"[profiles]; valid profiles: {valid}"
        )
        return None, None, [message]
    return roles.default_profile, "default", []


def merged_agents(roles: Roles, profile_name: str) -> dict[str, str]:
    """Return shared seats merged with the named profile's seat pins."""
    profile = roles.profiles.get(profile_name)
    if profile is None:
        message = f"unknown profile {profile_name!r}"
        raise UnknownProfileError(message)
    agents = dict(roles.shared_agents)
    agents.update(profile.agents)
    require(
        set(roles.shared_agents).issubset(agents),
        f"merged agents for profile {profile_name!r} dropped a shared seat",
    )
    require(
        all(seat and model for seat, model in agents.items()),
        f"merged agents for profile {profile_name!r} contain an empty pin",
    )
    return agents


def load_profile_state(
    config_dir: str | Path,
    profile_override: str | None = None,
) -> tuple[ProfileState | None, list[str]]:
    """Load roles, resolve the active profile, and return merged state.

    Returns (state, errors).
    """
    config_path = Path(config_dir)
    roles, errors = load_roles(config_path / "roles.toml")
    if errors or roles is None:
        return None, errors
    name, source, errors = resolve_profile(roles, config_path, profile_override=profile_override)
    if errors or name is None or source is None:
        return None, errors
    profile = roles.profiles.get(name)
    if profile is None:
        return None, [f"unknown profile {name!r}"]
    agents = merged_agents(roles, name)
    return (
        ProfileState(
            roles=roles,
            profile_name=name,
            profile_source=source,
            provider=profile.provider,
            primary_model=profile.primary_model,
            agents=agents,
            fallbacks=profile.fallbacks,
            validation=roles.validation,
        ),
        [],
    )
