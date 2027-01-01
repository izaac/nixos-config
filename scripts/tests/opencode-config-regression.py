#!/usr/bin/env python3
"""Regression tests for the OpenCode renderer, validator, and profile switcher.

Each test runs against a temporary copy of scripts/ and
home/ai-agents/opencode/ so the tracked files are never touched.
"""

from __future__ import annotations

import re
import shutil
import stat
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path
from typing import cast

REPO_ROOT = Path(__file__).resolve().parents[2]
CONFIG_SRC = REPO_ROOT / "home/ai-agents/opencode"
RENDERER_SRC = REPO_ROOT / "scripts/render-opencode-config.py"
VALIDATOR_SRC = REPO_ROOT / "scripts/validate-opencode-config.py"
PROFILES_SRC = REPO_ROOT / "scripts/opencode_profiles.py"
SWITCH_SRC = REPO_ROOT / "scripts/switch-opencode-profile.py"
PROFILES = ("token-pass", "vercel", "opencode-go")


class TestFailureError(Exception):
    """Raised when a regression assertion fails."""


def expect(condition: bool, message: str) -> None:
    """Fail the current test when condition is false."""
    if not condition:
        raise TestFailureError(message)


def _dict(value: object, label: str) -> dict[object, object]:
    expect(isinstance(value, dict), f"{label} must be a table")
    return cast("dict[object, object]", value)


def _str(value: object, label: str) -> str:
    expect(isinstance(value, str), f"{label} must be a string")
    return cast("str", value)


def _list(value: object, label: str) -> list[object]:
    expect(isinstance(value, list), f"{label} must be a list")
    return cast("list[object]", value)


def _str_map(value: object, label: str) -> dict[str, str]:
    table = _dict(value, label)
    result: dict[str, str] = {}
    for key, item in table.items():
        expect(isinstance(key, str), f"{label} keys must be strings")
        result[cast("str", key)] = _str(item, f"{label}.{key}")
    return result


def _fallbacks(value: object, label: str) -> list[dict[str, str]]:
    items = _list(value, label)
    result: list[dict[str, str]] = []
    for index, item in enumerate(items):
        entry = _dict(item, f"{label}[{index}]")
        result.append(
            {
                "from": _str(entry.get("from"), f"{label}[{index}].from"),
                "to": _str(entry.get("to"), f"{label}[{index}].to"),
            }
        )
    return result


def make_fixture(root: Path) -> Path:
    """Create a writable temporary copy of scripts and OpenCode config."""
    (root / "scripts").mkdir(parents=True)
    for src in (RENDERER_SRC, VALIDATOR_SRC, PROFILES_SRC, SWITCH_SRC):
        shutil.copyfile(src, root / "scripts" / src.name)
    shutil.copytree(
        CONFIG_SRC,
        root / "home/ai-agents/opencode",
        copy_function=shutil.copyfile,
    )
    # Never inherit a local selector from the working tree.
    selector = root / "home/ai-agents/opencode/profile.local"
    if selector.exists():
        selector.unlink()
    # Nix store copies are read-only; the fixture must be writable for
    # mutation tests and for creating extra agent markdown files.
    for path in [root, *root.rglob("*")]:
        if not path.is_symlink():
            path.chmod(path.stat().st_mode | stat.S_IWUSR)
    return root


def config_dir(fixture: Path) -> Path:
    """Return the fixture OpenCode config directory."""
    return fixture / "home/ai-agents/opencode"


def selector_path(fixture: Path) -> Path:
    """Return the fixture selector path."""
    return config_dir(fixture) / "profile.local"


def run_script(fixture: Path, name: str, *args: object) -> subprocess.CompletedProcess[str]:
    """Run a fixture script with fixed argv and no shell."""
    return subprocess.run(
        [sys.executable, str(fixture / "scripts" / name), *map(str, args)],
        cwd=str(fixture),
        capture_output=True,
        text=True,
        check=False,
    )


def render(fixture: Path, *args: object) -> subprocess.CompletedProcess[str]:
    """Run the fixture renderer."""
    return run_script(fixture, "render-opencode-config.py", *args)


def validate(fixture: Path, *args: object) -> subprocess.CompletedProcess[str]:
    """Run the fixture validator against the fixture config."""
    cfg = config_dir(fixture)
    return run_script(
        fixture,
        "validate-opencode-config.py",
        *args,
        cfg / "opencode.jsonc",
        cfg,
    )


