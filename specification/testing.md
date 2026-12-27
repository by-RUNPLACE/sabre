# Testing and the test harness

Specification version 0.1.

Implementation state: there is no SABRE compiler, no `sabre` or `sabrec`
executable and no `sabre-test`. The only runnable implementation is the stage0
seed (`bootstrap/stage0/seed.exe`, a 61952-byte (0xF200) PE32+ for Windows
x64), and the
only test suites are seven PowerShell harnesses under `tests/` (§13). No `check`
item is executed anywhere: stage0 rejects `check` declarations. This document is
a design contract for the testing model and the harness; it does not describe
existing behavior.

Related documents: [`README.md`](README.md) (versions and conformance),
[`tooling.md`](tooling.md) (CLI, the `sabre test` surface),
[`packages.md`](packages.md) (§4.3 test paths, §9 driver commands),
[`compiler-api.md`](compiler-api.md) (machine output, JSON rules,
§11 determinism), [`diagnostics.md`](diagnostics.md) (identifier scheme),
[`semantics.md`](semantics.md) (the `check` item and the meta system),
[`const-eval.md`](const-eval.md) §5 (`check` items),
[`sir.md`](sir.md) §10.6 (SIR golden files), [`abi.md`](abi.md) (targets and
layout), [`../tests/README.md`](../tests/README.md) and
[`../STATUS.md`](../STATUS.md).

## 0. Markers

Every normative point carries one marker, with the meaning used in
[`packages.md`](packages.md) §0 and [`sir.md`](sir.md) §1.1:

- **[DECIDED]** - normative. An implementation MUST follow it. It means
  decided by a normative document, not implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not normative,
  may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The T-numbers refer to §15. An implementation MUST
  NOT assume an answer.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposal, not the language today.

A statement marked [DECIDED] with an owner document in brackets is that
document's decision, cited here, not a new one. Where the owner is a repository
document (`tests/README.md`, `targets/README.md`, `benchmarks/README.md`), the
marker means repository policy, not a language decision.

## 1. Scope and terms

### 1.1 Scope

[PROPOSED] This document covers:

- the in-language test forms: the `check` item, contract-related testing and
  expected failures;
- test discovery for packages: unit tests inside modules, integration tests in
  the tests directory, doctests and naming;
- the test harness: registration, filtering, parallelism, timeouts, exit codes
  and structured output;
- UI and golden tests, their layout, normalization and blessing policy;
- SIR, MIR, assembly, codegen and ABI golden tests;
- coverage instrumentation and aggregation;
- fuzzing, property testing and benchmarks in outline;
- cross-target testing and skip/parse-only directives;
- CI expectations;
- test-related diagnostics;
- what exists today versus what is specified only.

It does not define the meaning of a `check` body beyond the existing documents,
the full `sabre` CLI ([`tooling.md`](tooling.md)), package layout
([`packages.md`](packages.md)), the diagnostic JSON schema
([`diagnostics.md`](diagnostics.md), [`compiler-api.md`](compiler-api.md)) or the
object formats ([`abi.md`](abi.md)).

### 1.2 Terms

| Term | Meaning |
| --- | --- |
| test case | One runnable unit of testing: one `check` block, one golden case, one compile-fail case, one benchmark invocation. |
| test suite | A set of cases with one runner and one expectation format. |
| test binary | The executable the harness builds from a package's test configuration. |
| harness | The program that discovers, runs and reports cases (`sabre-test` in the specification). |
| golden test | A case whose expected output is stored as a file and compared byte for byte after the normalization of §6.4 or §7. |
| blessing | Regenerating an expected file from a real run, after showing the diff. |
| directive | A harness instruction attached to a case, for example `PARSE-ONLY` or a target requirement. |
| filter | The optional argument of `sabre test [filter]` that selects a subset of cases. |
| parse-only | A case that must parse and exit successfully; semantics are not asserted. It is not a skip. |
| skip | A case deliberately not run, reported with a reason. It is never reported as passed. |
| known-fail | A recorded defect: the case is expected to fail in one exact way and is reported as `KNOWN-FAIL`, never as `PASS`. |
| target | A target triple, `<arch>-<os>[-<environment>]` ([`targets/README.md`](../targets/README.md)). |
| host | The machine and OS running the compiler. |

## 2. In-language test forms

### 2.1 The `check` item

[DECIDED, `grammar.ebnf`] A `check` declaration is
`check_decl = "check", text_literal, block ;`. It is a top-level declaration
(through `declaration` in `top_level`). It has no parameters, no return type and
no generic parameters. The text literal is its name.

[DECIDED, `modules.md` §3.1] `check` is not addressable from source, and
visibility has no effect on it: `expose check "x" { }` parses but exposes
nothing. It has no DefPath, and [`mangling.md`](mangling.md) §2.1 proposes no
symbol of its own for a `check` block. The harness identity of §2.2 is
therefore not a linker symbol.

[DECIDED, `semantics.md` Tests] `check` blocks are compiled only by
`sabre test` (`sabre-test`). Each block is one test case. `expect` comes from
`testing.expect` and fails the test with its source location.

[DECIDED, `const-eval.md` §5] The body is compiled as an isolated test function
and runs on the normal runtime with normal semantics, including ownership,
cleanup and panics. A failed `expect` is a test failure, not a compile error.
The body is not const-evaluated and produces no compile-time value. In test mode
ordinary type, ownership and runtime errors apply.

[PROPOSED, `sir.md` §11.1] A `check` body lowers to a test function carrying a
`test` attribute. The attribute set is open.

[PROPOSED] In a build that does not run tests, `check` items are parsed but not
type-checked or evaluated, so a broken test does not break a normal build. This
is the proposal of [`const-eval.md`](const-eval.md) §5.2; whether a normal build
type-checks `check` bodies is [OPEN] C3 there.

### 2.2 Registration and identity

[PROPOSED] A `check` is identified inside the harness by
`(module key, ordinal)`, where `ordinal` is its zero-based position among the
`check` declarations of that module in source order. Its display name is
`<module path>::<check name>`, for example `parser::empty input`. This identity
is harness-level; it is not a `DefPath` and not a symbol.

[PROPOSED] `check` names need not be unique. Two blocks with the same text
literal are two cases with different ordinals, and a filter that matches the
name selects both. [OPEN] T2: whether duplicate display names are an error
instead.

[OPEN] T2: whether a `check` body may use `give`, what a `give` with a value
means when the test has no declared return type, and whether test functions
return `()` or a test result type.

### 2.3 Assertions

[DECIDED, `semantics.md`] `expect` comes from `testing.expect` and fails the
test with its source location.

[OPEN] The exact signature and behavior of `testing.expect` are standard
library design and are not written yet: whether it takes `Bool`, an error
payload or a message; whether it returns `()` or `Never`; and which other
assertion routines exist. A failed `expect` is a panic-class event; the runtime
proposal gives a panic the process exit code 101
([`runtime.md`](runtime.md), §3.1). The harness maps that to a failed test, not
to an internal error.

