#!/usr/bin/env python3
"""Regression tests for treefmt formatting and repository excludes.

Builds a temporary fixture project (flake.nix marker plus the repo's
generated treefmt config) and runs the pinned treefmt wrapper against it.
"""

import os
import shutil
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
WRAPPER = os.environ.get("TREEFMT_WRAPPER")
CONFIG = os.environ.get("TREEFMT_CONFIG")


class TestFailure(Exception):
    pass


def expect(condition, message):
    if not condition:
        raise TestFailure(message)


def output_of(result):
    return f"rc={result.returncode} stdout={result.stdout!r} stderr={result.stderr!r}"


def write_text(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def read_text(path):
    return path.read_text(encoding="utf-8")


def snapshot(root, names):
    return {name: (root / name).read_bytes() for name in names}


def run_wrapper(root, env):
    expect(WRAPPER is not None, "TREEFMT_WRAPPER is not set")
    return subprocess.run(
        [WRAPPER, "--no-cache"],
        cwd=str(root),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )


def run_rumdl(rumdl_cmd, root, env, name):
    return subprocess.run(
        [rumdl_cmd, "check", name],
        cwd=str(root),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )


def test_treefmt_fixture_and_excludes():
    expect(CONFIG is not None, "TREEFMT_CONFIG is not set")
    config_path = Path(CONFIG)
    expect(config_path.is_file(), f"missing treefmt config: {config_path}")
    config_data = tomllib.loads(read_text(config_path))
    formatters = config_data["formatter"]

    prettier_includes = formatters["prettier"]["includes"]
    yamlfmt_includes = formatters["yamlfmt"]["includes"]
    expect(
        not any(pattern in {"*.yaml", "*.yml"} for pattern in prettier_includes),
        f"prettier must not include YAML: {prettier_includes}",
    )
    expect(
        "*.yaml" in yamlfmt_includes and "*.yml" in yamlfmt_includes,
        f"yamlfmt should own YAML: {yamlfmt_includes}",
    )

    rumdl_cmd = formatters["rumdl-check"]["command"]

    fixture_text = {
        "flake.nix": "{pkgs,...}:{foo=1;}\n",
        "docs/bad.md": "# Bad Doc\n\n* one\n* two\n",
        "docs/violation.md": "# Violation\n\n### Skipped level\n",
        "config/bad.yaml": "root:\n    child:   value\n",
        "data/bad.json": '{"b":2,"a":1}\n',
        "scripts/bad.sh": '#!/usr/bin/env bash\nif [ -n "$x" ]; then\necho hi\nfi\n',
        "config/bad.toml": '[section]\nkey=   "value"\n',
        "secrets/secret.yaml": "secret:   value\n",
        "secrets/secret.yml": "secret:   value\n",
        "modules/agents/scripts/template.sh": (
            '#!/usr/bin/env bash\nif [ -n "@TOKEN@" ]; then\necho "@OTHER@"\nfi\n'
        ),
    }
    formatted_names = [
        "flake.nix",
        "docs/bad.md",
        "docs/violation.md",
        "config/bad.yaml",
        "data/bad.json",
        "scripts/bad.sh",
        "config/bad.toml",
    ]
    untouched_names = [
        "secrets/secret.yaml",
        "secrets/secret.yml",
        "modules/agents/scripts/template.sh",
    ]

    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        root = tmp_path / "project"
        cache = tmp_path / "cache"
        root.mkdir()
        cache.mkdir()

        for name, text in fixture_text.items():
            write_text(root / name, text)
        shutil.copyfile(REPO_ROOT / ".rumdl.toml", root / ".rumdl.toml")

        tracked_names = [*fixture_text, ".rumdl.toml"]
        initial = snapshot(root, tracked_names)

        env = os.environ.copy()
        env["HOME"] = str(tmp_path)
        env["XDG_CACHE_HOME"] = str(cache)
        env["RUMDL_CACHE_DIR"] = str(cache / "rumdl")

        violation = run_rumdl(rumdl_cmd, root, env, "docs/violation.md")
        expect(
            violation.returncode != 0,
            "rumdl should reject the non-disabled MD001 violation: "
            + output_of(violation),
        )

        first = run_wrapper(root, env)
        expect(first.returncode == 0, "first treefmt run failed: " + output_of(first))

        for name in formatted_names:
            expect(
                (root / name).read_bytes() != initial[name],
                f"fixture was not formatted: {name}",
            )
        for name in untouched_names:
            expect(
                (root / name).read_bytes() == initial[name],
                f"excluded fixture was modified: {name}",
            )

        lint = run_rumdl(rumdl_cmd, root, env, "docs/bad.md")
        expect(
            lint.returncode == 0,
            "rumdl-check should pass on prettier-formatted markdown: "
            + output_of(lint),
        )
        fixed_violation = run_rumdl(rumdl_cmd, root, env, "docs/violation.md")
        expect(
            fixed_violation.returncode == 0,
            "treefmt should fix the MD001 violation: " + output_of(fixed_violation),
        )

        after_first = snapshot(root, tracked_names)
        second = run_wrapper(root, env)
        expect(second.returncode == 0, "second treefmt run failed: " + output_of(second))
        expect(
            snapshot(root, tracked_names) == after_first,
            "second treefmt run was not idempotent",
        )


TESTS = [
    ("fixture formatting, excludes, rumdl check, and idempotence", test_treefmt_fixture_and_excludes),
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
