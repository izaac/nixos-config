#!/usr/bin/env python3
"""Deterministic Hypothesis property tests for the OpenCode Python tooling.

Properties cover validation totality, seat set and provider prefix rejection,
shared provider prefix rejection, fallback cycle detection, profile resolution
precedence, renderer idempotence/--check stability, and seat merge symmetry.
"""

from __future__ import annotations

import importlib.util
import json
import re
import sys
import tempfile
from pathlib import Path
from typing import TYPE_CHECKING, Protocol, cast

from hypothesis import given, settings
from hypothesis import strategies as st
from hypothesis.errors import HypothesisException

SCRIPTS_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS_DIR))

import opencode_profiles  # noqa: E402

if TYPE_CHECKING:
    from collections.abc import Mapping, Sequence


class TestFailureError(Exception):
    """Raised when a property check fails."""


def expect(condition: bool, message: str) -> None:
    """Fail the current property when condition is false."""
    if not condition:
        raise TestFailureError(message)


def require_roles(data: object) -> opencode_profiles.Roles:
    """Validate generated data and return roles or fail the property."""
    roles, errors = opencode_profiles.validate_roles_data(data, "<memory>")
    if roles is None or errors:
        message = f"expected valid roles, got errors: {errors}"
        raise TestFailureError(message)
    return roles


def load_module(name: str, filename: str) -> object:
    """Load a hyphenated script file for typed property checks."""
    spec = importlib.util.spec_from_file_location(name, SCRIPTS_DIR / filename)
    if spec is None or spec.loader is None:
        message = f"failed to load module {filename}"
        raise TestFailureError(message)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class RenderModule(Protocol):
    """Typed surface of render-opencode-config.py used by properties."""

    def render_agent_text(
        self,
        text: str,
        path_label: str,
        model: str,
    ) -> tuple[str | None, str | None]:
        """Render agent markdown text for a model pin."""

    def render_all(
        self,
        config_dir: str | Path,
        profile: str | None = None,
    ) -> tuple[list[tuple[Path, str]], list[str]]:
        """Compute all generated outputs for a config directory."""


class SwitchModule(Protocol):
    """Typed surface of switch-opencode-profile.py used by properties."""

    def seat_changes(
        self,
        before: Mapping[str, str],
        after: Mapping[str, str],
    ) -> list[tuple[str, str | None, str | None]]:
        """Return sorted seat changes between two merged maps."""


class ValidatorModule(Protocol):
    """Typed surface of validate-opencode-config.py used by properties."""

    def validate_model_shape(self, label: str, model: object, errors: list[str]) -> None:
        """Append shape errors for a model pin, never raising."""

    def normalize_fallbacks(
        self,
        value: object,
    ) -> tuple[opencode_profiles.Fallback, ...] | None:
        """Normalize untrusted fallback input to Fallback entries or None."""


RENDER = cast(
    "RenderModule",
    load_module("render_opencode_config", "render-opencode-config.py"),
)
SWITCH = cast(
    "SwitchModule",
    load_module("switch_opencode_profile", "switch-opencode-profile.py"),
)
VALIDATOR = cast(
    "ValidatorModule",
    load_module("validate_opencode_config", "validate-opencode-config.py"),
)

JSON_SCALAR = (
    st.none()
    | st.booleans()
    | st.integers()
    | st.floats(allow_nan=False, allow_infinity=False)
    | st.text(max_size=12)
)
ARBITRARY_OBJECT = st.recursive(
    JSON_SCALAR,
    lambda children: (
        st.lists(children, max_size=4) | st.dictionaries(st.text(max_size=8), children, max_size=4)
    ),
    max_leaves=14,
)

PROFILE_NAME = st.from_regex(r"[a-z][a-z0-9-]{0,11}", fullmatch=True)
PROVIDER = st.from_regex(r"[a-z][a-z0-9-]{0,9}", fullmatch=True)
MODEL = st.from_regex(r"[A-Za-z0-9._/-]{1,40}", fullmatch=True)


