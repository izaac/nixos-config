---
name: ada-programming
description:
  Golden rules and workflow for Ada 2022 development with Alire, GNAT, and GPRbuild on
  nix-managed macOS and Linux. Use when writing or reviewing Ada code (.ads/.adb), Alire
  crates, GPR projects, or SPARK proofs, and when alr/gprbuild/GNAT toolchain problems
  appear. Trigger words: Ada, alire, alr, gprbuild, gnat, gnatprove, SPARK, crate.
---

Ada work follows the Ada Quality and Style Guide plus a modern Ada 2022 delta. The full
distillation (52 checkable rules, grouped A-H, plus modern additions and contested points)
is in golden-rules.md next to this file. Read it before writing or reviewing Ada code.
Toolchain quirks on nix are in toolchain-nix.md; read it when a build or alr command fails.

## Project style choices (these settle the guide's contested points)

- Ada 2022 (`-gnat2022`), warnings clean (`-gnatwa`), GNAT style checks in the
  validation profile. Warnings are errors in CI.
- Indent 3 spaces, no tabs. Line length 79 (GNAT default), not the guide's 72.
- Reserved words lowercase; identifiers Mixed_Case with underscores between words.
  Acronyms are treated as words: `Http_Request`, not `HTTP_Request` (keeps `-gnatyc`
  happy). This is a project override of guide rule 9, which says uppercase acronyms.
- One declaration per line; align `:` and `:=`; one statement per line.
- Comments explain why, never restate code. Interface guarantees go in `Pre`/`Post`/
  `Predicate` aspects, not header prose.
- Enums over numeric codes. Derive types, then constrain with subtypes. Private by
  default; limited only when assignment must be prevented; controlled for RAII.
- Containers (`Ada.Containers.*`) over hand-rolled structures. Expression functions,
  conditional and quantified expressions, delta aggregates where they simplify.
- `case` over long `if/elsif` chains; short-circuit forms; named association for
  non-trivial calls; explicit parameter modes; defaults last.
- Minimize `use` clauses; `use type` for operators; local renames for long names.
- Name loops that contain exits; no `goto`; name every optional `end`.
- Exceptions: declare and document what a unit raises; never raise predefined ones;
  `others` handlers log `Exception_Name`/`Message`; never let raw exceptions escape an
  abstraction boundary.
- Portability: isolate `Interfaces.C`, representation clauses, and OS-specific code in
  dedicated packages; per-OS source dirs selected by GPR, never `#ifdef`-style hacks.
- Provable pure cores (geometry, diffing, solvers, decoders) get `SPARK_Mode => On` and
  gnatprove checks; the rest stays plain Ada.

## Alire workflow

- New library: `alr -n init --lib <name>` (`-n` is the global non-interactive flag;
  without it init demands a TTY). New binary: `alr -n init --bin <name>`.
- Build: `alr build`. Profiles: `--development`, `--release`, `--validation`.
- Dependencies: `alr with <crate>`; pin versions in alire.toml, never hand-edit the lock.
- Path pins must be RELATIVE (../tui, ../..). Absolute machine paths break CI and
  other hosts; scratch copies may use them temporarily but never ship them.
- Tests: keep test-only dependencies in a nested `tests/` crate so the published
  library manifest stays permissively licensed. AUnit is indexed as
  GPL-3.0-or-later WITH GCC-exception-3.1; the exception permits linking, but it
  belongs only in tests/, never in the root depends-on.
- Publish checks: `alr publish --skip-submit` is the dry run (add `--skip-build`
  to skip the build check); licenses must be SPDX. There is no `--check` flag.
- Test runner on alr 2.1.1: use `[[actions]] type = "test"` in alire.toml.
  The `[test]` section is Alire 3.0-only; 2.1.1 warns "Discarding future
  feature" and silently skips the tests. Verified empirically.
- AUnit gotcha (observed on GNAT 16 + AUnit 27): the default `Location` in a
  test package can segfault the text reporter; override `Location` to return
  `Tested_Line => -1` in test packages.
- Toolchain on these hosts is nix-provided; the Alire assistant is disabled globally.
  Do not run `alr toolchain --select` to download compilers here.

## GNAT style gotchas (hit in practice on this project)

- User-defined logical operators on Boolean arrays override predefined ones:
  write `overriding function "or"` (-gnatyO).
- Aspects are style-checked too: use `or else`/`and then` in Pre/Post (-gnatyB).
- Ada 2022 array aggregates use square brackets `[others => ...]`; parentheses
  warn under -gnatwa (-gnatwj). Record aggregates keep parentheses.
- Operators of types from other packages are not directly visible in aspects:
  add `use type Pkg.The_Type;` to the spec context clause.
- `Some` is an Ada 2022 reserved word (quantified expressions); do not use it
  as an identifier.
- NEVER bind a variadic C function (ioctl, open, fcntl, syscall) as a fixed-arg
  Ada import. On arm64 (macOS and aarch64-linux) variadic arguments are passed
  on the STACK, not registers: the callee reads garbage and can write over the
  caller's frame (observed: TIOCGWINSZ smashed Create's saved frame pointer,
  crashing later in finalization). Use a tiny non-variadic C shim instead.
  x86_64 SysV hides the bug (variadic integer args stay in registers).
- GNAT.Expect spawns PIPES, not a pty: isatty is false in the child, so raw
  mode/ioctl paths cannot be tested through it directly. For terminal
  lifecycle tests, spawn a real pty bridge (posix_openpt/grantpt/unlockpt,
  relay stdio, propagate exit status) and drive that.
- A Preelaborate child requires a Preelaborate (or Pure) parent; a Pure parent
  forces all children Pure. Choose the root aspect with the whole tree in mind.

## Testing doctrine (project golden rules)

- Test-driven repos: every bug fix ships a regression test proven RED before
  the fix and GREEN after; keep the failure evidence. New behavior ships with
  tests; Done claims need test links.
- Deterministic: no wall-clock races, no external network (loopback only),
  fixed inputs and seeds. Idempotent: rerunnable in any order, child processes
  and temp state cleaned up, terminal restored.
- Headless AUnit for pure logic; pty integration harness (GNAT.Expect) for
  terminal lifecycle; both wired into alr test and CI on macOS and Linux.
- Never skip or weaken a test to go green.

## Review checklist (fast pass)

1. Aspects present where behavior is guaranteed? Contracts match comments?
2. Any anonymous array/access types, numeric codes, or magic literals?
3. `with`/`use` minimal? Internals hidden in bodies or private children?
4. OS-specific code isolated and covered on both macOS and Linux?
5. Warnings and style checks clean? SPARK cores still prove?
6. Regression test red-green proven? Tests deterministic and idempotent?