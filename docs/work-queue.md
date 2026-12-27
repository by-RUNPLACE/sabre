# SABRE production queue

This queue records development areas and their acceptance tests. See
[STATUS.md](../STATUS.md) for current implementation and verification.

## Work recorded on 2026-12-23

- 20 subagents in flight in disjoint areas (2026-12-23):
  generics completion in the seed (`seed.hex`); assembler `memory_alu_more`;
  compiler `typecheck.sabre`; compiler `lower.sabre`; compiler `mangle.sabre`;
  linker `elf_image`; linker `macho_image`; linker `reloc`; linker
  `imports_build`; runtime `stdio`/`io`; stdlib collections domain; stdlib core
  more routines; tools disassembler; tools linter; tools debugger/profiler;
  packages registry/cache/fetch; selfhost lexer; spec conformance cases
  (169+); compile-fail cases; examples.

## Next areas (in order)

Shortest path to stage1, from the 2026-12-24 gap analysis (the 2026-12-21
list below has been superseded; contracts, generics, hex/binary/octal
literals, Text byte indexing, argv access, short-circuit operands, records,
variants, `defer`, `unsafe`, nested comments and long sources are done):

1. Stage0 remaining language basics include Text slicing,
   `within`, `parallel`, floats, global `value`, function values and
   closures, `meta`, multi-file modules and larger tables.
2. Link a runnable SABRE compiler driver (`sabrec`/selfhost) from the
   compiler, assembler, linker and runtime SABRE source units. Integrate
   and expand the existing PE, ELF and WebAssembly output paths.
3. Complete the stdlib domains that are still planned (networking, data,
   time, crypto, concurrency, testing) and build them as modules.
4. Target runtimes and conformance, including loading the ELF probes on
   Linux x64/AArch64 and completing the Windows ARM64 and Darwin image paths.
   Incremental compilation and debug info are still pending.

## Rust source review

The supplied source export contained 40,317 `.rs` blocks in 4,284,616
lines. It was scanned in full to inventory the compiler, libraries, tools
and tests. It contains only Rust source files. The parts below were examined
in detail. Implementation follows the SABRE specification and retains the
hand-encoded seed and SABRE toolchain.

| Rust source reviewed | Application to SABRE | Acceptance evidence |
| --- | --- | --- |
| `compiler/rustc_hir_analysis/src/collect.rs`, `rustc_ast_lowering`, `rustc_interface` | Collect declarations before checking and lowering bodies. The native seed now does this within one file. Integrate it with the module graph and compiler resolver. | Forward and mutual calls compile to working PE. The module driver must also reject unresolved paths and correctly link cross-file references. |
| `rustc_mir_build`, `rustc_borrowck`, move-data and initialization analyses | Lower control flow to explicit edges in SIR before analyzing moves, initialization and loans. The native seed intersects initialization at direct branches. | A source-to-SIR suite must exercise partially initialized values, moves, aliasing, cleanup and diagnostics on rejected code. |
| `rustc_target`, `rustc_codegen_ssa`, `rustc_monomorphize` | Keep ABI, instruction selection, relocations and image formats explicit at target boundaries. | Run the same SABRE program under each target loader with real ABI calls and exit values. Check image headers and relocations separately. |
| `library/core`, `library/alloc`, `library/std` | Separate platform-independent core and allocation contracts from OS interfaces. | Build and link library modules, then run platform and freestanding programs using the corresponding domains. |
| `src/bootstrap`, `src/tools/compiletest`, rustdoc, Clippy, rustfmt and rust-analyzer | Keep bootstrap and conformance suites distinct. Fixtures should state whether they compile, fail to compile, run, or trap. Retain SABRE's text and structured diagnostic contracts. | Rebuild the compiler with itself, compare reproducible outputs, and verify the command-line tools on real programs. |

The SIR, target and tooling acceptance tests describe open integration work.
Current measured results are recorded in [STATUS.md](../STATUS.md).

## Snapshot (2026-12-21, verified after the last merge)

- seed: exit 46; 61952 bytes (image 0x10000).
- tests: stage0 682, spec 189, e2e 30, unit 157, compile-fail 37 = 1095 cases,
  linker 36 checks and 99 parse-checked units, all passing; fuzz 440 inputs
  (quoted argv[1]), 0 crashes.
- linker emitter output `sabre_min.exe`: 1536 bytes, SHA-256
  `939BB7CADB1A36BCB838ECB2F778BC30E27447443649AF21F85CF4853A546160`;
  stdout `SABRE OK\n`, exit 42; ASLR base observed 0x7FF69B270000.
- Latest feature commit d0340e8 is pushed to `origin main` (2026-12-24); all suites green.
- Current suites (2026-12-24): stage0 692, parse 156 units, unit 157, spec 196, e2e 30, compile-fail 37, linker 36, runtime 18, tools 26, packages 30; 11 benchmarks; fuzz crashes/ corpus 29 files, 0 crashes.
  follow it.