### 2.4 Isolation and outcome

[DECIDED, `tooling.md`] `sabre-test` runs each `check` in isolation.

[PROPOSED] Isolation means one process per test case. SABRE panics abort the
process and do not unwind ([`runtime.md`](runtime.md) §3.1), so process
isolation is the only mechanism that survives a panic, a trap or a call to a
process-exit routine. The harness starts the test binary with the case's
identity, gives it a fresh working directory, waits, and reads its exit code and
captured streams.

[PROPOSED] Outcomes:

| Status | Condition |
| --- | --- |
| `passed` | the test process exits 0 |
| `failed` | the test process exits non-zero, panics or traps |
| `timed-out` | the process did not finish within the timeout (§4.6) |
| `skipped` | a directive excluded the case (§10.3) |
| `errored` | the harness could not run or classify the case (missing binary, unreadable result) |

[OPEN] T3: whether isolation is process-per-test or one process for the whole suite with per-test recovery. [OPEN] T2: the exact exit-code mapping.

### 2.5 Test declarations and expected failures

Fact: in grammar 0.1 the only test declaration is `check`. There is no
`should_fail`, `ignore`, `#[...]` attribute or second test keyword, and a
`check` has no parameters.

[PROPOSED] An expected failure is a case whose only acceptable result is a
failure of one exact kind: a specified panic message, a specified exit code or a
specified diagnostic id. It is reported as `expected-fail` and never as
`passed`. If it starts passing, the run fails and the case must be updated,
matching the repository's `KNOWN-FAIL` rule (§10.3).

[OPEN] T6: the syntax. Options are a new keyword form, an attribute (which
requires an attribute grammar that does not exist), a field in a test manifest,
or nothing at all. Until it is decided, an expected failure MUST NOT be encoded
as a passing test.

Fact: the repository's `KNOWN-FAIL EXIT <n>` (in `tests/e2e/manifest.txt`) is a
harness label for a recorded stage0 defect, not a language feature. It is
reported as `KNOWN-FAIL`, never as `PASS` ([`../tests/e2e/README.md`](../tests/e2e/README.md)).

### 2.6 Contract testing: `requires` and `ensures`

[DECIDED, `types.md`] A contract declares required routines, default routines
and associated types. A type gains an implementation through
`extend Type conforms Contract`. Conformance is a compile-time, type-level
fact; calls through a contract type use a vtable.

Fact: there is no `requires` or `ensures` clause in SABRE 0.1. Neither word is
in the declaration keyword table of [`lexical.md`](lexical.md), neither appears
in `grammar.ebnf`, and no document defines a precondition or postcondition
clause. Contracts in 0.1 are sets of routines and associated types, not
assertion clauses.

[PROPOSED] Contract testing in 0.1 therefore means a `check` that exercises a
routine of a conforming type, or a routine through a contract object, and
asserts its documented result. There is no clause to evaluate.

[PROPOSED, requires a grammar change] If `requires`/`ensures` clauses are ever
added:

- `requires` is evaluated on routine entry, before the body, against the
  parameters and `self`;
- `ensures` is evaluated on every normal return, against the parameters, the
  return value and the post-state;
- a clause is a pure expression of type `Bool`; it may not mutate, perform I/O
  or call a routine with side effects;
- a violation is a test failure in test builds, carrying the clause's span, the
  argument values and the return value; it is not a type error;
- clauses are checked only in test and contract-checking builds, never in the
  default release build, because they may be arbitrarily expensive;
- a static prover (if any) is separate from run-time checking.

[OPEN] T7: the syntax, whether an `old(expr)` form exists, whether violations
abort the process or are reported as a recoverable test failure, whether
clauses are inherited by implementations, whether a contract's default routine
gets clauses, and whether clauses ever affect a non-test build. None of this is
assumed.

## 3. Test discovery in packages

### 3.1 What is decided

[DECIDED, `tooling.md`] `sabre-test` discovers every
`check "name" { ... }` block.

[DECIDED, `packages.md` §4.3] The manifest has `paths.tests` (example value
`tests`). [`packages.md`](packages.md) records that no document gives its
semantics. It proposes that `paths.tests` is scanned for test modules, which
are compiled in the test configuration with dev-dependencies available, and
that the cases are the `check` blocks discovered by `sabre-test`.
[`packages.md`](packages.md) P16 is [OPEN]: whether test files are ordinary
modules with headers, how they are named, and whether `sabre test` compiles
every `.sabre` file under `paths.tests` or only files reachable from a test
root.

### 3.2 Proposed discovery rules

[PROPOSED] The following rules resolve P16; they are not normative until
[`packages.md`](packages.md) records the answer.

| Kind | Where | What is a case |
| --- | --- | --- |
| unit test | a module of the package under test, reachable from its root module | every `check` item in that module |
| integration test | a module under `paths.tests` | every `check` item in that module |
| doctest | a code example in a documentation comment | not specified; see below |

- Unit tests are `check` items inside ordinary source modules. They are
  compiled only in the test configuration, with `devDependencies` available,
  and are not part of the library export map.
- Every `.sabre` file under `paths.tests` is an ordinary module with a module
  header, compiled as part of the test configuration. A test file needs no
  `unit main`. The harness supplies the entry point.
- Test modules never appear in the export map and are never built by
  `sabre build` or published.
- A test file with no `check` contributes no cases but is still compiled; a
  compile error in it fails the test run.
- `check` items in dependencies are not run. [OPEN] whether an
  `--include-dependencies` mode exists; it is not in [`tooling.md`](tooling.md).
- A `check` in a module that is reachable only from `paths.tests` is an
  integration test; a `check` in a source module is a unit test. The
  distinction is provenance, not syntax.
- Test modules use the same module identity `(package, module path)` as any
  other module. [OPEN] T9: what happens when a file under `paths.tests`
  declares a module path that already exists under `src` (a likely E2012
  `duplicate-module`).

### 3.3 Naming

[PROPOSED] File names under `paths.tests` are free: any `*.sabre` file is
scanned, with no required prefix or suffix. The module path comes from the
header, or from the file path when there is no header, as for any module
([`packages.md`](packages.md) §4.1). Case filters operate on the display name of
§2.2.

Fact: the repository's own suites use `NN_description.sabre` (spec, e2e,
compile-fail), `<module>_<routine>.sabre` (unit) and an inline case table
(stage0). Those are suite conventions, not package discovery rules.

### 3.4 Doctests

[OPEN] T8: whether documentation examples are compiled and run. No doc-comment
syntax is specified: [`lexical.md`](lexical.md) defines `//` and nested `/* */`
comments only, and [`tooling.md`](tooling.md) says documentation is generated
from the AST and lists a symbol with no doc comment with an empty documentation
string. There is no doctest runner, no example marker and no expected-output
convention. An implementation MUST NOT invent one.

