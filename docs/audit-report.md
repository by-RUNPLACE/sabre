# Repository consistency audit

Audit date: 2026-12-20 (UTC-03:00).
Final audited revision: `65e5c6f` (`spec: define pattern matching, binding modes
and exhaustiveness`). The repository received commits while the audit was
running (`cd4fd54`, `828b2ad`, `65e5c6f`); every line reference below was
re-checked against `65e5c6f`. Only `docs/audit-report.md` itself was untracked
when the report was written.
Scope: documentation claims against the repository contents: the top-level
READMEs, `STATUS.md`, `CHANGELOG.md`, `docs/`, `specification/README.md`, the
stage0 code map, the test suites and the source tree.
All paths are relative to the repository root.

Note (2026-12-21): this report is a snapshot of revision `65e5c6f`. Seed
size, suite counts and line references below have changed since; treat them
as historical.

## Summary

21 findings: 5 high, 10 medium, 6 low.

| Severity | Count | Subjects |
| --- | --- | --- |
| High | 5 | `repeat ... in`, `tests/spec`, standard library location/state, routine calls in loop bodies, HIR terminology |
| Medium | 10 | comment support, `_start` call chain, PE size, source capacity, comment-scan limit, test count, heap size, `%`, `console.write`, target directories |
| Low | 6 | `token_kw.sabre`, root layout table, test directories, `seed.hex` comments, tool names, specification document index |

## Method

- Read every top-level README, `STATUS.md`, `CHANGELOG.md`, `docs/architecture.md`,
  `docs/compiler-internals.md`, `docs/work-queue.md`, `specification/README.md`,
  the other specification documents, and the headers of the SABRE sources.
- Counted the cases in `tests/stage0/run_tests.ps1` and `tests/spec` and
  compared them with the recorded counts.
- Ran, read-only: `bootstrap/stage0/seed.exe` (exit 46),
  `bootstrap/stage0/seed.exe targets/windows-x64/target.sabre` (exit 0) and
  `tests/spec/run_spec_tests.ps1` (55 passed, 0 failed, exit 0).
- Ran probes against temporary copies of `seed.exe` in `%TEMP%` (the built-in
  source string at file offset 0x2F00 was replaced there; no repository file was
  touched).
- Scanned `seed.exe` for `E8`/`E9` rel32 targets to establish which internal
  routines are called.
- `tests/stage0/run_tests.ps1` was not re-run because it writes a temporary
  executable into `tests/stage0/`; its 103 cases were counted instead.

## High

### H1. `STATUS.md` denies the `repeat ... in` form it also lists as implemented

- `STATUS.md:79`: "`repeat` has no `in` form yet. `stop`/`skip` work in the loop"
- `STATUS.md:18`: "`repeat` in pre-test, post-test (`until`), forever and
  `item in array` forms with `stop`/`skip`"
- Also: `bootstrap/stage0/README.md:44` ("`repeat item in array { ... }`"),
  `CHANGELOG.md:54`, `specification/semantics.md:118`,
  `specification/grammar.ebnf:113-115`, `tests/spec/cases/21_repeat_item_in_array.sabre`.

Probe on a temporary seed copy:

```
unit main() -> I32 { change t = 0; repeat x in [2, 3] { t = t + x; } give t; }
```

exits 5, the expected sum. Action: delete the first sentence of `STATUS.md:79`.

### H2. `docs/compiler-internals.md` says `tests/spec` is empty; it holds a 55-case suite

- `docs/compiler-internals.md:534-536`: "No test infrastructure exists beyond
  the stage0 harness. `tests/unit`, `tests/e2e`, `tests/compile_fail` and
  `tests/spec` contain no files ([`../tests/README.md`](../tests/README.md))."
- `tests/README.md:11`: "| `spec/` | examples that check the grammar in the
  specification |"