## Done

- stage0 added a clean 512-level parenthesis nesting guard: detours at 0x148A (entry), 0x86F5 (`()` exit) and 0x14A1 (`(expr)` exit) to `paren_enter`/`paren_exit_*` at 0xFEE0..0xFF25 with a depth cell at 0xFFF8; >512 gives `SABRE: parse error` (exit 1) instead of 0xC00000FD. Stage0 682/682 (3 new cases), spec 189/189 (3 new cases); the 3000-paren crash corpus input is now a clean parse error.
- stage0 allows optional whitespace before `:` in `value`/`change` binding type annotations (`bind_colon_skip` detour at 0x115E -> 0xFF26 in writable .idata). Stage0 685/685 (3 new cases), spec 190/190 (1 new case).
- stage0 supports `.len` on Text descriptors (`dot_len_hook` at 0xFF3C, detour at 0x8582 in postfix_ext); normal record field access unchanged. Stage0 687/687 (2 new cases), spec 191/191 (1 new case).
- stage0 rejects Text `+ - * / %` as clean parse errors (`text_op_guards` at 0xAEBF, detours at 0x7CA9/0x7CB7/0x7CC5/0x7CD4/0x7D0B) instead of pointer arithmetic; concatenation still unimplemented. Stage0 692/692 (+3 cases), spec 196/196 (+3 cases).

