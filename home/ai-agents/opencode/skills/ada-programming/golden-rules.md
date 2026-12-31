# Ada Style Guide — Golden Rules

Source: Ada Quality and Style Guide, <https://ada-lang.io/docs/style-guide/Ada_Style_Guide>
(Wikibooks-derived; Ada 95 guide lightly ported toward Ada 2012). Distilled 2026-12-30. Scope:
chapters 2–7 (presentation, readability, structure, practices, concurrency, portability). Each rule
is phrased to be checkable in code review. Rules marked `[guide]` are the guide's; items in the
modern section marked `[addition]` are not from the guide.

---

## A. Formatting / source presentation

1. Indent with spaces, never tabs; pick one step and apply it consistently.
2. Use 3 spaces per nesting level, 2 spaces for continuation lines, and outdent labels 3 spaces.
3. Keep source lines to at most 72 characters (79 accepted alternative; see "Outdated").
4. Put one simple statement per line and break compound statements across lines.
5. Space binary operators and delimiters; no space before `,`/`;`, inside parentheses, around `**`,
   `.`, `'`, unary `+`/`-`, or after a function name.
6. Declare at most one item per line; align `:`, `:=`, and trailing `--` vertically, all at one
   indent.
7. Declare one formal parameter per line; align `in`/`out` and subtypes vertically; start the first
   parameter on the subprogram line.
8. Use blank lines to group logically related declarations/statements, and headers or dashed rules
   to mark unit specs, bodies, and unit ends.

## B. Naming

9. Write reserved words in lowercase and identifiers in `Mixed_Case` (capitalize each
   underscore-separated word); uppercase acronyms.
10. Separate words with underscores; prefer short synonyms to abbreviations; keep one project
    abbreviation list; never use ambiguous abbreviations (e.g. `Temp`).
11. Choose self-documenting names from the application domain; avoid obscure jargon and never reuse
    one name for different kinds of entity.
12. Name procedures/entries with action verbs, Boolean functions with predicates (`Is_`/`Has_`),
    non-Boolean functions with nouns, and Boolean objects with adjectives/predicates.
13. Name packages with noun phrases (higher-level abstraction than subprograms), tasks with
    active-entity names, and protected units with nouns describing the protected data.
14. Name subtypes with singular general nouns and never reuse a subtype name from package
    `Standard`.
15. Make generic formal names more general than instantiated names; prefix constructors with `New`,
    `Make`, or `Create`.
16. Use named constants, named numbers, and static expressions instead of literals; use
    `Ada.Numerics.Pi`/`e`; group digits with underscores consistently (uppercase `E`, `16#...#`).

## C. Comments

17. Make code self-explanatory; never repeat in a comment what the code already says; explain
    why/how, not what.
18. Put purpose, ownership, and history in a file header; interface, raised exceptions, global
    effects, and performance in a spec header; implementation why/how in a body header.
19. Comment every non-self-explanatory type, object, and exception; document complex data-structure
    semantics and invariants.
20. Minimize embedded comments; comment only non-obvious code and intentional omissions; do not
    paraphrase code or explain remote units.
21. Repeat the unit name in a comment after `begin` when declarations precede it; annotate `else`
    and long `end if`/`end case` with the governing condition.

## D. Types and data structures

22. Use enumeration types instead of numeric codes; use representation clauses only to match
    external devices.
23. Derive new types covering the full value domain including boundaries, then constrain with
    subtypes; limit scalar ranges to the application domain.
24. Derive rather than extend when no components are added; use subtype constraints rather than
    anonymous array types; avoid anonymous array types for data passed as a whole.
25. Prefer controlled types over limited private, limited private over private, and private over
    non-private; export only needed operations; prefer abstract tagged dispatching over
    access-to-subprogram callbacks.
26. Use records for heterogeneous related data, factor large records into subrecords, and use
    discriminants for variant or dynamically sized data; use modular types (not Boolean arrays) for
    bit operations.
27. Initialize every access value, deallocate explicitly, never leave dangling references, and
    handle `Storage_Error`; use controlled types for private types managing dynamic data.

## E. Expressions, control flow, and parameter lists

28. Use `'First`, `'Last`, `'Range`, and `'Length` instead of numeric literals or `'First .. 'Last`.
29. Parenthesize ambiguous or evaluation-order-dependent subexpressions; use `and then`/`or else`
    when the right operand may fail; compare reals with `<=`/`>=`, not `=`; keep flags/names
    positive.
30. Use `case` instead of long `if`/`elsif` chains where possible; minimize `others`; do not use
    ranges of enumeration literals in `case`.
31. Prefer `for` loops; use `while` when the iteration count is unknown; use a plain loop with
    `exit when` for complex cases; avoid `exit` inside `for`/`while`.
