# Status

Updated 2026-12-23. States: NOT STARTED, PLANNED, IN DEVELOPMENT, IMPLEMENTED,
TESTED, STABLE. Nothing here is STABLE.

## Summary

SABRE has a working machine-code bootstrap seed and a draft language
specification. Compiler, runtime, assembler and tool sources are staged as
SABRE source units (front end, IR, encoders, linker emitters, tools) and are
parse-checked by the seed; no linked SABRE compiler/runtime exists yet.
The standard library has 26 modules with 180 exposed routines and 157
unit-test programs run by the stage0 seed; no module build path. The PE
emitter `linker/src/emit.sabre` runs on the seed and writes a 1536-byte
Windows x64 console executable. No self-hosting claim.

## Subsystems

| Subsystem | State | Details | Evidence |
| --- | --- | --- | --- |
| Language specification | IN DEVELOPMENT | draft 0.1: grammar, lexical, types, ownership, semantics, ABI, diagnostics, tooling | `specification/` |
| stage0 seed (PE32+) | TESTED | 61952-byte (0xF200) hand-encoded PE, image 0x10000; writes output through `kernel32` imports; Windows x64 only | `bootstrap/stage0/README.md`, runs with expected exit codes |
| stage0 SABRE Core interpreter | IN DEVELOPMENT | parses `unit`, `routine` declarations with parameters (up to 128 routines, overflow diagnosed), block, `value`/`change` with optional type, assignment, `give` with or without a value, `repeat` in pre-test, post-test (`until`), forever and `item in array` forms with `stop`/`skip` that unwind from nested blocks at once, `select` (first matching arm runs, later arms are skipped; patterns are `_`, integer/Text/Char/`true`/`false`/array literals, identifier bindings scoped to the arm and `Name.Case` variant paths); `defer { ... }` blocks that run LIFO when the scope exits (block end, loop body end, routine return including `give`; 95 pending blocks, a 96th is a parse error); `unsafe { ... }` blocks (parsed and run; no unsafe-only operations exist yet); routine calls with arguments, recursion and a call stack; integer expressions `+ - * / % & | ^ << >>` with the grammar's precedence and parentheses, checked for overflow and zero divisors; unary `- + ! ~`; comparisons `== != < <= > >=` with `Text` compared and ordered lexicographically by content; `as` casts to the 64-bit-or-smaller integer types; short-circuiting `&&`/`||`; `Text` literals with escapes, `Char` literals (Unicode scalar as an integer), basic records (declarations, tagged heap literals, field reads and direct field assignment; up to 4 types and 16 fields), basic variants (declarations, `Name.Case` tagged heap values, payload fields with positional/named construction and payload patterns in select; up to 4 types, 16 cases and 32 fields), contracts (declarations with required/default members and associated types, `extend Type conforms C` with conformance checking, method dispatch with `self`; up to 4 contracts and 16 members), `len(Text)` and `len(array)`, `console.write` (Text or signed integer), `file.save`/`file.read` (Win32 CreateFileA/WriteFile/ReadFile/CloseHandle; `read` returns a heap-backed Text descriptor; Win32 failures print `SABRE: io error` and exit 2), `true`/`false`, `()` unit literal (represented as 0), `//` line comments and nested `/* */` block comments with multi-line sources; array literals, indexing and chained element assignment on a bump-allocated heap with bounds checks; identifiers; 128-entry symbol table with newest-first lookup; parse errors print and exit 1; runtime traps print `SABRE: index out of bounds` (3), `SABRE: division by zero` (4), `SABRE: integer overflow` (5) or `SABRE: heap exhausted` (6). Loads a `.sabre` source file from argv (4 KB buffer; a quoted path is copied without its quotes, so paths with spaces load) or uses the built-in source. | 687/687 tests in `tests/stage0/run_tests.ps1`; 191/191 spec cases in `tests/spec/run_spec_tests.ps1`; 30/30 programs in `tests/e2e/run_e2e_tests.ps1` |
| Native compiler (SABRE to x86-64) | IN DEVELOPMENT | front-end SABRE source: token ids/predicates, keyword lookup and a recursive-descent expression/statement-skeleton parser over an integer token stream; parse-checked by the seed, no driver or codegen yet | `compiler/src/` |
| Type checker | NOT STARTED | specified | `specification/types.md` |
| Ownership / borrow checker | NOT STARTED | specified | `specification/ownership.md` |
| IR and optimizer | NOT STARTED | specified | `compiler/README.md` |
| Object writer / linker | IN DEVELOPMENT | `linker/src/emit.sabre` emits a 1536-byte Windows x64 console PE32+ executable from SABRE: `.text` and `.idata` sections, KERNEL32 `GetStdHandle`/`WriteFile`/`ExitProcess` imports, writes `SABRE OK` + LF and exits 42, computed PE checksum, one `RUNTIME_FUNCTION` + `UNWIND_INFO`, one DIR64 base relocation with `DYNAMIC_BASE` and `NX_COMPAT`; verified byte-identical against an inspected reference, run under ASLR at a randomized base and covered by `tests/linker/run_emit_test.ps1` (36 checks); `layout`, `imports`, `image`, `image_header`, `pe`, `header_check`, `layout_check` are parse-checked units only; no object writer or general linking yet | `linker/README.md`, `tests/linker/` |
| Assembler (x86-64 encoders) | IN DEVELOPMENT | SABRE source units `assembler/src`: `modrm` (REX/ModRM/SIB helpers), `encoder` (register move/ALU, immediate, jumps, call/ret, push/pop), `encoder_extra` (shifts, inc/dec, neg/not, setcc), `memory` and `memory_alu` (mov/lea/ALU/push/pop with memory operands including RIP-relative, SIB for RSP/R12, RBP/R13 disp0, disp8/disp32 selection); hand-computed probes are permanent unit tests (`asm_modrm`, `asm_memory`, `asm_bytes`, `asm_encoder`) and every unit is parse-checked by the seed; no assembler driver, labels, relocations or SSE yet | `assembler/src/` |
| Runtime | IN DEVELOPMENT | SABRE source in `runtime/src`: exit-code mapping, panic and trap records, allocator bookkeeping and the start contract (93 probe checks); parse-checked only, no executable runtime | `runtime/src/` |
| Standard library | IN DEVELOPMENT | 26 modules: core (`prelude`, `array`, `math`, `sort`, `bits`, `integer`, `stack`, `queue`, `set`, `map`, `heap`), collections (`bit_set`, `deque`, `dynamic_array`, `list`, `ordered_map`, `ordered_map_ops`), io (`path`, `buffer`), math (`matrix`, `matrix_ops`, `rng`, `stats`), random, text (`text`, `utf8`); all 180 exposed routines have unit-test programs (157 programs passing on the stage0 seed; each embeds the routine verbatim); collections keep state in caller-owned arrays; no compiler or runtime can build modules yet; domain layout in `standard/README.md` | `stdlib/`, `tests/unit/`, `standard/README.md` |
| Package manager / build system | NOT STARTED | interfaces specified | `specification/tooling.md` |
| CLI (`sabre`, `sabrec`) | NOT STARTED | interfaces specified | `specification/tooling.md` |
| Formatter / test runner / docs | NOT STARTED | interfaces specified | `specification/tooling.md` |
| LSP | NOT STARTED | capabilities specified | `specification/tooling.md` |
| Debugger / profiler / analyzer | NOT STARTED | interfaces specified | `specification/tooling.md` |
| Linux ELF target | NOT STARTED | specified | `specification/abi.md` |
| ARM64 / WASM targets | NOT STARTED | planned | `targets/` |
| Self-hosting | NOT STARTED | chain designed | `bootstrap/README.md` |
| CI | PLANNED | workflow defined for stage0; no run recorded in this environment | `.github/workflows/bootstrap.yml` |