def switch(fixture: Path, *args: object) -> subprocess.CompletedProcess[str]:
    """Run the fixture profile switcher."""
    return run_script(fixture, "switch-opencode-profile.py", *args)


def load_roles(fixture: Path) -> dict[object, object]:
    """Parse the fixture roles.toml as an object-keyed table."""
    return _dict(
        tomllib.loads((config_dir(fixture) / "roles.toml").read_text(encoding="utf-8")),
        "roles.toml",
    )


def default_profile(fixture: Path) -> str:
    """Return the fixture default_profile value."""
    return _str(load_roles(fixture).get("default_profile"), "default_profile")


def _profile_table(fixture: Path, profile: str) -> dict[object, object]:
    profiles = _dict(load_roles(fixture).get("profiles"), "profiles")
    return _dict(profiles.get(profile), f"profiles.{profile}")


def active_agents(fixture: Path, profile: str | None = None) -> dict[str, str]:
    """Return merged shared and profile seats for a fixture profile."""
    name = profile if profile is not None else default_profile(fixture)
    roles = load_roles(fixture)
    agents = _str_map(roles.get("agents"), "agents")
    agents.update(_str_map(_profile_table(fixture, name).get("agents"), f"profiles.{name}.agents"))
    return agents


def active_fallbacks(fixture: Path, profile: str | None = None) -> list[dict[str, str]]:
    """Return fallback entries for a fixture profile."""
    name = profile if profile is not None else default_profile(fixture)
    return _fallbacks(
        _profile_table(fixture, name).get("fallbacks"),
        f"profiles.{name}.fallbacks",
    )


def active_primary(fixture: Path, profile: str | None = None) -> str:
    """Return the primary model pin for a fixture profile."""
    name = profile if profile is not None else default_profile(fixture)
    return _str(
        _profile_table(fixture, name).get("primary_model"),
        f"profiles.{name}.primary_model",
    )


def read_text(path: Path) -> str:
    """Read a UTF-8 text file."""
    return path.read_text(encoding="utf-8")


def write_text(path: Path, text: str) -> None:
    """Write a UTF-8 text file."""
    path.write_text(text, encoding="utf-8")


def replace_once(path: Path, old: str, new: str) -> None:
    """Replace exactly the first occurrence of old in path."""
    text = read_text(path)
    expect(old in text, f"fixture text not found in {path.name}: {old!r}")
    write_text(path, text.replace(old, new, 1))


def replace_in_section(path: Path, section_header: str, old: str, new: str) -> None:
    """Replace old inside the named TOML section."""
    text = read_text(path)
    start = text.index(section_header)
    end = text.find("\n[", start + len(section_header))
    if end == -1:
        end = len(text)
    section = text[start:end]
    expect(
        old in section,
        f"fixture text not found in section {section_header!r}: {old!r}",
    )
    updated = section.replace(old, new, 1)
    write_text(path, text[:start] + updated + text[end:])


def replace_profile_agent(fixture: Path, profile: str, seat: str, replacement: str) -> None:
    """Replace one profile seat pin in the fixture roles.toml."""
    roles_path = config_dir(fixture) / "roles.toml"
    old_model = _str_map(
        _profile_table(fixture, profile).get("agents"),
        f"profiles.{profile}.agents",
    )[seat]
    replace_in_section(
        roles_path,
        f"[profiles.{profile}.agents]",
        f'{seat} = "{old_model}"',
        f'{seat} = "{replacement}"',
    )


def output_of(result: subprocess.CompletedProcess[str]) -> str:
    """Format a completed process for assertion messages."""
    return f"stdout={result.stdout!r} stderr={result.stderr!r}"


