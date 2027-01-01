#!/usr/bin/env python3
"""Equivalence harness between the SPARK profile core CLI and Python tooling.

The abstract Ada core works over bounded integers, enums, and fixed-size
arrays, so this harness translates concrete roles data into the documented
CLI line protocol and compares the core output with
``scripts/opencode_profiles.py`` (``validate_roles_data`` plus
``resolve_profile`` on equivalent roles dicts).

Documented abstract model assumptions (parity cases stay inside them):
- provider is one non-empty token without '/', encoded as ``~`` when empty;
- model strings are tokens of at most 128 bytes, usually ``<provider>/rest``;
- names (profile, seat, selector, flag, default) are tokens at most 64 bytes;
- input arrays have unique keys and stay within core bounds;
- the ``[validation]`` metadata table is always valid because the core does
  not model it.

Run as:
    python3 scripts/tests/opencode-spark-equivalence.py --core PATH
"""

from __future__ import annotations

import argparse
import copy
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import TYPE_CHECKING, NoReturn, cast

SCRIPTS_DIR = Path(__file__).resolve().parents[1]
REPO_ROOT = SCRIPTS_DIR.parent
sys.path.insert(0, str(SCRIPTS_DIR))

import opencode_profiles  # noqa: E402

if TYPE_CHECKING:
    from collections.abc import Mapping, Sequence

MAX_NAME = 64
MAX_MODEL = 128
MAX_PROFILES = 8
MAX_SEATS = 16
MAX_FALLBACKS = 16
MAX_NODES = 32
MAX_TOKENS = 16
MAX_LINE = 1024
CORE_TIMEOUT_SECONDS = 20
VALID_RESULT_LINES = 2
ACTIVE_PARTS = 3
RESOLVE_PARTS = 2
PRECEDENCE_PROFILES = 3

CANONICAL_ERRORS = (
    "SHARED_SEATS",
    "PROFILE_SEATS",
    "PREFIX",
    "SHARED_PREFIX",
    "CYCLE",
    "DEFAULT",
    "EMPTY",
)
SOURCES = ("flag", "selector", "default")
RESOLVE_ERRORS = ("UNKNOWN_FLAG", "UNKNOWN_SELECTOR", "DEFAULT")
SHARED_SEAT_MODELS = {
    "bedrock": "local-bedrock/claude-sonnet",
    "bedrock-haiku": "local-bedrock/claude-haiku",
    "bedrock-opus": "local-bedrock/claude-opus",
}
VALIDATION_TABLE: dict[str, object] = {
    "expected_schema": "https://opencode.ai/config.json",
    "system_agents": ["build", "plan"],
    "caveman_markers": ["caveman", "max 3 sentences"],
}
PROFILE_NAMES = ("alpha", "beta", "gamma")
PROVIDERS = ("prov-a", "prov-b", "prov-c")
SELECTOR_CHOICES = ("none", "valid", "blank", "unknown")
FLAG_CHOICES = ("none", "valid", "blank", "unknown")
SHARED_KINDS = frozenset({"shared_missing", "shared_extra", "shared_empty", "shared_prefix"})
PROFILE_KINDS = frozenset(
    {"profile_missing", "profile_extra", "pin_empty", "bad_primary", "bad_pin", "empty_provider"}
)
FALLBACK_KINDS = frozenset(
    {"bad_fallback", "cycle_self", "cycle_direct", "cycle_long", "empty_fallback"}
)
MATRIX_KINDS = (
    "valid",
    "shared_missing",
    "shared_extra",
    "shared_empty",
    "profile_missing",
    "profile_extra",
    "pin_empty",
    "bad_primary",
    "bad_pin",
    "bad_fallback",
    "shared_prefix",
    "cycle_self",
    "cycle_direct",
    "cycle_long",
    "default_blank",
    "default_unknown",
    "empty_provider",
    "empty_fallback",
)


class TestFailureError(Exception):
    """Raised when an equivalence assertion fails."""


class HarnessError(TestFailureError):
    """Raised when the harness fixture violates its own assumptions."""


def fail(message: str) -> NoReturn:
    """Fail the current check with a clear message."""
    raise TestFailureError(message)


def _harness_error(message: str) -> NoReturn:
    """Raise a harness assumption error."""
    raise HarnessError(message)


def require(condition: bool, message: str) -> None:
    """Fail with a harness assumption error when condition is false."""
    if not condition:
        _harness_error(message)


def _str(value: object, label: str) -> str:
    if not isinstance(value, str):
        message = f"{label} must be a string, got {type(value).__name__}"
        _harness_error(message)
    return value


def _dict(value: object, label: str) -> dict[str, object]:
    if not isinstance(value, dict):
        message = f"{label} must be an object, got {type(value).__name__}"
        _harness_error(message)
    table = cast("dict[object, object]", value)
    result: dict[str, object] = {}
    for key, item in table.items():
        result[_str(key, f"{label} key")] = item
    return result


def _str_dict(value: object, label: str) -> dict[str, str]:
    table = _dict(value, label)
    result: dict[str, str] = {}
    for key, item in table.items():
        result[key] = _str(item, f"{label}.{key}")
    return result


def _list(value: object, label: str) -> list[object]:
    if not isinstance(value, list):
        message = f"{label} must be a list, got {type(value).__name__}"
        _harness_error(message)
    return cast("list[object]", value)


