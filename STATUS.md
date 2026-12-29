# Status

Updated 2026-12-29. States: NOT STARTED, PLANNED, IN DEVELOPMENT, IMPLEMENTED,
TESTED, STABLE. Nothing here is STABLE.

## Summary

The hand-encoded Windows x64 seed interprets a SABRE subset and can compile
an I32 subset to Windows x64/ARM64 PE32+ and Linux x64/AArch64 ELF64. The native
subset covers local bindings, definite initialization, checked arithmetic, bitwise operations,
scoped loops, I32 selects with binding patterns and recursive routines.
The native compiler checks reachable returns in the entry unit and routines.
Windows x64 output runs locally. Other targets have checks for headers,
instructions, branch targets and applicable unwind metadata. The SABRE-written compiler
and native runtime are still unlinked. Self-hosting is pending.

The intended pipeline is source → tokens → AST → resolution and types →
ownership → HIR and SIR → optimization → machine instructions → SABRE
assembler and linker → target runtime. Stage0's default mode directly
evaluates source. In native mode it lowers a restricted source subset
directly to instructions and does its own image layout and branch fixups.
The SABRE-written entry compiler emits and runs entries with signed and
unsigned 8-, 16-, 32- and 64-bit integers, Bool, Unit, Char, inlined
calls and direct tail recursion on x64, ARM64 and WebAssembly. It resolves
scalar calls between explicitly supplied modules and runs on the
stage0 interpreter. Windows PE, Linux ELF, Mach-O, freestanding ELF
objects and WebAssembly also support separate scalar functions, including
non-tail and mutual recursion.

## Subsystems