def test_baseline_renderer_check() -> None:
    """Baseline renderer --check and validator pass on the fixture."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        result = render(fixture, "--check")
        expect(result.returncode == 0, "--check should pass: " + output_of(result))
        valid = validate(fixture)
        expect(valid.returncode == 0, "baseline validation should pass: " + output_of(valid))


def test_all_profiles_render_and_validate() -> None:
    """Every profile renders, checks, and validates with its own primary."""
    for profile in PROFILES:
        with tempfile.TemporaryDirectory() as tmp:
            fixture = make_fixture(Path(tmp))
            result = render(fixture, "--profile", profile)
            expect(
                result.returncode == 0,
                f"render --profile {profile} should pass: " + output_of(result),
            )
            check = render(fixture, "--check", "--profile", profile)
            expect(
                check.returncode == 0,
                f"--check --profile {profile} should pass: " + output_of(check),
            )
            valid = validate(fixture, "--profile", profile)
            expect(
                valid.returncode == 0,
                f"validate --profile {profile} should pass: " + output_of(valid),
            )
            expect(
                f'"model": "{active_primary(fixture, profile)}"'
                in read_text(config_dir(fixture) / "opencode.jsonc"),
                f"rendered config missing primary model for {profile}",
            )


def test_stale_roles_model_fails() -> None:
    """A stale roles.toml model fails renderer --check."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        profile = default_profile(fixture)
        old = active_agents(fixture, profile)["general"]
        replace_profile_agent(fixture, profile, "general", f"{old}-stale")
        result = render(fixture, "--check")
        expect(result.returncode != 0, "stale roles.toml model should fail --check")


def test_stale_generated_config_model_fails() -> None:
    """A stale generated opencode.jsonc model fails renderer --check."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        old = active_agents(fixture)["reviewer"]
        replace_once(
            config_dir(fixture) / "opencode.jsonc",
            f'"model": "{old}"',
            f'"model": "{old}-stale"',
        )
        result = render(fixture, "--check")
        expect(
            result.returncode != 0,
            "stale generated opencode.jsonc model should fail --check",
        )


def test_stale_agent_markdown_model_fails() -> None:
    """A stale agent markdown model line fails renderer --check."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        old = active_agents(fixture)["reviewer"]
        replace_once(
            config_dir(fixture) / "agents/reviewer.md",
            f"model: {old}",
            f"model: {old}-stale",
        )
        result = render(fixture, "--check")
        expect(
            result.returncode != 0,
            "stale agent markdown model should fail --check",
        )


def test_unknown_agent_markdown_fails() -> None:
    """An agent markdown file with an unknown ID fails renderer --check."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        write_text(
            config_dir(fixture) / "agents/ghost.md",
            "---\ndescription: stray agent\nmode: subagent\nmodel: opencode-go/minimax-m3\n---\n",
        )
        result = render(fixture, "--check")
        expect(result.returncode != 0, "unknown agent markdown should fail --check")
        expect(
            "ghost" in result.stderr and "not defined" in result.stderr,
            "unknown agent error should name the stray agent: " + output_of(result),
        )


def test_missing_model_inserted_then_check_passes() -> None:
    """A missing model line is inserted by render and then passes --check."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        model = active_agents(fixture)["reviewer"]
        agent_path = config_dir(fixture) / "agents/reviewer.md"
        replace_once(agent_path, f"model: {model}\n", "")
        before = render(fixture, "--check")
        expect(before.returncode != 0, "missing model line should fail --check")
        render_result = render(fixture)
        expect(
            render_result.returncode == 0,
            "render should insert missing model line: " + output_of(render_result),
        )
        expect(
            re.search(
                rf"^model: {re.escape(model)}$",
                read_text(agent_path),
                re.MULTILINE,
            )
            is not None,
            "inserted model line not found in agent frontmatter",
        )
        after = render(fixture, "--check")
        expect(after.returncode == 0, "--check should pass after insert: " + output_of(after))


