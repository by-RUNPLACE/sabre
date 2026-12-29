# Changelog
- Not self-hosted.
- Windows x64 is the stage0 host. See Unreleased for cross-target image emission.
- stage0 added a 512-level parenthesis nesting guard: detours at 0x148A, 0x86F5 and 0x14A1 to `paren_enter`/`paren_exit_*` at 0xFEE0..0xFF25, depth cell at 0xFFF8; deeper nesting gives `SABRE: parse error` (exit 1) instead of 0xC00000FD. Seed stays 61952 bytes; stage0 682/682 (3 new cases), spec 189/189 (3 new cases). Removed from Known issues.
- stage0 allows optional whitespace before `:` in `value`/`change` binding type annotations (`bind_colon_skip` detour at 0x115E -> 0xFF26); stage0 685/685, spec 190/190.
- stage0 supports `.len` on Text descriptors (`dot_len_hook` detour at 0x8582 -> 0xFF3C in postfix_ext); non-Text values still use normal record field lookup. stage0 687/687, spec 191/191.
- stage0 rejects `+ - * / %` when either operand is a Text descriptor (`text_op_guards` at 0xAEBF, detours at 0x7CA9/0x7CB7/0x7CC5/0x7CD4/0x7D0B) as clean parse errors instead of pointer arithmetic; Text concatenation remains unimplemented. stage0 692/692, spec 196/196.
- stage0 fixed the Char double-quote + line-ending parse defect: `strip_comments2` (0x33A0) entered text mode on the double quote inside `'"'`, leaving the following newline raw; `strip_char_quote` (0xFE85) skips char literals with escapes via a detour at 0x33E5. Seed stays 61952 bytes; stage0 679/679 (5 new cases), spec 186/186 (3 new cases).
- Not self-hosted.
# Changelog

All notable changes to SABRE are recorded here. The format follows Keep a
Changelog; versions follow semantic versioning.

## [Unreleased]

### Added
- `sabrec check` resolves same-file routine and unit signatures before checking bodies. It validates forward and recursive calls, named and positional arguments, return paths and libraries without a process entry.
- `sabrec check` checks entry-unit names, types, pattern coverage and definite initialization without producing an artifact. It accepts up to 62 live source locals and does not apply the emitter's temporary or instruction limits.
- The WebAssembly entry backend assigns dense block IDs and dispatches with a structured branch table. It reuses the frontend workspace for label and block metadata.
- The entry compiler supports I64 and U64 literals across their full ranges, checked arithmetic, shifts, casts and pattern matching. Native code preserves wide local and temporary values, and WebAssembly uses I64 instructions and locals when required.
- The assembler supports x64 32-bit register transfers to and from memory, plus AArch64 unsigned-offset byte, halfword, word and doubleword transfers. Tests verify exact scaled offsets and preservation of adjacent bytes.
- The textual assembler supports register PUSH and POP on x64 and W/X register-pair loads and stores on AArch64, including offset, pre-index and post-index forms. Linux fixtures exercise these instructions across nested calls.
- The entry compiler supports I8, U8, I16 and U16 with contextual literals, checked arithmetic, width-masked shifts, comparisons, casts and patterns. The x64, AArch64 and WebAssembly backends share the same narrow integer rules.
- The SABRE Mach-O and ELF entry object writers accept 1280 bytes of text on x64 and AArch64. The Linux object linker accepts the larger ELF layout, and macOS inspection fixtures cover compiler-generated code above the old limit.
- The entry compiler can write 1280 bytes of native code and uses a 4096-byte WebAssembly workspace. A single checked-arithmetic fixture crosses the old output limit on each hosted native target and in an independent WebAssembly engine.
- The SABRE ELF executable writer packs its file output into little-endian words and accepts raw code up to 4096 bytes. The minimum file size and existing object-link interface are preserved.
- The SABRE PE32+ linker accepts 4088 bytes of leaf entry code. It aligns the raw text extent, places the relocation block after it and preserves the existing layout for small images.
- The textual assembler accepts 8192 source bytes and 128 instruction or label records. The assembler and compiler share a packed output writer that preserves the exact byte length, including raw x64 streams of 1280 bytes.
- The AArch64 textual assembler encodes MOVN, MOVZ and MOVK for W and X registers and SMULL and UMULL for 32-bit sources with a 64-bit destination. Compiler-generated immediates and checked products use the same encoders.
- The hand-encoded stage0 interpreter decodes raw two-, three- and four-byte UTF-8 Char literals. It checks for a closing quote after one scalar and matches raw and escaped forms by value. The PE and Linux ELF layouts are unchanged.
- The entry compiler implements U32 locals, contextual literals, checked arithmetic, unsigned comparison, shifts and pattern matching on x64, AArch64 and WebAssembly. Explicit I32/U32 casts preserve the word bits, and Char/U32 casts validate scalar values. Hosted native code reports invalid casts with exit status 7.
- The entry compiler supports typed Char locals, Unicode scalar comparisons and Char `select` on x64, AArch64 and WebAssembly. Raw UTF-8 and escaped spellings of the same scalar match the same pattern.
- Stage0 accepts 64 `use` declarations in a source file. Its relocated alias and path tables preserve visibility checks and reject the 65th declaration.
- The entry compiler accepts Unit-returning `main`, including implicit returns after cleanup. Unit bindings, comparisons and binding patterns work on x64, AArch64 and WebAssembly. The process and Wasm entry conventions return status zero for Unit.
- The entry compiler supports eight live I32 and Bool locals across its native and WebAssembly targets. x64 keeps the additional locals in volatile XMM registers and shares the same checked assignment, pattern capture and cleanup rules.
- The native and WebAssembly entry backends run `defer` on normal scope exits and through `give`, `stop` and `skip`. Cleanup runs in reverse registration order, preserves evaluated return values, and contributes to definite initialization. Scoped `unsafe` blocks share the same cleanup handling.
- The SABRE compiler emits executable WebAssembly from checked I32 and Bool entry programs with mutable locals, loops, short-circuit guards and `select`. The Wasm backend lowers native entry blocks to a structured dispatcher, uses function locals and preserves arithmetic traps. The independent engine ran 54 modules.
- The entry compiler accepts 8192 source bytes, 512 tokens and 128 instruction or label records. The ELF writer accepts up to 847 code bytes while preserving the minimum 512-byte file size. The entry suite compiles and links a program longer than the previous ELF code limit for each hosted target.
- The stage0 interpreter uses a 64 KiB heap in zero-filled image memory. Array indexing, aggregate matching, escaped text and file I/O use the new bounds. Interpreter tests check an 8191-element exact fit, an overflowing allocation and array-pattern matching above the old heap boundary.
- The textual x64 assembler accepts 32-bit register operands, two-register multiplication, signed and unsigned division, `cdq` and `cqo`, and shifts and rotates with CL or immediate counts. The native compiler shares the register ALU and shift encoders with the assembler.
- The textual AArch64 assembler accepts `udiv`, `sdiv`, `lslv`, `lsrv`, `asrv`, `rorv`, `madd` and `msub` in the W and X register forms. These instructions share an encoder with the SABRE compiler. The assembler checks operand count, register width and zero-register spelling.
- Native entry programs can declare, infer, compare and assign Bool locals. Both Boolean values can exhaust a `select` without a wildcard. Missing values get an E3003 witness, and patterns covered by the two literals report both source positions.
- The machine-code seed supports 512 simultaneous bindings across routine calls. The larger tables live in the zero-filled image area shared by the PE seed and Linux adapter. Fixture programs verify a writable final slot, explicit rejection past the limit and both sides of the recursion limit.
- The compiler and SABRE ELF object writer support freestanding AArch64 leaf functions with the `aarch64-none` target. The ELF suite calls both freestanding architectures through SABRE-assembled Linux test shims. The Mach-O suite also inspects native loops for both macOS architectures.
- The SABRE assembler and entry compiler emit signed division, remainder and masked shifts with variable operands on x64 and AArch64. Compound assignments use the same operations. Division emits explicit overflow and zero-divisor edges, and the constant and runtime paths agree that `I32::MIN % -1` is zero.
- Native `repeat` guards accept Boolean negation and short-circuiting conjunction and disjunction. Both operands are checked, while generated branches evaluate the right operand only when needed.
- Stage0 accepts up to 262143 disk source bytes on Windows and Linux x64. The machine-code seed moves its routine tables above the expanded source region and the Linux adapter relocates the argument buffer. The PE and ELF file sizes stay unchanged.
- The SABRE entry compiler generates native branches for exhaustive I32 `select`. Literal, wildcard and immutable binding patterns run in source order. Covered arms are checked and reported without affecting control flow. Non-exhaustive selections include an uncovered value and branch joins handle definite initialization.
- The SABRE entry compiler emits register-based I32 code for mutable bindings, assignments and `repeat` control flow through the SABRE assembler. Runtime arithmetic preserves overflow traps. Scope checking rejects immutable assignment and uninitialized reads, and the executable tests check backward branches and both explicit and loop-exit initialization.
- The file parser accepts records, variants, generic constraints, aliases, contracts, extensions, foreign signatures and meta declarations. It handles nested type closers, record literals, named arguments, variant and array patterns, and scoped and parallel statements. Native lowering checks complex type annotations against the narrower entry subset.
- The hand-encoded Linux x64 host adapter wraps the seed's machine-code sections in ELF64 and uses direct Linux system calls for arguments, exit and file I/O. The injector places the bytes without calling a compiler, assembler or linker. CI runs the seed, its native compiler and the SABRE assembler/linker on Linux x64.
- The textual assembler supports x64 register-based loads, stores and LEA, plus AArch64 stack addressing, comparisons and conditional branches. The AArch64 subtraction path now supplies the register encoder's shift operand. The suite validates signed displacements, immediate bounds and executes stack and branch examples in Linux CI.
- The SABRE ELF writer creates x64 and AArch64 entry objects. The ELF linker reads these objects, resolves `_start`, verifies its section and offset, and emits a runnable image. The `x86_64-none` entry subset emits an OS-independent `main` leaf object. Linux CI inspects the objects and runs the linked executables.
- `sabrec --check-syntax` parses files containing module headers, use aliases, routines and units. The parser handles mutable bindings, assignments, repeat loops, basic select patterns, defer and unsafe blocks, and array, unit and cast expressions. The frontend suite checks the existing native control-flow example and malformed forms.
- The SABRE entry compiler lowers parsed units and bindings through its shared HIR module. Stage0 reads source bundles up to 131071 bytes, enough to run the combined frontend and backends, with the seed file length unchanged.
- The Windows ARM64 runner passed all 72 execution cases after the PE version-field fix.
- The SABRE compiler and Mach-O writer build relocatable `_main` objects from I32 entry source on macOS x64 and ARM64. The assembler supports x64 `ud2` and ARM64 `brk` for folded traps. Local tests verify all four result and trap objects, and CI sends them through the macOS object readers.
- The native Windows ARM64 image now uses the same PE OS and subsystem version fields as the SABRE PE linker. A hosted loader comparison showed that changing only these fields from 6.0 to 10.0 reproduces `0xC000007B`.
- `sabrec --emit-wasm` compiles the same I32 entry input to a WebAssembly module exporting `main`. The SABRE encoder writes signed LEB128 and uses `unreachable` for a folded arithmetic trap. The entry suite checks five modules with an independent engine.

