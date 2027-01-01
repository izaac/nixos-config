#!/usr/bin/env python3
"""Regression tests for treefmt formatting and repository excludes.

Builds a temporary fixture project (flake.nix marker plus the repo's
generated treefmt config) and runs the pinned treefmt wrapper against it.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path
from typing import cast

REPO_ROOT = Path(__file__).resolve().parents[2]
WRAPPER = os.environ.get("TREEFMT_WRAPPER")
CONFIG = os.environ.get("TREEFMT_CONFIG")


class TestFailureError(Exception):
    """Raised when a treefmt regression assertion fails."""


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


def _str_list(value: object, label: str) -> list[str]:
    expect(isinstance(value, list), f"{label} must be a list")
    items = cast("list[object]", value)
    return [_str(item, f"{label} item") for item in items]


def require_wrapper() -> str:
    """Return TREEFMT_WRAPPER or fail clearly."""
    if WRAPPER is None:
        message = "TREEFMT_WRAPPER is not set"
        raise TestFailureError(message)
    return WRAPPER


def require_config() -> str:
    """Return TREEFMT_CONFIG or fail clearly."""
    if CONFIG is None:
        message = "TREEFMT_CONFIG is not set"
        raise TestFailureError(message)
    return CONFIG


def output_of(result: subprocess.CompletedProcess[str]) -> str:
    """Format a completed process for assertion messages."""
    return f"rc={result.returncode} stdout={result.stdout!r} stderr={result.stderr!r}"


def write_text(path: Path, text: str) -> None:
    """Create parent directories and write UTF-8 text."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def read_text(path: Path) -> str:
    """Read a UTF-8 text file."""
    return path.read_text(encoding="utf-8")


def snapshot(root: Path, names: list[str]) -> dict[str, bytes]:
    """Capture byte contents for the named relative fixture files."""
    return {name: (root / name).read_bytes() for name in names}


def run_wrapper(root: Path, env: dict[str, str]) -> subprocess.CompletedProcess[str]:
    """Run the pinned treefmt wrapper with cache disabled."""
    wrapper = require_wrapper()
    return subprocess.run(
        [wrapper, "--no-cache"],
        cwd=str(root),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )


def run_rumdl(
    rumdl_cmd: str,
    root: Path,
    env: dict[str, str],
    name: str,
) -> subprocess.CompletedProcess[str]:
    """Run rumdl check on one fixture document."""
    return subprocess.run(
        [rumdl_cmd, "check", name],
        cwd=str(root),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )


def test_treefmt_fixture_and_excludes() -> None:
    """Fixture formatting, excludes, rumdl check, and idempotence hold."""
    config_path = Path(require_config())
    expect(config_path.is_file(), f"missing treefmt config: {config_path}")
    config_data = _dict(tomllib.loads(read_text(config_path)), "treefmt config")
    formatters = _dict(config_data.get("formatter"), "formatter")

    prettier = _dict(formatters.get("prettier"), "formatter.prettier")
    yamlfmt = _dict(formatters.get("yamlfmt"), "formatter.yamlfmt")
    prettier_includes = _str_list(prettier.get("includes"), "prettier includes")
    yamlfmt_includes = _str_list(yamlfmt.get("includes"), "yamlfmt includes")
    expect(
        not any(pattern in {"*.yaml", "*.yml"} for pattern in prettier_includes),
        f"prettier must not include YAML: {prettier_includes}",
    )
    expect(
        "*.yaml" in yamlfmt_includes and "*.yml" in yamlfmt_includes,
        f"yamlfmt should own YAML: {yamlfmt_includes}",
    )

    rumdl = _dict(formatters.get("rumdl-check"), "formatter.rumdl-check")
    rumdl_cmd = _str(rumdl.get("command"), "rumdl-check command")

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
            "rumdl should reject the non-disabled MD001 violation: " + output_of(violation),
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
            "rumdl-check should pass on prettier-formatted markdown: " + output_of(lint),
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
    (
        "fixture formatting, excludes, rumdl check, and idempotence",
        test_treefmt_fixture_and_excludes,
    ),
]


def main() -> int:
    """Run all treefmt regression tests and print a summary."""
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