## Milestones

| Milestone | State | Acceptance test |
| --- | --- | --- |
| A identity and formal grammar | IN DEVELOPMENT | grammar parses the examples in the spec with a reference checker |
| B bootstrap | IN DEVELOPMENT | seed runs and evaluates `unit main() -> I32 { give 40 + 2; }` as 42 |
| C lexer and parser | IN DEVELOPMENT | stage0 parses the Core subset; every grammar production has a test |
| D type system and semantic analysis | NOT STARTED | well-typed examples accepted, ill-typed rejected with stable diagnostics |
| E native x86-64 backend | NOT STARTED | generated functions match hand-computed exit codes and memory state |
| F native executables and linking | NOT STARTED | `sabrec` output is a valid PE32+ and ELF64 executable that runs |
| G complete core language | NOT STARTED | full Core conformance suite passes |
| H ownership and memory safety | NOT STARTED | use-after-move and double-free tests are rejected; safe programs accepted |
| I generics, contracts, meta | NOT STARTED | generic instantiations and contract dispatch tests pass |
| J concurrency | NOT STARTED | parallel programs produce deterministic results under synchronization |
| K standard library | IN DEVELOPMENT | 26 modules; all 180 exposed routines have stage0-run unit tests (157 programs); no compiler build |
| L package manager | NOT STARTED | create, resolve, lock, build and test a two-package workspace offline |
| M AI tooling | NOT STARTED | LSP and context file consumed by an automated client |
| N application ecosystem | NOT STARTED | at least one real application per documented domain |
| O optimization | NOT STARTED | measured improvement on the benchmark suite |
| P more architectures and OSes | NOT STARTED | the same conformance suite passes on each target |
| Q self-hosting | NOT STARTED | SABRE compiler compiles itself twice with identical output |
| R stabilization | NOT STARTED | release checklist complete |