32. Name nested loops and any loop containing an exit; name every exit from nested loops; never use
    `goto`; minimize `return` statements.
33. Use blocks to localize declarations, renamings, and exception handlers; minimize nesting depth
    of expressions and control structures.
34. Use array slices instead of copy loops; use aggregates instead of field-by-field assignment or
    temporary records; consider bounds on loops and recursion.
35. Use named association for infrequent or wide calls, literal/expression actuals, generic
    instantiations, and non-default optional parameters; use positional only for conventional
    ordering.
36. Put default parameters at the end; show `in`/`out` mode on every procedure and entry parameter;
    use the most restrictive mode; give formals descriptive names.

## F. Subprograms, packages, and exceptions

37. Give each subprogram one action; use a function for a single-value purpose; minimize function
    side effects; use a parameterless function when the value changes or should be inherited.
38. Keep package spec and body in separate files with consistent names; minimize subunits and prefer
    child library units, each in its own file.
39. Make each package serve one purpose; avoid unrelated declarations and package-spec variables;
    minimize spec contents and `with` clauses; hide internals in the body or private children.
40. Encapsulate machine and implementation dependencies in packages or subprograms; hide details
    likely to change.
41. Use packages with private or tagged types for abstract data types; use child packages for
    subsystem extensions and public/private children to control visibility.
42. Avoid or minimize `use` clauses; use package renaming or `use type` for operators; limit
    rename/use scope to the minimum; rename long or nondescriptive names locally.
43. Overload only widely used, similar operations; preserve conventional operator meanings; define
    equality for private types as an equivalence relation.
44. Give every optional end construct its name (package, task, subprogram, accept, protected unit).
45. Declare and document every exception a unit can raise; do not raise predefined or
    implementation-defined exceptions; do not use handlers as `goto`; reserve `others` for
    unenumerable cases and log `Exception_Name`/`Message`; never let exceptions escape the
    abstraction.
46. Isolate `Unchecked_Conversion`, `Unchecked_Deallocation`, and `Unchecked_Access` in package
    bodies; use `'Valid`; never suppress exception checks during development.

## G. Concurrency

47. Use protected objects for shared data and synchronization, encapsulated in a package; never use
    unprotected shared variables, global variables in barriers, or side-effect barrier expressions.
48. Use tasks for active entities; keep rendezvous and select loops minimal; handle
    `Tasking_Error`/`Program_Error`; do not rely on priorities, delays, or
    `'Count`/`'Callable`/`'Terminated`.
49. Minimize dynamically created tasks; configure tasks/protected objects with discriminants; use
    `delay until` rather than `delay`, no busy-waiting, and no potentially blocking call inside a
    protected operation.

## H. Portability

50. Do not rely on numeric limits beyond the RM minimums (Integer 16 bits, Float 6 digits, Duration
    ±86_400 s); avoid vendor packages, implementation pragmas, package `System`, and machine-code
    inserts; use annex-defined features and document any annex use.
51. Isolate nonportable features (representation/address clauses, `Interfaces` Import/Export,
    `Command_Line`) in dedicated packages and flag them with comments.
52. Do not depend on parameter-passing mechanism or evaluation order; close files explicitly; avoid
    I/O on access types; use `Stream_IO` only when required.

(52 rules; A=8, B=8, C=5, D=6, E=9, F=10, G=3, H=3.)

---

## Modern Ada delta (Ada 2012 / 2022 practice)

Marked `[addition]` = not in the guide; `[guide]` = guide already says something but weaker.

- **Aspects and contracts** `[addition]`: use `Pre`, `Post`, `Predicate`, `Static_Predicate`,
  `Type_Invariant`, `Default_Component_Value`, `Ghost`, `SPARK_Mode` on specs. The guide only asks
  for pre/postconditions and exceptions documented in header comments (rule 18/45).
- **Contracts over comments** `[addition]`: express interface guarantees as checked `Pre`/`Post`
  aspect contracts, and prove them with SPARK/GNATprove; keep comments for intent, not enforceable
  preconditions.
- **Ada.Containers** `[addition]`: use `Ada.Containers.Vectors`, `Maps`, `Sets` (bounded and
  unbounded) instead of hand-rolled arrays/linked lists; the guide's manual access-type data
  structures and `Unchecked_Deallocation` advice predate the containers library.
- **Controlled types for RAII** `[guide]` + `[addition]`: guide says derive from controlled types
  for initialization and dynamic data (rules 25, 27); the modern practice of using
  `Limited_Controlled`/`Finalize` for automatic resource release (files, handles, locks) is an
  addition. Also `Ada.Finalization.Limited_Controlled` and `Ada.Task_Initialization` era concepts.
- **Expression functions, conditional expressions, quantifiers, membership tests** `[addition]`:
  `function F (X : T) return U is (expr);`, `if ... then ... else ...`, `for all`/`for some`,
  `X in A | B`, delta aggregates (Ada 2022), and user-defined iterators (`Iterable` aspect). The
  guide assumes full bodies and loops.