### 3.5 Dev-dependencies

[PROPOSED, `packages.md` §3.6] Dev-dependencies are available to test, check,
doc and example builds and are not propagated to dependents. They are resolved
and locked like normal dependencies, so `sabre test` works offline with a
complete lockfile.

## 4. The test harness

### 4.1 Command surface

[DECIDED, `tooling.md`] The command is `sabre test [filter]`. Global options
are `--manifest-path`, `--offline`, `--json`, `--verbose`,
`--color`, `--help` and `--version`.

[DECIDED, `tooling.md`] The human report is:

```
PASS  addition
FAIL  parser::empty input
       tests/parser.sabre:12:5: expected 1, found 0
1 passed, 1 failed
```

[DECIDED, `tooling.md`] Exit codes: 0 all passed, 1 failures, 2 internal error.
`--json` emits one record per test with name, file, span, status, message and
duration.

[DECIDED, `compiler-api.md` §3.1] Machine output goes to stdout; human text and
progress go to stderr when a machine format is selected. Exit codes are 0
success, 1 user error or failing tests, 2 internal error.

[PROPOSED] Additional options, none of which exists today:
`--jobs <n>`, `--test-timeout <seconds>`, `--no-run` (build only),
`--list` (list selected tests), `--exact` (filter is an exact name),
`--coverage`, `--message-format=json` and
`--bless` for golden suites. Option spelling is presentation, not contract
([`compiler-api.md`](compiler-api.md) §3.4).

### 4.2 Registration

[PROPOSED] One invocation:

1. resolves the package graph and builds the test configuration (§3.5);
2. links one test binary per package, target triple and profile;
3. enumerates every `check` item in the binary, in module order and then
   declaration order, assigning the identity of §2.2;
4. applies directives (§10.3) and the filter (§4.4);
5. runs the selected cases;
6. reports every case, including skipped ones;
7. exits 0, 1 or 2.

[PROPOSED] A compile error anywhere in the test configuration fails the command
before any case runs, with exit 1 and the diagnostics in the normal compiler
form. There is no partial run after a failed build. [OPEN] T3: whether a test
file that fails to compile can be reported per file while other files still run.

[PROPOSED] Registration is deterministic: the same sources, filter and
directives produce the same case list and the same report order, independent of
parallelism.

### 4.3 Selection

[PROPOSED] Directives (§10.3) and the filter (§4.4) are applied before any case
runs. A case excluded by a skip directive is still reported, with its reason; a
case excluded by the filter is not reported at all, because it was never
selected. The selected set and the report order are deterministic (§4.2).

### 4.4 Filtering

[OPEN] T1: the meaning of `[filter]`. [`tooling.md`](tooling.md) gives the
argument no semantics.

[PROPOSED] The filter is a case-sensitive substring match against the display
name `<module path>::<check name>`. `--exact` changes it to an exact match.
There is no regular-expression mode and no second filter. A filter that selects
nothing runs nothing. [OPEN] T10: whether that is exit 0 with a warning
(`no-tests-discovered`) or exit 1.

### 4.5 Parallelism

[OPEN] T3: the execution model. [`tooling.md`](tooling.md) has `--jobs` for
`sabre build` only, and gives no parallelism rule for tests.

[PROPOSED] Cases run in parallel, each in its own process (§2.4), with
`--jobs <n>` bounding concurrent processes and the default the number of
logical processors. Every case gets its own scratch working directory. Cases
must be independent: a case that depends on another case's filesystem or
process state is invalid. A `serial` directive would be a later addition. The
report order is always the canonical order of §5.5, never completion order, so
parallelism cannot change the output ([`compiler-api.md`](compiler-api.md)
§8.4 applies by analogy).

### 4.6 Timeouts

[OPEN] T4: no timeout is specified.

[PROPOSED] Each case has a wall-clock timeout, default 60 seconds, overridable
with `--test-timeout <seconds>`; 0 disables it. On expiry the harness terminates
the process tree, records `timed-out` with the elapsed limit, and the command
exits 1. A timeout is a failed test, not an internal error. The timeout applies
to one case, not to the whole run. [OPEN] whether the default differs for
benchmarks and fuzz targets.

### 4.7 Exit codes and output

[DECIDED, `tooling.md`, `compiler-api.md` §3.1] 0 all passed, 1 failures, 2
internal error.

[PROPOSED] Details:

| Condition | Exit |
| --- | --- |
| every selected case passed or was skipped by a directive | 0 |
| any case failed or timed out | 1 |
| the harness itself could not build, register or report | 2 |
| no cases selected | [OPEN] T10 |
| interrupted by the user | [OPEN] T10; a conventional 130 is not specified |

- A skipped case is not a failure, but it is reported and counted. "No hidden
  skips" is the repository rule ([`../tests/README.md`](../tests/README.md)).
- Human output goes to stdout when no machine format is selected; with `--json`
  the report goes to stdout and progress to stderr.
- `--color` affects human output only; machine output has no ANSI escapes
  ([`compiler-api.md`](compiler-api.md) §4.6 rule for rendered text).

## 5. Structured output

### 5.1 Relation to `compiler-api.md`

[PROPOSED] The test report is a machine document of the compiler API family and
follows [`compiler-api.md`](compiler-api.md):

- a top-level integer `schema` major, required, with no minor component
  ([`compiler-api.md`](compiler-api.md) §2.2);
- the compatibility rules of [`compiler-api.md`](compiler-api.md) §2.3: within
  a major, fields are never removed or retyped, optional fields are omitted
  rather than `null`, and consumers ignore unknown fields;
- canonical serialization of [`compiler-api.md`](compiler-api.md) §3.3: UTF-8
  without BOM, LF, two-space indentation, fixed member order, no duplicate
  keys, `/` path separators, package-relative paths;
- the path and hash rules of [`compiler-api.md`](compiler-api.md) §11.2;
- no timestamps, process ids, thread ids, host names or absolute paths.

Fact: [`compiler-api.md`](compiler-api.md) §12.1 does not list a test-report
schema, and A12 there records that the test-runner JSON has no schema yet.
[`tooling.md`](tooling.md) requires a `duration` per record, while
[`compiler-api.md`](compiler-api.md) §11 forbids volatile content in stable
documents. This document treats the duration as explicitly volatile (§5.4).
That split needs the compiler-api owner's agreement ([OPEN] T5).

### 5.2 Envelope [PROPOSED]

```json
{
  "schema": 1,
  "compiler": { "name": "sabrec", "version": "0.1.0", "commit": "" },
  "command": "test",
  "tests": [],
  "summary": { "passed": 0, "failed": 0, "skipped": 0, "timedOut": 0, "total": 0 }
}
```