Contents: `tests/spec/cases/` has 55 `.sabre` programs, plus `manifest.txt`,
`run_spec_tests.ps1` and `README.md`. `powershell -NoProfile -ExecutionPolicy
Bypass -File tests/spec/run_spec_tests.ps1` prints "55 passed, 0 failed, 55
manifest cases run" and exits 0. `tests/unit`, `tests/e2e` and
`tests/compile_fail` do not exist at all (`git ls-files tests` lists only
`stage0` and `spec`), so the same document's "`tests/compile_fail/` is empty"
(`docs/compiler-internals.md:488`) is also wrong about the directory's
existence.

### H3. The standard library is documented at `standard/` but the modules are in `stdlib/`, and its state is "module plan only"

- `STATUS.md:25`: "| Standard library | NOT STARTED | module plan only |
  `standard/README.md` |"
- `standard/README.md:6-18`: the layout is `standard/core/`, `standard/collections/`,
  ... ; `standard/README.md:29`: "Status: not implemented."
- `specification/ownership.md:116`: "These live in `standard/core`, implemented
  in SABRE on top of the runtime."
- `specification/lexical.md:129`: "| Directory | snake_case | `standard/core` |"
- Actual: `stdlib/core/prelude.sabre`, `stdlib/core/array.sabre` and
  `stdlib/core/math.sabre` are tracked SABRE modules; `stdlib/core/prelude.sabre:4`
  says "part of the self-hosted standard library". `standard/` contains only
  `README.md`, `AGENTS.md` and `CLAUDE.md`; its domain directories are empty and
  untracked.
- `docs/compiler-internals.md:39` itself cites "`stdlib/core/`", so the
  repository already uses both names.

Action: choose one directory, update `STATUS.md` to describe the three modules
that exist, and reconcile the `standard/core` references in the specification.

### H4. Routine calls inside `repeat` bodies are silently not evaluated, and `STATUS.md` does not record it

- Claimed generally: `bootstrap/stage0/README.md:49-52` ("calls `name(args)`";
  "recursion works"), `STATUS.md:18` ("routine calls with arguments, recursion
  and a call stack").
- The only place the limitation is written: `stdlib/core/array.sabre:5-6`:
  "Loop bodies call no routines: stage0 does not evaluate routine calls inside
  repeat bodies."

Probes on temporary seed copies:

```
routine f() -> I32 { give 7; }
unit main() -> I32 { change r = 0; repeat 1 { r = f(); stop; } give r; }    // exit 0
unit main() -> I32 { change r = 0; repeat x in [1] { r = f(); } give r; }   // exit 0
unit main() -> I32 { change r = 0; repeat 1 { r = 5; stop; } give r; }      // exit 5
unit main() -> I32 { change r = 0; repeat 1 { console.write("x"); r = 5; stop; } give r; } // output x, exit 5
```

The call is not evaluated (the binding keeps its previous value), while plain
assignment and `console.write` work in the same body. `STATUS.md`'s "Known
limitations of stage0" does not list this; neither does
`bootstrap/stage0/README.md`. Action: document it in `STATUS.md` and either fix
it or diagnose it instead of producing a silent wrong value.

### H5. `docs/compiler-internals.md` says HIR "is not a term used in this repository" while using it itself

- `docs/compiler-internals.md:162`: "`HIR` is not a term used in this
  repository."
- Same file `docs/compiler-internals.md:157`: "## HIR: the typed IR"
- Same file `docs/compiler-internals.md:54`: "| HIR (typed IR) | NOT STARTED ..."
- `specification/sir.md:11`: "SIR is the mid-level IR between typed HIR and
  machine IR." (also `:48-50`, `:59`).

The paragraph at line 162 can only be read as denying its own heading and table.
Action: define HIR/THIR once (or drop the term) and remove the denial.

## Medium

### M1. `examples/README.md` says the seed has no comment lexer; comments are implemented

- `examples/README.md:6`: "No comments are allowed there yet because the seed
  has no comment lexer."
- `bootstrap/stage0/README.md:76-79`: "line comments `//`, nested block comments
  `/* */` and line endings: a pre-pass before parsing blanks them to spaces"
- `STATUS.md:18`: "`//` line comments and nested `/* */` block comments with
  multi-line sources"
- `CHANGELOG.md:52-53` and `:62-63`; comment cases in
  `tests/stage0/run_tests.ps1`; `tests/spec/cases/37`-`41`.

Action: remove the no-comments rule or give the real reason (the examples have
none).

### M2. `bootstrap/stage0/README.md` says `_start` calls `runtime_init2`; it calls `runtime_init3`, and `runtime_init2` is dead

- `bootstrap/stage0/README.md:243`: "| 0x2DFD | `runtime_init` (superseded) |
  dead copy; `_start` calls runtime_init2 |"
- `bootstrap/stage0/seed.hex:64`: "E8 FA 22 00 00 ; 0x101D call runtime_init3
  (cave 0x331C)"
- `bootstrap/stage0/README.md:249`: "| 0x3140 | `runtime_init2` | strips
  comments, sets the heap cursor, parses |" (no superseded marker)

Scanning `seed.exe` for `E8`/`E9` rel32 targets finds exactly one call to
0x331C (at 0x101D) and no call or jump to 0x3140. `runtime_init2` is dead code,
not the live entry path. Action: mark 0x3140 superseded and correct line 243.

### M3. `STATUS.md` says the seed is a 12800-byte PE; it is 29184 bytes

- `STATUS.md:17`: "12800-byte hand-encoded PE"
- `bootstrap/stage0/README.md:118-124`: headers 0x200 + `.text` 0x1000 +
  `.idata` 0x6000 = 0x7200; the file `bootstrap/stage0/seed.exe` is 29184 bytes
  (0x7200).
- `CHANGELOG.md:30-32` records `.idata` grown to 24 KiB and `SizeOfImage` 0x8000.

12800 = 0x3200 is the old size when `.idata` was 8 KiB. Action: update the
number.

### M4. `seed.hex` labels the source text 768 bytes; the source buffer is 4096

- `bootstrap/stage0/seed.hex:1973`: "; ---- source text @0x3D00 (768 bytes,
  writable; the test harness patches it) ----" (the built-in program is 83
  bytes, followed by `zeros 685` at `seed.hex:1980`).
