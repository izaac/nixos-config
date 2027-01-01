#!/usr/bin/env python3
"""Switch the active OpenCode provider profile.

Usage: switch-opencode-profile.py [status|check|reset|<profile>]

Writes home/ai-agents/opencode/profile.local (untracked selector), then
re-renders opencode.jsonc and agents/*.md and validates them. On failure the
selector is removed and the default profile is rendered again.
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from collections.abc import Mapping, Sequence

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
sys.path.insert(0, str(SCRIPT_DIR))

import opencode_profiles  # noqa: E402

CONFIG_DIR = REPO_ROOT / "home/ai-agents/opencode"
RENDERER = SCRIPT_DIR / "render-opencode-config.py"
VALIDATOR = SCRIPT_DIR / "validate-opencode-config.py"
REMINDER = "restart opencode; model is fixed at session start; affects new sessions only"


def fail(message: str) -> None:
    """Print a CLI error line to stderr."""
    print(f"ERROR: {message}", file=sys.stderr)


def run_script(
    script: Path,
    *args: object,
    quiet: bool = False,
) -> subprocess.CompletedProcess[str]:
    """Run a helper script with this interpreter and forward its output."""
    # The argv is fixed to this repo's own scripts and sys.executable.
    result = subprocess.run(  # noqa: S603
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


def check_current() -> int:
    """Run renderer --check and validator honoring the selector."""
    result = run_script(RENDERER, "--check")
    if result.returncode != 0:
        return result.returncode
    result = run_script(VALIDATOR, CONFIG_DIR / "opencode.jsonc", CONFIG_DIR)
    return result.returncode


def current_state() -> tuple[opencode_profiles.ProfileState | None, list[str]]:
    """Load the active profile state, or return validation errors."""
    return opencode_profiles.load_profile_state(CONFIG_DIR)


def profile_names(state: opencode_profiles.ProfileState) -> list[str]:
    """Return sorted profile names from the resolved state."""
    return sorted(state.roles.profiles)


def describe_seats(state: opencode_profiles.ProfileState) -> None:
    """Print sorted merged seat pins for a resolved state."""
    for seat, model in sorted(state.agents.items()):
        print(f"  {seat} = {model}")


def print_status(state: opencode_profiles.ProfileState) -> None:
    """Print the active profile, source, default, and merged seats."""
    print(f"active profile: {state.profile_name}")
    print(f"source: {state.profile_source}")
    print(f"default profile: {state.roles.default_profile}")
    print(f"profiles: {', '.join(profile_names(state))}")
    print(f"primary model: {state.primary_model}")
    print("seats:")
    describe_seats(state)


def remove_selector(selector: Path) -> None:
    """Remove the selector file; an already-absent file is not an error."""
    try:
        selector.unlink()
    except FileNotFoundError:
        # Reset and rollback are idempotent when the selector is absent.
        return


def list_profiles() -> int:
    """List profiles and the active selector/default profile."""
    roles, errors = opencode_profiles.load_roles(CONFIG_DIR / "roles.toml")
    if errors:
        for error in errors:
            fail(error)
        return 1
    if roles is None:
        fail("failed to load OpenCode roles.toml")
        return 1
    try:
        selector = opencode_profiles.selector_path(CONFIG_DIR)
        selected = selector.read_text(encoding="utf-8").strip() if selector.exists() else None
    except OSError as exc:
        fail(f"failed to read selector: {exc}")
        return 1
    if selected is not None and selected not in roles.profiles:
        fail(
            f"unknown OpenCode profile {selected!r} in selector; valid profiles: "
            f"{', '.join(sorted(roles.profiles))}; run `just opencode-switch "
            "reset` to return to default profile"
        )
        return 1
    active = selected if selected is not None else roles.default_profile
    source = "selector" if selected is not None else "default"
    print(f"OpenCode profiles (active: {active} from {source}):")
    for name in sorted(roles.profiles):
        marker = "*" if name == active else " "
        default_note = " (default)" if name == roles.default_profile else ""
        print(f" {marker} {name}{default_note}")
    print("Run `just opencode-switch <name>` to switch, or `just opencode-switch status`.")
    return 0


def seat_changes(
    before: Mapping[str, str],
    after: Mapping[str, str],
) -> list[tuple[str, str | None, str | None]]:
    """Return sorted (seat, old, new) changes between two seat maps."""
    changes: list[tuple[str, str | None, str | None]] = []
    seats = sorted(set(before) | set(after))
    for seat in seats:
        old = before.get(seat)
        new = after.get(seat)
        if old != new:
            changes.append((seat, old, new))
    return changes


def print_changes(before: Mapping[str, str] | None, after: Mapping[str, str]) -> None:
    """Print changed seats relative to the previous merged map."""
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


def restore_default() -> int:
    """Render the default profile after a failed switch and report failure."""
    result = run_script(RENDERER)
    if result.returncode != 0:
        fail(
            "failed to restore the default profile after a switch failure; "
            "run `just opencode-switch reset`"
        )
    return result.returncode


def switch_to(name: str) -> int:
    """Write the selector, render and validate, rolling back on failure."""
    state_before, _errors = current_state()
    before = state_before.agents if state_before is not None else None

    roles, _errors = load_roles_or_report()
    if roles is None:
        return 1
    if name not in roles.profiles:
        fail(f"unknown profile {name!r}; valid profiles: {', '.join(sorted(roles.profiles))}")
        return 1

    selector = opencode_profiles.selector_path(CONFIG_DIR)
    selector.write_text(f"{name}\n", encoding="utf-8")

    result = run_script(RENDERER)
    ok = result.returncode == 0
    if ok:
        ok = check_current() == 0
    if not ok:
        fail(f"switch to profile {name!r} failed; removing selector and restoring default profile")
        remove_selector(selector)
        restore_code = restore_default()
        return restore_code if restore_code != 0 else 1

    state_after, state_errors = current_state()
    if state_errors or state_after is None:
        for error in state_errors:
            fail(error)
        if state_after is None and not state_errors:
            fail("failed to resolve OpenCode profile state after switch")
        remove_selector(selector)
        restore_code = restore_default()
        return restore_code if restore_code != 0 else 1
    print_status(state_after)
    print_changes(before, state_after.agents)
    print(REMINDER)
    return 0


def load_roles_or_report() -> tuple[opencode_profiles.Roles | None, list[str]]:
    """Load roles.toml, reporting validation errors to stderr."""
    roles, errors = opencode_profiles.load_roles(CONFIG_DIR / "roles.toml")
    if errors:
        for error in errors:
            fail(error)
        return None, errors
    return roles, []


def reset() -> int:
    """Remove the selector, render and validate the default profile."""
    state_before, _errors = current_state()
    before = state_before.agents if state_before is not None else None
    selector = opencode_profiles.selector_path(CONFIG_DIR)
    remove_selector(selector)
    result = run_script(RENDERER)
    if result.returncode != 0:
        return 1
    if check_current() != 0:
        return 1
    state_after, errors = current_state()
    if errors or state_after is None:
        for error in errors:
            fail(error)
        if state_after is None and not errors:
            fail("failed to resolve OpenCode profile state after reset")
        return 1
    print_status(state_after)
    print_changes(before, state_after.agents)
    print(REMINDER)
    return 0


def interactive_menu(roles: opencode_profiles.Roles) -> int:
    """Prompt for a numbered profile choice on a TTY."""
    names = sorted(roles.profiles)
    state, _errors = current_state()
    active = state.profile_name if state is not None else None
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


def interactive_entry() -> int:
    """Load roles and run the interactive profile menu."""
    roles, _errors = load_roles_or_report()
    if roles is None:
        return 1
    return interactive_menu(roles)


def print_current_status() -> int:
    """Load current state and print status, reporting errors."""
    state, errors = current_state()
    if errors or state is None:
        for error in errors:
            fail(error)
        if state is None and not errors:
            fail("failed to resolve OpenCode profile state")
        return 1
    print_status(state)
    return 0


def dispatch_command(command: str) -> int:
    """Dispatch a non-empty single CLI command."""
    if command == "status":
        return print_current_status()
    if command == "check":
        return check_current()
    if command == "reset":
        return reset()
    return switch_to(command)


def main(argv: Sequence[str] | None = None) -> int:
    """Run the OpenCode profile switch CLI."""
    args = list(sys.argv[1:] if argv is None else argv)
    if not args:
        if sys.stdin.isatty():
            return interactive_entry()
        return list_profiles()

    if len(args) > 1:
        fail("usage: switch-opencode-profile.py [status|check|reset|<profile>]")
        return 2

    return dispatch_command(args[0])


if __name__ == "__main__":
    sys.exit(main())