| Field | Type | Required | Meaning |
| --- | --- | --- | --- |
| `schema` | integer | yes | test report major; `1` |
| `compiler` | object | yes | `{name, version, commit}` as in the other documents |
| `command` | string | yes | `"test"` |
| `filter` | string | no | the filter argument, omitted when absent |
| `tests` | array | yes | test records, §5.3 |
| `summary` | object | yes | counts, §5.5 |

### 5.3 Test record [PROPOSED]

```json
{
  "name": "parser::empty input",
  "kind": "check",
  "file": "tests/parser.sabre",
  "span": {
    "start": { "byte": 120, "line": 12, "column": 5 },
    "end":   { "byte": 160, "line": 12, "column": 40 }
  },
  "status": "failed",
  "message": "expected 1, found 0",
  "durationMs": 12,
  "exitCode": 101
}
```

| Field | Type | Required | Meaning |
| --- | --- | --- | --- |
| `name` | string | yes | display name, §2.2 |
| `kind` | string, open enum | no | `check`, `doctest`, `golden`, `fuzz`, `property`, `benchmark`; `check` is the only form specified today |
| `file` | path | yes | package-relative source path |
| `span` | Span | yes | the `check` declaration, in the shape of `compiler-api.md` §4.3 |
| `failureSpan` | Span | no | the failing `expect`, panic or trap location, when known |
| `status` | enum | yes | §5.3.1 |
| `message` | string | yes | empty on pass; the failure text, or the skip reason (never empty for a skip) |
| `durationMs` | integer | yes | wall-clock duration in milliseconds; volatile, §5.4 |
| `exitCode` | integer | no | the test process exit code, when a process ran |

[PROPOSED] `file` and the spans are package-relative and use `/`, so a report
does not depend on where the package is checked out
([`compiler-api.md`](compiler-api.md) §11.2).

#### 5.3.1 Status enum [PROPOSED]

Closed enum: `passed`, `failed`, `skipped`, `timed-out`, `expected-fail`,
`errored`. `expected-fail` requires the expected-failure form of §2.5; it is
not available today. `errored` means the harness could not run or classify the
case and the command exits 2.

### 5.4 Determinism and the duration field [PROPOSED]

Everything except `durationMs` is deterministic for the same inputs, filter
and directives: same records, same order, same messages. `durationMs` is an
explicitly volatile field: it is excluded from golden comparison and from any
hash of the report, by analogy with the single volatile field of
[`compiler-api.md`](compiler-api.md) §11.3. A consumer MUST NOT depend on it.

### 5.5 Ordering and summary [PROPOSED]

Records are ordered by `file` (byte-wise), then `span.start.byte`, then `name`
(byte-wise), matching the diagnostic order of
[`compiler-api.md`](compiler-api.md) §4.7. A consumer MUST NOT reorder before
comparing.

`summary` counts every record once:
`{ "passed": n, "failed": n, "skipped": n, "timedOut": n, "total": n }`.
Whether `expected-fail` counts as passed or as its own field is [OPEN] T6.

### 5.6 Stream mode [PROPOSED]

[`compiler-api.md`](compiler-api.md) §8.1 selects `--message-format=json` on
build, check, test and doc commands, and its artifact `kind` enum contains
`test-report`, but no test record is defined there. [OPEN] T5.

[PROPOSED] In stream mode each record is one compact NDJSON object with
`reason` and `schema: 1`: `test-started`, `test-finished` (the §5.3 record),
and a final `test-run-finished` carrying the §5.2 summary and exit code.
`reason` is an open enum, so a consumer ignores records it does not know
([`compiler-api.md`](compiler-api.md) §8.1). The stream is buffered into
canonical order, never completion order.

### 5.7 Schema file [PROPOSED]

`test-report.schema.json`, `$id urn:sabre:schema:test-report:1`, would join the
files of [`compiler-api.md`](compiler-api.md) §12.1 and follow its §12.2
content rules. It does not exist. A report that fails validation is
`test-report-invalid` (§12.3).

## 6. UI and golden tests

### 6.1 Definition

[PROPOSED] A UI test runs a command and compares its human-facing output and
exit code: rendered diagnostics, help text, error text, progress lines and
warnings. A golden test compares any stored expected artifact (UI output, SIR,
object bytes, ABI layout). The UI test is therefore a golden test whose
artifact is text written for a human.

### 6.2 Layout [PROPOSED]

One directory per case, following the existing `tests/compile_fail` shape
(`cases/<name>.sabre` plus `expected/<name>.out`) rather than one central
manifest:

```
tests/ui/<case>/
    input.sabre          # or input.txt / a directory of inputs
    args.txt             # optional: one command-line argument per line
    stdin.bin            # optional
    expected/
        stdout
        stderr
        exit
```

- `expected/stdout` and `expected/stderr` are raw bytes for binary output, or
  text compared after §6.4.
- `expected/exit` is a decimal integer and one trailing LF.
- A target-specific expectation lives under `expected/<triple>/` and overrides
  the default for that target.
- A case that needs several files uses an `input/` directory instead of
  `input.sabre`.

[OPEN] T11: directory-per-case versus a manifest line per case. The existing
suites use manifests (spec, e2e) and expected files (compile-fail); nothing
decides for the SABRE-native harness.

### 6.3 What is asserted [PROPOSED]

1. The process exit code equals `expected/exit` exactly.
2. Stdout equals `expected/stdout` after normalization.
3. Stderr equals `expected/stderr` after normalization.
4. For a compiler invocation, an expected exit of 0 is an accept case and an
   expected non-zero exit is a reject case. A reject case that exits 0 is a
   failure even if the output matches. A case that runs a program rather than
   the compiler records that program's exit code and is not classified as
   accept or reject.

Fact: the current `tests/compile_fail` runner concatenates stdout and stderr
and compares them with one expected file, because the seed writes diagnostics
to stdout. [PROPOSED] The SABRE-native harness keeps the streams separate,
because [`compiler-api.md`](compiler-api.md) §3.1 assigns machine output to
stdout and human output to stderr; concatenating them loses that distinction.

### 6.4 Normalization

[DECIDED, precedent] CRLF is normalized to LF before comparison. This is the
rule of [`sir.md`](sir.md) §10.6, [`compiler-api.md`](compiler-api.md) §11.4
and the existing compile-fail runner.

[PROPOSED] The complete normalization set for UI golden text:

1. Line endings: CRLF and lone CR become LF. Binary streams (declared by the
   case) are compared byte for byte and are not normalized.
2. Paths: the package root becomes `<root>` and the per-run scratch directory
   becomes `<scratch>`; backslashes become `/`; a `X:` drive prefix is removed.
   Diagnostic paths are already package-relative
   ([`compiler-api.md`](compiler-api.md) §11.2), so this rule mainly covers
   rendered text and program output.
3. Backtraces: addresses (`0x...`), module offsets, thread ids and frame
   addresses are removed; symbol names and `file:line:column` locations stay;
   frame order is unchanged.