def test_profile_seat_mismatch_errors() -> None:
    """Missing and extra profile seats both fail with named errors."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        profile = default_profile(fixture)
        roles_path = config_dir(fixture) / "roles.toml"
        old = active_agents(fixture, profile)["reader"]
        replace_in_section(
            roles_path,
            f"[profiles.{profile}.agents]",
            f'reader = "{old}"\n',
            "",
        )
        result = render(fixture, "--check")
        expect(result.returncode != 0, "missing profile seat should fail")
        expect(
            "reader" in result.stderr and "missing seat" in result.stderr,
            "missing seat error should name reader: " + output_of(result),
        )
        with tempfile.TemporaryDirectory() as tmp2:
            fixture2 = make_fixture(Path(tmp2))
            roles_path2 = config_dir(fixture2) / "roles.toml"
            replace_in_section(
                roles_path2,
                f"[profiles.{profile}.agents]",
                f'reader = "{old}"',
                f'reader = "{old}"\nextra-seat = "{old}"',
            )
            extra = validate(fixture2)
            expect(extra.returncode != 0, "extra profile seat should fail validation")
            expect(
                "extra-seat" in extra.stderr and "unexpected seat" in extra.stderr,
                "extra seat error should name extra-seat: " + output_of(extra),
            )


def test_wrong_provider_prefix_errors() -> None:
    """Wrong provider prefixes fail for both pins and fallbacks."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        profile = default_profile(fixture)
        replace_profile_agent(fixture, profile, "explore", "opencode-go/deepseek-v4.1-flash")
        result = render(fixture, "--check")
        expect(result.returncode != 0, "wrong provider prefix pin should fail")
        expect(
            "must start with 'vercel/'" in result.stderr,
            "error should require the vercel/ prefix: " + output_of(result),
        )
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        profile = default_profile(fixture)
        roles_path = config_dir(fixture) / "roles.toml"
        old_fallbacks = active_fallbacks(fixture, profile)
        old_to = old_fallbacks[0]["to"]
        replace_in_section(
            roles_path,
            f"[[profiles.{profile}.fallbacks]]",
            f'to = "{old_to}"',
            'to = "opencode-go/glm-5.3-flash"',
        )
        result = validate(fixture)
        expect(result.returncode != 0, "wrong provider prefix fallback should fail")
        expect(
            "fallbacks" in result.stderr and "must start with 'vercel/'" in result.stderr,
            "error should mention fallback prefix: " + output_of(result),
        )


def test_shared_seat_provider_prefix_errors() -> None:
    """A shared seat carrying a profile provider prefix fails."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        replace_once(
            config_dir(fixture) / "roles.toml",
            'bedrock = "local-bedrock/claude-sonnet"',
            'bedrock = "vercel/claude-sonnet"',
        )
        result = render(fixture, "--check")
        expect(result.returncode != 0, "shared seat with provider prefix should fail")
        expect(
            "shared agents.bedrock" in result.stderr
            and "must not use profile provider prefix" in result.stderr,
            "error should reject shared provider prefix: " + output_of(result),
        )


def test_selector_honored_by_render_and_validator() -> None:
    """Renderer and validator follow the selector file over default_profile."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        write_text(selector_path(fixture), "vercel\n")
        check = render(fixture, "--check")
        expect(
            check.returncode != 0,
            "render --check should fail when selector differs from rendered config",
        )
        valid = validate(fixture)
        expect(
            valid.returncode != 0,
            "validator should honor selector and reject default rendered config",
        )
        rendered = render(fixture)
        expect(rendered.returncode == 0, "render should follow selector: " + output_of(rendered))
        check = render(fixture, "--check")
        expect(
            check.returncode == 0, "render --check should pass for selector: " + output_of(check)
        )
        valid = validate(fixture)
        expect(valid.returncode == 0, "validator should pass for selector: " + output_of(valid))
        expect(
            f'"model": "{active_primary(fixture, "vercel")}"'
            in read_text(config_dir(fixture) / "opencode.jsonc"),
            "selector render should use vercel primary model",
        )


def test_unknown_selector_lists_profiles_and_reset_hint() -> None:
    """Unknown selector contents fail and list valid profiles plus reset hint."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        write_text(selector_path(fixture), "bogus\n")
        result = render(fixture, "--check")
        expect(result.returncode != 0, "unknown selector should fail render")
        expect(
            "bogus" in result.stderr
            and all(name in result.stderr for name in PROFILES)
            and "just opencode-switch reset" in result.stderr,
            "unknown selector error should list profiles and reset hint: " + output_of(result),
        )
        valid = validate(fixture)
        expect(valid.returncode != 0, "unknown selector should fail validator")
        expect(
            all(name in valid.stderr for name in PROFILES)
            and "just opencode-switch reset" in valid.stderr,
            "validator selector error should list profiles and reset hint: " + output_of(valid),
        )


def test_profile_flag_overrides_selector() -> None:
    """--profile overrides the selector file for renderer and validator."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        write_text(selector_path(fixture), "opencode-go\n")
        check = render(fixture, "--check", "--profile", "token-pass")
        expect(
            check.returncode == 0,
            "--profile should override selector for render: " + output_of(check),
        )
        valid = validate(fixture, "--profile", "token-pass")
        expect(
            valid.returncode == 0,
            "--profile should override selector for validator: " + output_of(valid),
        )