- Stage0 maps space for 512 routines and their visibility and generic metadata after the source buffer. The 513th declaration still produces a parse error. The checked-in machine-code seed keeps its original file length.
- `sabrec --emit-entry` compiles a pure I32 entry unit and its immutable bindings through the SABRE lexer, parser, constant folder and assembler. The resulting code links with the SABRE ELF or PE writer on x64 and AArch64. Checked arithmetic preserves native trap exit statuses. Local tests cover all four output layouts and execute the four Windows x64 cases.
- The hand-encoded ARM64 Windows emitter writes a PE checksum and the linker version used by the SABRE PE linker. The native tests recompute the checksum over the finished executable.
- `sabrec --tokens` and `sabrec --check-syntax` read source with a SABRE lexer wired to the SABRE parser. The lexer validates UTF-8, tracks byte spans, scans comments and literals, and produces stable diagnostic identifiers. Parser precedence now matches the grammar for comparisons and bitwise operators. The Windows ARM64 runner also executed the independently assembled and linked PE sample with exit status 42.
- The SABRE PE32+ linker turns assembled Windows x64 and ARM64 leaf entry code into a console executable with ASLR, NX, a DIR64 relocation and a computed checksum. Its x64 example exits 42 on Windows. Stage0 writes the actual packed PE bytes through the hand-encoded `file.saveWords` builtin. The ARM64 image passes structural checks and has a separate record in the hosted execution suite.
- The SABRE assembler reads `.sasm` files and emits exact x86-64 and AArch64 instruction bytes. It checks all branch fixups before emission, and the stage0 assembler bundle and SABRE ELF linker build Linux fixtures. The local assembler suite covers both architectures and malformed inputs.
- Stage0 `file.save` accepts a checked byte count for writing a prefix of Text or octet-array content.
- Stage0 reads interpreter source files up to 65535 bytes into a non-executable PE section and rejects oversized files and raw NUL bytes. The interpreter and native compiler validate UTF-8 and accept a leading BOM. The seed stays at 82432 bytes. The stage0 suite passed 714 cases and the native suite passed 128 checks.
- Native I32 expressions support bitwise complement, AND, XOR, OR and masked shifts with the specification's precedence. `tests/native/run_native_tests.ps1` passed 126 checks, including x64 execution and exact x64/AArch64 instruction encodings.
- The SABRE Mach-O object writer emits x64 and ARM64 text objects with defined and undefined external symbols and branch relocations. The local object suite passed both architectures and the rejection checks.
- The hand-encoded compiler emits Windows ARM64 PE32+ with a shared ExitProcess import thunk, chained X29/X30 frames, shared routine epilogues and ARM64 exception metadata. `tests/native/run_native_tests.ps1` passed 116 checks and exported 58 cases for Windows ARM64 in addition to the two Linux targets.
- The hand-encoded seed now compiles an I32 subset to Windows x64 PE32+ and Linux x64/AArch64 ELF64, with checked arithmetic, scoped locals, pretest and posttest loops, `stop`/`skip` and exhaustive literal `select`. Output is deterministic, fits a 4 KiB code section and refuses an existing destination. See `tests/native/run_native_tests.ps1`.
- Native compilation collects routine signatures before emitting bodies. It supports forward calls, mutual recursion, up to four I32 arguments per call, target ABI register passing and Win64 unwind ranges. It diagnoses arity mismatches with E3028.
- Native `change name: I32;` emits no store. The seed tracks initialization through lexical scopes, `select`, `repeat`, `stop`, `skip` and returns, reporting E4024 for unsafe reads. The compiler accepts nested returns from `main` and routines and rejects reachable fallthrough.
- Native I32 `select` supports immutable binding patterns and first-match order. Duplicate and covered arms undergo source validation without contributing to definite initialization. Packed declaration flags stay separate from the scope frontier during duplicate checks and scope exit. `tests/native/run_native_tests.ps1` passed 115 checks after regenerating the seed.
- The native harness exports the runnable cases and expected exit codes for actual Linux loader tests in CI on x64 and AArch64. Local export and image header checks passed for 58 programs per target. The hosted jobs are pending execution.
- Stage0 implements `Text + Text` directly in x86-64 machine code, with heap and descriptor checks. `file.save` packs octet arrays after checking every element. Stage0 703/703 and spec 196/196 passed with the 82432-byte seed.
- The SABRE assembler driver validates x64 instruction records, restores table counts on errors, corrects XOR/CMP and emits syscall. AArch64 encoders now support MOVZ and SVC. The ELF writer and regression suite use SABRE-generated entry code for both Linux architectures.
- The WebAssembly encoder builds a module around an opcode stream for `main() -> I32`. Two fixtures passed exact byte checks and returned 42 and -65 in an independent engine.
- The compiler's token-stream parser rejects missing delimiters and propagates invalid subexpressions. The parse suite tests these cases against the live parser.
- all 10 compiler/src units with exposed routines verified by verbatim probes on the stage0 seed, 528 checks total, no defects: types (41), keyword (39, in 5 batches for the 56 Text descriptor cap), ast (58), hir (63), sir (59), diagnostics (44), resolver (48), ownership (67), parser (42), token (67); each unit passed with exit 0 and a mutated expectation exited 1. compiler/src/main.sabre is the in-progress entry point (declares routine main, not runnable on the seed yet).
- standard/README.md refreshed to the real stdlib inventory: 26 modules, 180 exposed routines, 94,361 B total, 157 unit programs; Text byte indexing confirmed and Bool/type-declaration absence probed. STATUS.md summary and Standard library row updated to match.
- compiler typecheck fixes found by a verbatim probe: tc_expect returns a fresh context instead of mutating its argument, and tc_unify_step reads a parameter payload only after the kind matches (it trapped on [29,n] vs a primitive). Probe: 19 checks, exit 0; a mutated copy exits 1.
- stage0 explicit generic arguments at use sites: record literals (Box<I64> { ... }), variant construction (Maybe<I64>.Just(1)) and routine calls (id<I64>(5)) are parsed and ignored; a '<' that is not a balanced list followed by '{', '.' or '(' stays a comparison (skip_use_type_args 0xFE44, skip_type_args_then_ws 0xFE17); stage0 674/674.
- compiler type checker split into typecheck.sabre (context, unification, subtyping, argument checks) and typecheck_rules.sabre (literal typing, fallback, error table with mirrored private helpers) to fit the 8192-byte source buffer; parse suite 156/156.
- stage0 generic parameter lists on record, variant and routine declarations (record_generic_head 0xFD24, variant_generic_head 0xFD88, routine_generic_head 0xFCB4); parameters are placeholders, explicit use-site arguments are still rejected; stage0 suite 668/668.
- tests/spec: cases 169-183 for defers, nested unsafe scopes, record chains as arguments, variant payload arrays, select conditions, Text index boundaries and traps, integer casts, short-circuit effects, recursion depth, file overwrite roundtrip, Char/\u escapes, Text ordering, division signs and defer on skip/stop; spec suite 183/183.
- stranded agent work completed and verified by the main session: assembler memory ALU forms (memory_alu_more), selfhost type checking (typecheck, typecheck_unify), tools disassembly tables and LSP server, package registry, and the stdlib collections domain (bit_set, deque, dynamic_array, list, ordered_map, ordered_map_ops); all parse-checked, parse suite 154/155 (the oversized compiler typecheck is separate).
- selfhost x64 codegen units (codegen, codegen_frame, codegen_x64, codegen_x64_control, codegen_x64_frame, codegen_x64_mem): emission buffer, label table, frame layout, instruction encoders, relocations and memory forms, probe-verified.
- package workspace unit (packages/src/workspace.sabre): member tables, lookup, edges, topological build order and summary, probe-verified.
- compiler optimizer unit (compiler/src/optimizer.sabre): checked constant folding, CSE value numbering, use counts, strength reduction, branch folding, DCE and the pass driver, probe-verified.
- compiler incremental dependency unit (compiler/src/incremental.sabre): CRC-64 fingerprints, dep-graph records, dirty propagation, query result cache and invalidation, probe-verified.
- fuzz corpus: 30 structured hostile inputs for contracts, use paths, literals, payload/array patterns, Text escapes, deep nesting and generics; replay 30 files, 0 crashes.