4. Values that genuinely vary between machines (process id, temporary file
   names) are replaced by a named placeholder only when the case declares them.
   They are not normalized globally, because that would hide nondeterminism.

[PROPOSED] Nothing else is normalized. In particular the harness does not trim
whitespace, does not collapse blank lines, does not renumber spans and does not
rewrite diagnostic ids, names or messages. A trailing newline is significant:
the absence of a final LF is a difference. This is stricter than the current
`tests/spec` runner, which calls `TrimEnd` on output; that leniency belongs to
the seed harness, not to a diagnostic golden test.

[OPEN] T11: the exact backtrace format. No SABRE backtrace format is
specified; [`runtime.md`](runtime.md) gives the panic outcome, not the rendering.

### 6.5 Blessing policy

[PROPOSED, generalizing `../tests/compile_fail/README.md`] Blessing regenerates
expected files from a real run with `-Bless`; it prints the diff between the old
expected text and the actual output first, then writes the file. It only
refreshes cases that still fail in the expected direction; a case that exits 0
stays a failure and gets no expected file. `-Bless` is for accepting a reviewed
change, not for making red tests green.

[PROPOSED] The SABRE harness generalizes this:

- `--bless` prints the full diff before writing anything.
- It writes expected files only for cases that produced the expected outcome
  class: a reject case must exit non-zero; an accept case must exit 0.
- It never blesses a case that changes class (reject to accept, accept to
  reject).
- A missing expected file is a failure unless blessing; an expected file with
  no case is a failure, never silently ignored.
- Blessed files come from a real run. Hand-editing a golden file is not
  allowed ([`sir.md`](sir.md) §10.6).
- CI never blesses.
- The diff and the count of blessed files appear in the run summary.

[OPEN] T11: whether `--bless` rewrites only mismatching cases (as today) or
every case, and whether blessing is per suite or per case.

### 6.6 Existing repository harnesses

Fact: the five suites use several expectation styles, described in §13. The
compile-fail harness is the only one with blessing and with byte-exact expected
files; the spec and e2e harnesses use manifests; the stage0 harness uses an
inline PowerShell case table.

## 7. IR, assembly, codegen and ABI golden tests

### 7.1 SIR text golden files

[PROPOSED, `sir.md` §10.6] SIR golden dumps live next to SIR test cases, one
file per phase, for example `tests/sir/<case>/<phase>.sir`, where `<phase>` is
one of `built`, `analyzed`, `optimized`, `lowered` ([`sir.md`](sir.md) §9.1).

- Comparison is byte-exact after normalizing CRLF to LF. Nothing else is
  normalized: no whitespace trimming, no index renumbering.
- The `sir 0.1` version line is part of every golden file. A format change
  bumps the version and updates all golden files in one reviewed change.
- A golden file is regenerated by the canonical printer and reviewed as a
  diff. Hand editing is not allowed.
- The JSON form (`sabrec ir --json`) follows
  [`compiler-api.md`](compiler-api.md) §5.9: byte-comparable like a SIR golden
  file, CRLF normalized to LF, nothing else. Spans are metadata: with
  `--spans` they are compared in a separate golden file, and the semantic
  golden file is compared without them ([`compiler-api.md`](compiler-api.md)
  §5.8).

### 7.2 MIR

Fact: no MIR format is specified. [`editor.md`](editor.md) §10.4 and S14 record
that machine IR has no specification. [`lints.md`](lints.md) notes that SIR is
the mid-level IR that some other compilers call MIR.

[OPEN] T12: whether a separate machine IR is ever exposed as text. If it is,
it uses the same golden policy as §7.1: one file per phase, CRLF-only
normalization, canonical printer, review by diff, no hand editing. This
document does not define its syntax.

### 7.3 Assembly

Fact: SABRE has no assembly language and no assembler. The bootstrap is
hand-encoded machine code (`seed.hex`); the project forbids using an existing
assembler as part of SABRE's build ([`../compiler/README.md`](../compiler/README.md),
[`../AGENTS.md`](../AGENTS.md)).

[OPEN] T12: whether any textual disassembly is ever a supported output. If a
disassembler dump is added, it is a golden text artifact under the §7.1 rules:
CRLF-only normalization, stable addresses and indices, no host paths. An
external assembler is never used to produce or verify it.

### 7.4 Codegen and object files

[PROPOSED] Golden tests compare the bytes of object files, libraries and
executables per target triple and profile:

```
tests/codegen/<case>/<triple>/<profile>/main.o
tests/codegen/<case>/<triple>/<profile>/main.exe
```

- Comparison is byte-exact with no normalization. Artifact determinism is
  [DECIDED] ([`incremental.md`](incremental.md) §8.1,
  [`compiler-api.md`](compiler-api.md) §11.1): the same inputs produce the same
  bytes regardless of cache, parallelism, paths or time.
- A timestamp in a COFF or PE header is therefore a defect the golden test
  catches; it is not normalized away. [PROPOSED] Object and executable writers
  emit zero or fixed timestamps, no absolute paths and no host names, and a
  deterministic checksum.
- Section contents, headers, symbol tables and relocation tables are all part
  of the comparison. A case with an intentional layout change blesses one
  reviewed diff.
- Golden artifacts are stored by target. A Windows PE is never compared with an
  ELF file.

### 7.5 ABI golden tests

[PROPOSED] ABI tests assert the facts of [`abi.md`](abi.md):

| Test | Artifact |
| --- | --- |
| type size, alignment and field offsets | layout dump per case |
| variant tag, padding and payload offset | layout dump |
| contract object and vtable order | layout dump |
| mangled symbol names and their components | symbol dump |
| parameter passing and return registers per target | call-ABI case |
| `Text`, `Bytes`, slice and array representation | layout dump |

- Golden files are text (or JSON once a dump schema exists), one per target
  triple, with a header line naming `abi`/specification version and the target,
  for example `abi 0.1 target x86_64-windows`. No header format is specified
  today ([OPEN] T12).
- Target facts come from the target triple, never from the host
  ([`const-eval.md`](const-eval.md) §7.2).
- Normalization is CRLF to LF only. Paths are package-relative.
- The ABI has no version field today. [`mangling.md`](mangling.md) M1 is open
  about versioning the symbol scheme, and [`README.md`](README.md) requires the
  previous ABI version to remain documented when the ABI changes. [PROPOSED]
  Golden directories are therefore keyed by a version component
  (`tests/abi/v1/<triple>/...`) and an ABI change adds a version instead of
  overwriting the old files.
- Nothing in this section exists today; there is no ABI dump command in
  [`tooling.md`](tooling.md) ([OPEN] T12).

### 7.6 Blessing

The blessing policy of §6.5 applies to every golden file in this section: diff
shown first, generated from a real run, reviewed, never hand-edited, never
blessed in CI.

## 8. Coverage

Fact: no coverage tool, instrumentation or report format exists. The profiler
is NOT STARTED ([`../STATUS.md`](../STATUS.md)).