def valid_profile_table(
    provider: str,
    profile_name: str,
    fallbacks: list[dict[str, str]] | None = None,
) -> dict[str, object]:
    """Build one valid profile table with all required seats and prefixes."""
    prefix = f"{provider}/"
    agents = {seat: f"{prefix}{profile_name}-{seat}" for seat in opencode_profiles.PROFILE_SEATS}
    if fallbacks is None:
        fallbacks = [
            {
                "from": f"{prefix}{profile_name}-{opencode_profiles.PROFILE_SEATS[0]}",
                "to": f"{prefix}{profile_name}-{opencode_profiles.PROFILE_SEATS[1]}",
            }
        ]
    return {
        "provider": provider,
        "primary_model": f"{prefix}primary-{profile_name}",
        "agents": agents,
        "fallbacks": fallbacks,
    }


def valid_roles_data(
    profiles: Mapping[str, object],
    default_profile: str,
    shared_agents: dict[str, str] | None = None,
) -> dict[str, object]:
    """Build a complete roles.toml-shaped data table."""
    if shared_agents is None:
        shared_agents = {
            seat: "local-bedrock/"
            + (seat.removeprefix("bedrock-") if seat != "bedrock" else "sonnet")
            for seat in opencode_profiles.SHARED_SEATS
        }
    return {
        "default_profile": default_profile,
        "agents": shared_agents,
        "validation": {
            "expected_schema": "https://opencode.ai/config.json",
            "system_agents": ["build", "plan"],
            "caveman_markers": ["caveman", "max 3 sentences"],
        },
        "profiles": dict(profiles),
    }


def oracle_has_cycle(edges: Sequence[tuple[str, str]]) -> bool:
    """Independent reachability oracle for directed cycle detection."""
    nodes = {node for edge in edges for node in edge}
    adjacency: dict[str, list[str]] = {}
    for source, target in edges:
        adjacency.setdefault(source, []).append(target)
    for start in nodes:
        stack = list(adjacency.get(start, []))
        seen: set[str] = set()
        while stack:
            node = stack.pop()
            if node == start:
                return True
            if node in seen:
                continue
            seen.add(node)
            stack.extend(adjacency.get(node, []))
    return False


@settings(max_examples=100, derandomize=True, deadline=None, database=None)
@given(data=ARBITRARY_OBJECT)
def test_validation_total_on_arbitrary_objects(data: object) -> None:
    """validate_roles_data never raises and preserves role invariants."""
    roles, errors = opencode_profiles.validate_roles_data(data, "<memory>")
    if roles is None:
        expect(bool(errors), "invalid roles data must report at least one error")
        return
    expect(not errors, "validated roles must not carry errors")
    expect(
        roles.default_profile in roles.profiles,
        "validated default_profile must exist in profiles",
    )
    expect(
        set(roles.shared_agents) == set(opencode_profiles.SHARED_SEATS),
        "validated shared seats must match opencode_profiles.SHARED_SEATS",
    )
    for name, profile in roles.profiles.items():
        expect(
            set(profile.agents) == set(opencode_profiles.PROFILE_SEATS),
            f"profile {name} seats must match opencode_profiles.PROFILE_SEATS",
        )
        expect(
            all(
                model.startswith(f"{profile.provider}/")
                for model in [profile.primary_model, *profile.agents.values()]
            ),
            f"profile {name} pins must carry its provider prefix",
        )
        expect(
            not opencode_profiles.fallback_graph_has_cycle(profile.fallbacks),
            f"profile {name} fallbacks must be acyclic",
        )