### Fixed
- The native entry compiler verifies names and types on unreachable paths after `give`, `stop` and `skip` and in unreachable loop bodies and guards. It emits no instructions or initialization edges for those paths.
- The stage0 interpreter and the hand-encoded native emitter return zero for signed minimum modulo minus one, in agreement with the SABRE compiler and specification. The zero-divisor and quotient-overflow traps remain separate.

### Known issues
- stdlib io buffered byte stream (stdlib/io/buffer.sabre): init/len/remaining, byte and slice writes, reads, peek, compact, clear, line scan and equality over a caller-owned array, with 11 unit programs.
- stdlib math statistics and PRNG modules (stats.sabre, rng.sabre): sum/min/max/range/mean/median/variance/stddev/clamp and xorshift64 + PCG32 over caller state, with 15 unit programs and documented vectors.
- debug adapter protocol unit (tools/src/dap_protocol.sabre): DAP message kinds, command ids, capabilities, pending request table, breakpoint validation and error summaries, probe-verified.
- compiler SIR lowering unit (compiler/src/sir_lower.sabre): HIR-to-SIR instruction arena, basic blocks with terminators, implicit returns, error paths, probe-verified.
- package publish unit (packages/src/publish.sabre): state transitions, manifest/archive validation, FNV checksum, payload ids and error mapping, probe-verified.
- compiler ABI unit (compiler/src/abi.sabre): argument classification, register slots, stack alignment, return registers, record/variant/contract layout, probe-verified.
- test runner and reporter units (tools/src/test_runner.sabre, test_report.sabre): discovery ordering, selection, case comparison, summary counters, report parts and exit decision, probe-verified.
- stdlib random domain (stdlib/random/random.sabre): 32-bit LCG over a caller-owned state with next/below/range/roll/bool/shuffle/pick and documented vectors, 8 unit programs.
- linker CodeView debug info helpers (codeview.sabre): RSDS record, GUID fields, PE debug directory entry, .debug$S subsections, section contribution, S_PUB32 and string table offsets, with a check unit.
- linker map file writer (mapfile.sabre): symbol sorting, section totals, hex address formatting, column padding and PE section flag names, with a check unit.
- stdlib UTF-8 text module (stdlib/text/utf8.sabre): sequence length, continuation/ASCII tests, scalar decode/encode length, RFC 3629 validation, scalar count and next index, with 8 unit programs.
- benchmarks: text scanning, deep record chains and variant dispatch programs with exact-output checking in the runner (11 benchmarks).
- formatter layout rules (tools/src/fmt_layout.sabre): indentation, line width, breaking decisions, comment attachment and blank-line policy, probe-verified.
- runtime entry unit (runtime/src/entry.sabre): entry state, startup stage ordering, exit-code mapping and stack-alignment invariants, probe-verified with mutation.
- examples/stage0: four runnable feature examples (contract dispatch, module aliases with visibility, hex/bit literals, defer LIFO on normal and early return) with recorded output.
- debugger and profiler source units (debug_commands, debug_state, prof_report) with probe-verified tables and helpers.
- linker executable image builder (image_build.sabre): DOS/COFF/PE32+ headers, data directories, section headers and the PE checksum, with a check unit.
- selfhost driver options, compilation session and diagnostic rendering units (options.sabre, session.sabre, diagnostics_print.sabre), probe-verified.
- runtime concurrency, async task-state and IO error units (concurrency.sabre, async.sabre, error.sabre), probe-verified with mutation.
- tests/e2e: 6 whole programs for variants, contracts, modules with aliases, hex/bit operations, 41-binding scopes and a record priority queue (30/30).
- compiler x64 codegen unit (compiler/src/x64.sabre): register tables, instruction forms, SIR-to-form selection, Windows argument assignment and frame sizes, probe-verified.
- stdlib text and io domains: `stdlib/text/text.sabre` (empty, byte_at, starts/ends_with, equals, index_of_byte, count_byte, is_ascii) and `stdlib/io/path.sabre` (separator, basename, extension, join_size), 13 unit programs (115/115).
- tests/spec: 12 cases for contract dispatch, extend/conforms, use aliases with visibility and hex/binary/octal literals (168/168). `self.x = 5` is recorded as unsupported.
- assembler: indirect jmp/call, loop/jrcxz, RIP-relative disp32, push imm, leave/enter and short xchg encoders (jumps.sabre, stack.sabre, encoder_short.sabre), probe-verified.
- stage0 integer literals: hexadecimal `0x`, binary `0b` and octal `0o` prefixes and `_` digit separators (only between digits, I64::MAX range check in every base), parsed by `parse_number_ext` at 0xF280; 19 stage0 cases (657/657).
- stage0 module support: use aliases (16 imports), single-file lias.routine(args) resolution, and recorded expose/private visibility with a self-module exception; tables at 0xEC00, code 0xAB66..0xAEB7. 39 stage0 cases (638/638).
- stage0 binding table 32 -> 128 entries (names at 0x2114, lengths/values/mutability relocated to 0xE000/0xE400/0xE800), image 0x10000, seed 61952 bytes (0xF200); 24 displacements recomputed and the cap test re-encoded with imm32 (0x80 sign-extends). The spec and compile-fail fixtures moved to the 129th binding. 599/599 stage0.
- stage0 capacity: array heap 4096 -> 8192 bytes (image 0xE000) and Text descriptor table 32 -> 56 entries; heap cursor and loop flag moved to 0xBD00/0xBD08, 25 displacements recomputed; seed 53760 bytes (0xD200). Descriptor release at block end was rejected as unsound (Text values escape their block). 597/597 stage0.
- stage0 source capacity doubled to 8192 bytes: defer tables moved to 0xBA00, array heap to 0xC000..0xD000, `.idata` grown to 0xB000, image 0xD000, seed 49664 bytes (0xC200); 34 displacement groups recomputed and every suite re-run (594/594 stage0).
- assembler driver with labels, two passes and branch fixups (assembler/src/driver.sabre + check unit).
- linker object reader and image layout units (link_object, link_layout) with relocation application and two check units.
- formatter units in SABRE (tools/src/fmt_options, fmt_style, fmt_dispatch): option/mode parsing, canonical style rules and the outcome/exit contract; probes with mutation.
- compiler ownership unit in SABRE: places, loans, conflicts, init state and checker stack, with four mutated probes.
- tests/runtime: permanent probes for all 58 routines of the runtime units (18 programs, mutation-checked).
- LSP server units in SABRE (tools/src/lsp_protocol, lsp_state, lsp_dispatch): method/error ids, server state and document table, lifecycle dispatch; probes with mutation.
- permanent probe suites for tools/src and packages/src (26 + 30 programs, every routine exercised, non-vacuity checked); WebAssembly target definition and wasm binary encoders with a V8-validated minimal module.
- Linux x86-64 ELF64 target definition and linker constants/header builder (targets/linux-x64, linker/src/elf.sabre + check unit).
- Darwin Mach-O target and linker constants (targets/darwin-x64, linker/src/macho.sabre + 26-check unit) and ARM64 target plus 15 AArch64 instruction encoders (targets/arm64, assembler/src/aarch64.sabre + 21-check unit).
- runtime units for allocator operations, formatting counts, atomics ordering, wait/wake and TLS/thread bookkeeping, with mutated probes.
- assembler SSE2 scalar double encoders (`sse.sabre`, `sse_memory.sabre`) with XMM helpers and hand-computed probes.
- tests/spec: 12 cases for defer in nested loops, parameter shadowing, recursion with defer, skip/stop in repeat-until, chained element and Text field stores, file round trip, escape arithmetic and trap ordering; 156/156.
- tests/compile_fail: 7 rejection cases (unknown record type, duplicate field, empty variant, payload trailing comma, unknown module segment, defer without block, number above I64::MAX); 37/37.
- compiler SIR lowering and structured diagnostics units (compiler/src/sir.sabre, diagnostics.sabre), parse-checked with mutated probes.
- runtime core in SABRE (`runtime/src`: exit codes, panic, trap, memory, start contract), parse-checked with 93 probe checks; `tests/parse` now scans `runtime/`.
- assembler `memory_more`: ALU/test/imul/inc/dec/mov memory-immediate forms on top of `encMem`, with hand-computed probes.
- selfhost driver skeleton: `pipeline.sabre`, `dispatch.sabre`, `main.sabre` (stage ids, handler table, argument record, stage walk), parse-checked and probe-tested.
- stdlib: `lower_bound` (sort), `stack_clear`, `queue_is_full`, `set_is_empty`, `set_max`, `map_key_at`, `heap_is_empty`, `is_square`, `reverse_digits`, each with a verbatim unit test; unit suite 84/84.
- stage0 variant payload fields: `Case(field: Type)` declarations (32 fields), `Name.Case(...)` construction with positional/named/mixed arguments, and payload patterns `Name.Case(field)` / `Name.Case(field: pattern)` with literal, binding or `_` subpatterns; bound fields are arm-scoped immutable bindings. Code 0x9800..0x9ED0, tables 0x90C0..0x97C8. 40 stage0 cases (465/465).
- compiler AST and HIR lowering units: `ast.sabre` node kinds/constructors/classification and `hir.sabre` AST-to-HIR mapping with recursive lowering (parse suite 34/34).
- tests/spec: 13 conformance cases for variant path patterns, array literal patterns, binding shadowing/release and chained field assignment (129/129).
- stdlib: `parity` and `rotate_left` (bits), `digit_count` and `digit_sum` (integer), `midpoint` and `div_floor` (math), each with a verbatim unit test; unit suite 75/75.
- compiler front end in SABRE: `compiler/src/token.sabre` (all 35 keyword ids and token predicates), `compiler/src/keyword.sabre` (length-grouped keyword lookup over Text) and `compiler/src/parser.sabre` (recursive-descent expression chain over an I64 token stream). Parse-checked by the seed; no compiler driver yet.
- tests/parse: a new suite that runs every `.sabre` unit under `assembler/`,
  `linker/`, `compiler/`, `stdlib/`, `selfhost/` and `targets/` through the seed
  and requires exit 0 (26 units). It locks in that the toolchain source stays
  parseable by the only implementation.