| Subsystem | State | Details | Evidence |
| --- | --- | --- | --- |
| Language specification | IN DEVELOPMENT | draft 0.1: grammar, lexical, types, ownership, semantics, ABI, diagnostics, tooling | `specification/` |
| stage0 seed (PE32+) | TESTED | 82432-byte (0x14200) hand-encoded PE, image 0x300000, Windows x64 | `bootstrap/stage0/README.md`, built-in exit 46 |
| stage0 seed (Linux ELF64) | TESTED | 86016-byte ELF image with a hand-encoded x64 host adapter and the shared machine-code seed. Arguments, file I/O, native compilation, assembly and linking passed on Linux x64. | `bootstrap/stage0/linux_x64.hex`, `.github/workflows/bootstrap.yml` |
| stage0 SABRE Core interpreter | IN DEVELOPMENT | parses `unit`, `routine` declarations with parameters (up to 512 routines, overflow diagnosed), block, `value`/`change` with optional type, assignment, `give` with or without a value, `repeat` in pre-test, post-test (`until`), forever and `item in array` forms with `stop`/`skip` that unwind from nested blocks at once, `select` (first matching arm runs, later arms are skipped; patterns are `_`, integer/Text/Char/`true`/`false`/array literals, identifier bindings scoped to the arm and `Name.Case` variant paths); `defer { ... }` blocks that run LIFO when the scope exits (block end, loop body end, routine return including `give`; 95 pending blocks, a 96th is a parse error); `unsafe { ... }` blocks (parsed and run; no unsafe-only operations exist yet); routine calls with arguments, recursion and a call stack; integer expressions `+ - * / % & | ^ << >>` with the grammar's precedence and parentheses, checked for overflow and zero divisors; unary `- + ! ~`; comparisons `== != < <= > >=` with `Text` compared and ordered lexicographically by content; `as` casts to the 64-bit-or-smaller integer types; short-circuiting `&&`/`||`; `Text` literals with escapes, `Char` literals (Unicode scalar as an integer), basic records (declarations, tagged heap literals, field reads and direct field assignment; up to 4 types and 16 fields), basic variants (declarations, `Name.Case` tagged heap values, payload fields with positional/named construction and payload patterns in select; up to 4 types, 16 cases and 32 fields), contracts (declarations with required/default members and associated types, `extend Type conforms C` with conformance checking, method dispatch with `self`; up to 4 contracts and 16 members), `len(Text)` and `len(array)`, `console.write` (Text or signed integer), `file.save`/`file.read` (Win32 CreateFileA/WriteFile/ReadFile/CloseHandle; `read` returns a heap-backed Text descriptor; Win32 failures print `SABRE: io error` and exit 2), `true`/`false`, `()` unit literal (represented as 0), `//` line comments and nested `/* */` block comments with multi-line sources; array literals, indexing and chained element assignment on a bump-allocated heap with bounds checks; identifiers; 512-entry symbol table with newest-first lookup; parse errors print and exit 1; runtime traps print `SABRE: index out of bounds` (3), `SABRE: division by zero` (4), `SABRE: integer overflow` (5) or `SABRE: heap exhausted` (6). Loads up to 1048575 source bytes from a `.sabre` file, including paths with spaces, or uses the built-in source. | 736/736 tests in `tests/stage0/run_tests.ps1`; 197/197 spec cases in `tests/spec/run_spec_tests.ps1`; 30/30 programs in `tests/e2e/run_e2e_tests.ps1` |
| Native compiler | IN DEVELOPMENT | `seed.exe --native` compiles a restricted I32 subset. The SABRE driver lowers typed entry programs through HIR and uses the SABRE assembler for scalar arithmetic, control flow, deferred cleanup, inlined calls and separate recursive functions on x64 and AArch64. Its `--emit-pe` path links Windows frames with unwind metadata. General checked IR and the external function ABI remain pending. | `bootstrap/stage0/README.md`, `compiler/README.md`, `selfhost/` |
| Type checker | IN DEVELOPMENT | `sabrec check` resolves names and signatures in explicitly supplied modules, including qualified imports, re-exports and routine visibility. It checks scalar types, positional and named routine calls, pattern coverage and definite initialization without generating code. General rule and unification units remain separate. | `compiler/src/entry_modules.sabre`, `compiler/src/entry_native.sabre`, `compiler/src/typecheck*.sabre`, `selfhost/typecheck*.sabre` |
| Ownership / borrow checker | IN DEVELOPMENT | Native I32 locals have definite-initialization checks. State, region and error helpers are separate; a whole-program checker is pending. | `bootstrap/stage0/seed.hex`, `compiler/src/ownership.sabre`, `specification/borrowck.md` |
| IR and optimizer | IN DEVELOPMENT | AST/HIR/SIR structures, lowering, optimizer and cache helpers. No whole-program lowering or optimizer integration. | `compiler/src/hir.sabre`, `sir_lower.sabre`, `optimizer.sabre`, `incremental.sabre` |
| Object writer / linker | IN DEVELOPMENT | SABRE ELF64 and PE32+ writers link raw x64 and AArch64 entry streams. The PE writer also links compiler-produced functions with `.pdata` and `.xdata`. The ELF linker resolves `_start` from a SABRE single-text object and packages the executable. General relocations, multi-object linking and runtime integration are pending. | `linker/src/`, `tests/linker/` |
| Assembler | IN DEVELOPMENT | The SABRE textual assembler encodes a subset of x64 and AArch64, resolves labels and writes raw binaries for the ELF and PE writers. The SABRE compiler's I32 entry path uses the assembler's instruction-record interface. Full instruction coverage remains open. | `assembler/README.md`, `tests/assembler/` |
| Runtime | IN DEVELOPMENT | SABRE source for startup, panic, traps, allocation, synchronization and task contracts. Stage0 runs helper tests. A linked runtime is pending. | `runtime/src/`, `tests/runtime/` |
| Standard library | IN DEVELOPMENT | Core, collections, I/O, maths, random, Text/UTF-8 and option/result sources. The unit suite exercises copied routines on stage0. Separate module builds and platform domains are pending. | `stdlib/`, `tests/unit/`, `standard/README.md` |
| Package manager / build system | IN DEVELOPMENT | Manifest, version/range, graph, lockfile, workspace and registry helpers. No end-to-end package build. | `packages/src/`, `tests/packages/` |
| CLI (`sabre`, `sabrec`) | IN DEVELOPMENT | The compiler command tokenizes, checks syntax, runs semantic checking for entry units and emits native or wasm32 code. The project CLI and build dispatch remain partial. | `compiler/README.md`, `tools/src/`, `tests/tools/` |
| Formatter / test runner / docs | IN DEVELOPMENT | Formatter and test runner helpers. No complete tools or generator. | `tools/src/` |
| LSP | IN DEVELOPMENT | Server, protocol, state and dispatch source. No linked language server. | `tools/src/lsp_*.sabre` |
| Debugger / profiler / analyzer | IN DEVELOPMENT | Debug/DAP, disassembly and profiler helpers. No linked tools. | `tools/src/` |
| Linux ELF targets | IN DEVELOPMENT | The seed emits ELF64 from restricted SABRE source. Both Linux runners passed the native execution corpus. Full runtime and conformance are pending. | `tests/native/run_native_tests.ps1`, `tests/linker/run_elf_tests.ps1` |
| Windows ARM64 | IN DEVELOPMENT | The seed's direct compiler subset, the assembler example and the SABRE compiler's leaf entry subset run on Windows ARM64. The seed emits frames, unwind metadata and a relocatable IAT reference. | `tests/linker/run_pe_image_tests.ps1`, `tests/native/run_native_tests.ps1`, `targets/arm64/target.md` |
| Other targets | IN DEVELOPMENT | The SABRE compiler and linker emit x64 and ARM64 Mach-O objects and ad-hoc signed executables, as well as freestanding ELF objects. The Mach-O linker resolves external branches between SABRE text objects. Standalone WebAssembly modules support typed calls and scalar recursion. General Mach-O sections and relocations and freestanding startup are pending. | `linker/src/macho_executable.sabre`, `linker/src/macho_link.sabre`, `linker/src/elf_object.sabre`, `compiler/src/entry_wasm.sabre`, `targets/` |
| Self-hosting | NOT STARTED | chain designed | `bootstrap/README.md` |
| CI | IN DEVELOPMENT | Hosted Windows and Linux jobs run generated programs on x64 and ARM64. The macOS jobs inspect objects, check signatures and run the new images. The Linux x64 job builds and runs the seed and its toolchain. | `.github/workflows/bootstrap.yml` |

