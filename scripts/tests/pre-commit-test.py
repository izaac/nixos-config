#!/usr/bin/env python3
"""Unit tests for .githooks/pre-commit with shimmed git and nix binaries."""

import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
HOOK = REPO_ROOT / ".githooks/pre-commit"

DEFAULT_SHOW = {
    "AGENTS.md": "You talk **CAVEMAN** to Chief\nMax 3 sentences\n",
    "home/ai-agents/opencode/AGENTS.md": "Chat to Chief is caveman\nmax 3 sentences\n",
    "home/ai-agents/opencode/opencode.jsonc": '"model": "kimi-k3.1-pro"\n',
    "home/ai-agents/opencode/roles.toml": 'reviewer = "vercel/minimax/minimax-m3"\n',
}

SHIM_TEMPLATE = '''#!__PYTHON__
import json
import os
import sys
from pathlib import Path

prog = Path(sys.argv[0]).name
argv = sys.argv[1:]
state = json.loads(Path(os.environ["SHIM_STATE"]).read_text(encoding="utf-8"))
with Path(os.environ["SHIM_LOG"]).open("a", encoding="utf-8") as fh:
    fh.write(json.dumps({"prog": prog, "argv": argv}) + "\\n")

if prog == "git":
    if argv[:1] == ["diff"]:
        if "--quiet" in argv:
            target = argv[argv.index("--") + 1] if "--" in argv else ""
            sys.exit(1 if target in state.get("unstaged", []) else 0)
        files = state.get("staged", [])
        if "-z" in argv:
            sys.stdout.write("".join(name + "\\0" for name in files))
        else:
            sys.stdout.write("".join(name + "\\n" for name in files))
    elif argv[:1] == ["show"] and len(argv) >= 2 and argv[1].startswith(":"):
        key = argv[1][1:]
        content = state.get("show", {}).get(key)
        if content is None:
            sys.stderr.write("missing object: " + key + "\\n")
            sys.exit(1)
        sys.stdout.write(content)
    sys.exit(0)

if prog == "nix":
    if argv[:1] == ["eval"]:
        sys.stdout.write(state.get("nix_eval_stdout", ""))
        sys.stderr.write(state.get("nix_eval_stderr", ""))
        sys.exit(int(state.get("nix_eval_rc", 0)))
    sys.exit(0)
'''


class TestFailure(Exception):
    pass


def expect(condition, message):
    if not condition:
        raise TestFailure(message)


def output_of(result):
    return f"rc={result.returncode} stdout={result.stdout!r} stderr={result.stderr!r}"


def make_shims(base):
    shim_dir = base / "shims"
    shim_dir.mkdir(parents=True)
    script = SHIM_TEMPLATE.replace("__PYTHON__", sys.executable)
    for name in ("git", "nix"):
        path = shim_dir / name
        path.write_text(script, encoding="utf-8")
        path.chmod(0o755)
    return shim_dir