- stage0 variants: `variant Name { Case1, Case2 }` declarations (4 types, 16 cases), `Name.Case` construction as tagged heap values (`[tag][case]`, tag `0x20000000 + type`), and `Name.Case` path patterns in `select` (`variant_or_private_ext` 0x8D00, `parse_variant_decl` 0x8D2A, `variant_find` 0x8E0F, `case_find` 0x8E68, `record_variant_or_resolve` 0x8EEE, `variant_construct_ext` 0x8F38, `pattern_word_ext` 0x8FCD, `variant_match_ext` 0x9046; `record_or_resolve` is superseded). No payload fields yet. 23 stage0 cases (425/425).

- stdlib `core.array`: `array_last_index_of` (index of the last equal element or -1) with a verbatim unit test; unit suite 68/68.


- assembler probes as permanent unit tests: eight programs embed the
  `assembler/src/modrm.sabre` and `assembler/src/encoder_extra.sabre` helpers
  verbatim
  (`modrm`/`rex`/`sib`, memory ModRM/displacement, little-endian byte
  extraction, shifts, inc/dec, neg/not, setcc) with hand-computed
  expectations; unit suite 67/67.
- assembler `encoder_extra` unit: shift by 1/CL/imm8, inc/dec, neg/not, setcc
  encoders in their own file, because `encoder.sabre` is close to the seed's
  4096-byte source buffer.

