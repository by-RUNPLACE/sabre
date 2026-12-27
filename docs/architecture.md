# SABRE Architecture (working design)

Status: design and source map. See [STATUS.md](../STATUS.md) for verified paths
and the remaining integration work.
Author: Maatsuh (by RUN PLACE) - <mat@by.run.place>

## Goal

SABRE is a professional, AI-first systems programming language and toolchain with:
- native Windows x64 output (`.exe`/PE32+) without WSL/Linux/VM
- strong static types, ownership, memory safety, deterministic builds
- self-owned toolchain (compiler, assembler, linker, package manager, build system, formatter, LSP, debugger, runtime, stdlib)
- no implementation foundation in existing programming languages (bootstrap is hand-encoded machine bytes)

## Product completeness targets (professional bar)

SABRE must ship as a complete toolchain, not only a compiler:
1. Compiler pipeline (parse -> typed IR -> ownership checks -> optimized IR -> codegen -> link).
2. Incremental/query-driven compilation (recompute only affected work; cache by hashes).
3. Diagnostics-first UX (precise spans, fixes, machine-readable JSON diagnostics).
4. Package manager + build system + lockfiles + reproducible builds.
5. Formatter, linter, LSP, debugger, doc generator, test runner, bench/profiler hooks.
6. Stdlib/runtime with clear unsafe boundaries.

SABRE-specific advantages to build in:
- AI-first compiler API: stable JSON/structured IR, diagnostics, and symbol graph for agents/tools.
- Deterministic-by-default builds (hash-stable outputs, explicit target/profile).
- Ownership model with explicit, inspectable proof artifacts (why borrow/move/drop is allowed/denied).
- Single-command toolchain (`sabre`) with integrated fmt/lint/check/build/test/doc/pkg.
- First-class Windows-native backend (PE/COFF) without external toolchains.

## SABRE compiler pipeline (target)

1. Lexer (tokens + spans, UTF-8, comments preserved for formatter/docs).
2. Parser (AST, recovery for diagnostics).
3. Name resolution + module graph (`unit`/`use`/`expose`).
4. Type inference/checking (strong static types, generics/contracts).
5. Ownership/borrow/lifetime validation (explicit move/borrow rules; no GC).
6. Mid IR (SIR - SABRE IR): control-flow graph, explicit drops, explicit calls.
7. Optimizations (const fold, DCE, inlining, bounds-check elimination when proven, escape analysis).
8. Machine IR / x64 lowering.
9. SABRE assembler + PE/COFF emitter/linker.
10. Runtime + stdlib link/layout.

## Bootstrap chain (real, no other-language foundation)

- Stage 0: hand-encoded PE32+ seed (`bootstrap/stage0/seed.hex` -> `seed.exe`). Source of truth is bytes.
- Stage 1: a compiler in SABRE Core runs on the seed and emits native code
  for a defined subset.
- Stage 2: the compiler and its assembler and linker are built by stage 1.
- Stage 3: self-hosting proof = compiler compiled by itself twice, identical output.

Stage0 scans and evaluates source directly in interpreter mode. Its native
mode lowers an I32 subset to x64 or AArch64 instructions and writes the PE
or ELF image. The full path from source through typed IR to the
SABRE-written assembler and linker is still open.

## Ownership model (SABRE direction)

- Move by default for owning values.
- Explicit `borrow`, `mutate` and `take` parameter modes with compile-time
  exclusivity as specified in `specification/ownership.md`.
- No GC; deterministic destruction (`defer`/scope drop).
- `unsafe` blocks are explicit and auditable; safe code cannot trigger UB.
- Compiler emits human + machine-readable ownership proofs/diagnostics.

## Toolchain components (planned/owned)

- `sabrec` - compiler
- `sabre` - driver/CLI (build/run/test/fmt/check/doc/pkg)
- `sabre-asm` - assembler
- `sabre-link` - PE/ELF linker
- `sabre-fmt` - formatter
- `sabre-analyze` - static analyzer and lints
- `sabre-lsp` - language server
- `sabre-debug` - debugger
- `sabre-doc` - documentation generator
- `sabre-test` - test runner
- `sabre-prof` - profiler

## Immediate implementation priorities

1. Stage0: module/import parsing (done partially), file I/O builtins, core operators/builtins.
2. Stage0: records/variants/contracts/extend/match/select completeness.
3. Stage0: enough language to run a SABRE-written assembler/PE emitter.
4. SABRE assembler + PE emitter (real binaries).
5. SABRE compiler front-end in SABRE (lexer/parser/typecheck).
6. Ownership checker + SIR + x64 backend.
7. Self-hosting proof.
