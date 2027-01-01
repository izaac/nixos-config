#!/usr/bin/env python3
"""Regression tests for the data-driven OpenCode renderer, validator, and
profile switcher.

Each test runs against a temporary copy of scripts/ and
home/ai-agents/opencode/ so the tracked files are never touched.
"""

import re
import shutil
import stat
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
CONFIG_SRC = REPO_ROOT / "home/ai-agents/opencode"
RENDERER_SRC = REPO_ROOT / "scripts/render-opencode-config.py"
VALIDATOR_SRC = REPO_ROOT / "scripts/validate-opencode-config.py"
PROFILES_SRC = REPO_ROOT / "scripts/opencode_profiles.py"
SWITCH_SRC = REPO_ROOT / "scripts/switch-opencode-profile.py"
PROFILES = ("token-pass", "vercel", "opencode-go")


class TestFailure(Exception):
    pass


def expect(condition, message):
    if not condition:
        raise TestFailure(message)


def make_fixture(root):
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


def config_dir(fixture):
    return fixture / "home/ai-agents/opencode"


def selector_path(fixture):
    return config_dir(fixture) / "profile.local"


def run_script(fixture, name, *args):
    return subprocess.run(
        [sys.executable, str(fixture / "scripts" / name), *map(str, args)],
        cwd=str(fixture),
        capture_output=True,
        text=True,
        check=False,
    )


def render(fixture, *args):
    return run_script(fixture, "render-opencode-config.py", *args)


def validate(fixture, *args):
    cfg = config_dir(fixture)
    return run_script(
        fixture,
        "validate-opencode-config.py",
        *args,
        cfg / "opencode.jsonc",
        cfg,
    )


def switch(fixture, *args):
    return run_script(fixture, "switch-opencode-profile.py", *args)


def load_roles(fixture):
    return tomllib.loads((config_dir(fixture) / "roles.toml").read_text(encoding="utf-8"))


def default_profile(fixture):
    return load_roles(fixture)["default_profile"]


def active_agents(fixture, profile=None):
    roles = load_roles(fixture)
    name = profile or roles["default_profile"]
    agents = dict(roles["agents"])
    agents.update(roles["profiles"][name]["agents"])
    return agents


def active_fallbacks(fixture, profile=None):
    roles = load_roles(fixture)
    name = profile or roles["default_profile"]
    return roles["profiles"][name]["fallbacks"]


def active_primary(fixture, profile=None):
    roles = load_roles(fixture)
    name = profile or roles["default_profile"]
    return roles["profiles"][name]["primary_model"]


def read_text(path):
    return path.read_text(encoding="utf-8")


def write_text(path, text):
    path.write_text(text, encoding="utf-8")


def replace_once(path, old, new):
    text = read_text(path)
    expect(old in text, f"fixture text not found in {path.name}: {old!r}")
    write_text(path, text.replace(old, new, 1))


def replace_in_section(path, section_header, old, new):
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


def replace_profile_agent(fixture, profile, seat, replacement):
    roles_path = config_dir(fixture) / "roles.toml"
    old_model = load_roles(fixture)["profiles"][profile]["agents"][seat]
    replace_in_section(
        roles_path,
        f"[profiles.{profile}.agents]",
        f'{seat} = "{old_model}"',
        f'{seat} = "{replacement}"',
    )


def output_of(result):
    return f"stdout={result.stdout!r} stderr={result.stderr!r}"


def test_baseline_renderer_check():
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        result = render(fixture, "--check")
        expect(result.returncode == 0, "--check should pass: " + output_of(result))
        valid = validate(fixture)
        expect(valid.returncode == 0, "baseline validation should pass: " + output_of(valid))


def test_all_profiles_render_and_validate():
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
                f'"model": "{active_primary(fixture, profile)}"' in read_text(
                    config_dir(fixture) / "opencode.jsonc"
                ),
                f"rendered config missing primary model for {profile}",
            )


def test_stale_roles_model_fails():
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        profile = default_profile(fixture)
        old = active_agents(fixture, profile)["general"]
        replace_profile_agent(fixture, profile, "general", f"{old}-stale")
        result = render(fixture, "--check")
        expect(result.returncode != 0, "stale roles.toml model should fail --check")


def test_stale_generated_config_model_fails():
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


def test_stale_agent_markdown_model_fails():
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


def test_unknown_agent_markdown_fails():
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        write_text(
            config_dir(fixture) / "agents/ghost.md",
            "---\ndescription: stray agent\nmode: subagent\n"
            "model: opencode-go/minimax-m3\n---\n",
        )
        result = render(fixture, "--check")
        expect(result.returncode != 0, "unknown agent markdown should fail --check")
        expect(
            "ghost" in result.stderr and "not defined" in result.stderr,
            "unknown agent error should name the stray agent: " + output_of(result),
        )