- stage0 select array patterns: an array literal pattern matches an array value
  by length and element-wise, recursively for nested arrays and by content for
  Text elements (`values_equal_ext` 0x8A70; the numeric pattern path uses
  `parse_term`). 6 stage0 cases (397/397) and 1 spec case (116/116).

- stage0 binding table capacity: every `add_var` call now goes through
  `add_var_checked` (0x8A50), which reports a parse error for a 33rd
  simultaneous binding instead of writing past the 32-entry table. 2 stage0
  cases (391/391).

- stage0 block scoping: `parse_block` now enters `block_init_ext` (0x8A00)
  and leaves through `block_exit_ext` (0x8A30), which save and restore the
  binding count per block. Bindings declared in a block, including a loop
  body, are gone at its end instead of accumulating in the flat table; the
  old `block_init`/`block_exit` are superseded. 3 stage0 cases (389/389) and
  1 spec case (115/115).

- stage0 select: an empty select is now a parse error, as the grammar requires
  at least one arm. `parse_select3` parses the first arm unconditionally
  (do-while) and checks for `}` only before later arms. 2 stage0 cases
  (386/386) and 1 spec case (114/114).

- stdlib `core.array`: `array_contains`, `array_index_of`, `array_count`,
  `array_reverse` and `array_fill` (equality uses `==`, so Text compares by
  content; the in-place routines mutate through the array pointer), each with
  a verbatim unit-test program; unit suite 59/59 on the stage0 seed.

- stage0 chained field assignment: `a.b.c = v` stores through nested records.
  `record_store_chain_ext` (0x88D0) validates each intermediate record and
  stores the last field; a scan dispatch (0x89A0) tells a field-chain
  assignment from a field-chain expression statement. `record_store_ext` is
  superseded. 6 stage0 cases (384/384) and 1 spec case (113/113).

- stage0 select binding patterns: a bare identifier (not `true`/`false`, which
  stay literal patterns, and not `_`, which stays a wildcard) matches any value
  and binds the scrutinee to that name for the arm block only. The binding count
  is saved before `add_var` and restored after the arm block, so the name is gone
  after the arm on the normal and `stop`/`skip` paths; `give` restores the call
  record instead. The binding is immutable and shadows enclosing names inside
  the arm. New `parse_select3` at 0x8730; `parse_select2` and `match_literal_ext`
  are superseded. 11 stage0 cases (378/378) and 2 spec cases (112/112).

- stage0 select literal patterns: Text, Char and `true`/`false` now parse through `parse_primary` and compare with `values_equal`.

- stage0 visibility: `private` before a top-level declaration is parsed and
  ignored, like `expose`; visibility is not enforced.
- stage0 records: `record Name { field: Type; ... }` declarations before the
  unit (up to 4 types and 16 fields), tagged heap literals with every field in
  any order, postfix `.field` reads and direct field assignment on mutable
  bindings. Field types are skipped; there are no record patterns, chained
  field assignment, structural equality or nominal type checks yet.
- stage0 image space: `.idata` virtual and raw size grown from 0x6000 to
  0xA000, `SizeOfImage` 0xC000, seed 45568 bytes. Existing RVAs are unchanged;
  0x8000..0xBFFF is new executable, writable stage0 space.
- stage0 `Text` literals decode `\n \r \t \\ \' \" \0 \u{HEX}` escapes.
  `\u` takes 1-6 hex digits, rejects surrogates and values above 0x10FFFF, and
  encodes the scalar as UTF-8. A literal without escapes still points into the
  source; escaped text is decoded into the array heap and reports heap
  exhaustion when it does not fit.
- stage0 `Char` literals: one printable ASCII character or an escape,
  evaluated to the Unicode scalar as a 64-bit integer. Direct non-ASCII is
  rejected; `\u{...}` covers every scalar.
- stage0 `unsafe { ... }` statements: the block is parsed and run. No
  unsafe-only operation exists yet, so it bypasses no check.
- stage0 `strip_comments` text mode skips `\"` and `\\`, so an escaped quote no
  longer ends a Text literal before the comment pre-pass finishes.
- `tests/stage0`: 45 new cases for Text escapes, Char literals, `unsafe`
  blocks and the escaped-quote comment case (333/333); file-path cases now
  double Windows separators for SABRE Text. `tests/spec`: 5 new cases
  (98/98).
- stdlib `core.set` (`stdlib/core/set.sabre`): `set_size`, `set_contains`,
  `set_add`, `set_remove`. A sorted set is a caller-owned array `[count |
  ascending elements]` with capacity `len(set) - 1`; insertion shifts later
  elements right and rejects duplicates or a full set unchanged (negative
  counts rejected), removal shifts later elements left and gives 0 when
  absent.