### 8.1 Instrumentation requirements [PROPOSED]

- The compiler builds a separate coverage profile. Counters are placed at SIR
  basic-block entry (or on edges) after optimization, so the recorded regions
  match the code that ran.
- Instrumentation MUST NOT change observable behavior: the same exit code,
  stdout, stderr, traps and panics with and without coverage. A test that fails
  only under coverage is a defect in the instrumentation.
- Counters are per process and are merged after the process exits. Merging is
  order-independent and safe under parallel test execution (§4.5).
- Counters map to source through SIR spans. Paths in the report are
  package-relative with `/`. A file outside the package root is not recorded.
- The report is a machine document with `schema`, compiler identity, target
  triple, one entry per file with per-function and per-region counts, and a
  summary. It is deterministic for a fixed test set: same regions, same order,
  same counts. It carries no timestamps or durations.
- Instrumented code is never shipped as a release artifact.

### 8.2 Aggregation [PROPOSED]

- Per test: the process's counters are attributed to the test's identity.
- Per package: counts are summed over every selected test, per file, function
  and region. Summation is commutative; the report order is canonical.
- Per target: a coverage report belongs to one target triple and one profile.
  Reports from different targets are never merged.
- Skipped tests contribute nothing and are listed as not covered.
- Region hit counts and covered/uncovered line and branch totals are reported.
  A percentage is derived, never the primary data.

[OPEN] T13: the granularity (line, region, branch, edge), the report schema,
whether a coverage threshold can fail a build, whether `check` bodies and the
standard library are instrumented, how unreachable or generated code is
excluded, how parallel workers merge, and where the profile data is stored.

## 9. Fuzzing, property testing and benchmarks

### 9.1 Fuzzing [PROPOSED]

Targets and oracles:

| Target | Oracle |
| --- | --- |
| lexer and parser over arbitrary bytes | always terminates with a diagnostic or a valid AST; never crashes or hangs |
| resolver, type checker, ownership checker | no compiler crash (internal error); a rejected program has a diagnostic with a stable id |
| const-eval machine | no undefined behavior escapes; deterministic value or diagnostic |
| SIR verifier | every accepted module satisfies the SIR invariants |
| codegen and object writer | a valid object for the target; deterministic bytes |
| differential | the interpreter and native code agree on the same program, or the difference is explained |

- A crash, a hang or an internal error (exit 2) is a bug. A rejected input is a
  normal result.
- Corpus: `tests/fuzz/corpus/<target>/`; crash inputs are minimized, stored
  under `tests/fuzz/crashes/` with the seed and the command, and become
  regression cases.
- Every run prints its seed and the target. A failing input is reproducible
  from the seed.
- [OPEN] T14: the fuzzing engine (SABRE has no fuzzer yet), time budget, corpus
  storage, and whether fuzzing is part of CI or a scheduled job.

### 9.2 Property testing [PROPOSED]

- A property is a routine that takes generated values and either returns
  `Bool` or calls `expect`. The generator and shrinker belong to the testing
  library, not to the language.
- A failure prints the seed, the original input and the minimized input. The
  seed reproduces the run exactly.
- A `check` may call a property helper once `stdlib` defines one. No such API
  exists ([OPEN] T15).
- The generator's value domain, distribution and shrinking strategy are part
  of the library design, not of this document.

### 9.3 Benchmarks [PROPOSED]

Fact: [`benchmarks/README.md`](../benchmarks/README.md) defines the
methodology today: same workload, same optimization level and hardware for
every compared implementation; report compiler and version, command line and
machine; record compilation time, executable size, peak memory and runtime;
separate cold and warm runs; medians of at least 20 runs; never extrapolate.
Four stage0 benchmark programs exist and return a checksum as the exit code.
The planned suites are compile, runtime, startup and concurrency.

[PROPOSED] A benchmark measures a workload with a recorded environment; its
checksum exit code is a correctness guard, not a performance gate. Benchmark
results are machine-readable JSON next to the environment description, as the
existing README plans. A regression gate exists only if a threshold is
explicitly configured; the threshold and its statistical rule are [OPEN] T16.

## 10. Cross-target testing and directives

### 10.1 Host and targets

Fact: the development host is Windows x64, and the only runnable implementation
is a Windows x64 PE32+ seed. [`abi.md`](abi.md) and
[`../targets/README.md`](../targets/README.md) define
Windows and Linux on x64 and AArch64, macOS on x64 and AArch64, `wasm32`,
and the freestanding targets `x86_64-none` and `aarch64-none`. Freestanding
startup and runtime conformance are pending.

[DECIDED, `../targets/README.md`] A target is only listed as supported when the
conformance suite runs on it.

### 10.2 Test dimensions

[PROPOSED] Every case has a compile target and, if it runs, a run target. The
host is only where the compiler runs. Three capabilities are distinct:

| Capability | Meaning |
| --- | --- |
| parse | the source must be accepted by the parser |
| compile | the target's object or executable must be produced |
| run | the produced artifact must execute and its output compared |

A case that compiles for a target but cannot run there (no machine, no
emulator) is compile-only. It is neither a run nor a skip: it is reported with
the capability it reached, for example `compiled x86_64-linux, not run`.
[OPEN] T17: whether compile-only counts as passed in the summary.

Cross-compilation uses the target description, never the host's data
([`const-eval.md`](const-eval.md) §7.2). An expected output is stored per
target triple when it differs.

### 10.3 Directives

Fact: the repository harnesses express expectations in manifest fields:

- `tests/spec/manifest.txt`: `EXIT <code>`, `EXIT <code> OUT <text>`,
  `PARSE-ONLY`, `REJECT`;
- `tests/e2e/manifest.txt`: `EXIT <code>`, `KNOWN-FAIL EXIT <code>`, and
  `OUT <escaped text>`;
- `tests/compile_fail`: a non-zero exit plus the expected output file.

[DECIDED, suite convention, `../tests/spec/README.md`] `PARSE-ONLY` means the
seed must parse the well-formed program and exit 0; semantics are not asserted.
It is not a skip: the seed still runs. `REJECT` asserts the exit code only.

[DECIDED, repository policy, `../tests/README.md`] No hidden skips. A skipped
test is reported as skipped with a reason.

[PROPOSED] The SABRE-native harness accepts directive lines in a test manifest,
or `// test: <directive>` comment headers when a manifest is not used. The
vocabulary reuses the existing spellings:

| Directive | Meaning |
| --- | --- |
| `EXIT <code>` | the process must exit with this code |
| `OUT <escaped text>` | stdout must equal this text |
| `PARSE-ONLY` | parse and exit 0; semantics not asserted |
| `REJECT` | the program is ill-formed; non-zero exit |
| `KNOWN-FAIL EXIT <code>` | a recorded defect; must still reproduce |
| `REQUIRES-TARGET <triple>` | run only when the target is available |
| `SKIP <reason>` | do not run; report the reason |