def _fallbacks(value: object, label: str) -> list[dict[str, str]]:
    result: list[dict[str, str]] = []
    for index, item in enumerate(_list(value, label)):
        entry = _dict(item, f"{label}[{index}]")
        result.append(
            {
                "from": _str(entry.get("from"), f"{label}[{index}].from"),
                "to": _str(entry.get("to"), f"{label}[{index}].to"),
            }
        )
    return result


@dataclass(frozen=True, slots=True)
class Case:
    """One abstract roles scenario and its resolution overrides."""

    name: str
    data: dict[str, object]
    selector: str | None = None
    flag: str | None = None
    group: str = "explicit"


@dataclass(frozen=True, slots=True)
class CoreOutput:
    """Parsed deterministic output from the Ada CLI."""

    valid: bool
    errors: tuple[str, ...] = ()
    active: str | None = None
    source: str | None = None
    resolve_error: str | None = None


@dataclass(frozen=True, slots=True)
class OracleOutput:
    """Expected result computed by the Python profile helpers."""

    valid: bool
    errors: tuple[str, ...] = ()
    active: str | None = None
    source: str | None = None
    resolve_error: str | None = None


def default_shared() -> dict[str, str]:
    """Return a complete shared seat map."""
    return dict(SHARED_SEAT_MODELS)


def make_fallbacks(provider: str, name: str, length: int = 2) -> list[dict[str, str]]:
    """Build an acyclic fallback chain of the requested edge count."""
    prefix = f"{provider}/{name}" if provider else name
    nodes = [f"{prefix}/node-{index}" for index in range(length + 1)]
    return [{"from": nodes[index], "to": nodes[index + 1]} for index in range(length)]


def make_profile(
    provider: str,
    name: str,
    fallbacks: list[dict[str, str]] | None = None,
) -> dict[str, object]:
    """Build one complete valid profile table, optionally customized."""
    prefix = f"{provider}/" if provider else ""
    agents = {seat: f"{prefix}{name}-{seat}" for seat in opencode_profiles.PROFILE_SEATS}
    return {
        "provider": provider,
        "primary_model": f"{prefix}{name}-primary",
        "agents": agents,
        "fallbacks": make_fallbacks(provider, name) if fallbacks is None else fallbacks,
    }


def make_roles(
    profiles: Mapping[str, object],
    default_profile: str,
    shared: dict[str, str] | None = None,
) -> dict[str, object]:
    """Build a complete roles.toml-shaped data table."""
    return {
        "default_profile": default_profile,
        "agents": default_shared() if shared is None else shared,
        "validation": copy.deepcopy(VALIDATION_TABLE),
        "profiles": profiles,
    }


def _check_escape(value: str, label: str) -> None:
    require(value != "~", f"{label} must not use the ~ sentinel")
    require(
        not any(character.isspace() for character in value),
        f"{label} must not contain whitespace: {value!r}",
    )


def _check_name(value: str, label: str) -> None:
    require(bool(value), f"{label} must be non-empty")
    require(len(value) <= MAX_NAME, f"{label} exceeds Max_Name: {value!r}")
    _check_escape(value, label)


def _check_model(value: str, label: str) -> None:
    if not value:
        return
    require(len(value) <= MAX_MODEL, f"{label} exceeds Max_Model: {value!r}")
    _check_escape(value, label)


def _protocol_value(value: str) -> str:
    return "~" if value == "" else value


def _record_model_token(tokens: set[str], model: str) -> None:
    slash = model.find("/")
    if slash > 0:
        tokens.add(model[:slash])


def _encode_shared(agents: dict[str, str], tokens: set[str]) -> list[str]:
    require(len(agents) <= MAX_SEATS, "shared seat count exceeds Max_Seats")
    lines: list[str] = []
    for seat, model in agents.items():
        _check_name(seat, "shared seat")
        _check_model(model, f"agents.{seat}")
        _record_model_token(tokens, model)
        lines.append(f"SHARED {seat} {_protocol_value(model)}")
    return lines


def _encode_profile(
    name: str,
    raw: object,
    tokens: set[str],
) -> list[str]:
    _check_name(name, "profile name")
    profile = _dict(raw, f"profiles.{name}")
    provider = _str(profile.get("provider", ""), f"profiles.{name}.provider")
    _check_model(provider, f"profiles.{name}.provider")
    require("/" not in provider, f"provider must be one token without '/': {provider!r}")
    if provider:
        tokens.add(provider)
    primary = _str(profile.get("primary_model", ""), f"profiles.{name}.primary_model")
    _check_model(primary, f"profiles.{name}.primary_model")
    _record_model_token(tokens, primary)
    lines = [
        f"PROFILE {name} {_protocol_value(provider)}",
        f"PRIMARY {name} {_protocol_value(primary)}",
    ]
    agents = _str_dict(profile.get("agents", {}), f"profiles.{name}.agents")
    require(len(agents) <= MAX_SEATS, f"profile {name} pin count exceeds Max_Seats")
    for seat, model in agents.items():
        _check_name(seat, f"profiles.{name} seat")
        _check_model(model, f"profiles.{name}.agents.{seat}")
        _record_model_token(tokens, model)
        lines.append(f"PIN {name} {seat} {_protocol_value(model)}")
    fallbacks = _fallbacks(profile.get("fallbacks", []), f"profiles.{name}.fallbacks")
    require(len(fallbacks) <= MAX_FALLBACKS, f"profile {name} fallback count exceeds Max_Fallbacks")
    nodes: set[str] = set()
    for index, edge in enumerate(fallbacks):
        from_model = edge["from"]
        to_model = edge["to"]
        _check_model(from_model, f"profiles.{name}.fallbacks[{index}].from")
        _check_model(to_model, f"profiles.{name}.fallbacks[{index}].to")
        _record_model_token(tokens, from_model)
        _record_model_token(tokens, to_model)
        if from_model:
            nodes.add(from_model)
        if to_model:
            nodes.add(to_model)
        lines.append(f"FALLBACK {name} {_protocol_value(from_model)} {_protocol_value(to_model)}")
    require(len(nodes) <= MAX_NODES, f"profile {name} fallback nodes exceed Max_Nodes")
    return lines