- stdlib `core.map` (`stdlib/core/map.sabre`): `map_size`, `map_find`,
  `map_contains`, `map_get`, `map_put`, `map_remove`. A map is one
  caller-owned array `[count | key, value pairs in insertion order]` with
  capacity `(len(map) - 1) / 2`; `map_put` updates an existing key in place
  (also at capacity) or appends, rejects new keys with no capacity, and
  `map_remove` shifts later pairs left; `map_contains` and `map_get` call
  `map_find`.
- stdlib `core.heap` (`stdlib/core/heap.sabre`): `heap_size`, `heap_peek`,
  `heap_push`, `heap_pop`. A binary min-heap is a caller-owned array
  `[count | slots 1..count]` with children of slot `i` at `2*i` and `2*i+1`,
  capacity `len(heap) - 1`; push sifts up, pop moves the last element to the
  root and sifts down choosing the smaller child, duplicates are allowed, and
  an empty peek/pop gives 0.
- `tests/unit`: 14 new programs (`set_*`, `map_*`, `heap_*`) embedding each
  routine verbatim (plus `map_find` in the `map_contains` and `map_get`
  tests); suite passes 54/54 on the stage0 seed. A temporary copy with one
  `set_add` expectation flipped exited 1. `tests/unit/README.md` records the
  coverage table, edge cases and source sizes (largest 4067 bytes).
- stdlib `core.stack` (`stdlib/core/stack.sabre`): `stack_size`,
  `stack_is_empty`, `stack_push`, `stack_pop`, `stack_peek`. A stack is a
  caller-owned `I64` array with count in slot 0 and elements bottom-to-top in
  slots `1..count`; capacity is `len(stack) - 1`. Full pushes and negative
  counts are rejected unchanged; empty pop/peek give 0 without changing state.
- stdlib `core.queue` (`stdlib/core/queue.sabre`): `queue_size`,
  `queue_is_empty`, `queue_push`, `queue_pop`, `queue_peek`, `queue_clear`.
  A queue is a caller-owned `I64` ring: slot 0 head index, slot 1 count,
  elements in slots `2..len(queue)-1`, capacity `len(queue) - 2`; full pushes
  are rejected unchanged, pops advance the head modulo capacity and
  `queue_clear` resets head and count while leaving ring slots.
- `tests/unit`: 11 new programs (`stack_*`, `queue_*`) embedding each routine
  verbatim (plus `queue_push` in the clear test); suite now passes 40/40 on
  the stage0 seed. Two initially wrong queue-test expectations (ring-slot vs
  head-relative order, capacity) were corrected against the documented layout
  and re-run green. `tests/unit/README.md` records the commands, coverage
  table and edge cases.
- linker emitter: `linker/src/emit.sabre` now writes a 1536-byte Windows x64
  console PE32+ executable instead of the 1024-byte ExitProcess-only image.
  Two sections: `.text` (entry calls `GetStdHandle` and `WriteFile` to print
  `SABRE OK` + LF, then `ExitProcess(42)`) and `.idata` (import descriptor,
  ILT, IAT, three hint/name entries for KERNEL32 `GetStdHandle`, `WriteFile`,
  `ExitProcess`, `KERNEL32.dll`, writable written-count slot, relocated
  message pointer, `RUNTIME_FUNCTION`/`UNWIND_INFO` for the entry and a DIR64
  base relocation block; `DllCharacteristics` DYNAMIC_BASE|NX_COMPAT; IAT data
  directory; PE checksum computed in SABRE over the final image, 0x7730).
  Verified by a reference builder (byte-identical SHA-256
  `939BB7CA...A546160`), objdump, a spin-entry variant loaded at
  0x7FF69B270000 (ASLR relocation active) and `tests/linker/run_emit_test.ps1`
  (36 checks). `linker/README.md` documents the layout and limits.
- linker emitter: 64-bit stores come from two helpers `p3`/`p6`; the emitter
  is 4073 source bytes (the stage0 4096-byte source limit) and writes 61
  decimal field stores after zeroing the carrier buffer on the array heap.
- stdlib `core.bits` (`stdlib/core/bits.sabre`): `popcount`,
  `leading_zeros`, `trailing_zeros`, `bit_length`, `is_power_of_two`.
- stdlib `core.integer` (`stdlib/core/integer.sabre`): `isqrt` (binary search
  using `mid <= value / mid`, no overflowing product) and `pow_mod` (modulus
  bounded by 3037000499 so reduced products fit in I64).
- stdlib `core.array.array_equal`: length and element equality, 1 or 0.
- `tests/unit`: 13 new unit-test programs (29 total) covering all 29 exposed
  routines, including the five `core.sort` routines that previously had no
  tests at all; every copied routine was checked textually identical to its
  library source and the suite passes 29/29 on the stage0 seed.
- specification index: `specification/README.md` now lists all 32 normative
  documents in pipeline order. Twenty-two documents written earlier
  (`generics`, `borrowck`, `memory-model`, `modules`, `hir`,
  `type-inference`, `const-eval`, `macros`, `async`, `concurrency`,
  `optimizer`, `codegen`, `mangling`, `ffi`, `runtime`, `debug-info`,
  `lints`, `compiler-api`, `editor`, `packages`, `testing`, `incremental`)
  were absent from the table.
- `tests/fuzz/fuzz_stage0.ps1`: random-input harness for the stage0 seed
  (parser fuzzing, exit-code classification, crash saving and minimization).
  440 inputs (seed 1) produced 0 crashes; the harness found a quoted-source-path
  defect (fixed under Fixed).
- `assembler/src/memory.sabre` and `assembler/src/memory_alu.sabre`: x86-64
  64-bit memory-operand encoders (mov load/store, lea, ALU memory forms in
  both operand orders, RIP-relative mov/lea, push/pop memory, SIB and
  displacement selection). Verified by parse check with the stage0 seed and by
  37 temporary hand-computed probe cases (exit 0) whose expected bytes were
  decoded with objdump; not yet used by any driver.
- `tests/README.md` now lists every suite; `docs/work-queue.md` records the
  cancelled-subagent state, the new snapshot and the quoted-path finding
  (fixed under Fixed).
- stage0 `defer { ... }` (`defer_statement` 0x7F01, `run_defers` 0x7EBB,
  `block_init` 0x7E87 / `block_exit` 0x7EAD hooks in `parse_block`,
  `routine_body_entry` 0x7E70, `give_statement2` 0x7F6F): a block is
  registered and skipped, then runs LIFO when its scope exits - at block end,
  loop body end, routine return and `give` (a unit-level `give` runs every
  defer before exiting). A deferred block sees the scope's bindings. The table
  at 0x4D00 holds 95 pending blocks; a 96th is a parse error. 21 new stage0
  cases and 2 spec cases: 285 stage0 cases, 93 spec cases.