@settings(max_examples=100, derandomize=True, deadline=None, database=None)
@given(
    provider=st.text(max_size=10),
    seat_map=st.dictionaries(
        st.text(max_size=8),
        st.one_of(
            st.text(max_size=12),
            st.integers(),
            st.none(),
            st.lists(st.text(max_size=4), max_size=2),
        ),
        max_size=6,
    ),
    primary=st.text(max_size=15),
    fallback_from=st.text(max_size=15),
    fallback_to=st.text(max_size=15),
)
def test_validation_total_on_generated_maps(
    provider: str,
    seat_map: dict[str, object],
    primary: str,
    fallback_from: str,
    fallback_to: str,
) -> None:
    """Generated seat/provider maps validate totally without crashing."""
    data: dict[str, object] = {
        "default_profile": "p",
        "agents": {"bedrock": "local-bedrock/claude-sonnet"},
        "validation": {},
        "profiles": {
            "p": {
                "provider": provider,
                "primary_model": primary,
                "agents": seat_map,
                "fallbacks": [{"from": fallback_from, "to": fallback_to}],
            }
        },
    }
    roles, errors = opencode_profiles.validate_roles_data(data, "<memory>")
    expect((roles is None) == bool(errors), "roles/errors must agree on validity")


@settings(max_examples=60, derandomize=True, deadline=None, database=None)
@given(
    provider=PROVIDER,
    missing_seat=st.sampled_from(opencode_profiles.PROFILE_SEATS),
    extra_seat=st.from_regex(r"extra-[a-z0-9]{1,8}", fullmatch=True),
)
def test_seat_set_mismatch_rejected(
    provider: str,
    missing_seat: str,
    extra_seat: str,
) -> None:
    """Missing or extra profile seats are always rejected."""
    base = valid_profile_table(provider, "alpha")
    profiles = {"alpha": base}

    missing_table = dict(base)
    missing_agents = dict(cast("dict[str, str]", base["agents"]))
    del missing_agents[missing_seat]
    missing_table["agents"] = missing_agents
    missing_roles, missing_errors = opencode_profiles.validate_roles_data(
        valid_roles_data({"alpha": missing_table}, "alpha"),
        "<memory>",
    )
    expect(missing_roles is None, "missing seat must be rejected")
    expect(
        any("missing seat" in error and missing_seat in error for error in missing_errors),
        f"missing seat error must name {missing_seat}: {missing_errors}",
    )

    extra_table = dict(base)
    extra_agents = dict(cast("dict[str, str]", base["agents"]))
    extra_agents[extra_seat] = f"{provider}/alpha/{extra_seat}"
    extra_table["agents"] = extra_agents
    extra_roles, extra_errors = opencode_profiles.validate_roles_data(
        valid_roles_data({"alpha": extra_table}, "alpha"),
        "<memory>",
    )
    expect(extra_roles is None, "extra seat must be rejected")
    expect(
        any("unexpected seat" in error and extra_seat in error for error in extra_errors),
        f"extra seat error must name {extra_seat}: {extra_errors}",
    )
    expect(
        opencode_profiles.validate_roles_data(
            valid_roles_data(profiles, "alpha"),
            "<memory>",
        )[0]
        is not None,
        "base profile must be valid",
    )


@settings(max_examples=60, derandomize=True, deadline=None, database=None)
@given(provider=PROVIDER, seat=st.sampled_from(opencode_profiles.PROFILE_SEATS))
def test_wrong_provider_prefix_always_rejected(provider: str, seat: str) -> None:
    """Wrong provider prefixes on primary, seat pin, and fallback fail."""
    wrong_prefix = f"{provider}-other"
    base = valid_profile_table(provider, "alpha")

    seat_table = dict(base)
    seat_agents = dict(cast("dict[str, str]", base["agents"]))
    seat_agents[seat] = f"{wrong_prefix}/bad"
    seat_table["agents"] = seat_agents
    _, seat_errors = opencode_profiles.validate_roles_data(
        valid_roles_data({"alpha": seat_table}, "alpha"),
        "<memory>",
    )
    expect(
        any(
            f"must start with '{provider}/'" in error and f"agents.{seat}" in error
            for error in seat_errors
        ),
        f"seat prefix error must mention {seat}: {seat_errors}",
    )

    primary_table = dict(base)
    primary_table["primary_model"] = f"{wrong_prefix}/bad"
    _, primary_errors = opencode_profiles.validate_roles_data(
        valid_roles_data({"alpha": primary_table}, "alpha"),
        "<memory>",
    )
    expect(
        any("primary_model" in error and "must start with" in error for error in primary_errors),
        f"primary prefix error missing: {primary_errors}",
    )

    fallback_table = dict(base)
    fallback_table["fallbacks"] = [{"from": f"{provider}/alpha/ok", "to": f"{wrong_prefix}/bad"}]
    _, fallback_errors = opencode_profiles.validate_roles_data(
        valid_roles_data({"alpha": fallback_table}, "alpha"),
        "<memory>",
    )
    expect(
        any("fallbacks[0].to" in error and "must start with" in error for error in fallback_errors),
        f"fallback prefix error missing: {fallback_errors}",
    )