Rules:

- `PARSE-ONLY` is never used to hide a failure: the program must be well-formed
  and the parser must exit 0.
- `SKIP` requires a non-empty reason, is reported, and is counted. It is never
  counted as passed.
- `REQUIRES-TARGET` on a target that cannot run is a skip with the target in
  the reason, unless compile-only is requested.
- `KNOWN-FAIL` that starts passing is a failure of the run, not a pass
  ([`../tests/e2e/README.md`](../tests/e2e/README.md)).
- An unknown directive is a case error (`test-case-invalid`), never ignored.
- A failing test is never marked `SKIP` to make a run green
  ([`../tests/AGENTS.md`](../tests/AGENTS.md)).

[OPEN] T17: the exact directive syntax (manifest field versus comment), whether
comments can carry directives at all (they are trivia to the lexer), and
whether `SKIP` is allowed in CI.

### 10.4 Cross-target execution [OPEN]

Windows x64 can build PE32+; ELF64 output is specified but has no
implementation. ARM64 is planned. Running an ELF or ARM64 artifact on a
Windows x64 host needs WSL, an emulator or separate hardware; none is
specified. Until then, cross-target tests are compile-only, and a target that
cannot run is reported as such.

## 11. CI expectations

### 11.1 Existing workflow

Fact: [`.github/workflows/bootstrap.yml`](../.github/workflows/bootstrap.yml)
runs on `windows-latest` for every push and pull request:

1. inject the machine-code seed;
2. run the seed and require exit 46;
3. run `tests/stage0/run_tests.ps1`;
4. audit that no forbidden implementation-language file exists.

It does not run `tests/spec`, `tests/e2e`, `tests/unit` or
`tests/compile_fail`, and it has no Linux or ARM job. [`../STATUS.md`](../STATUS.md)
records CI as PLANNED: the workflow is defined for stage0, but no run is
recorded in this environment.

### 11.2 Required before a change is accepted [PROPOSED]

| Gate | Command or check | Status today |
| --- | --- | --- |
| seed builds and runs | inject; `seed.exe` exits 46 | in CI |
| stage0 suite | `tests/stage0/run_tests.ps1` | in CI |
| spec suite | `tests/spec/run_spec_tests.ps1` | not in CI |
| e2e suite | `tests/e2e/run_e2e_tests.ps1` | not in CI |
| unit suite | `tests/unit/run_unit_tests.ps1` | not in CI |
| compile-fail suite | `tests/compile_fail/run_compile_fail_tests.ps1` | not in CI |
| no forbidden implementation language | the audit step | in CI |
| formatter | `sabre fmt --check` | no tool exists |
| compiler checks | `sabrec check` over the repository | no tool exists |
| deterministic artifacts | build twice, compare bytes | no tool exists |
| cross-target compile | `x86_64-linux`, then ARM64 | no backend exists |
| test-count parity | every case file has a manifest/expected entry and the reverse | enforced by the manifest suites (spec, e2e) and by compile-fail; stage0 and unit have no manifest |

[PROPOSED] A change is accepted only when every gate that exists for the
changed component passes, and when no suite's case count silently drops. The
repository rules are [DECIDED] and apply now: tests before claims, never delete
or skip a failing test, compile-fail tests assert the exact diagnostic
identifier, and the command and result are recorded when a milestone is
reported ([`../AGENTS.md`](../AGENTS.md), [`../tests/AGENTS.md`](../tests/AGENTS.md)).

[OPEN] T18: whether all five suites become required in CI, whether CI adds a
Linux job for the ELF target, how ARM64 is tested, and whether coverage or
benchmarks gate a merge. The current workflow answers none of these.

## 12. Diagnostics

### 12.1 Scheme

[DECIDED, `diagnostics.md`] Identifiers are `E`/`W`/`N`, family digit, three
digits. Family 7 is `package, manifest, build`; family 8 is the meta system.
The catalog is not implemented.

### 12.2 Existing test-related identifiers

Fact: there are none. [`diagnostics.md`](diagnostics.md) names no test-runner
identifier, and [`packages.md`](packages.md) §12 uses family 7 up to
`W7021 manifest-field-deprecated`. Stage0 emits no identifiers at all: it
prints `SABRE: parse error` (exit 1), `SABRE: io error` (exit 2), or the trap
text (`index out of bounds` exit 3, `division by zero` exit 4,
`integer overflow` exit 5). These are fixed strings, not diagnostics
([`compiler-api.md`](compiler-api.md) §14).

A failing test is not a compiler diagnostic either: it is a test status with a
message (`failed`, `timed-out`, `expected-fail`) and, for a panic, the runtime's
panic output. It does not need an id.

### 12.3 Proposed by this document

Every id below is [PROPOSED] and MUST be registered in the catalog before use,
as [`packages.md`](packages.md) §12.3 requires for its own ids. They continue
family 7 after `W7021`; a separate family would require a change to
[`diagnostics.md`](diagnostics.md).

| ID | Name | Severity | Meaning |
| --- | --- | --- | --- |
| E7022 | `test-discovery-invalid` | error | a test file, `check`, or test root cannot be registered |
| W7023 | `no-tests-discovered` | warning | a test invocation selected no cases |
| E7024 | `test-case-invalid` | error | malformed manifest line, directive or expected-file set |
| E7025 | `test-harness-error` | error | internal runner failure (exit 2) |
| W7026 | `test-skipped` | warning | a case was skipped by directive or target; the reason is required |
| E7027 | `golden-mismatch` | error | actual output differs from the expected golden file |
| E7028 | `coverage-profile-invalid` | error | coverage data is missing, corrupt or from another version |
| E7029 | `test-report-invalid` | error | the report does not validate against its schema |

[OPEN] T18: whether the test-runner ids belong in family 7 or a new family, and
whether a skipped test is a warning at all or only a report field.

## 13. What exists today

Fact, exactly:

- The only implementation is `bootstrap/stage0/seed.exe`: a 61952-byte
  (0xF200) hand-encoded PE32+ for Windows x64, generated from
  `bootstrap/stage0/seed.hex`. There is no SABRE compiler, runtime, package
  manager, `sabre` or `sabrec` executable, and no `sabre-test`.
- Seven test suites exist under `tests/`, all PowerShell harnesses that run the
  seed on SABRE source:

| Suite | Runner | Cases | Last recorded result | Expectations |
| --- | --- | --- | --- | --- |
| `tests/stage0` | `run_tests.ps1` | 592 inline cases | 592 passed, 0 failed (run, 2026-12-21) | exit code, optional exact stdout |
| `tests/spec` | `run_spec_tests.ps1` | 196 manifest cases | 196 passed, 0 failed, 196 run (README, 2026-12-21) | `EXIT`, `EXIT ... OUT`, `PARSE-ONLY`, `REJECT` |
| `tests/e2e` | `run_e2e_tests.ps1` | 30 programs | 30 passed, 0 failed, 0 known failures (README, 2026-12-21) | `EXIT` + exact `OUT`; `KNOWN-FAIL` |
| `tests/unit` | `run_unit_tests.ps1` | 115 programs | 115 passed, 0 failed (README, 2026-12-20) | exit 0 means every check passed |
| `tests/compile_fail` | `run_compile_fail_tests.ps1` | 37 cases | 37 passed, 0 failed (README, 2026-12-21) | non-zero exit + byte-exact expected output |
| `tests/linker` | `run_emit_test.ps1` | 36 checks | 36 passed, 0 failed | emitted PE bytes, headers and run output |
| `tests/parse` | `run_parse_tests.ps1` | 99 units | 99 passed, 0 failed | exit 0 for every `.sabre` unit under `assembler/`, `linker/`, `compiler/`, `stdlib/`, `selfhost/`, `targets/` |
| `tests/tools` | `run_tools_tests.ps1` | 26 probes | 26 passed, 0 failed | exit 0 = every check passed (`tools/src`) |
| `tests/packages` | `run_packages_tests.ps1` | 30 probes | 30 passed, 0 failed | exit 0 = every check passed (`packages/src`) |
| `tests/runtime` | `run_runtime_tests.ps1` | 18 probes | 18 passed, 0 failed | exit 0 = every check passed (`runtime/src`) |

  Total: 1112 recorded cases (692 + 196 + 30 + 157 + 37), plus 36 linker checks
  and 99 parse-checked units, 26 tools probes and 30 package probes.
- `tests/stage0` has no README. Its 592 cases are an inline `@{ name; source;
  exit; output }` table inside `run_tests.ps1`, which patches a copy of the seed's
  embedded source and runs it.
- `tests/README.md` describes every suite, including `unit/`, `e2e/`,
  `compile_fail/`, `fuzz/` and `linker/`, and how to run each one.
- No `check` item is executed anywhere. stage0 rejects `check` declarations
  ([`../tests/spec/README.md`](../tests/spec/README.md)).
- No coverage, property-testing, SIR/MIR/assembly/codegen/ABI golden suite or
  cross-target execution exists. The only fuzzing is the stage0 random-input
  harness in `tests/fuzz`.
- `benchmarks/` holds four stage0 benchmark programs and a runner; it is not a
  test suite and has no pass/fail semantics beyond the checksum exit codes.
- CI runs the stage0 suite only (§11.1).

## 14. Implemented versus specified

| Area | Specified | Implemented |
| --- | --- | --- |
| `check` item grammar and meaning | yes (`grammar.ebnf`, `semantics.md`, `const-eval.md` §5) | no; stage0 rejects it |
| `sabre test` command surface | yes (`tooling.md`) | no |
| PASS/FAIL output, exit codes 0/1/2 | yes (`tooling.md`, `compiler-api.md` §3.1) | no |
| `--json` test record fields | named only (`tooling.md`); no schema (A12) | no |
| test report schema | proposed here (§5.7) | no |
| package test discovery | proposed (`packages.md` §4.3); P16 open | no |
| `requires`/`ensures` contract testing | no | no |
| expected failures | no | no |
| UI/golden harness and blessing | proposed here; compile-fail precedent exists | only the stage0 suites of §13 |
| SIR text/JSON golden rules | proposed (`sir.md` §10.6, `compiler-api.md` §5.9) | no |
| MIR/assembly golden tests | no format exists | no |
| codegen/ABI golden tests | ABI facts specified (`abi.md`); harness proposed here | no |
| coverage | proposed here | no |
| fuzzing/property testing | proposed here | no |
| benchmarks | methodology in `benchmarks/README.md` | four stage0 programs |
| cross-target testing | targets specified (`abi.md`, `targets/README.md`) | Windows x64 seed only |
| CI | stage0 workflow exists | stage0 job only; no run recorded here |

Everything proposed in §2-§10 and §12 is specified only; nothing in it is
implemented. The seven suites of §13 are implemented and have recorded runs, but
they are repository harnesses for stage0, not the SABRE test runner.

## 15. Open questions

- **T1. Filter semantics.** Is `[filter]` a substring, an exact name, a glob
  or a path? Does it select modules as well as cases? (§4.4)
- **T2. Test identity and shape.** Duplicate `check` names, the meaning of
  `give` in a check body, the return type of a test function, and the exact
  exit-code mapping (§2.2, §2.4).
- **T3. Isolation and parallelism.** Process-per-test versus one process;
  recovery after a panic; `--jobs`; whether a compile error stops the run
  (§2.4, §4.2, §4.5).
- **T4. Timeouts.** The default, the flag, whether a timeout is a failure, and
  whether benchmarks and fuzz targets differ (§4.6).
- **T5. Report schema.** The full field set, status enum, stream records, and
  how `duration` coexists with `compiler-api.md`'s no-volatile-fields rule
  (§5).
- **T6. Expected failures.** Whether they exist, their syntax, how they are
  counted, and whether `KNOWN-FAIL` is the model (§2.5).
- **T7. Contract clauses.** Whether `requires`/`ensures` are added at all,
  their syntax, `old()` semantics, inheritance, and whether they ever affect a
  non-test build (§2.6).
- **T8. Doctests.** Whether documentation examples are compiled and run, and
  with which syntax and expected-output convention (§3.4).
- **T9. Test module identity.** Collisions between a module under `paths.tests`
  and one under `src`, and whether test modules are part of the package's
  module index (§3.2).
- **T10. Empty and interrupted runs.** Exit code when no case is selected, and
  the exit code for interruption (§4.4, §4.7).
- **T11. Golden layout.** Directory-per-case versus manifest, per-suite
  blessing, backtrace normalization, and whether streams are compared
  separately (§6).
- **T12. IR and ABI dump formats.** Whether MIR or assembly text exists, the
  ABI dump command and header, and how versions are keyed (§7).
- **T13. Coverage.** Granularity, schema, merging, exclusions and whether a
  threshold can fail a build (§8).
- **T14. Fuzzing.** Engine, budgets, corpus storage and CI integration (§9.1).
- **T15. Property API.** The generator and shrinker interface in the testing
  library (§9.2).
- **T16. Benchmark gating.** Whether a regression threshold exists and how it
  is computed (§9.3).
- **T17. Directives and cross-target.** Manifest versus comment directives,
  whether `SKIP` is allowed in CI, and whether compile-only counts as passed
  (§10).
- **T18. Diagnostics and CI matrix.** The test-id family, the Linux and ARM64
  jobs, and whether coverage or benchmarks gate a merge (§11, §12).

## 16. Document integration

This document is not yet listed in the document table of
[`README.md`](README.md) and has no `CHANGELOG.md` entry. Adding both is the
integration change required by the specification rules; it is outside this
document's own file.