- `bootstrap/stage0/README.md:168`: "| 0x3D00 | 4096 | source text (writable;
  the test harness patches it) |"
- `tests/stage0/run_tests.ps1:12-13`: "`$sourceOffset = 0x2F00`",
  "`$sourceCapacity = 4096`"
- `STATUS.md:18`: "Loads a `.sabre` source file from argv (4 KB buffer)";
  `docs/compiler-internals.md:75`: "4096-byte buffer".

The loader fills and reads 0x1000 bytes (`seed.hex:1713`: `B9 00 10 00 00 B8 20
00 00 00 F3 AA` = `mov ecx,0x1000` / `rep stosb`; `seed.hex:1714-1715`: `41 B8
00 10 00 00` = `mov r8d,0x1000` for `ReadFile`). A 4030-byte source file (`4000`
spaces + `unit main() -> I32 { give 5; }`) runs and exits 5.

Action: correct the comment; the space is reserved implicitly by the following
zero padding, not by the 685 zeros.

### M5. `docs/compiler-internals.md` says the comment pre-pass scans 767 of 768 bytes

- `docs/compiler-internals.md:85`: "it scans 767 of the 768 source bytes, a
  recorded STATUS.md limitation."
- `STATUS.md:77`: "The comment pre-pass scans 4095 of the 4096 source bytes;
  the last byte is left for the two-character lookahead."
- `bootstrap/stage0/seed.hex:1471`: "B9 FF 02 00 00 ; 0x315F mov ecx,767
  (source capacity - 1)" belongs to `strip_comments` at 0x3158, which has no
  callers. The live `strip_comments2` at 0x33A0 uses 0xFFF
  (`seed.hex:1648-1649`: "4D 8D 88 FF 0F 00 00" = `lea r9,[r8+0xFFF]`).