@settings(max_examples=50, derandomize=True, deadline=None, database=None)
@given(provider=PROVIDER, seat=st.sampled_from(opencode_profiles.SHARED_SEATS))
def test_shared_provider_prefix_rejected(provider: str, seat: str) -> None:
    """Shared seats carrying a profile provider prefix are always rejected."""
    shared = {
        name: f"local-bedrock/{name.removeprefix('bedrock-') if name != 'bedrock' else 'sonnet'}"
        for name in opencode_profiles.SHARED_SEATS
    }
    shared[seat] = f"{provider}/leaked"
    data = valid_roles_data(
        {"alpha": valid_profile_table(provider, "alpha")},
        "alpha",
        shared_agents=shared,
    )
    roles, errors = opencode_profiles.validate_roles_data(data, "<memory>")
    expect(roles is None, "shared seat with provider prefix must be rejected")
    expect(
        any(
            f"shared agents.{seat}" in error and "must not use profile provider prefix" in error
            for error in errors
        ),
        f"shared prefix error must name {seat}: {errors}",
    )


@settings(max_examples=100, derandomize=True, deadline=None, database=None)
@given(edges=st.lists(st.tuples(PROFILE_NAME, PROFILE_NAME), min_size=1, max_size=8))
def test_fallback_cycle_detection_matches_oracle(
    edges: list[tuple[str, str]],
) -> None:
    """Fallback cycle detection matches an independent oracle and errors."""
    fallbacks = tuple(
        opencode_profiles.Fallback(from_model=source, to_model=target) for source, target in edges
    )
    expect(
        opencode_profiles.fallback_graph_has_cycle(fallbacks) == oracle_has_cycle(edges),
        f"cycle detector disagrees with oracle on edges={edges}",
    )
    prefixed = [{"from": f"p/{source}", "to": f"p/{target}"} for source, target in edges]
    data = valid_roles_data(
        {"alpha": valid_profile_table("p", "alpha", fallbacks=prefixed)},
        "alpha",
    )
    roles, errors = opencode_profiles.validate_roles_data(data, "<memory>")
    has_cycle = oracle_has_cycle(edges)
    if has_cycle:
        expect(roles is None, f"cyclic fallbacks must be rejected: {edges}")
        expect(
            any("fallback chain contains a cycle" in error for error in errors),
            f"cycle error missing for edges={edges}: {errors}",
        )
    else:
        expect(not errors and roles is not None, f"acyclic fallbacks must pass: {errors}")