def test_missing_model_inserted_then_check_passes():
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


def test_profile_seat_mismatch_errors():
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


def test_wrong_provider_prefix_errors():
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        profile = default_profile(fixture)
        replace_profile_agent(
            fixture, profile, "explore", "opencode-go/deepseek-v4.1-flash"
        )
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


def test_shared_seat_provider_prefix_errors():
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


def test_selector_honored_by_render_and_validator():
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
        expect(check.returncode == 0, "render --check should pass for selector: " + output_of(check))
        valid = validate(fixture)
        expect(valid.returncode == 0, "validator should pass for selector: " + output_of(valid))
        expect(
            f'"model": "{active_primary(fixture, "vercel")}"'
            in read_text(config_dir(fixture) / "opencode.jsonc"),
            "selector render should use vercel primary model",
        )


def test_unknown_selector_lists_profiles_and_reset_hint():
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        write_text(selector_path(fixture), "bogus\n")
        result = render(fixture, "--check")
        expect(result.returncode != 0, "unknown selector should fail render")
        expect(
            "bogus" in result.stderr
            and all(name in result.stderr for name in PROFILES)
            and "just opencode-switch reset" in result.stderr,
            "unknown selector error should list profiles and reset hint: "
            + output_of(result),
        )
        valid = validate(fixture)
        expect(valid.returncode != 0, "unknown selector should fail validator")
        expect(
            all(name in valid.stderr for name in PROFILES)
            and "just opencode-switch reset" in valid.stderr,
            "validator selector error should list profiles and reset hint: "
            + output_of(valid),
        )


def test_profile_flag_overrides_selector():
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


def test_switch_rejects_unknown_name():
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


def test_switch_profile_and_reset():
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        result = switch(fixture, "vercel")
        expect(result.returncode == 0, "switch vercel should pass: " + output_of(result))
        expect(
            selector_path(fixture).exists()
            and read_text(selector_path(fixture)) == "vercel\n",
            "switch should write vercel selector",
        )
        expect(
            "restart opencode" in result.stdout
            and "affects new sessions only" in result.stdout,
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


def test_switch_failure_rolls_back_selector():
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


def test_validator_rejects_broken_reviewer_pin():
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


def test_validator_rejects_broken_arbiter_pin():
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


def test_validator_rejects_broken_fallback():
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
        expect("fallback" in result.stderr.lower(), "error should mention fallback: " + output_of(result))


def strip_table(text, header):
    lines = text.splitlines(keepends=True)
    out = []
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


def test_validator_rejects_missing_validation_table():
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        roles_path = config_dir(fixture) / "roles.toml"
        write_text(roles_path, strip_table(read_text(roles_path), "[validation]"))
        result = validate(fixture)
        expect(result.returncode != 0, "missing [validation] should fail validation")
        expect("validation" in result.stderr, "error should mention validation: " + output_of(result))


def test_validator_rejects_malformed_validation_table():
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
    ("missing model line inserted by render then passes", test_missing_model_inserted_then_check_passes),
    ("profile seat mismatch fails", test_profile_seat_mismatch_errors),
    ("wrong provider prefix in pin and fallback fails", test_wrong_provider_prefix_errors),
    ("shared seat with provider prefix fails", test_shared_seat_provider_prefix_errors),
    ("selector honored by render --check and validator", test_selector_honored_by_render_and_validator),
    ("unknown selector lists profiles and reset hint", test_unknown_selector_lists_profiles_and_reset_hint),
    ("--profile overrides selector", test_profile_flag_overrides_selector),
    ("switch rejects unknown profile name", test_switch_rejects_unknown_name),
    ("switch profile, status, check, reset", test_switch_profile_and_reset),
    ("switch failure removes selector and restores default", test_switch_failure_rolls_back_selector),
    ("validator rejects broken reviewer pin", test_validator_rejects_broken_reviewer_pin),
    ("validator rejects broken arbiter pin", test_validator_rejects_broken_arbiter_pin),
    ("validator rejects broken fallback", test_validator_rejects_broken_fallback),
    ("validator rejects missing [validation]", test_validator_rejects_missing_validation_table),
    ("validator rejects malformed [validation]", test_validator_rejects_malformed_validation_table),
]


def main():
    passed = 0
    failed = 0
    for name, test in TESTS:
        try:
            test()
        except TestFailure as exc:
            failed += 1
            print(f"FAIL {name}: {exc}", file=sys.stderr)
        else:
            passed += 1
            print(f"PASS {name}")
    print(f"{passed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