- `bootstrap/stage0/README.md:250` still lists `strip_comments` without a
  superseded marker.

A line comment beginning at byte 800 of the source is stripped (program exits
5), confirming the 4096-byte scan. Action: update `docs/compiler-internals.md`
and label the dead routine.

### M6. `docs/compiler-internals.md` records 98/98 stage0 tests; the harness has 103

- `docs/compiler-internals.md:26`: "98/98 tests in `tests/stage0/run_tests.ps1`"
- `docs/work-queue.md:41`: "verified 98/98"
- `STATUS.md:18`: "103/103 tests in `tests/stage0/run_tests.ps1`"
- `bootstrap/stage0/README.md:105`: "Last recorded result: 103 passed, 0
  failed."
- `CHANGELOG.md:90`: "103/103 stage0 programs"

`tests/stage0/run_tests.ps1` contains 103 `@{ name = ... }` cases (counted).

### M7. `CHANGELOG.md` heap entries contradict each other and the current layout

- `CHANGELOG.md:41`: "heap (3328 bytes at RVA 0x3000, cursor at 0x2900)"
- `CHANGELOG.md:56`: ".idata grew to 12 KiB and the array heap moved to RVA
  0x4000"
- `CHANGELOG.md:21`: "reads into the array heap (at most the remaining 4 KB)"
- `CHANGELOG.md:66`: "4 KB source buffer and heap at 0x5000"
- `bootstrap/stage0/README.md:170`: "| 0x5000 | 4096 | array heap ...";
  `STATUS.md:64`: "the 4096-byte heap"
- Code: `seed.hex:1614` (live `runtime_init3`): "lea rax,[rip+0x1CD8] (heap
  0x5000)"; `seed.hex:1215` (dead `runtime_init`): "(heap 0x3000)".

The list reads newest-first (the top entry is the latest work), so either the
0x3000/0x4000 entries above the 0x5000 entry are out of order or the values are
wrong; 3328 also contradicts the 4 KB figure in the same file. Action:
reconcile the entries and record the current 4096-byte heap at 0x5000.

### M8. `bootstrap/stage0/README.md` omits `%` from the supported expressions

- `bootstrap/stage0/README.md:62`: "- `+ - * /` with standard precedence and
  left associativity"
- Same file `:257`: "| 0x35EE | `term_op_extend` | handles `%` (modulo) in term
  parsing |"
- `STATUS.md:18`: "`+ - * / %`"; `CHANGELOG.md:65`: "Integer modulo operator `%`";
  `tests/spec/cases/54_modulo_remainder.sabre`.

### M9. `bootstrap/stage0/README.md` says `console.write` takes only `Text`

- `bootstrap/stage0/README.md:64`: "- `console.write(text)` where `text` is a
  `Text` value"
- Same file `:256`: "| 0x3531 | `console_write_value` | writes a Text descriptor
  or a signed integer |"
- `STATUS.md:18`: "`console.write` (Text or signed integer)";
  `CHANGELOG.md:64`: "`console.write` prints signed integers ... as well as
  Text."; harness cases "console.write integer" and "console.write negative".

### M10. `targets/README.md` names directories that do not exist and omits the one that does

- `targets/README.md:23`: "`x86_64/`, `arm64/` and `wasm/` contain per-target
  notes as they are written."
- Actual: `targets/windows-x64/README.md`, `targets/windows-x64/target.md` and
  `targets/windows-x64/target.sabre`; there is no `x86_64/`, `arm64/` or
  `wasm/` directory.

## Low

### L1. `CHANGELOG.md` names a file that no longer exists

- `CHANGELOG.md:36-38`: "SABRE-written compiler token kinds in
  `compiler/src/token.sabre` and `compiler/src/token_kw.sabre`, split across
  two files while the stage0 routine table was limited to 16 entries."
- `compiler/src/token.sabre` contains both the token kinds and the `kw_*`
  routines (`token.sabre:6-31`); `token_kw.sabre` does not exist. Git history:
  `ccde3ac compiler: merge token kinds into one file now that the routine table
  holds 128`.