def encode_case(case: Case) -> str:
    """Translate one Case to the documented Ada CLI line protocol."""
    data = case.data
    default_profile = _str(data.get("default_profile"), "default_profile")
    if default_profile:
        _check_name(default_profile, "default_profile")
    agents = _str_dict(data.get("agents"), "agents")
    profiles = _dict(data.get("profiles"), "profiles")
    require(len(profiles) <= MAX_PROFILES, "profile count exceeds Max_Profiles")
    tokens: set[str] = set()
    lines = [f"DEFAULT {_protocol_value(default_profile)}"]
    lines.extend(_encode_shared(agents, tokens))
    for name, raw in profiles.items():
        lines.extend(_encode_profile(name, raw, tokens))
    if case.selector is None:
        lines.append("SELECTOR none")
    else:
        selected = case.selector.strip()
        if selected:
            _check_name(selected, "selector")
        lines.append(f"SELECTOR {_protocol_value(selected)}")
    if case.flag is None:
        lines.append("FLAG none")
    else:
        if case.flag:
            _check_name(case.flag, "flag")
        lines.append(f"FLAG {_protocol_value(case.flag)}")
    lines.append("END")
    require(len(tokens) <= MAX_TOKENS, f"distinct leading tokens exceed Max_Tokens: {tokens}")
    for line in lines:
        require(len(line) <= MAX_LINE, f"protocol line exceeds {MAX_LINE} bytes: {line!r}")
    return "\n".join(lines) + "\n"


def parse_core_output(output: str) -> CoreOutput:
    """Parse and validate deterministic CLI output."""
    lines = output.splitlines()
    if not lines:
        fail("core produced empty output")
    header = lines[0]
    if header == "VALID 1":
        if len(lines) != VALID_RESULT_LINES:
            fail(f"VALID 1 must be followed by exactly one result line: {lines!r}")
        return _parse_active(lines[1])
    if header != "VALID 0":
        fail(f"unexpected core header: {header!r}")
    if len(lines) < VALID_RESULT_LINES:
        fail("VALID 0 must be followed by ERROR lines")
    return _parse_error_lines(lines[1:])


def _parse_error_lines(error_lines: list[str]) -> CoreOutput:
    if error_lines == ["ERROR BOUNDS"]:
        return CoreOutput(valid=False, errors=("BOUNDS",))
    categories: list[str] = []
    for line in error_lines:
        if not line.startswith("ERROR "):
            fail(f"malformed error line: {line!r}")
        category = line.removeprefix("ERROR ")
        if category not in CANONICAL_ERRORS:
            fail(f"unknown error category: {category!r}")
        categories.append(category)
    expected_order = [item for item in CANONICAL_ERRORS if item in categories]
    if categories != expected_order or len(set(categories)) != len(categories):
        fail(f"error categories not in canonical order: {categories!r}")
    return CoreOutput(valid=False, errors=tuple(categories))


def _parse_active(line: str) -> CoreOutput:
    parts = line.split(" ")
    if len(parts) == ACTIVE_PARTS and parts[0] == "ACTIVE" and parts[1] and parts[2] in SOURCES:
        return CoreOutput(valid=True, active=parts[1], source=parts[2])
    if len(parts) == RESOLVE_PARTS and parts[0] == "RESOLVE_ERROR" and parts[1] in RESOLVE_ERRORS:
        return CoreOutput(valid=True, resolve_error=parts[1])
    fail(f"malformed resolution line: {line!r}")


def run_core(core_path: Path, protocol_text: str) -> CoreOutput:
    """Run the Ada CLI binary once with a timeout and parse its output."""
    try:
        result = subprocess.run(
            [str(core_path)],
            input=protocol_text,
            capture_output=True,
            text=True,
            check=False,
            timeout=CORE_TIMEOUT_SECONDS,
        )
    except subprocess.TimeoutExpired:
        message = f"core timed out after {CORE_TIMEOUT_SECONDS}s"
        fail(message)
    except OSError as exc:
        message = f"failed to execute core {core_path}: {exc}"
        fail(message)
    if result.returncode != 0:
        message = (
            f"core exited {result.returncode}: stdout={result.stdout!r} stderr={result.stderr!r}"
        )
        fail(message)
    if result.stderr:
        message = f"core wrote unexpected stderr: {result.stderr!r}"
        fail(message)
    return parse_core_output(result.stdout)