## Known limitations of stage0

- Only the listed subset: no explicit generic arguments at use sites, pointers, module
  resolution, `within`, `parallel` or meta. Records and variants exist in
  their basic forms.
- `use` resolves aliases only within one source file; there is no module graph;
  parsed and ignored, so visibility is not enforced.
- `()` parses as the unit literal but is represented as the integer 0; stage0
  has no `Unit` type.
- Arrays are literals, indexing and element assignment only: indexing and
  element assignment are bounds checked against the array heap (a base outside
  it is rejected), and an allocation that would pass the 4096-byte heap end
  prints `SABRE: heap exhausted` and exits 6. There is no heap reclamation, so
  a loop that allocates eventually exhausts the heap. Escaped `Text` literals
  also allocate from this heap.
- `Text` supports literals with `\n \r \t \\ \' \" \0 \u{HEX}` escapes,
  bindings, `console.write`, `file.save` content, `file.read` results,
  `==`/`!=` and `< <= > >=` by content, `len` and byte indexing `text[i]`: no concatenation,
  slicing or mutation. Equality and ordering compare descriptor contents
  (length and bytes; ordering is byte-lexicographic, a shorter prefix first);
  a value outside the text descriptor range compares as an integer. Text can
  contain NUL through `\0`; file paths stop at the first NUL.
- `Char` literals are one printable ASCII character or an escape, evaluated to
  their Unicode scalar as an integer. There is no `Char` type, direct
  non-ASCII character is rejected (use `\u{...}`), and `as Char` is not a cast.
- `unsafe { ... }` parses and runs as an ordinary block. Stage0 has no raw
  pointer, foreign call or other unsafe-only operation, so it bypasses no
  check yet.
- Records are limited to declarations before the unit, tagged heap literals,
  postfix field reads and field assignment (including chained nested fields) on
  a mutable record binding:
  up to 4 record types and 16 fields total; every field is required exactly
  once, in any order. Field types are skipped, not checked; duplicate field
  declarations are not rejected. There are no generics, record patterns,
  structural equality, nominal type checking or
  contract conformance. A record is a heap array tagged
  `0x10000000 + type`, so `len`, indexing and equality still treat it as an
  array or integer; field access on a plain array carrying the same tag would
  be misread.
- `len(value)` is a stage0 builtin, not yet a specified standard-library
  routine: a text descriptor yields its byte length, a pointer in the array
  heap yields its element count, and any other value is a parse error. The
  classification is by pointer range (text descriptors
  0x140002000..0x140005000, array heap 0x14000C000..0x14000E000).
- `&&`/`||` use truthiness (any non-zero value is true) because stage0 has no
  `Bool` type or type checker; the specification requires `Bool` conditions.
  A short-circuited operand is scanned, not parsed, so a syntax error inside it
  is not diagnosed.
- `file.save`/`file.read` have no append, delete, exists or directory
  operations; paths are limited to 259 bytes (a longer path is a parse
  error); `file.read` takes at most the remaining 4 KB heap and truncates a
  larger file without a diagnostic; Win32 failures print `SABRE: io error`
  and exit 2; the module name is not validated (`file.write`/`console.read`
  are accepted); the path scratch buffer at 0x7408 is shared with
  `quoted_path_copy` (quoted source paths) and the runtime is single-threaded.
- The comment pre-pass scans 4095 of the 4096 source bytes; the last byte is
  left for the two-character lookahead.
- `stop`/`skip` unwind immediately out of `select` arms, nested blocks and routine calls (the calling statement is abandoned when the call returns). A `stop` in a routine called from a loop condition abandons the loop and the enclosing block instead of resuming it.
- `select` supports `_`, integer/Text/Char/`true`/`false`/array literal
  patterns, identifier bindings and `Name.Case` variant paths and payload patterns
  `Name.Case(field)` / `Name.Case(field: pattern)`; array patterns compare length and
  elements (nested arrays recursively, Text by content). A binding matches any
  value, is immutable, shadows enclosing names and is removed when the arm
  block ends (also on `stop`/`skip`). There is no
  exhaustiveness check and no record pattern; nested variant or record
  patterns inside a payload field are not supported.