The entry is under `[Unreleased]`, so it describes current work, not released
history.

### L2. The root `README.md` layout table omits three tracked top-level directories

- `README.md:70-83` has no row for `assembler/`, `linker/` or `stdlib/`.
- `git ls-files` shows tracked files in `assembler/src/` (2), `linker/src/` (3)
  and `stdlib/core/` (3).
- `README.md:76` also says "| `standard/` | standard library |" while the tracked
  standard-library modules are in `stdlib/` (see H3).

### L3. `tests/README.md` and the root README describe test directories that do not exist

- `tests/README.md:8-10`: rows for `unit/`, `e2e/` and `compile_fail/`.
- `README.md:79`: "| `tests/` | unit, end-to-end and compile-fail tests |"
- `git ls-files tests` has only `stage0/` and `spec/`; `tests/spec/` is not
  mentioned in `README.md:79`.

### L4. `seed.hex` address and mnemonic comments disagree with its bytes

- Fifteen `.text` routine headers are 12 bytes lower than the first
  instruction. Example: `seed.hex:95` "; ---- parse_block @0x1080 ----" but
  `seed.hex:96` "55 ; 0x108C push rbp"; `bootstrap/stage0/README.md:207` lists
  "| 0x108C | `parse_block` |". The same holds for `parse_statement` (0x10A1 vs
  0x10AD), `parse_binding` (0x1141 vs 0x114D), ... `parse_error` (0x14D3 vs
  0x14DF).
- `seed.hex:59`: "48 83 EC 50 ; 0x1004 sub rsp,0x1004" - the bytes encode
  `sub rsp,0x50`.

`AGENTS.md:34-36` requires every instruction group to carry an address and
mnemonic comment, so these are contract violations, not cosmetic nits.

### L5. Tool names differ between documents

| Tool | Name in `README.md` / `tools/README.md` | Name elsewhere |
| --- | --- | --- |
| documentation generator | `sabre-doc` (`README.md:50`, `tools/README.md:12`) | `sabredoc` (`specification/tooling.md:188`, `standard/README.md:24`) |
| test runner | `sabre-test` (`README.md:49`, `tools/README.md:11`) | `sabretest` (`specification/tooling.md:240`, `specification/semantics.md:231`) |
| analyzer | `sabre-analyze` (`tools/README.md:16`) | `sabre-lint` (`docs/architecture.md:68`) |
| debugger | `sabre-debug` (`tools/README.md:14`) | `sabre-dbg` (`docs/architecture.md:70`) |
| package manager | `sabre` (`README.md:47`) | `sabre-pkg` (`docs/architecture.md:71`) |
| assembler / linker | no entry in `README.md` or `tools/README.md` | `sabre-asm` / `sabre-link` (`docs/architecture.md:65-66`) |

No document declares these to be aliases.

### L6. `specification/README.md` does not list `sir.md` or `patterns.md`

- `specification/README.md:27-36` lists 8 documents.
- `specification/sir.md` and `specification/patterns.md` exist (committed in
  828b2ad and 65e5c6f) but are absent from the table.

## Spot checks that passed

- `bootstrap/stage0/seed.exe` exits 46, as `README.md:95` and
  `bootstrap/stage0/README.md:17` say.
- `bootstrap/stage0/seed.exe targets/windows-x64/target.sabre` exits 0, as
  `targets/windows-x64/README.md:19` records.
- `tests/spec` runs 55/55 (manifest count equals case count).
- `tests/stage0/run_tests.ps1` holds 103 cases, matching the current
  `STATUS.md`, `CHANGELOG.md` and `bootstrap/stage0/README.md` counts, and 7
  cases expect exit 1 with `SABRE: parse error`, matching the "7/7 invalid
  programs" entry.
- `seed.exe` is ignored by git (`.gitignore:1`), as the READMEs say.
- No `.sabre` file in the repository contains a tab.