def _is_shared_seat_error(error: str) -> bool:
    return (
        "[agents] table is required" in error
        or "[agents] missing shared seat" in error
        or "[agents] must only pin shared seats" in error
        or "shared agent ID" in error
    )


def _is_profile_seat_error(error: str) -> bool:
    return (
        ".agents table is required" in error
        or ".agents missing seat" in error
        or ".agents has unexpected seat" in error
        or " agent ID must be a non-empty string" in error
    )


def classify_validation_error(error: str) -> str:
    """Map one Python validation message to its canonical core category."""
    if "validation." in error or "[validation]" in error:
        message = f"unexpected validation metadata error: {error}"
        fail(message)
    if "default_profile" in error and (
        "must be a non-empty string" in error or "is not defined in" in error
    ):
        category = "DEFAULT"
    elif "must not use profile provider prefix" in error:
        category = "SHARED_PREFIX"
    elif "fallback chain contains a cycle" in error:
        category = "CYCLE"
    elif _is_shared_seat_error(error):
        category = "SHARED_SEATS"
    elif "[profiles] table must be non-empty" in error:
        category = "EMPTY"
    elif _is_profile_seat_error(error):
        category = "PROFILE_SEATS"
    elif "must start with" in error:
        category = "PREFIX"
    elif (
        "must be a non-empty string" in error or "[[fallbacks]] entries must be non-empty" in error
    ):
        category = "EMPTY"
    else:
        message = f"unmapped validation error: {error}"
        fail(message)
    return category


def _categorize(errors: list[str]) -> tuple[str, ...]:
    categories = {classify_validation_error(error) for error in errors}
    return tuple(item for item in CANONICAL_ERRORS if item in categories)


def _classify_resolve_errors(errors: list[str]) -> str:
    kinds: set[str] = set()
    for error in errors:
        if "unknown --profile" in error:
            kinds.add("UNKNOWN_FLAG")
        elif "unknown OpenCode profile" in error and "in selector" in error:
            kinds.add("UNKNOWN_SELECTOR")
        elif "default_profile" in error and "is not defined" in error:
            kinds.add("DEFAULT")
        else:
            message = f"unmapped resolve error: {error}"
            fail(message)
    if len(kinds) != 1:
        message = f"resolve errors must map to one kind: {errors!r}"
        fail(message)
    return next(iter(kinds))


def _write_selector(config_dir: Path, selector: str | None) -> None:
    path = config_dir / opencode_profiles.SELECTOR_FILENAME
    if selector is None:
        path.unlink(missing_ok=True)
    else:
        path.write_text(selector, encoding="utf-8")


def evaluate_oracle(case: Case, config_dir: Path) -> OracleOutput:
    """Compute the Python validation and resolution oracle result."""
    roles, errors = opencode_profiles.validate_roles_data(case.data, "<equiv>")
    if roles is None:
        if not errors:
            fail(f"{case.name}: invalid roles must report at least one error")
        return OracleOutput(valid=False, errors=_categorize(errors))
    if errors:
        fail(f"{case.name}: valid roles must not carry errors: {errors!r}")
    _write_selector(config_dir, case.selector)
    name, source, resolve_errors = opencode_profiles.resolve_profile(
        roles,
        config_dir,
        profile_override=case.flag,
    )
    if resolve_errors:
        return OracleOutput(valid=True, resolve_error=_classify_resolve_errors(resolve_errors))
    if name is None or source is None:
        fail(f"{case.name}: resolve_profile returned no name/source and no errors")
    return OracleOutput(valid=True, active=name, source=source)


def compare_case(core_path: Path, config_dir: Path, case: Case) -> None:
    """Run one case through both implementations and compare results."""
    protocol = encode_case(case)
    core_out = run_core(core_path, protocol)
    expected = evaluate_oracle(case, config_dir)
    if "BOUNDS" in core_out.errors:
        fail(f"{case.name}: core rejected abstract protocol with ERROR BOUNDS")
    if core_out.valid != expected.valid:
        message = (
            f"{case.name}: validity mismatch core={core_out.valid} python={expected.valid}; "
            f"protocol={protocol!r} core_errors={core_out.errors!r}"
        )
        fail(message)
    if not expected.valid:
        if core_out.errors != expected.errors:
            message = (
                f"{case.name}: error categories mismatch core={core_out.errors!r} "
                f"python={expected.errors!r}"
            )
            fail(message)
        return
    core_tuple = (core_out.active, core_out.source, core_out.resolve_error)
    expected_tuple = (expected.active, expected.source, expected.resolve_error)
    if core_tuple != expected_tuple:
        message = (
            f"{case.name}: resolve mismatch core={core_tuple!r} python={expected_tuple!r}; "
            f"protocol={protocol!r}"
        )
        fail(message)


def load_toml(path: Path) -> dict[str, object]:
    """Load a TOML file as a string-keyed object table."""
    import tomllib  # noqa: PLC0415

    raw = tomllib.loads(path.read_text(encoding="utf-8"))
    return _dict(raw, str(path))