## Current verification

The SABRE-written entry compiler linked 201 fixtures per Windows target and
200 per Linux target in `tests/parse/run_entry_tests.ps1`. It ran the 201
Windows x64 outputs locally, including the framed PE programs.
The suite checks machine-code back edges, overflow, scope, first-match order,
non-exhaustiveness, covered arms, short-circuiting guards, definite
initialization, signed division and remainder, masked shifts, Bool typing
and matching, native code longer than 511 bytes, nested cleanup, eight live locals,
Unit entry status, Char escape equivalence and Unicode scalar order, integer
arithmetic and pattern matching at four widths, checked scalar casts,
inlined calls with named arguments and scoped cleanup, direct tail recursion,
and validation of unreachable code without emission. The same suite executes
201 WebAssembly modules in an independent engine, including recursion across
files, re-exported routines and checked operations in recursive bodies.
[Entry compiler](compiler/README.md#native-entry-compilation)

The Windows seed exited 46. The native suite passed 129 checks covering Windows x64
execution, x64/AArch64 instruction and image structure, call fixups, ABI
registers, unwind ranges, pattern bindings and definite-initialization diagnostics.
The hosted Linux jobs executed 75 cases on each architecture, including
stack examples and images linked from ELF objects. The hand-encoded Linux
x64 seed built byte-identically on Windows and Linux. On Linux, it read
and wrote files with spaces in their paths, ran its native compiler,
and built and executed source through the SABRE compiler and linker.
[Linux x64 execution](https://github.com/by-RUNPLACE/sabre/actions/runs/52132560315/job/161203309981),
[Linux ARM64 execution](https://github.com/by-RUNPLACE/sabre/actions/runs/52132560315/job/161203310003)
The SABRE PE linker produced a program that exited 42 on both Windows
architectures. The local PE suite verified both image layouts through the
4088-byte limit and executed the x64 entry beyond the former 504-byte limit.
The hosted Windows ARM64 job passed 72 programs, including
the 67 from the seed's direct compiler, one assembler example and four
programs from the SABRE compiler.
[Windows ARM64 execution](https://github.com/by-RUNPLACE/sabre/actions/runs/52127754230/job/161187748911)
The Mach-O suite checked both relocatable object layouts, their symbol and
relocation tables, and input rejection without buffer writes. The hosted
macOS job inspected both objects with `otool` and `nm`.
The macOS Intel and ARM64 runners verified signatures and executed four
programs each. The local suite also verifies the Mach-O entry bytes and each
SHA-256 page hash of the cross-module fixture.
[Mach-O execution on both hosted architectures](https://github.com/by-RUNPLACE/sabre/actions/runs/52630987838)
Changing the PE OS and subsystem versions from 6.0 to 10.0 in a working
leaf image reproduced `0xC000007B`. The seed compiler uses the tested 6.0
fields, writes the linker version and calculates the checksum after
filling its image metadata.
[Loader comparison](https://github.com/by-RUNPLACE/sabre/actions/runs/52082937309/job/161044272176)
Stage0 passed 736 cases, specification 197,
end-to-end 30, unit 157, compile-fail 37, PE emitter 36, runtime 18, tools 26
and packages 30. The parse suite checked 170 source units and the parser
token-stream fixture. The frontend suite passed five groups covering tokens,
byte spans, lexical failures and file syntax, including the native
control-flow example, generic declarations and complex patterns.
The entry suite ran 176 WebAssembly modules covering signed and unsigned values,
traps, scoped bindings, loops, pattern matching, cleanup and Char in an independent engine.
The largest fixture crosses the former 1023-byte output limit.
The ELF object suite checked both Linux and both freestanding object variants.
It linked 17 Linux test images, including leaf-call shims for loops and
8-, 32- and 64-bit unsigned programs, large compiler output and a 1280-byte text section on
both architectures. The Mach-O entry suite checked fourteen compiler-produced
objects and verified the 1280-byte text limit.
The ELF tests checked headers and assembled entry bytes through the
4096-byte limit on x64 and ARM64. They rejected oversized input and
partial AArch64 instructions. The textual
assembler suite passed 71 checks, including branch fixups, width-specific
memory transfers, x64 and AArch64 register arithmetic, AArch64 move-wide and
long multiply, Linux call-frame fixtures, ELF linking, expanded input and output
boundaries, and invalid input. The
WebAssembly tests checked two modules. All 59 existing
fuzz inputs replayed with zero process crashes or timeouts. The 11 benchmark
programs passed a one-run smoke check.

[The harnesses](tests/README.md) distinguish interpreted programs, source
units that only parse, and tests that exercise the assembled outputs.
The compile-fail suite asserts the seed's generic diagnostic text.
Full source compilation, static safety, target conformance and self-hosted
rebuilds have separate acceptance criteria and remain pending.

## Milestones

| Milestone | State | Acceptance test |
| --- | --- | --- |
| A identity and formal grammar | IN DEVELOPMENT | grammar parses the examples in the spec with a reference checker |
| B bootstrap | IN DEVELOPMENT | seed runs and evaluates `unit main() -> I32 { give 40 + 2; }` as 42 |
| C lexer and parser | IN DEVELOPMENT | stage0 parses the Core subset; every grammar production has a test |
| D type system and semantic analysis | IN DEVELOPMENT | well-typed examples accepted, ill-typed rejected with stable diagnostics |
| E native x86-64 backend | IN DEVELOPMENT | generated functions match hand-computed exit codes and memory state |
| F native executables and linking | IN DEVELOPMENT | `sabrec` output is a valid PE32+ and ELF64 executable that runs |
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

- Generic declarations and explicit generic arguments are parsed and
  ignored. Instantiation, pointers, full module resolution, `within`,
  `parallel` and meta are pending.
- `use` resolves up to 64 aliases within one source file. A private routine is
  reachable through its own module alias. Stage0 evaluates concatenated source.
  The SABRE compiler resolves separately supplied modules for its scalar subset.
- `()` parses as the unit literal but is represented as the integer 0; stage0
  has no `Unit` type.
- Arrays are literals, indexing and element assignment only: indexing and
  element assignment are bounds checked against the array heap (a base outside
  it is rejected), and an allocation that would pass the 1048576-byte heap end
  prints `SABRE: heap exhausted` and exits 6. There is no heap reclamation, so
  a loop that allocates eventually exhausts the heap. Escaped `Text` literals
  also allocate from this heap.
- `Text` supports literals with `\n \r \t \\ \' \" \0 \u{HEX}` escapes,
  bindings, `console.write`, `file.save` content, `file.read` results,
  `==`/`!=` and `< <= > >=` by content, `len`, byte indexing `text[i]` and checked concatenation. Slicing and
  mutation are pending. Equality and ordering compare descriptor contents
  (length and bytes; ordering is byte-lexicographic, a shorter prefix first);
  a value outside the text descriptor range compares as an integer. Text can
  contain NUL through `\0`; file paths stop at the first NUL.
- Stage0 evaluates a raw or escaped `Char` literal to its Unicode scalar as
  a 64-bit integer. Typed `Char` and casts belong to the SABRE entry compiler.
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
  0x140002000..0x140005000, array heap 0x140200000..0x140300000).
- `&&`/`||` use truthiness (any non-zero value is true) because stage0 has no
  `Bool` type or type checker; the specification requires `Bool` conditions.
  A short-circuited operand is scanned, not parsed, so a syntax error inside it
  is not diagnosed.
- `file.save`/`file.read` have no append, delete, exists or directory
  operations; paths are limited to 259 bytes (a longer path is a parse
  error); `file.read` takes at most the remaining 1 MiB heap and truncates a
  larger file without a diagnostic; Win32 failures print `SABRE: io error`
  and exit 2; the module name is not validated (`file.write`/`console.read`
  are accepted); the path scratch buffer at 0x7408 is shared with
  `quoted_path_copy` (quoted source paths) and the runtime is single-threaded.
- The interpreter reads at most 1048575 source bytes from disk. Native
  compilation accepts at most 8191 source bytes. Both reject oversized input.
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
- At most 512 live bindings, 512 routines, 4 parameters per routine, 8
  arguments per call and 56 `Text` values (literals and `file.read`
  results). Routine-table overflow is
  diagnosed as a parse error; the binding table is now diagnosed too
  (`add_var_checked`); exceeding the other tables is not diagnosed.
- Bindings are lexically scoped per block: every block restores the binding
  count on exit and a call restores it on return. Lookup scans newest first;
  duplicate names are allowed.
- Type annotations are parsed and ignored; all values are 64-bit integers.
- The stage0 interpreter has a host runtime. The native and WebAssembly
  entry subsets provide limited process or function entry behavior.
- The stage0 Windows seed PE has a fixed image base.
- A quoted source path is copied to the 0x7408 scratch buffer without its
  quotes and is limited to 259 bytes (a longer path is truncated, fails to
  open and falls back to the built-in program, exit 46). An unquoted path
  containing spaces is split by Windows command-line parsing and also falls
  back to the built-in program; quote paths with spaces.

## Technical debt

- `seed.hex` is hand-encoded, with manually maintained address comments.
  The SABRE assembler handles a subset of x64 and AArch64 instructions.
- The ad-hoc PowerShell test harness should become a SABRE tool.
- The runtime symbol tables are offset by 12 bytes from the documented design
  (they live at 0x210C instead of 0x2100) because of a displacement introduced
  during bootstrap growth. They work, but the gap is unused.
- The fixed PE probe uses a carrier-file alias. The ELF writer uses the
  stage0 octet-array output path. General linking is pending.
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

The checked subset and recorded limitations are listed above. A source can
be accepted by the seed while violating draft typing or ownership rules.

## Release checklist

- [x] stage0 subset conformance tests committed and run in CI
- [ ] compiler and conformance programs build and run on Windows x64 and ARM64
- [ ] compiler and conformance programs build and run on Linux x64 and AArch64
- [ ] compiler emits conforming macOS programs for x64 and ARM64 and they run under the macOS loader
- [x] signed scalar Mach-O entries and recursive routines run on macOS x64 and ARM64
- [x] 8-, 16-, 32- and 64-bit integer, Bool, Unit and Char entry programs compile to WebAssembly and run in an engine
- [ ] full-program WebAssembly compilation and runtime conformance
- [ ] freestanding x64 programs build and run without a hosted runtime
- [ ] ownership checker rejects and accepts the documented test corpus
- [ ] standard library tests pass
- [ ] package manager round-trip (new, build, test, publish-local)
- [ ] LSP smoke test with an automated client
- [ ] self-hosted compiler rebuilds itself reproducibly
- [ ] documentation generated from source and verified
- [ ] no prohibited-language dependency in the build (audited)
- [ ] LICENSE and attribution reviewed by the owner