@settings(max_examples=60, derandomize=True, deadline=None, database=None)
@given(
    selector_present=st.booleans(),
    selector_content=st.one_of(
        st.sampled_from(["alpha", "beta", "alpha\n", " beta \n", ""]),
        st.text(max_size=8),
    ),
    override=st.one_of(st.none(), st.text(max_size=8)),
)
def test_resolve_profile_precedence_and_errors(
    selector_present: bool,
    selector_content: str,
    override: str | None,
) -> None:
    """Flag > selector > default precedence and selector errors hold."""
    valid = ("alpha", "beta")
    data = valid_roles_data(
        {
            "alpha": valid_profile_table("p", "alpha"),
            "beta": valid_profile_table("p", "beta"),
        },
        "alpha",
    )
    roles = require_roles(data)
    with tempfile.TemporaryDirectory() as tmp:
        config_dir = Path(tmp)
        if selector_present:
            (config_dir / "profile.local").write_text(selector_content, encoding="utf-8")
        name, source, errors = opencode_profiles.resolve_profile(roles, config_dir, override)
    if override is not None:
        if override in valid:
            expect(
                (name, source, errors) == (override, "flag", []),
                f"flag override must win: {(name, source, errors)}",
            )
        else:
            expect(name is None and source is None, "unknown --profile must fail")
            expect(
                any(
                    f"unknown --profile {override!r}" in error
                    and all(profile in error for profile in valid)
                    for error in errors
                ),
                f"unknown --profile error malformed: {errors}",
            )
        return
    if not selector_present:
        expect(
            (name, source, errors) == ("alpha", "default", []),
            f"default resolution wrong: {(name, source, errors)}",
        )
        return
    selected = selector_content.strip()
    if selected in valid:
        expect(
            (name, source, errors) == (selected, "selector", []),
            f"selector resolution wrong: {(name, source, errors)}",
        )
    else:
        expect(name is None and source is None, "unknown selector must fail")
        expect(
            any(
                f"unknown OpenCode profile {selected!r} in selector" in error
                and "just opencode-switch reset" in error
                and all(profile in error for profile in valid)
                for error in errors
            ),
            f"unknown selector error malformed: {errors}",
        )


@settings(max_examples=50, derandomize=True, deadline=None, database=None)
@given(
    names=st.lists(PROFILE_NAME, unique=True, min_size=1, max_size=3),
    provider=PROVIDER,
)
def test_render_check_stability_on_generated_profiles(
    names: list[str],
    provider: str,
) -> None:
    """Generated valid profile sets render deterministically and --check stable."""
    lines = [
        f'default_profile = "{names[0]}"',
        "",
        "[agents]",
    ]
    for seat in opencode_profiles.SHARED_SEATS:
        suffix = seat.removeprefix("bedrock-") if seat != "bedrock" else "sonnet"
        lines.append(f'{seat} = "local-bedrock/{suffix}"')
    lines += [
        "",
        "[validation]",
        'expected_schema = "https://opencode.ai/config.json"',
        'system_agents = ["build", "plan"]',
        'caveman_markers = ["caveman", "max 3 sentences"]',
        "",
    ]
    for name in names:
        lines += [
            f"[profiles.{name}]",
            f'provider = "{provider}"',
            f'primary_model = "{provider}/{name}/primary"',
            "",
            f"[profiles.{name}.agents]",
        ]
        for seat in opencode_profiles.PROFILE_SEATS:
            lines.append(f'{seat} = "{provider}/{name}/{seat}"')
        lines += [
            "",
            f"[[profiles.{name}.fallbacks]]",
            f'from = "{provider}/{name}/{opencode_profiles.PROFILE_SEATS[0]}"',
            f'to = "{provider}/{name}/{opencode_profiles.PROFILE_SEATS[1]}"',
            "",
        ]
    template_lines = [
        "{",
        '  "model": "__PRIMARY_MODEL__",',
        '  "agents": {',
    ]
    seats = [*opencode_profiles.SHARED_SEATS, *opencode_profiles.PROFILE_SEATS]
    for index, seat in enumerate(seats):
        token = "__AGENT_" + re.sub(r"[^A-Za-z0-9]", "_", seat).upper() + "_MODEL__"
        comma = "," if index < len(seats) - 1 else ""
        template_lines.append(f'    "{seat}": {{"model": "{token}"}}{comma}')
    template_lines += [
        "  },",
        '  "fallbacks": [',
        "  // __FALLBACKS__",
        "  ]",
        "}",
        "",
    ]
    with tempfile.TemporaryDirectory() as tmp:
        config_dir = Path(tmp)
        (config_dir / "roles.toml").write_text("\n".join(lines), encoding="utf-8")
        (config_dir / "opencode.template.jsonc").write_text(
            "\n".join(template_lines),
            encoding="utf-8",
        )
        updates, errors = RENDER.render_all(config_dir)
        expect(not errors and len(updates) == 1, f"render_all failed: {errors}")
        path, generated = updates[0]
        path.write_text(generated, encoding="utf-8")
        again, again_errors = RENDER.render_all(config_dir)
        expect(not again_errors, f"second render_all failed: {again_errors}")
        expect(again == updates, "render --check input must be byte-stable")
        expect(
            json.dumps(f"{provider}/{names[0]}/primary") in generated,
            "rendered config must contain the default primary model",
        )
        expect("__" not in generated, "rendered config must have no placeholders")


