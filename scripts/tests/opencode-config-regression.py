#!/usr/bin/env python3
"""Regression tests for the data-driven OpenCode renderer and validator.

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


class TestFailure(Exception):
    pass


def expect(condition, message):
    if not condition:
        raise TestFailure(message)


def make_fixture(root):
    (root / "scripts").mkdir(parents=True)
    shutil.copyfile(RENDERER_SRC, root / "scripts" / RENDERER_SRC.name)
    shutil.copyfile(VALIDATOR_SRC, root / "scripts" / VALIDATOR_SRC.name)
    shutil.copytree(
        CONFIG_SRC,
        root / "home/ai-agents/opencode",
        copy_function=shutil.copyfile,
    )
    # Nix store copies are read-only; the fixture must be writable for
    # mutation tests and for creating extra agent markdown files.
    for path in [root, *root.rglob("*")]:
        if not path.is_symlink():
            path.chmod(path.stat().st_mode | stat.S_IWUSR)
    return root


def config_dir(fixture):
    return fixture / "home/ai-agents/opencode"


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


def validate(fixture):
    cfg = config_dir(fixture)
    return run_script(
        fixture,
        "validate-opencode-config.py",
        cfg / "opencode.jsonc",
        cfg,
    )


def load_roles(fixture):
    return tomllib.loads((config_dir(fixture) / "roles.toml").read_text(encoding="utf-8"))


def read_text(path):
    return path.read_text(encoding="utf-8")


def write_text(path, text):
    path.write_text(text, encoding="utf-8")


def replace_once(path, old, new):
    text = read_text(path)
    expect(old in text, f"fixture text not found in {path.name}: {old!r}")
    write_text(path, text.replace(old, new, 1))


def output_of(result):
    return f"stdout={result.stdout!r} stderr={result.stderr!r}"


def test_baseline_renderer_check():
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        result = render(fixture, "--check")
        expect(result.returncode == 0, "--check should pass: " + output_of(result))
        valid = validate(fixture)
        expect(valid.returncode == 0, "baseline validation should pass: " + output_of(valid))


def test_stale_roles_model_fails():
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        roles = load_roles(fixture)
        old = roles["agents"]["general"]
        replace_once(
            config_dir(fixture) / "roles.toml",
            f'general = "{old}"',
            f'general = "{old}-stale"',
        )
        result = render(fixture, "--check")
        expect(result.returncode != 0, "stale roles.toml model should fail --check")


def test_stale_generated_config_model_fails():
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        roles = load_roles(fixture)
        old = roles["agents"]["reviewer"]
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
        roles = load_roles(fixture)
        old = roles["agents"]["reviewer"]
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
        roles = load_roles(fixture)
        model = roles["agents"]["reviewer"]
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


def test_validator_rejects_broken_reviewer_pin():
    with tempfile.TemporaryDirectory() as tmp:
        fixture = make_fixture(Path(tmp))
        roles = load_roles(fixture)
        old = roles["agents"]["reviewer"]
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
        roles = load_roles(fixture)
        old = roles["agents"]["arbiter"]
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
        roles = load_roles(fixture)
        old = roles["fallbacks"][0]["to"]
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
    ("stale roles.toml model fails --check", test_stale_roles_model_fails),
    ("stale generated opencode.jsonc model fails --check", test_stale_generated_config_model_fails),
    ("stale agent markdown model fails --check", test_stale_agent_markdown_model_fails),
    ("unknown agent markdown fails --check", test_unknown_agent_markdown_fails),
    ("missing model line inserted by render then passes", test_missing_model_inserted_then_check_passes),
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