def test_switch_rejects_unknown_name() -> None:
    """Switching to an unknown profile fails without writing a selector."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        result = switch(fixture, "nope")
        expect(result.returncode != 0, "unknown profile switch should fail")
        expect(
            not selector_path(fixture).exists(),
            "failed switch must not write a selector",
        )
        expect(
            all(name in result.stderr for name in PROFILES),
            "unknown profile error should list valid profiles: " + output_of(result),
        )


def test_switch_profile_and_reset() -> None:
    """Switching writes the selector, renders, validates, and reset restores."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        result = switch(fixture, "vercel")
        expect(result.returncode == 0, "switch vercel should pass: " + output_of(result))
        expect(
            selector_path(fixture).exists() and read_text(selector_path(fixture)) == "vercel\n",
            "switch should write vercel selector",
        )
        expect(
            "restart opencode" in result.stdout and "affects new sessions only" in result.stdout,
            "switch should print restart reminder: " + output_of(result),
        )
        check = switch(fixture, "check")
        expect(check.returncode == 0, "switch check should pass: " + output_of(check))
        valid = validate(fixture)
        expect(valid.returncode == 0, "validator should pass after switch: " + output_of(valid))
        expect(
            f'"model": "{active_primary(fixture, "vercel")}"'
            in read_text(config_dir(fixture) / "opencode.jsonc"),
            "switched config should use vercel primary",
        )

        status = switch(fixture, "status")
        expect(status.returncode == 0, "status should pass: " + output_of(status))
        expect(
            "active profile: vercel" in status.stdout and "source: selector" in status.stdout,
            "status should report vercel from selector: " + output_of(status),
        )

        reset = switch(fixture, "reset")
        expect(reset.returncode == 0, "reset should pass: " + output_of(reset))
        expect(not selector_path(fixture).exists(), "reset should remove selector")
        check = switch(fixture, "check")
        expect(check.returncode == 0, "check after reset should pass: " + output_of(check))
        expect(
            f'"model": "{active_primary(fixture)}"'
            in read_text(config_dir(fixture) / "opencode.jsonc"),
            "reset should render default profile",
        )


def test_switch_failure_rolls_back_selector() -> None:
    """A failed switch removes the selector and restores the default profile."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        scripts = fixture / "scripts"
        real_validator = scripts / "validate-real.py"
        shutil.copyfile(scripts / "validate-opencode-config.py", real_validator)
        write_text(
            scripts / "validate-opencode-config.py",
            "import subprocess, sys\n"
            "from pathlib import Path\n"
            f"selector = Path({str(selector_path(fixture))!r})\n"
            "if selector.exists() and selector.read_text().strip() == 'opencode-go':\n"
            "    print('ERROR: simulated opencode-go validation failure', file=sys.stderr)\n"
            "    sys.exit(1)\n"
            "sys.exit(subprocess.run([sys.executable, "
            f"{str(real_validator)!r}, *sys.argv[1:]]).returncode)\n",
        )
        result = switch(fixture, "opencode-go")
        expect(result.returncode != 0, "broken profile switch should fail")
        expect(
            not selector_path(fixture).exists(),
            "failed switch should remove selector",
        )
        check = switch(fixture, "check")
        expect(
            check.returncode == 0,
            "failed switch should re-render default profile: " + output_of(check),
        )
        expect(
            f'"model": "{active_primary(fixture)}"'
            in read_text(config_dir(fixture) / "opencode.jsonc"),
            "rollback should restore default primary model",
        )


def test_validator_rejects_broken_reviewer_pin() -> None:
    """Validator rejects a broken reviewer model pin."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        old = active_agents(fixture)["reviewer"]
        replace_once(
            config_dir(fixture) / "opencode.jsonc",
            f'"model": "{old}"',
            f'"model": "{old}-broken"',
        )
        result = validate(fixture)
        expect(result.returncode != 0, "broken reviewer pin should fail validation")
        expect("reviewer" in result.stderr, "error should mention reviewer: " + output_of(result))