- stage0 fixed the Char double-quote + line-ending parse defect: strip_comments2 (0x33A0) entered text mode on the `" inside a '"' char literal, leaving the following newline raw; a detour at 0x33E5 -> strip_char_quote (0xFE85) skips '...' char literals with escapes. Stage0 679/679 (5 new cases), spec 186/186 (3 new cases), all other suites green; seed stays 61952 bytes.

- standard README refreshed to the real inventory: 26 modules, 180 exposed routines, 94,361 B total, 157 unit programs; Text byte indexing confirmed and Bool/type-declaration absence probed.
- all 10 compiler/src units with exposed routines verified by verbatim probes on the stage0 seed, 528 checks total, no defects: types (41), keyword (39, in 5 batches for the 56 Text descriptor cap), ast (58), hir (63), sir (59), diagnostics (44), resolver (48), ownership (67), parser (42), token (67); each unit passed with exit 0 and a mutated expectation exited 1. compiler/src/main.sabre is the in-progress entry point (declares routine main, not runnable on the seed yet).
- compiler typecheck rules verified by a verbatim probe (27 checks: range limits, literal typing against I8, parameter binding + I32 fallback, error table): no defects.

- compiler typecheck core verified by a verbatim probe (19 checks): fixed tc_expect's array aliasing and an unguarded rb[1] read in tc_unify_step.

- tests/e2e: 6 whole programs exercising variants, contracts, module aliases, bit literals, deep scopes and a record priority queue; 30/30.

- stage0 hex/binary/octal literals with `_` separators (`parse_number_ext` 0xF280); stage0 657/657, every suite green.

- stage0 module support: `use` aliases, single-file dotted call resolution and recorded visibility (self-module exception); stage0 638/638, every suite green.

- binding table 128 entries (names at 0x2114, lengths/values/mutability at 0xE000/0xE400/0xE800), image 0x10000, seed 61952 bytes; two fixtures moved to the 129th binding; stage0 599/599 and every suite green.

- stage0 capacity: heap 8192 and 56 Text descriptors (cursor/loop flag at 0xBD00/0xBD08), seed 53760 bytes; all suites green, stage0 597/597.

- stage0 source buffer 8192 bytes (defer tables 0xBA00, heap 0xC000, image 0xD000, seed 53760 bytes); every displacement recomputed; stage0 594/594.

- routine calls in repeat bodies verified in every form (8 stage0 cases, 592/592); the stdlib comments claiming they are not evaluated were corrected.

- stage0: short-circuit scan stops at a block brace (`skip_expression_ext` 0xB8B0), fixing `select a && b {` and `repeat cond {`; stage0 584/584.

- stage0 `argc()`/`argv(i)` builtins for program arguments after the source path; stage0 573/573, every suite green.

- stage0 Text byte indexing `text[i]` with bounds checks (`index_apply_ext` 0xB660); stage0 557/557, every suite green.

- stage0 contracts, extend/conforms and method dispatch (tables 0xB000, code to 0xAB66); stage0 539/539 and every suite green.

- compiler SIR lowering and structured diagnostics units in compiler/src, parse-checked with probes.

- stdlib: nine more routines across sort, stack, queue, set, map, heap and integer, each with a verbatim unit test; unit suite 84/84.

- tests/e2e and tests/compile_fail: 6 whole programs and 6 rejection cases for variants with payloads, array patterns, binding scope, chained assignment and loop scoping; e2e 18/18, compile-fail 30/30.

- stage0 variant payload fields: declarations, positional/named construction and payload patterns with literal/binding/`_` subpatterns, arm-scoped field bindings; 40 stage0 cases, stage0 465/465.

- compiler AST and HIR lowering units in compiler/src (ast.sabre, hir.sabre), parse-checked with probes.

- tests/spec: 13 cases for variants, array patterns, binding scope and chained assignment; spec 129/129.

- stdlib grows by six routines with verbatim unit tests: `parity`, `rotate_left` (bits), `digit_count`, `digit_sum` (integer), `midpoint`, `div_floor` (math); unit suite 75/75.

- compiler front end in SABRE: token ids/predicates, keyword lookup and a recursive-descent parser skeleton in compiler/src (parse-checked by the seed, no driver yet).

- stage0 variants: `variant Name { Case, ... }` declarations, `Name.Case` tagged heap construction and `Name.Case` path patterns in select (no payload fields yet); 23 stage0 cases, stage0 425/425 and spec 116/116.

- tests/parse: every `.sabre` unit under assembler, linker, compiler, stdlib, selfhost and targets is parse-checked by the seed (26 units, 0 failed).

- assembler probes are permanent unit tests: `modrm`/`rex`/`sib`, memory ModRM/displacement, little-endian byte extraction and shift/inc/dec/neg/not/setcc encoders (`encoder_extra`), RIP-relative and base+disp memory encoders, generated verbatim from the assembler source with hand-computed expectations; unit suite 67/67.

- stage0 select array patterns: array literal patterns match by length and element-wise (`values_equal_ext` 0x8A70). stage0 397/397, spec 116/116.

- stage0 binding capacity: `add_var_checked` (0x8A50) reports a parse error for a 33rd simultaneous binding. stage0 391/391.

- stage0 block scoping: `block_init_ext`/`block_exit_ext` (0x8A00/0x8A30) restore the binding count at block end; loop-body bindings no longer accumulate. stage0 389/389, spec 115/115.

- stage0 select: an empty select is a parse error (grammar: at least one arm); `parse_select3` is a do-while over arms. stage0 386/386, spec 114/114.

- stdlib `core.array`: `array_contains`, `array_index_of`, `array_count`, `array_reverse`, `array_fill` with verbatim unit programs; unit suite 59/59.

- stage0 chained field assignment: `a.b.c = v` through nested records (`record_store_chain_ext` 0x88D0, scan dispatch 0x89A0); 6 stage0 cases (384/384) and 1 spec case (113/113).

- stage0 select binding patterns: a bare identifier (not `true`/`false`, not `_`) matches any value and binds the scrutinee for its arm block only, restored at arm end on the normal and stop/skip paths (`parse_select3` 0x8730; `parse_select2` and `match_literal_ext` superseded); 11 stage0 cases (378/378) and 2 spec cases (112/112).

- stage0 select literal patterns: Text, Char and `true`/`false` parse through `parse_primary` and compare with `values_equal` (`match_literal_ext` 0x8710); 5 stage0 cases (367/367) and 2 spec cases (110/110) (0c93434).

- stage0 unit literal: `()` parses and evaluates to 0 (`unit_paren_ext` 0x86F0); 2 stage0 cases (362/362) and 1 spec case (108/108) (269eb1c).

- stage0 `private` visibility prefix: parsed and ignored like `expose`
  (`private_check_ext` 0x86C0); 4 stage0 cases (360/360) and 1 spec case
  (107/107) (1fa32a7).
- stage0 record field assignment: direct `value.field = expression` on a
  mutable record binding through `assignment_dispatch_ext` (0x85DC) and
  `record_store_ext` (0x85FE); 4 stage0 cases (356/356) and 2 spec cases
  (106/106); array and plain assignment regressions stay green (6e2cb86).
- stage0 records: `record` declarations (4 types / 16 fields), tagged heap
  literals with fields in any order, and `.field` reads; 19 stage0 cases
  (352/352) and 6 spec cases (104/104); code at 0x8200 in the extended space.
  No record patterns, field assignment, structural equality or nominal checks
  (56ae77d).
- stage0 Text escapes, Char literals and `unsafe` blocks: Text decodes
  `\n \r \t \\ \' \" \0 \u{HEX}` (UTF-8, scalar validation), Char evaluates
  ASCII/escapes to a Unicode scalar integer, `unsafe { ... }` parses and runs,
  and strip_comments skips escaped quotes. Seed stays 29184 bytes; stage0
  333/333, spec 98/98, e2e 12/12, unit 54/54, compile-fail 24/24, linker 36/36,
  fuzz 440 inputs 0 crashes (68ee948).
- stage0 quoted source path: `quoted_path_copy` (0x3BB3) copies a quoted
  argv[1] into the 0x7408 scratch buffer without quotes and points
  `CreateFileA` at it; unquoted paths unchanged. Seed stays 29184 bytes;
  stage0 288/288 (three new quoted-path cases), fuzz 440 inputs with quoted
  paths 0 crashes, linker test passes the emitter path quoted and no longer
  rejects whitespace repository paths (7aef987).
- stdlib collections completed: `core.set` (4 routines, sorted array with
  shifts), `core.map` (6 routines, ordered pairs, in-place update, find
  composition), `core.heap` (4 routines, binary min-heap sift up/down); 14 new
  unit programs copied verbatim, unit suite 54/54 on the stage0 seed; one
  flipped expectation in a temporary `set_add` copy exited 1 (9f877ae)
- stdlib collections: `core.stack` (5 routines) and `core.queue` (6 routines)
  on caller-owned state arrays; 11 new unit programs, all copied verbatim
  from the library; unit suite 40/40 on the stage0 seed (9ea1e7d)
- linker emitter v2: 1536-byte PE32+ exe from SABRE (`.text` + `.idata`;
  KERNEL32 GetStdHandle/WriteFile/ExitProcess; stdout `SABRE OK` + LF, exit
  42; computed checksum 0x7730; `.pdata` unwind for the entry; DIR64 base
  relocation with DYNAMIC_BASE/NX_COMPAT; ASLR relocation verified; test 36
  checks) (9f0dbc5)
- linkers emitter: `linker/src/emit.sabre` emits a runnable 1024-byte PE32+
  executable from SABRE (entry calls ExitProcess; exit 42 verified) (e3910d8)
- examples: six runnable programs with recorded stdout and exit codes (85f8463)
- stdlib: `core.bits`, `core.integer`, `core.array.array_equal`; 29 unit
  programs covering all 29 routines (c2a44e8)
- specification index lists all 32 normative documents (4d975cb)
- assembler: memory-operand encoders (`memory.sabre`, `memory_alu.sabre`);
  37 hand-checked probe cases passed
- tests/fuzz: stage0 random-input harness with crash classification and
  minimization; 440 inputs, 0 crashes; found quoted-path limitation
- stage0: routine tables grown to 128 entries (208d106)
- compiler token kinds in SABRE (ccde3ac)
- linker PE32+ offset tables + layout unit (a85e1d6)
- linker import directory constants (996bf19)
- stdlib integer math and array helpers (0b75d23)
- assembler ModRM/SIB + opcode encoders (5de235e)
- spec reconciliation (d2aae85)
- tests/spec conformance suite, 55 cases (2defe37)
- docs/compiler-internals.md (414d3b6)
- targets/windows-x64 definition (38628af)
- stage0 file.save / file.read (e7c8b3c), verified 98/98 at the time (the
  harness has grown since; see the snapshot)

## Fuzz findings

Found by the structured fuzz generator (`tests/fuzz`) and re-checked
2026-12-21 on the then-current seed; none of the three still reproduces as
recorded:

- A parse error inside an array binding initializer used to print
  `SABRE: parse error` and exit 0 after ~4 s. `unit main() { change v = [1, x]; }`
  now exits 1; `[1, x];` alone also exits 1.
- `skip` in a `repeat ... until` body used to never re-evaluate `until`.
  `unit main() { change j = 0; repeat { j = j + 1; skip; } until j >= 3; }`
  now exits 0.
- The 32-entry Text descriptor table used to be overrun by escaped Text
  literals, overwriting the loop flag at 0x2908. The table is now capped:
  `unit main() { change j = 0; repeat j < 38 { j = j + 1; console.write("\u{41}"); } }`
  prints 32 `A`s and exits 1 with `SABRE: parse error` instead of hanging or
  corrupting the loop flag.

- Latent ABI violation: `parse_array_literal` (0x2E32) keeps parsed elements
  on the stack, so a call made while an odd number is pending runs with rsp
  misaligned by 8. `parse_error` now realigns itself (0x14DF), so errors exit
  cleanly, but the misalignment remains for other calls at that depth.

- git push to origin previously timed out; it now succeeds (push of
  `9f877ae` completed with `$env:GIT_TERMINAL_PROMPT='0'`).

## Found by source probes (2026-12-21)

- `select a && b { ... }` is a parse error when `a` is false at run time:
  the short-circuit scan of the skipped operand runs into the arm brace.
  Bind the condition first (`value ok = a && b;`) or parenthesize it.
- `value.field[index]` did not work in a package probe; bind the field first.
- Field-then-index assignment (`q.items[i] = v`) is a parse error; alias the array first.
- Array types in routine parameter lists are a parse error; use an `alias`.
- Storing an element through a routine parameter is a parse error; the
  routines copy the parameter to a `change` binding first.