def translate_real_roles(raw: dict[str, object]) -> dict[str, object]:
    """Translate real roles.toml data into the abstract model shape."""
    default_profile = _str(raw.get("default_profile"), "roles.default_profile")
    agents = _str_dict(raw.get("agents"), "roles.agents")
    profiles_raw = _dict(raw.get("profiles"), "roles.profiles")
    profiles: dict[str, object] = {}
    for name, raw_profile in profiles_raw.items():
        table = _dict(raw_profile, f"roles.profiles.{name}")
        provider = _str(table.get("provider"), f"roles.profiles.{name}.provider")
        primary = _str(table.get("primary_model"), f"roles.profiles.{name}.primary_model")
        profile_agents = _str_dict(table.get("agents"), f"roles.profiles.{name}.agents")
        fallbacks = _fallbacks(table.get("fallbacks"), f"roles.profiles.{name}.fallbacks")
        profiles[name] = {
            "provider": provider,
            "primary_model": primary,
            "agents": profile_agents,
            "fallbacks": fallbacks,
        }
    return make_roles(profiles, default_profile, shared=agents)


def real_roles_cases() -> list[Case]:
    """Build cases from the tracked roles.toml with every profile exercised."""
    path = REPO_ROOT / "home/ai-agents/opencode/roles.toml"
    real_data = translate_real_roles(load_toml(path))
    profiles = _dict(real_data["profiles"], "profiles")
    names = list(profiles)
    cases: list[Case] = [Case("real-roles-default", real_data, group="real")]
    for name in names:
        default_data = copy.deepcopy(real_data)
        default_data["default_profile"] = name
        cases.append(Case(f"real-default-{name}", default_data, group="real"))
        cases.append(Case(f"real-selector-{name}", real_data, selector=name, group="real"))
        cases.append(Case(f"real-flag-{name}", real_data, flag=name, group="real"))
    if len(names) >= PRECEDENCE_PROFILES:
        cases.append(
            Case(
                "real-precedence-selector",
                real_data,
                selector=names[1],
                group="real",
            )
        )
        cases.append(
            Case(
                "real-precedence-flag",
                real_data,
                selector=names[1],
                flag=names[2],
                group="real",
            )
        )
    cases.extend(
        [
            Case("real-unknown-flag", real_data, selector=names[0], flag="ghost", group="real"),
            Case("real-unknown-selector", real_data, selector="ghost", group="real"),
            Case("real-blank-selector", real_data, selector="", group="real"),
            Case("real-blank-flag", real_data, flag="", group="real"),
        ]
    )
    return cases


def custom_multi_profile_cases() -> list[Case]:
    """Build valid custom multi-profile scenarios beyond the tracked roles."""
    profiles = {
        "alpha": make_profile("prov-a", "alpha", make_fallbacks("prov-a", "alpha", 3)),
        "beta": make_profile("prov-b", "beta", make_fallbacks("prov-b", "beta", 1)),
        "gamma": make_profile("prov-b", "gamma", make_fallbacks("prov-b", "gamma", 2)),
        "delta": make_profile("prov-c", "delta", make_fallbacks("prov-c", "delta", 2)),
    }
    data = make_roles(profiles, "alpha")
    cases = [
        Case("custom-default-alpha", data, group="custom"),
        Case("custom-selector-beta", data, selector="beta", group="custom"),
        Case("custom-flag-gamma", data, flag="gamma", group="custom"),
        Case("custom-precedence", data, selector="beta", flag="delta", group="custom"),
    ]
    max_profiles = {
        f"profile-{index}": make_profile("shared-prov", f"profile-{index}")
        for index in range(MAX_PROFILES)
    }
    cases.append(
        Case(
            "custom-max-profiles",
            make_roles(max_profiles, "profile-7"),
            selector="profile-3",
            group="custom",
        )
    )
    return cases


def _with_profile(
    profiles: dict[str, object],
    name: str,
    profile: dict[str, object],
) -> dict[str, object]:
    updated = dict(profiles)
    updated[name] = profile
    return updated


def _profile_agents(profile: dict[str, object], label: str) -> dict[str, str]:
    return _str_dict(profile.get("agents"), label)


def _invalid_shared_cases(provider: str, base_profile: dict[str, object]) -> list[Case]:
    missing_shared = default_shared()
    del missing_shared["bedrock"]
    extra_shared = default_shared()
    extra_shared["extra-seat"] = "local-bedrock/extra"
    empty_shared = default_shared()
    empty_shared["bedrock"] = ""
    leaked_shared = default_shared()
    leaked_shared["bedrock"] = f"{provider}/leaked"
    return [
        Case(
            "shared-missing-one",
            make_roles({"alpha": base_profile}, "alpha", shared=missing_shared),
            group="explicit",
        ),
        Case(
            "shared-missing-all",
            make_roles({"alpha": base_profile}, "alpha", shared={}),
            group="explicit",
        ),
        Case(
            "shared-extra",
            make_roles({"alpha": base_profile}, "alpha", shared=extra_shared),
            group="explicit",
        ),
        Case(
            "shared-empty",
            make_roles({"alpha": base_profile}, "alpha", shared=empty_shared),
            group="explicit",
        ),
        Case(
            "shared-prefix",
            make_roles({"alpha": base_profile}, "alpha", shared=leaked_shared),
            group="explicit",
        ),
    ]