- `defer { ... }` is limited to 95 pending blocks and is parsed only when it
  runs: a syntax error inside a deferred block is reported at scope exit, not
  when the `defer` is read. A `give` inside a deferred block replaces the value
  being returned. Deferred blocks share the flat binding table, so their
  bindings stay visible until the enclosing loop or routine restores the count.
- `as` casts accept only the integer type names `I8 I16 I32 I64 U8 U16 U32 U64`
  as a single word: `I128`/`U128`, non-integer targets and dotted type paths are
  parse errors because a stage0 value is one 64-bit word. There is no
  range-checked conversion, no float or `Char` cast and no type checker.
- The entry point is the body of the `unit` declaration, executed while it is
  parsed: a `routine main` is not called automatically and `unit main;` without
  a block runs nothing. The specification's exactly-one-`unit main` rule and
  the unit name are not enforced.
- Integer arithmetic is 64-bit and checked for `+ - *`, unary minus, `/`, `%`
  and zero divisors; a decimal literal above I64::MAX is a parse error because
  there is no typed literal adaptation, so the minimum integer is written
  `0 - 9223372036854775807 - 1`.
- At most 128 live bindings, 128 routines, 4 parameters per routine, 8
  arguments per call and 32 `Text` values (literals and `file.read`
  results). Routine-table overflow is
  diagnosed as a parse error; the binding table is now diagnosed too
  (`add_var_checked`); exceeding the other tables is not diagnosed.
- Bindings are lexically scoped per block: every block restores the binding
  count on exit and a call restores it on return. Lookup scans newest first;
  duplicate names are allowed.
- Type annotations are parsed and ignored; all values are 64-bit integers.
- Only the Windows PE target exists. ELF is specified but not implemented.
- The PE has a fixed image base and no relocations.
- A quoted source path is copied to the 0x7408 scratch buffer without its
  quotes and is limited to 259 bytes (a longer path is truncated, fails to
  open and falls back to the built-in program, exit 46). An unquoted path
  containing spaces is split by Windows command-line parsing and also falls
  back to the built-in program; quote paths with spaces.

## Technical debt

- `seed.hex` is hand-assembled; address comments must be maintained manually.
  A SABRE-owned assembler is required.
- The ad-hoc PowerShell test harness should become a SABRE tool.
- The runtime symbol tables are offset by 12 bytes from the documented design
  (they live at 0x210C instead of 0x2100) because of a displacement introduced
  during bootstrap growth. They work, but the gap is unused.
- The PE writer exists only as hand-placed header bytes inside the seed.
- Symbol-table offsets are documented in comments, not enforced by a tool.
- Fifteen `.text` routine header comments in `seed.hex` name an address 12 bytes
  below the first instruction (for example `parse_block @0x1080`, first
  instruction at 0x108C), the `data` header is at 0x150A while its content
  starts at 0x1569, one comment reads `sub rsp,0x1004` for bytes that encode
  `sub rsp,0x50`, and the source-text header labels the 4096-byte region 768
  bytes. The routine map in `bootstrap/stage0/README.md` lists the real
  addresses.
- `.text` is full, so stage0 now grows into an executable code cave inside
  `.idata` (0x2A40). This mixes code and data in one section until the
  SABRE-owned linker manages sections.
- `index_apply` at 0x2CB0 is a trampoline to the bounds-checked body at
  0x7C38; its old body at 0x2CB5 is dead but stays in place so following
  addresses do not move.
- The retired 16-entry routine and parameter tables at 0x2518 and 0x2940
  still occupy 0x288 bytes of `.idata`; they are unused but were left in
  place to avoid moving the call stack and text tables again.

## Known bugs

No known defects in the tested subset. Coverage is narrow; see the limitations.

## Release checklist

- [ ] stage0 subset conformance tests committed and run in CI
- [ ] SABRE compiler builds and runs on Windows x64
- [ ] SABRE compiler builds and runs on Linux x86-64
- [ ] ownership checker rejects and accepts the documented test corpus
- [ ] standard library tests pass
- [ ] package manager round-trip (new, build, test, publish-local)
- [ ] LSP smoke test with an automated client
- [ ] self-hosted compiler rebuilds itself reproducibly
- [ ] documentation generated from source and verified
- [ ] no prohibited-language dependency in the build (audited)
- [ ] LICENSE and attribution reviewed by the owner