class HookCase:
    def __init__(self, root):
        self.root = root
        self.shim_dir = make_shims(root)
        self.state_path = root / "state.json"
        self.log_path = root / "calls.jsonl"

    def run(
        self,
        staged,
        show_updates=None,
        eval_rc=0,
        eval_stdout="ok=true\n",
        eval_stderr="",
        unstaged=None,
    ):
        show = dict(DEFAULT_SHOW)
        if show_updates:
            show.update(show_updates)
        state = {
            "staged": staged,
            "unstaged": unstaged or [],
            "show": show,
            "nix_eval_rc": eval_rc,
            "nix_eval_stdout": eval_stdout,
            "nix_eval_stderr": eval_stderr,
        }
        self.state_path.write_text(json.dumps(state), encoding="utf-8")
        self.log_path.write_text("", encoding="utf-8")
        env = os.environ.copy()
        env["PATH"] = str(self.shim_dir) + os.pathsep + env.get("PATH", "")
        env["SHIM_STATE"] = str(self.state_path)
        env["SHIM_LOG"] = str(self.log_path)
        result = subprocess.run(
            ["bash", str(HOOK)],
            cwd=str(self.root),
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        calls = []
        for line in self.log_path.read_text(encoding="utf-8").splitlines():
            if line.strip():
                calls.append(json.loads(line))
        return result, calls


def calls_for(calls, prog, head):
    return [
        call["argv"]
        for call in calls
        if call["prog"] == prog and call["argv"][: len(head)] == head
    ]


def test_md_only_does_not_trigger_flake_check():
    with tempfile.TemporaryDirectory() as tmp:
        result, calls = HookCase(Path(tmp)).run(["docs/notes.md"])
        expect(result.returncode == 0, "md-only staging failed: " + output_of(result))
        expect(
            calls_for(calls, "nix", ["fmt"]) == [["fmt", "--", "docs/notes.md"]],
            f"expected one nix fmt call: {calls}",
        )
        expect(
            calls_for(calls, "nix", ["flake", "check"]) == [],
            f"md-only staging should not run flake check: {calls}",
        )


def test_nix_file_triggers_flake_check():
    with tempfile.TemporaryDirectory() as tmp:
        result, calls = HookCase(Path(tmp)).run(["modules/example.nix"])
        expect(result.returncode == 0, "nix staging failed: " + output_of(result))
        expect(
            len(calls_for(calls, "nix", ["flake", "check"])) == 1,
            f"nix staging should run flake check: {calls}",
        )
        expect(
            len(calls_for(calls, "nix", ["eval"])) == 1,
            f"nix staging should run shell eval check: {calls}",
        )


def test_flake_lock_triggers_flake_check():
    with tempfile.TemporaryDirectory() as tmp:
        result, calls = HookCase(Path(tmp)).run(["flake.lock"])
        expect(result.returncode == 0, "flake.lock staging failed: " + output_of(result))
        expect(
            len(calls_for(calls, "nix", ["flake", "check"])) == 1,
            f"flake.lock staging should run flake check: {calls}",
        )
        expect(
            calls_for(calls, "nix", ["eval"]) == [],
            f"flake.lock staging should skip shell eval check: {calls}",
        )


def test_opencode_config_triggers_flake_check():
    with tempfile.TemporaryDirectory() as tmp:
        result, calls = HookCase(Path(tmp)).run(["home/ai-agents/opencode/opencode.jsonc"])
        expect(result.returncode == 0, "opencode staging failed: " + output_of(result))
        expect(
            len(calls_for(calls, "nix", ["flake", "check"])) == 1,
            f"opencode staging should run flake check: {calls}",
        )


def test_active_profile_selector_blocks_commit():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        selector = root / "home/ai-agents/opencode/profile.local"
        selector.parent.mkdir(parents=True)
        selector.write_text("vercel\n", encoding="utf-8")
        result, calls = HookCase(root).run(["docs/notes.md"])
        expect(result.returncode == 1, "active profile selector should fail: " + output_of(result))
        output = result.stdout + result.stderr
        expect(
            "active OpenCode profile vercel" in output
            and "just opencode-switch reset" in output,
            "profile guard should name active profile and reset hint: " + output_of(result),
        )
        expect(calls_for(calls, "nix", ["fmt"]) == [], f"should not format: {calls}")


def test_unrelated_files_do_not_trigger_flake_check():
    with tempfile.TemporaryDirectory() as tmp:
        result, calls = HookCase(Path(tmp)).run(["docs/notes.txt", "scripts/example.py"])
        expect(result.returncode == 0, "unrelated staging failed: " + output_of(result))
        expect(
            calls_for(calls, "nix", ["flake", "check"]) == [],
            f"unrelated staging should not run flake check: {calls}",
        )
        expect(
            calls_for(calls, "nix", ["eval"]) == [],
            f"unrelated staging should not run shell eval check: {calls}",
        )


def test_trimmed_caveman_rule_fails():
    with tempfile.TemporaryDirectory() as tmp:
        result, _calls = HookCase(Path(tmp)).run(
            [],
            show_updates={"AGENTS.md": "Max 3 sentences\n"},
        )
        expect(result.returncode == 1, "trimmed caveman rule should fail: " + output_of(result))
        expect(
            "caveman rule body trimmed" in result.stdout + result.stderr,
            "missing caveman trim error: " + output_of(result),
        )


def test_shell_eval_failure_exits_nonzero():
    with tempfile.TemporaryDirectory() as tmp:
        result, _calls = HookCase(Path(tmp)).run(
            ["modules/example.nix"],
            eval_rc=1,
            eval_stdout="",
            eval_stderr="eval boom\n",
        )
        expect(result.returncode == 1, "eval failure should fail: " + output_of(result))
        expect(
            "evaluation failed" in result.stdout + result.stderr,
            "missing eval failure error: " + output_of(result),
        )


def test_bash_syntax_failure_exits_nonzero():
    with tempfile.TemporaryDirectory() as tmp:
        result, _calls = HookCase(Path(tmp)).run(
            ["modules/example.nix"],
            eval_stdout="if then\n",
        )
        expect(result.returncode == 1, "bash -n failure should fail: " + output_of(result))
        expect(
            "Shell syntax check failed" in result.stdout + result.stderr,
            "missing shell syntax error: " + output_of(result),
        )


def test_paths_with_spaces_stay_single_arguments():
    staged = ["docs/with space.md", "notes/another file.md"]
    expected = ["--", "docs/with space.md", "notes/another file.md"]
    with tempfile.TemporaryDirectory() as tmp:
        result, calls = HookCase(Path(tmp)).run(staged)
        expect(result.returncode == 0, "space path staging failed: " + output_of(result))
        fmt_calls = calls_for(calls, "nix", ["fmt"])
        add_calls = calls_for(calls, "git", ["add"])
        expect(fmt_calls == [["fmt", *expected]], f"nix fmt args wrong: {fmt_calls}")
        expect(add_calls == [["add", *expected]], f"git add args wrong: {add_calls}")


def test_partially_staged_file_aborts_before_formatting():
    with tempfile.TemporaryDirectory() as tmp:
        result, calls = HookCase(Path(tmp)).run(
            ["docs/partial.md"],
            unstaged=["docs/partial.md"],
        )
        expect(result.returncode == 1, "partial staging should fail: " + output_of(result))
        output = result.stdout + result.stderr
        expect("docs/partial.md" in output, "error should name the file: " + output_of(result))
        expect(
            "unstaged changes" in output,
            "error should explain unstaged changes: " + output_of(result),
        )
        expect(calls_for(calls, "nix", ["fmt"]) == [], f"should not format: {calls}")
        expect(calls_for(calls, "git", ["add"]) == [], f"should not re-add: {calls}")


def test_fully_staged_file_proceeds():
    with tempfile.TemporaryDirectory() as tmp:
        result, calls = HookCase(Path(tmp)).run(["docs/full.md"], unstaged=[])
        expect(result.returncode == 0, "fully staged file failed: " + output_of(result))
        expect(
            calls_for(calls, "nix", ["fmt"]) == [["fmt", "--", "docs/full.md"]],
            f"expected nix fmt call: {calls}",
        )
        expect(
            calls_for(calls, "git", ["add"]) == [["add", "--", "docs/full.md"]],
            f"expected git add call: {calls}",
        )


TESTS = [
    ("md-only staging skips flake check", test_md_only_does_not_trigger_flake_check),
    ("staged .nix triggers flake check", test_nix_file_triggers_flake_check),
    ("staged flake.lock triggers flake check", test_flake_lock_triggers_flake_check),
    ("staged opencode.jsonc triggers flake check", test_opencode_config_triggers_flake_check),
    ("active profile selector blocks commit", test_active_profile_selector_blocks_commit),
    ("unrelated files skip flake check", test_unrelated_files_do_not_trigger_flake_check),
    ("trimmed caveman rule exits 1", test_trimmed_caveman_rule_fails),
    ("shell eval failure exits 1", test_shell_eval_failure_exits_nonzero),
    ("bash -n failure exits 1", test_bash_syntax_failure_exits_nonzero),
    ("space paths stay single arguments", test_paths_with_spaces_stay_single_arguments),
    ("partially staged file aborts", test_partially_staged_file_aborts_before_formatting),
    ("fully staged file proceeds", test_fully_staged_file_proceeds),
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