def _invalid_profile_cases(provider: str, base_profile: dict[str, object]) -> list[Case]:
    missing_seat = dict(_profile_agents(base_profile, "alpha.agents"))
    del missing_seat[opencode_profiles.PROFILE_SEATS[0]]
    extra_seat = dict(_profile_agents(base_profile, "alpha.agents"))
    extra_seat["extra-seat"] = f"{provider}/alpha/extra-seat"
    empty_pin_seat = dict(_profile_agents(base_profile, "alpha.agents"))
    empty_pin_seat[opencode_profiles.PROFILE_SEATS[0]] = ""
    no_agents = {key: value for key, value in base_profile.items() if key != "agents"}
    bad_primary = {**base_profile, "primary_model": "other/alpha-primary"}
    bad_pin_agents = dict(_profile_agents(base_profile, "alpha.agents"))
    bad_pin_agents[opencode_profiles.PROFILE_SEATS[0]] = "other/alpha-bad"
    return [
        Case(
            "profile-missing-seat",
            make_roles({"alpha": {**base_profile, "agents": missing_seat}}, "alpha"),
            group="explicit",
        ),
        Case(
            "profile-extra-seat",
            make_roles({"alpha": {**base_profile, "agents": extra_seat}}, "alpha"),
            group="explicit",
        ),
        Case(
            "profile-empty-pin",
            make_roles({"alpha": {**base_profile, "agents": empty_pin_seat}}, "alpha"),
            group="explicit",
        ),
        Case(
            "profile-missing-agents-table",
            make_roles({"alpha": no_agents}, "alpha"),
            group="explicit",
        ),
        Case("prefix-primary", make_roles({"alpha": bad_primary}, "alpha"), group="explicit"),
        Case(
            "prefix-pin",
            make_roles({"alpha": {**base_profile, "agents": bad_pin_agents}}, "alpha"),
            group="explicit",
        ),
    ]


def _invalid_fallback_cases(provider: str, base_profile: dict[str, object]) -> list[Case]:
    good_edge = {"from": f"{provider}/alpha/node-0", "to": f"{provider}/alpha/node-1"}
    bad_from = make_roles(
        {"alpha": {**base_profile, "fallbacks": [{"from": "other/a", "to": good_edge["to"]}]}},
        "alpha",
    )
    bad_to = make_roles(
        {"alpha": {**base_profile, "fallbacks": [{"from": good_edge["from"], "to": "other/b"}]}},
        "alpha",
    )
    self_model = f"{provider}/alpha/self"
    node_a = f"{provider}/alpha/a"
    node_b = f"{provider}/alpha/b"
    node_c = f"{provider}/alpha/c"
    graphs = (
        ("cycle-self", [{"from": self_model, "to": self_model}]),
        (
            "cycle-direct",
            [{"from": node_a, "to": node_b}, {"from": node_b, "to": node_a}],
        ),
        (
            "cycle-long",
            [
                {"from": node_a, "to": node_b},
                {"from": node_b, "to": node_c},
                {"from": node_c, "to": node_a},
            ],
        ),
        (
            "acyclic-diamond",
            [
                {"from": node_a, "to": node_b},
                {"from": node_b, "to": node_c},
                {"from": node_a, "to": node_c},
            ],
        ),
    )
    cases = [
        Case("prefix-fallback-from", bad_from, group="explicit"),
        Case("prefix-fallback-to", bad_to, group="explicit"),
    ]
    for name, fallbacks in graphs:
        cases.append(
            Case(
                name,
                make_roles({"alpha": {**base_profile, "fallbacks": fallbacks}}, "alpha"),
                group="explicit",
            )
        )
    return cases


def _invalid_empty_cases(provider: str, base_profile: dict[str, object]) -> list[Case]:
    good_edge = {"from": f"{provider}/alpha/node-0", "to": f"{provider}/alpha/node-1"}
    self_model = f"{provider}/alpha/self"
    missing_shared = default_shared()
    del missing_shared["bedrock"]
    empty_provider = {
        **base_profile,
        "provider": "",
        "primary_model": "m-primary",
        "agents": {seat: f"m-{seat}" for seat in opencode_profiles.PROFILE_SEATS},
        "fallbacks": [{"from": "m-a", "to": "m-b"}],
    }
    return [
        Case("default-blank", make_roles({"alpha": base_profile}, ""), group="explicit"),
        Case("default-unknown", make_roles({"alpha": base_profile}, "missing"), group="explicit"),
        Case(
            "profiles-empty",
            make_roles({}, "alpha", shared=default_shared()),
            group="explicit",
        ),
        Case(
            "empty-provider",
            make_roles({"alpha": empty_provider}, "alpha"),
            group="explicit",
        ),
        Case(
            "empty-primary",
            make_roles({"alpha": {**base_profile, "primary_model": ""}}, "alpha"),
            group="explicit",
        ),
        Case(
            "empty-fallbacks",
            make_roles({"alpha": {**base_profile, "fallbacks": []}}, "alpha"),
            group="explicit",
        ),
        Case(
            "empty-fallback-from",
            make_roles(
                {"alpha": {**base_profile, "fallbacks": [{"from": "", "to": good_edge["to"]}]}},
                "alpha",
            ),
            group="explicit",
        ),
        Case(
            "multiple-categories",
            make_roles(
                {
                    "alpha": {
                        **base_profile,
                        "primary_model": "other/alpha-primary",
                        "fallbacks": [{"from": self_model, "to": self_model}],
                    }
                },
                "missing",
                shared=missing_shared,
            ),
            group="explicit",
        ),
    ]