def test_validator_rejects_broken_arbiter_pin() -> None:
    """Validator rejects a broken arbiter model pin."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        old = active_agents(fixture)["arbiter"]
        replace_once(
            config_dir(fixture) / "opencode.jsonc",
            f'"model": "{old}"',
            f'"model": "{old}-broken"',
        )
        result = validate(fixture)
        expect(result.returncode != 0, "broken arbiter pin should fail validation")
        expect("arbiter" in result.stderr, "error should mention arbiter: " + output_of(result))


def test_validator_rejects_broken_fallback() -> None:
    """Validator rejects a fallback chain entry that drifted from roles.toml."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        old = active_fallbacks(fixture)[0]["to"]
        replace_once(
            config_dir(fixture) / "opencode.jsonc",
            f'"to": "{old}"',
            f'"to": "{old}-broken"',
        )
        result = validate(fixture)
        expect(result.returncode != 0, "broken fallback chain should fail validation")
        expect(
            "fallback" in result.stderr.lower(),
            "error should mention fallback: " + output_of(result),
        )


def strip_table(text: str, header: str) -> str:
    """Remove the named TOML table from text."""
    lines = text.splitlines(keepends=True)
    out: list[str] = []
    found = False
    skipping = False
    for line in lines:
        stripped = line.strip()
        if stripped == header:
            found = True
            skipping = True
            continue
        if skipping and stripped.startswith("["):
            skipping = False
        if not skipping:
            out.append(line)
    expect(found, f"fixture table {header!r} not found")
    return "".join(out)


def test_validator_rejects_missing_validation_table() -> None:
    """Validator rejects roles.toml without a [validation] table."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        roles_path = config_dir(fixture) / "roles.toml"
        write_text(roles_path, strip_table(read_text(roles_path), "[validation]"))
        result = validate(fixture)
        expect(result.returncode != 0, "missing [validation] should fail validation")
        expect(
            "validation" in result.stderr,
            "error should mention validation: " + output_of(result),
        )


def test_validator_rejects_malformed_validation_table() -> None:
    """Validator rejects a malformed validation.system_agents value."""
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        roles_path = config_dir(fixture) / "roles.toml"
        replace_once(
            roles_path,
            'system_agents = ["build", "plan"]',
            'system_agents = "build"',
        )
        result = validate(fixture)
        expect(result.returncode != 0, "malformed [validation] should fail validation")
        expect(
            "system_agents" in result.stderr,
            "error should mention system_agents: " + output_of(result),
        )


TESTS = [
    ("baseline renderer --check and validator pass", test_baseline_renderer_check),
    ("all profiles render and validate", test_all_profiles_render_and_validate),
    ("stale roles.toml model fails --check", test_stale_roles_model_fails),
    ("stale generated opencode.jsonc model fails --check", test_stale_generated_config_model_fails),
    ("stale agent markdown model fails --check", test_stale_agent_markdown_model_fails),
    ("unknown agent markdown fails --check", test_unknown_agent_markdown_fails),
    (
        "missing model line inserted by render then passes",
        test_missing_model_inserted_then_check_passes,
    ),
    ("profile seat mismatch fails", test_profile_seat_mismatch_errors),
    ("wrong provider prefix in pin and fallback fails", test_wrong_provider_prefix_errors),
    ("shared seat with provider prefix fails", test_shared_seat_provider_prefix_errors),
    (
        "selector honored by render --check and validator",
        test_selector_honored_by_render_and_validator,
    ),
    (
        "unknown selector lists profiles and reset hint",
        test_unknown_selector_lists_profiles_and_reset_hint,
    ),
    ("--profile overrides selector", test_profile_flag_overrides_selector),
    ("switch rejects unknown profile name", test_switch_rejects_unknown_name),
    ("switch profile, status, check, reset", test_switch_profile_and_reset),
    (
        "switch failure removes selector and restores default",
        test_switch_failure_rolls_back_selector,
    ),
    ("validator rejects broken reviewer pin", test_validator_rejects_broken_reviewer_pin),
    ("validator rejects broken arbiter pin", test_validator_rejects_broken_arbiter_pin),
    ("validator rejects broken fallback", test_validator_rejects_broken_fallback),
    ("validator rejects missing [validation]", test_validator_rejects_missing_validation_table),
    ("validator rejects malformed [validation]", test_validator_rejects_malformed_validation_table),
]


def main() -> int:
    """Run all regression tests and print a summary."""
    passed = 0
    failed = 0
    for name, test in TESTS:
        try:
            test()
        except TestFailureError as exc:
            failed += 1
            print(f"FAIL {name}: {exc}", file=sys.stderr)
        else:
            passed += 1
            print(f"PASS {name}")
    print(f"{passed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