@settings(max_examples=50, derandomize=True, deadline=None, database=None)
@given(
    case=st.tuples(
        MODEL,
        st.from_regex(r"[A-Za-z0-9._/-]{1,30}", fullmatch=True),
        st.booleans(),
        st.booleans(),
        st.sampled_from(["\n", "\r\n"]),
        st.from_regex(r"[A-Za-z0-9 ._-]{0,30}", fullmatch=True),
    )
)
def test_render_agent_text_idempotent(
    case: tuple[str, str, bool, bool, str, str],
) -> None:
    """Agent frontmatter rendering is idempotent and preserves newlines."""
    model, old_model, has_mode, has_model, newline, description = case
    lines = ["---", f"description: {description}"]
    if has_mode:
        lines.append("mode: subagent")
    if has_model:
        lines.append(f"model: {old_model}")
    lines += ["---", "body", ""]
    text = newline.join(lines)
    rendered, error = RENDER.render_agent_text(text, "agent.md", model)
    expect(error is None and rendered is not None, f"render failed: {error}")
    if rendered is None:
        return
    expect(
        f"model: {model}{newline}" in rendered,
        "rendered agent must contain the new model line",
    )
    expect(
        sum(1 for line in rendered.splitlines() if line.startswith("model:")) == 1,
        "rendered agent must have exactly one model line",
    )
    second, second_error = RENDER.render_agent_text(rendered, "agent.md", model)
    expect(second_error is None, f"second render failed: {second_error}")
    expect(second == rendered, "agent rendering must be idempotent")


@settings(max_examples=100, derandomize=True, deadline=None, database=None)
@given(
    before=st.dictionaries(
        st.sampled_from([*opencode_profiles.SHARED_SEATS, *opencode_profiles.PROFILE_SEATS]),
        st.text(max_size=12),
        max_size=6,
    ),
    after=st.dictionaries(
        st.sampled_from([*opencode_profiles.SHARED_SEATS, *opencode_profiles.PROFILE_SEATS]),
        st.text(max_size=12),
        max_size=6,
    ),
)
def test_seat_change_symmetry(
    before: dict[str, str],
    after: dict[str, str],
) -> None:
    """seat_changes is symmetric and reports exactly changed seats."""
    changes = SWITCH.seat_changes(before, after)
    reverse = SWITCH.seat_changes(after, before)
    expect(
        reverse == [(seat, new, old) for seat, old, new in changes],
        f"seat_changes must be symmetric: {changes} vs {reverse}",
    )
    expect(
        [seat for seat, _old, _new in changes] == sorted(seat for seat, _old, _new in changes),
        "seat_changes must be sorted by seat",
    )
    for seat, old, new in changes:
        expect(old != new, f"unchanged seat {seat} must not be reported")