def invalid_cases() -> list[Case]:
    """Build explicit invalid scenarios for every core error category."""
    provider = "prov"
    base_profile = make_profile(provider, "alpha")
    cases: list[Case] = []
    cases.extend(_invalid_shared_cases(provider, base_profile))
    cases.extend(_invalid_profile_cases(provider, base_profile))
    cases.extend(_invalid_fallback_cases(provider, base_profile))
    cases.extend(_invalid_empty_cases(provider, base_profile))
    return cases


def resolver_cases() -> list[Case]:
    """Build valid multi-profile precedence and resolution error cases."""
    profiles = {name: make_profile("prov", name) for name in ("alpha", "beta", "gamma")}
    data = make_roles(profiles, "alpha")
    return [
        Case("resolve-default", data, group="resolve"),
        Case("resolve-selector", data, selector="beta", group="resolve"),
        Case("resolve-flag", data, flag="gamma", group="resolve"),
        Case("resolve-flag-over-selector", data, selector="beta", flag="gamma", group="resolve"),
        Case("resolve-selector-over-default", data, selector="beta", group="resolve"),
        Case("resolve-flag-over-all", data, selector="beta", flag="gamma", group="resolve"),
        Case("resolve-unknown-flag", data, selector="beta", flag="ghost", group="resolve"),
        Case("resolve-unknown-selector", data, selector="ghost", group="resolve"),
        Case("resolve-blank-selector", data, selector="", group="resolve"),
        Case("resolve-blank-selector-flag", data, selector="", flag="gamma", group="resolve"),
        Case("resolve-blank-flag", data, selector="beta", flag="", group="resolve"),
        Case("resolve-selector-trimmed", data, selector=" beta \n", group="resolve"),
        Case("resolve-selector-whitespace", data, selector="   \n", group="resolve"),
        Case("resolve-unknown-selector-flag", data, selector="ghost", flag="beta", group="resolve"),
    ]


def _choice_value(choice: str, names: Sequence[str], index: int) -> str | None:
    if choice == "none":
        return None
    if choice == "valid":
        return names[index % len(names)]
    if choice == "blank":
        return ""
    return f"ghost-{index % 2}"


def _mutate_shared(
    data: dict[str, object],
    kind: str,
    index: int,
    provider: str,
) -> dict[str, object]:
    shared = _str_dict(data.get("agents"), "agents")
    seat = opencode_profiles.SHARED_SEATS[index % len(opencode_profiles.SHARED_SEATS)]
    if kind == "shared_missing":
        del shared[seat]
    elif kind == "shared_extra":
        shared[f"extra-seat-{index % 2}"] = (
            f"{provider}/leak" if index % 2 else "local-bedrock/extra"
        )
    elif kind == "shared_empty":
        shared[seat] = ""
    else:
        shared[seat] = f"{provider}/leak"
    data["agents"] = shared
    return data


def _profile_target(
    data: dict[str, object],
    index: int,
) -> tuple[str, dict[str, object]]:
    profiles = _dict(data.get("profiles"), "profiles")
    names = list(profiles)
    if not names:
        message = "generated mutation requires at least one profile"
        _harness_error(message)
    name = names[index % len(names)]
    return name, copy.deepcopy(_dict(profiles[name], f"profiles.{name}"))


def _store_profile(data: dict[str, object], name: str, profile: dict[str, object]) -> None:
    profiles = _dict(data.get("profiles"), "profiles")
    profiles[name] = profile
    data["profiles"] = profiles


def _mutate_profile(
    data: dict[str, object],
    kind: str,
    index: int,
) -> dict[str, object]:
    name, profile = _profile_target(data, index)
    provider = _str(profile.get("provider"), f"profiles.{name}.provider")
    seat = opencode_profiles.PROFILE_SEATS[index % len(opencode_profiles.PROFILE_SEATS)]
    agents = _profile_agents(profile, f"profiles.{name}.agents")
    if kind == "profile_missing":
        del agents[seat]
    elif kind == "profile_extra":
        agents[f"extra-seat-{index % 2}"] = f"{provider}/{name}/extra-seat"
    elif kind == "pin_empty":
        agents[seat] = ""
    elif kind == "bad_primary":
        profile["primary_model"] = f"other/{name}-primary"
    elif kind == "bad_pin":
        agents[seat] = f"other/{name}-{seat}"
    else:
        profile["provider"] = ""
    profile["agents"] = agents
    _store_profile(data, name, profile)
    return data


def _mutate_fallback(
    data: dict[str, object],
    kind: str,
    index: int,
) -> dict[str, object]:
    name, profile = _profile_target(data, index)
    provider = _str(profile.get("provider"), f"profiles.{name}.provider")
    prefix = f"{provider}/{name}"
    if kind == "bad_fallback":
        fallbacks = _fallbacks(profile.get("fallbacks"), f"profiles.{name}.fallbacks")
        edge = fallbacks[index % len(fallbacks)]
        key = "from" if index % 2 else "to"
        edge[key] = f"other/{name}-{key}"
        profile["fallbacks"] = fallbacks
    elif kind == "cycle_self":
        profile["fallbacks"] = [{"from": f"{prefix}/self", "to": f"{prefix}/self"}]
    elif kind == "cycle_direct":
        node_a = f"{prefix}/a"
        node_b = f"{prefix}/b"
        profile["fallbacks"] = [
            {"from": node_a, "to": node_b},
            {"from": node_b, "to": node_a},
        ]
    elif kind == "cycle_long":
        node_a = f"{prefix}/a"
        node_b = f"{prefix}/b"
        node_c = f"{prefix}/c"
        profile["fallbacks"] = [
            {"from": node_a, "to": node_b},
            {"from": node_b, "to": node_c},
            {"from": node_c, "to": node_a},
        ]
    else:
        profile["fallbacks"] = []
    _store_profile(data, name, profile)
    return data