- stage0 stop/skip from a called routine now takes effect at the call
  (`unwind_to_block` 0x7E1C, `give_return` 0x7E40, `falloff_epilogue` 0x7E58):
  when a routine returns with the loop flag set, the interpreter finds the
  calling block's frame on the rbp chain, restores it and jumps into the
  brace scan, so the rest of the calling statement is abandoned and the loop
  consumes the flag. Ten new stage0 cases: 264 stage0 cases.
- stage0 decimal literal range check (`parse_number2` 0x7DE0, called from
  `parse_primary` and `parse_select2`; the old `parse_number` at 0x14B4 is a
  dead copy): a literal above I64::MAX is a parse error instead of silently
  wrapping. 9223372036854775807 is accepted; 9223372036854775808, a 30-digit
  literal and 18446744073709551616 (which wrapped to 0) are rejected. The
  stage0 subtract-overflow case and spec case 84 now write the minimum integer
  as `0 - 9223372036854775807 - 1`-style expressions. Six new stage0 cases and
  two spec cases: 254 stage0 cases, 91 spec cases.
- stage0 heap limit check (`heap_prepare` 0x7D7D, `heap_error` 0x7DA7): an
  array literal allocation that would pass the 4096-byte heap end prints
  `SABRE: heap exhausted` and exits 6 instead of writing past the heap. An
  allocation that exactly fills the heap is allowed. Five new stage0 cases
  (512-element literal, exact fill, second allocation, allocation in a repeat,
  allocation after `file.read` filled the heap): 248 stage0 cases.
- stage0 bounds checks for array indexing and chained element assignment
  (`bounds_check` 0x7BE0, used by the rewritten `index_apply` body at 0x7C38
  and by `bounds_descend` 0x7C7E / `bounds_store` 0x7C94 in
  `parse_assignment2`). The base must be inside the array heap, the index
  unsigned-below the length word before the elements, and the element address
  inside the heap; a violation prints `SABRE: index out of bounds` and exits 3.
- stage0 checked division and remainder (`div_store` 0x7CD4, `mod_store`
  0x7D0B): a zero divisor prints `SABRE: division by zero` and exits 4;
  `MIN / -1` and `MIN % -1` print `SABRE: integer overflow` and exit 5 instead
  of faulting in the CPU.
- stage0 checked `+ - *` and unary minus (`add_store` 0x7CA9, `sub_store`
  0x7CB7, `mul_store` 0x7CC5, `neg_check` 0x7D42): overflow prints
  `SABRE: integer overflow` and exits 5, matching `specification/types.md`
  (overflow traps by default; stage0 has no wrapping profile).
- Fixed: `stop`/`skip` inside a `select` arm now unwind to the loop at once.
  `parse_block` jumps to `unwind_check` 0x7D4C after every statement; when the
  loop flag is set it skips the rest of the block, so statements after the
  select in the same body no longer run. The innermost loop still consumes the
  flag.
- stage0 test growth for the runtime traps and loop unwinding: 243 stage0
  cases, 89 spec cases and 12 e2e programs.

- stage0 binary bitwise operators `& | ^ << >>` at the grammar's precedence
  (`parse_bit_or` 0x78D5, `parse_bit_xor` 0x791C, `parse_bit_and` 0x7959,
  `parse_shift` 0x79A0, between comparisons and additive). `&`/`|` exclude
  `&&`/`||`; `>>` is arithmetic and x86 masks the shift amount modulo 64. The
  modulo operand now goes through the same cast/unary chain.
- stage0 `Text` ordering for `< <= > >=` by content (`values_order` 0x7848):
  two text descriptors compare byte-lexicographically, shorter prefix first;
  other values compare as signed integers.
- stage0 `as` casts between integer types (`parse_cast` 0x7A04, `apply_cast`
  0x7A7A): `I8 I16 I32 I64 U8 U16 U32 U64` truncate to the target width and
  reinterpret in two's complement, so signed targets sign-extend and unsigned
  targets zero-extend. `I128`/`U128` and non-integer targets are parse errors.

- stage0 `Text` equality by content for `==` and `!=` (`values_equal` in the
  code spill at 0x750C): two text descriptors compare by length and bytes,
  any other value by its 64-bit integer value. A `file.read` result now equals
  an equal literal.
- stage0 `len(value)` builtin (0x7701, reached from `resolve_name`): byte
  length for a `Text` descriptor and element count for an array. A value that
  is neither is a parse error. `len` still works as a variable name when a
  binding shadows it.
- stage0 unary `- + ! ~` (`parse_unary` at 0x7578) and short-circuiting
  `&&`/`||` (`parse_logic` at 0x75E4, `parse_logic_and` at 0x7639,
  `skip_expression` at 0x768E), at the grammar's precedence: postfix, then
  prefix, then `* / %`, then `+ -`, then comparisons, then `&&`, then `||`.
  The short-circuited operand is scanned without being evaluated.
- stage0 entry-model tests: the unit body is the entry point and its stdout is
  asserted exactly. `routine main` is not called automatically, and
  `unit main;` (no block) declares a bodyless unit that runs nothing.
- Fixed: assignment stored into the wrong binding when the right-hand side or
  an index expression called a routine, because `parse_assignment2` keeps the
  binding index in `r15` and the call reused `r15`. The RHS and index parses
  now go through `parse_logic_keep_r15` (0x7785) and `len_hook` keeps its
  value in `r11`. This also fixes routine calls in `repeat` bodies.

- stage0 comment pre-pass regression tests: a line comment containing a
  double quote and a backslash, an unmatched quote in a line comment, a block
  comment containing a quote, a `Text` literal containing `//` and `/*`, and
  the `dos_magic` example from the bug report. The pre-pass keeps separate
  text, line-comment and block-comment states, so quotes and backslashes are
  ordinary inside comments and comment markers are ordinary inside `Text`
  literals.
- stage0 `file.save(path, content)` and `file.read(path)` builtins on the
  existing KERNEL32 imports. `save` creates or truncates the file with
  CreateFileA (CREATE_ALWAYS/GENERIC_WRITE), writes the Text content with
  WriteFile and closes the handle; `read` opens with OPEN_EXISTING, reads into
  the array heap (at most the remaining 4 KB), closes and registers the
  `{data, length}` descriptor in the 32-entry text table. Paths are copied
  NUL-terminated into a 260-byte scratch buffer at RVA 0x7408 (259-byte
  limit). Win32 failures print `SABRE: io error` and exit 2; non-Text
  arguments and over-long paths are parse errors. The module name is not
  validated; the method name selects the builtin.
- module-call argument values now live in a 16-byte stack array instead of
  the `[rbp-0x28]` slot, which overlapped `parse_compare`'s frame and could
  hand a null or stale content descriptor to a two-argument builtin.
- stage0 routine and parameter tables moved to RVA 0x6000 and grown from 16
  to 128 entries (five 1 KiB tables); `.idata` grew to 24 KiB and
  `SizeOfImage` to 0x8000. `add_routine` now reports a parse error when the
  table is full instead of overwriting the call stack. Regression tests cover
  24 routines in one file (with parameters at low, middle and high indices)
  and the 129-routine overflow diagnostic.
- SABRE-written compiler token kinds in `compiler/src/token.sabre`. The
  keyword routines were split into `token_kw.sabre` while the stage0 routine
  table held 16 entries and merged back when it grew to 128.
