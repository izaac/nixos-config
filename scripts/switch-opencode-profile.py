#!/usr/bin/env python3
"""Switch the active OpenCode provider profile.

Usage: switch-opencode-profile.py [status|check|reset|<profile>]

Writes home/ai-agents/opencode/profile.local (untracked selector), then
re-renders opencode.jsonc and agents/*.md and validates them. On failure the
selector is removed and the default profile is rendered again.
"""

import subprocess
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
sys.path.insert(0, str(SCRIPT_DIR))

import opencode_profiles

CONFIG_DIR = REPO_ROOT / "home/ai-agents/opencode"
RENDERER = SCRIPT_DIR / "render-opencode-config.py"
VALIDATOR = SCRIPT_DIR / "validate-opencode-config.py"
REMINDER = (
    "restart opencode; model is fixed at session start; affects new sessions only"
)


def fail(message):
    print(f"ERROR: {message}", file=sys.stderr)


def run_script(script, *args, quiet=False):
    result = subprocess.run(
        [sys.executable, str(script), *map(str, args)],
        cwd=str(REPO_ROOT),
        capture_output=quiet,
        text=True,
        check=False,
    )
    if not quiet:
        if result.stdout:
            sys.stdout.write(result.stdout)
        if result.stderr:
            sys.stderr.write(result.stderr)
    return result


def check_current():
    """Run renderer --check and validator honoring the selector."""
    result = run_script(RENDERER, "--check")
    if result.returncode != 0:
        return result.returncode
    result = run_script(
        VALIDATOR, CONFIG_DIR / "opencode.jsonc", CONFIG_DIR
    )
    return result.returncode


def current_state():
    return opencode_profiles.load_profile_state(CONFIG_DIR)


def profile_names(state):
    return sorted(state["roles"]["profiles"])


def describe_seats(state):
    for seat, model in sorted(state["agents"].items()):
        print(f"  {seat} = {model}")


def print_status(state):
    print(f"active profile: {state['profile_name']}")
    print(f"source: {state['profile_source']}")
    print(f"default profile: {state['roles']['default_profile']}")
    print(f"profiles: {', '.join(profile_names(state))}")
    print(f"primary model: {state['primary_model']}")
    print("seats:")
    describe_seats(state)


def list_profiles():
    roles, errors = opencode_profiles.load_roles(CONFIG_DIR / "roles.toml")
    if errors:
        for error in errors:
            fail(error)
        return 1
    try:
        selector = opencode_profiles.selector_path(CONFIG_DIR)
        selected = selector.read_text(encoding="utf-8").strip() if selector.exists() else None
    except OSError as exc:
        fail(f"failed to read selector: {exc}")
        return 1
    if selected is not None and selected not in roles["profiles"]:
        fail(
            f"unknown OpenCode profile {selected!r} in selector; valid profiles: "
            f"{', '.join(sorted(roles['profiles']))}; run `just opencode-switch "
            "reset` to return to default profile"
        )
        return 1
    active = selected or roles["default_profile"]
    source = "selector" if selected else "default"
    print(f"OpenCode profiles (active: {active} from {source}):")
    for name in sorted(roles["profiles"]):
        marker = "*" if name == active else " "
        default_note = " (default)" if name == roles["default_profile"] else ""
        print(f" {marker} {name}{default_note}")
    print("Run `just opencode-switch <name>` to switch, or `just opencode-switch status`.")
    return 0


def seat_changes(before, after):
    changes = []
    seats = sorted(set(before) | set(after))
    for seat in seats:
        old = before.get(seat)
        new = after.get(seat)
        if old != new:
            changes.append((seat, old, new))
    return changes


def print_changes(before, after):
    if before is None:
        print("changed seats: previous profile not resolvable")
        return
    changes = seat_changes(before, after)
    if not changes:
        print("changed seats: none")
        return
    print("changed seats:")
    for seat, old, new in changes:
        print(f"  {seat}: {old or '(unset)'} -> {new or '(unset)'}")


def restore_default():
    result = run_script(RENDERER)
    if result.returncode != 0:
        fail(
            "failed to restore the default profile after a switch failure; "
            "run `just opencode-switch reset`"
        )
    return result.returncode


def switch_to(name):
    state_before, errors = current_state()
    before = state_before["agents"] if state_before else None

    roles, errors = load_roles_or_report()
    if roles is None:
        return 1
    if name not in roles["profiles"]:
        fail(
            f"unknown profile {name!r}; valid profiles: "
            f"{', '.join(sorted(roles['profiles']))}"
        )
        return 1

    selector = opencode_profiles.selector_path(CONFIG_DIR)
    selector.write_text(f"{name}\n", encoding="utf-8")

    result = run_script(RENDERER)
    ok = result.returncode == 0
    if ok:
        ok = check_current() == 0
    if not ok:
        fail(f"switch to profile {name!r} failed; removing selector and restoring "
             "default profile")
        try:
            selector.unlink()
        except FileNotFoundError:
            pass
        restore_code = restore_default()
        return restore_code if restore_code != 0 else 1

    state_after, errors = current_state()
    if errors:
        for error in errors:
            fail(error)
        try:
            selector.unlink()
        except FileNotFoundError:
            pass
        restore_code = restore_default()
        return restore_code if restore_code != 0 else 1
    print_status(state_after)
    print_changes(before, state_after["agents"])
    print(REMINDER)
    return 0


def load_roles_or_report():
    roles, errors = opencode_profiles.load_roles(CONFIG_DIR / "roles.toml")
    if errors:
        for error in errors:
            fail(error)
        return None, errors
    return roles, []


def reset():
    state_before, _errors = current_state()
    before = state_before["agents"] if state_before else None
    selector = opencode_profiles.selector_path(CONFIG_DIR)
    try:
        selector.unlink()
    except FileNotFoundError:
        pass
    result = run_script(RENDERER)
    if result.returncode != 0:
        return 1
    if check_current() != 0:
        return 1
    state_after, errors = current_state()
    if errors:
        for error in errors:
            fail(error)
        return 1
    print_status(state_after)
    print_changes(before, state_after["agents"])
    print(REMINDER)
    return 0


def interactive_menu(roles):
    names = sorted(roles["profiles"])
    state, _errors = current_state()
    active = state["profile_name"] if state else None
    print("OpenCode profiles:")
    for index, name in enumerate(names, start=1):
        marker = " *" if name == active else ""
        print(f"  {index}. {name}{marker}")
    try:
        choice = input("Select profile number: ").strip()
    except (EOFError, KeyboardInterrupt):
        print()
        return 1
    if not choice.isdigit() or not (1 <= int(choice) <= len(names)):
        fail(f"invalid selection {choice!r}")
        return 1
    return switch_to(names[int(choice) - 1])


def main():
    args = sys.argv[1:]
    if not args:
        if sys.stdin.isatty():
            roles, errors = load_roles_or_report()
            if roles is None:
                return 1
            return interactive_menu(roles)
        return list_profiles()

    if len(args) > 1:
        fail("usage: switch-opencode-profile.py [status|check|reset|<profile>]")
        return 2

    command = args[0]
    if command == "status":
        state, errors = current_state()
        if errors:
            for error in errors:
                fail(error)
            return 1
        print_status(state)
        return 0
    if command == "check":
        return check_current()
    if command == "reset":
        return reset()
    return switch_to(command)


if __name__ == "__main__":
    sys.exit(main())