def _apply_kind(
    data: dict[str, object],
    kind: str,
    index: int,
    provider: str,
) -> dict[str, object]:
    if kind == "valid":
        result = data
    elif kind == "default_blank":
        data["default_profile"] = ""
        result = data
    elif kind == "default_unknown":
        data["default_profile"] = f"ghost-{index % 2}"
        result = data
    elif kind in SHARED_KINDS:
        result = _mutate_shared(data, kind, index, provider)
    elif kind in PROFILE_KINDS:
        result = _mutate_profile(data, kind, index)
    elif kind in FALLBACK_KINDS:
        result = _mutate_fallback(data, kind, index)
    else:
        message = f"unknown generated kind: {kind}"
        _harness_error(message)
    return result


def generated_cases() -> list[Case]:
    """Build a deterministic bounded matrix of generated scenarios."""
    cases: list[Case] = []
    for kind_index, kind in enumerate(MATRIX_KINDS):
        for variant in range(4):
            provider = PROVIDERS[(kind_index + variant) % len(PROVIDERS)]
            count = 1 + variant % 3
            names = PROFILE_NAMES[:count]
            profiles = {name: make_profile(provider, name) for name in names}
            base = make_roles(profiles, names[0])
            data = _apply_kind(base, kind, kind_index + variant, provider)
            selector = _choice_value(
                SELECTOR_CHOICES[(kind_index + variant) % len(SELECTOR_CHOICES)],
                names,
                kind_index,
            )
            flag = _choice_value(
                FLAG_CHOICES[(variant + kind_index // 2) % len(FLAG_CHOICES)],
                names,
                variant,
            )
            cases.append(
                Case(
                    f"gen-{kind}-{variant}",
                    data,
                    selector=selector,
                    flag=flag,
                    group="generated",
                )
            )
    names = ("alpha", "beta")
    profiles = {name: make_profile("prov", name) for name in names}
    base = make_roles(profiles, "alpha")
    for selector_choice in SELECTOR_CHOICES:
        for flag_choice in FLAG_CHOICES:
            selector = _choice_value(selector_choice, names, 1)
            flag = _choice_value(flag_choice, names, 0)
            cases.append(
                Case(
                    f"gen-resolve-{selector_choice}-{flag_choice}",
                    base,
                    selector=selector,
                    flag=flag,
                    group="generated",
                )
            )
    return cases


def check_bounds_contract(core_path: Path) -> None:
    """Verify the documented CLI slash-provider BOUNDS rejection."""
    data = make_roles({"alpha": make_profile("prov", "alpha")}, "alpha")
    protocol = encode_case(Case("bounds", data))
    rejected = protocol.replace("PROFILE alpha prov\n", "PROFILE alpha prov/bad\n", 1)
    require(rejected != protocol, "bounds fixture did not contain the provider line")
    output = run_core(core_path, rejected)
    if output.valid or output.errors != ("BOUNDS",):
        message = f"slash provider must yield ERROR BOUNDS, got {output!r}"
        fail(message)


def collect_cases() -> list[Case]:
    """Assemble all deterministic case groups in a stable order."""
    cases: list[Case] = []
    cases.extend(real_roles_cases())
    cases.extend(custom_multi_profile_cases())
    cases.extend(invalid_cases())
    cases.extend(resolver_cases())
    cases.extend(generated_cases())
    names = [case.name for case in cases]
    require(len(names) == len(set(names)), "case names must be unique")
    return cases


def main(argv: Sequence[str] | None = None) -> int:
    """Run all equivalence groups against the provided core binary."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--core", required=True, type=Path, help="path to the Ada core CLI")
    args = parser.parse_args(argv)
    core_path: Path = args.core
    if not core_path.is_file():
        print(f"core binary not found: {core_path}", file=sys.stderr)
        return 2
    cases = collect_cases()
    group_totals: dict[str, int] = {}
    group_failures: dict[str, int] = {}
    failures = 0
    with tempfile.TemporaryDirectory() as tmp:
        config_dir = Path(tmp)
        for case in cases:
            group_totals[case.group] = group_totals.get(case.group, 0) + 1
            try:
                compare_case(core_path, config_dir, case)
            except TestFailureError as exc:
                failures += 1
                group_failures[case.group] = group_failures.get(case.group, 0) + 1
                print(f"FAIL {case.name}: {exc}", file=sys.stderr)
    bounds_ok = True
    try:
        check_bounds_contract(core_path)
    except TestFailureError as exc:
        bounds_ok = False
        failures += 1
        print(f"FAIL bounds-contract: {exc}", file=sys.stderr)
    for group in ("real", "custom", "explicit", "resolve", "generated"):
        total = group_totals.get(group, 0)
        failed = group_failures.get(group, 0)
        print(f"{group}: {total - failed}/{total} passed")
    print(f"bounds contract: {'PASS' if bounds_ok else 'FAIL'}")
    passed = len(cases) - sum(group_failures.values())
    print(f"{passed} passed, {failures} failed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