@settings(max_examples=60, derandomize=True, deadline=None, database=None)
@given(
    names=st.lists(PROFILE_NAME, unique=True, min_size=1, max_size=4),
    provider=PROVIDER,
    seat=st.sampled_from(opencode_profiles.PROFILE_SEATS),
    new_model=MODEL,
)
def test_merged_agents_invariants_and_profile_seat_change(
    names: list[str],
    provider: str,
    seat: str,
    new_model: str,
) -> None:
    """Merged agents equal shared union profile and reflect seat changes."""
    profiles = {name: valid_profile_table(provider, name) for name in names}
    roles = require_roles(valid_roles_data(profiles, names[0]))
    for name in names:
        merged = opencode_profiles.merged_agents(roles, name)
        profile = roles.profiles[name]
        expect(
            set(merged)
            == set(opencode_profiles.SHARED_SEATS) | set(opencode_profiles.PROFILE_SEATS),
            f"merged seats wrong for {name}",
        )
        expect(
            all(merged[shared] == roles.shared_agents[shared] for shared in roles.shared_agents),
            "merged agents must preserve shared seats",
        )
        expect(
            all(merged[profile_seat] == model for profile_seat, model in profile.agents.items()),
            "merged agents must carry profile seats",
        )

    new_pin = f"{provider}/{new_model}"
    changed_table = dict(profiles[names[0]])
    changed_agents = dict(cast("dict[str, str]", changed_table["agents"]))
    changed_agents[seat] = new_pin
    changed_table["agents"] = changed_agents
    changed_profiles = dict(profiles)
    changed_profiles[names[0]] = changed_table
    changed_roles = require_roles(valid_roles_data(changed_profiles, names[0]))
    before = opencode_profiles.merged_agents(roles, names[0])
    after = opencode_profiles.merged_agents(changed_roles, names[0])
    expect(after[seat] == new_pin, "merged seat must reflect the new profile pin")
    expect(
        all(after[key] == value for key, value in before.items() if key != seat),
        "changing one profile seat must leave other seats unchanged",
    )


@settings(max_examples=100, derandomize=True, deadline=None, database=None)
@given(value=ARBITRARY_OBJECT, label=st.text(max_size=10))
def test_validator_helpers_total_on_arbitrary_objects(
    value: object,
    label: str,
) -> None:
    """Validator helpers accept arbitrary untrusted values without raising."""
    errors: list[str] = []
    VALIDATOR.validate_model_shape(label, value, errors)
    normalized = VALIDATOR.normalize_fallbacks(value)
    expect(
        normalized is None
        or all(isinstance(item, opencode_profiles.Fallback) for item in normalized),
        "normalize_fallbacks must return Fallback entries or None",
    )


TESTS = [
    ("validation total on arbitrary objects", test_validation_total_on_arbitrary_objects),
    ("validation total on generated seat/provider maps", test_validation_total_on_generated_maps),
    ("seat set mismatch rejected", test_seat_set_mismatch_rejected),
    ("wrong provider prefix rejected", test_wrong_provider_prefix_always_rejected),
    ("shared provider prefix rejected", test_shared_provider_prefix_rejected),
    ("fallback cycle detection matches oracle", test_fallback_cycle_detection_matches_oracle),
    ("resolve_profile precedence and errors", test_resolve_profile_precedence_and_errors),
    (
        "render --check stability on generated profiles",
        test_render_check_stability_on_generated_profiles,
    ),
    ("render agent text idempotence", test_render_agent_text_idempotent),
    ("seat change symmetry", test_seat_change_symmetry),
    (
        "merged agents invariants and seat change",
        test_merged_agents_invariants_and_profile_seat_change,
    ),
    (
        "validator helpers total on arbitrary objects",
        test_validator_helpers_total_on_arbitrary_objects,
    ),
]


def main() -> int:
    """Run all property tests and print a summary."""
    passed = 0
    failed = 0
    for name, test in TESTS:
        try:
            test()
        except (TestFailureError, AssertionError, HypothesisException) as exc:
            failed += 1
            print(f"FAIL {name}: {exc}", file=sys.stderr)
        else:
            passed += 1
            print(f"PASS {name}")
    print(f"{passed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