- **SPARK subset** `[addition]`: mark provable cores `SPARK_Mode => On`, use
  `pragma Assert`/`Loop_Invariant`, and run GNATprove in CI; the guide only warns about erroneous
  execution and `'Valid`.
- **Style and warning switches** `[addition]`: enforce rules 1–8 mechanically with GNAT style checks
  (`-gnaty3`, `-gnatyM`, `-gnaty` letter flags, e.g. `-gnaty3abcefhiklmprstx`), warnings
  `-gnatwa`/`-gnatwae`, `-gnatwe` (warnings as errors), and `-gnat2022`.
- **Alire / gprbuild** `[addition]`: manage dependencies, toolchains, and builds with Alire
  (`alr.toml`) and GPR projects; pin compiler and style checks in CI. The guide predates the package
  ecosystem.
- **Ada 2022 concurrency** `[addition]`: task interfaces, `synchronized` interfaces, parallel loops
  (`parallel for`/`for some`), protected objects with `Try_*`/`From_...` aspects, and `Ada.Task_...`
  additions; the guide only covers Ada 95 tasks/protected types.
- **Named access types / anonymous access parameters** `[addition]`: the guide's only anonymous-type
  rule is for arrays (rule 24); modern Ada 2012 code permits anonymous access parameters and
  anonymous access-to-subprogram types where a named type adds no value, though named types remain
  preferred for stored data.

---

## Guide advice that is outdated or contested today

- **72-character line limit** (rule 3): rationale is punch cards, tape records, and 80-column
  terminals. Many modern Ada projects allow 79–120 columns; GNAT's default style check is 79
  (`-gnatyM79`). Pick one project value and enforce it.
- **"Avoid dependence on deallocation" / "Do not rely on memory deallocation"** (rule 27):
  containers and controlled types depend on finalization/deallocation internally; the advice is
  still right for manual `Unchecked_Deallocation`, but misleading as an absolute.
- **"Avoid/minimize use clause"** (rule 42): still common in safety-critical code, but `use type`
  and tightly localized `use` are accepted modern practice; GNAT style does not forbid them.
- **3-space indentation** (rule 2): GNAT's default and still common, but the guide itself notes the
  number matters less than consistency; 2- or 4-space projects are not wrong.
- **"Use limited private in preference to private"** (rule 25): modern practice often prefers
  private plus controlled/limited controlled only when finalization is needed; blanket
  limited-private can hurt usability (no assignment).
- **"Avoid dynamically allocated data structures" / access-type caution** (rules 26–27): Ada 2012
  containers and access types make heap use routine; the guiding principle is ownership (controlled
  types, containers) rather than avoiding heap altogether.
- **"Use abstract tagged types and dispatching rather than access-to-subprogram"** (rule 25):
  callbacks via access-to-subprogram or generic formal subprograms are idiomatic today; dispatching
  is preferred only for open-ended polymorphism.
- **Reserved words lowercase / identifiers Mixed_Case** (rule 9): the guide presents this as an
  instantiation, not a language rule; Ada is case-insensitive, the RM uses bold lowercase, and some
  shops use all-uppercase or snake_case consistently. Choose one and enforce it.
- **No casing rule for acronyms length** (rule 9): the guide says uppercase acronyms, but current
  Ada community style often prefers `Http`/`Https` (only first letter capitalized) to avoid
  `HTTP_Request` vs `Http_Request` churn; treat as project choice.
- **Guide's Ada revision status**: preface claims an update to Ada 2012, but the background admits
  no formal update after Ada 95; chapters 8–10 and the OO chapter are thin or absent as browsable
  subpages, so modern OO (interfaces, multiple inheritance via interfaces, prefixed calls) and
  containers/aspects are not covered.
- **Comments in headers vs tooling** (rule 18): still useful, but generated documentation (GNATdoc,
  SPARK contracts) now complements or replaces hand-maintained header tables; avoid duplicating what
  aspects/tooling express.
- **No guidance on integer overflow / checked arithmetic defaults**: the guide discusses erroneous
  execution but not modern `-gnato` overflow checks or `Assertion_Policy`; treat as a gap.

---

## I. Testing doctrine [addition]

53. Every bug fix ships a regression test proven red before the fix and green after; keep the
    failure evidence.
54. Tests are deterministic: no wall-clock races, no external network (loopback only), fixed seeds
    and inputs.
55. Tests are idempotent: rerunnable in any order; clean up child processes, temp files, and
    terminal state.
56. Headless by default; terminal lifecycle covered by a pty integration harness; CI runs the full
    suite per supported platform.
57. Never disable or weaken a test to pass; fix the code or the test honestly. Done claims require
    test links.