- stage0 arrays: literals `[a, b, c]`, indexing `value[i]`, element assignment
  `value[i] = x` with chained indexes, nested literals and a bump-allocated
  heap (3328 bytes at RVA 0x3000 and cursor at 0x2900 at that point; the heap
  is now 4096 bytes at RVA 0x5000). Array values are pointers
  to their elements; the length is one word before them. Elements are built on
  the machine stack and copied to the heap, so nested literals do not
  interleave allocations.
- `runtime_init` in the cave: stores the full heap address before `parse_top`,
  because register-indirect accesses need the absolute address while
  RIP-relative ones do not.
- stage0 `stop;` and `skip;` inside `repeat`, via a loop flag at RVA 0x2908 and
  a repeat loop that clears it on entry and consumes it after the body.
- stage0 `repeat { ... } until condition;` and infinite `repeat { ... }`: the
  body runs first, then the post-condition decides whether to iterate again.
- stage0 `//` line comments and multi-line sources: a pre-pass blanks comments
  and line endings to spaces, leaving text literals untouched.
- stage0 `repeat item in array { ... }`: the collection is evaluated once, the
  item is bound per iteration and `stop`/`skip` are honoured.
- `.idata` grew to 12 KiB and the array heap moved to RVA 0x4000, separate from
  the code cave, after arrays began overwriting cave code at 0x3000. The heap
  later moved to 0x5000; `.idata` is now 24 KiB.
- stage0 `true` and `false` as pre-bound Bool constants (1 and 0).
- Fixed: a binding initialized from an identifier was stored under the
  identifier's name, because `resolve_name` overwrote `r13`/`r14`. The
  initializer now runs through `parse_compare_save`, which preserves them.
- stage0 nested `/* ... */` block comments (including multi-line), handled by
  `strip_comments2` in the cave.
- `console.write` prints signed integers (and `true`/`false` as 1/0) as well as Text.
- Integer modulo operator `%` in stage0 term parsing.
- Stage0 loads a `.sabre` source file from the command line (Win32 GetCommandLineA/CreateFileA/ReadFile/CloseHandle); image grown to 0x6000 at that point (now 0x8000) with 4 KB source buffer and heap at 0x5000.
- Bootstrap stage0: hand-encoded x86-64 PE32+ seed for Windows, written in
  machine code with no assembler.
- stage0 SABRE Core subset: `unit` declarations, blocks, `value`/`change`
  bindings with optional type annotations, assignment, `give`, identifiers,
  integer expressions with `+ - * /`, precedence and parentheses, comparison
  operators `== != < <= > >=`, `repeat condition { ... }` with binding scope
  restoration per iteration, `select` with integer literal and wildcard
  patterns, and `routine` declarations with real calls and returns through an
  explicit call stack.
- stage0 routine parameters (up to 4), call arguments (up to 8), recursion,
  and newest-first binding lookup so parameters shadow outer bindings.
- Executable code cave in the seed's `.idata` tail and a writable source
  buffer (768 bytes in the first version, now 4096), so stage0 can keep
  growing without moving `.text` addresses.
- `Text` literals with static descriptors, `console.write`, and expression
  statements.
- Structured `parse error` path with exit code 1.
- Language specification draft 0.1: grammar, lexical structure, types,
  ownership, semantics, ABI, diagnostics and tooling interfaces.
- Repository documentation: README, AGENTS, CLAUDE, STATUS, CONTRIBUTING.
- Symbol table in the seed's writable section for up to 32 bindings.

### Fixed

- stage0 quoted source path: `load_source_file` (0x36B7) now jumps to
  `quoted_path_copy` (0x3BB3, in the `.idata` code cave) when argv[1] starts
  with `"`. It copies the path without the opening and closing quote into the
  scratch buffer at 0x7408 (at most 259 bytes plus NUL), points `CreateFileA`
  at the copy and returns to the setup at 0x36C3; unquoted paths still use the
  command-line pointer directly. A quoted path containing spaces now loads;
  a quoted missing path falls back to the built-in program (exit 46). Seed
  size stays 29184 bytes. `tests/fuzz/fuzz_stage0.ps1` now passes argv[1]
  quoted (440 inputs, seed 1: 4 accepted, 436 rejected, 0 runtime, 0 crashes);
  `tests/stage0/run_tests.ps1` adds three quoted-path cases (288/288);
  `tests/linker/run_emit_test.ps1` passes the emitter path quoted and no
  longer rejects repositories whose path contains spaces.
- stage0 `console.write` of an integer with five or more decimal digits wrote
  NUL bytes for every digit except the last four: the digit buffer grew down
  from `[rsp+0x2F]` over the `WriteFile` byte-count slot at `[rsp+0x28]`. The
  frame is now 0x40 bytes with digits from `[rsp+0x3F]`. `tests/e2e` case 11 is
  a normal PASS again.
- stage0 `select`: a matched arm whose body ended in a non-`give` statement
  (assignment, `repeat`, `console.write`, `change`, empty body) and was
  followed by another arm was a parse error. `parse_select2` (0x7790) sets a
  matched flag and skips every later arm; `parse_select` (0x1860) is dead.
- stage0: an unclosed routine body before EOF exited 0 silently because
  `skip_block` scanned past the source terminator; it now reports a parse
  error when it meets the NUL byte.

### Verified

- stage0 367/367, spec 110/110, e2e 12/12, unit 54/54, compile-fail
  24/24; linker 36/36; fuzz seed 1, 440 inputs, 0 crashes (4 accepted, 436
  rejected). All exit 0.

- 215/215 stage0 programs evaluated to the expected exit codes, including
  parameters, nested calls, recursion, mutual expression evaluation,
  valueless `give`, array literals, indexing, nested arrays, arrays in loops,
  arrays as call arguments, element assignment, `stop`, `skip`, `until`,
  `repeat in`, `//` and nested `/* */` comments (with quotes and backslashes
  inside them), multi-line sources, `Text` literals containing comment
  markers, `true`/`false`, bindings initialized from identifiers, integer
  console output, modulo, a 24-routine file, the routine-table overflow
  diagnostic, and the file builtins (save/read round trip, empty content,
  content copied from `file.read`, a nested `file.read` in the second
  argument, missing file, invalid path). The new cases cover exact unit-body
  stdout, Text equality (literals, bindings, array elements, `file.read`),
  `len` (Text, arrays, whitespace, shadowing, non-text argument), unary
  operators, `&&`/`||` precedence and short-circuit (division and
  `console.write`), truthiness normalization, and assignment of a routine
  result or `len` value. The newest cases cover integer output of five or more
  digits, `select` arms that continue after a non-`give` body, skipped later
  arms, unclosed routine bodies, every bitwise operator and its precedence,
  `Text` ordering and `as` casts.
- 8/8 invalid programs rejected with `SABRE: parse error` and exit code 1.
- Windows x64 PE image loads and runs with a fixed image base.

### Known limitations

- No compiler, runtime, standard library, package manager, LSP or tooling
  implementation yet.
- stage0 covers a small subset of SABRE; see STATUS.md.
- Windows PE only; Linux ELF is specified but not implemented.
- Not self-hosted.
