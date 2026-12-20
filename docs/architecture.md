# SABRE Architecture (working design)

Status: design/source map. This is engineering documentation, not a claim that all components are implemented.
Author: Maatsuh (by RUN PLACE) - <mat@by.run.place>

## Goal

SABRE is a professional, AI-first systems programming language and toolchain with:
- native Windows x64 output (`.exe`/PE32+) without WSL/Linux/VM
- strong static types, ownership, memory safety, deterministic builds
- self-owned toolchain (compiler, assembler, linker, package manager, build system, formatter, LSP, debugger, runtime, stdlib)
- no implementation foundation in existing programming languages (bootstrap is hand-encoded machine bytes)

## What was studied (reference, not copied)

Rust was studied as a reference for what a "complete/professional" language ecosystem contains (not as source to copy).
Primary references reviewed:
- rustc-dev-guide: compiler overview/query system/borrowck/MIR passes (https://rustc-dev-guide.rust-lang.org/)
- Rust toolchain components (rustup/cargo/rustc/rustfmt/clippy/rust-analyzer/rustdoc/rust-std) (https://rust-lang.github.io/rustup/concepts/components.html)
- Cargo/tooling workflow (https://doc.rust-lang.org/cargo/)

Local clone for deeper study: `C:\Users\0fxff\rust-study` (in progress / separate from SABRE repo).

## Rust lessons to match or exceed (SABRE-owned)

Rust-level completeness means more than a compiler:
1. Compiler pipeline (parse -> typed IR -> borrow/ownership checks -> optimized IR -> codegen -> link).
2. Incremental/query-driven compilation (recompute only affected work).
3. Diagnostics-first UX (precise spans, suggestions, machine-readable errors).
4. Package manager + build system + lockfiles + reproducible builds.
5. Formatter, linter, LSP, debugger, doc generator, test runner, bench/profiler hooks.
6. Stdlib/runtime with clear unsafe boundaries.

SABRE should do these better by design:
- AI-first compiler API: stable JSON/structured IR and diagnostics for agents/tools.
- Deterministic-by-default builds (hash-stable outputs, explicit target/profile).
- Ownership model with explicit, inspectable proof artifacts (why borrow/move is allowed/denied).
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
- Stage 1: seed grows until it can compile a defined SABRE subset.
- Stage 2: SABRE-written assembler/linker/compiler subset compiled by stage 1.
- Stage 3: self-hosting proof = compiler compiled by itself twice, identical output.

Current stage0 subset is intentionally small (see `bootstrap/stage0/README.md` and `STATUS.md`).

## Ownership model (SABRE direction)

- Move by default for owning values.
- Explicit borrow (`read`/`write` borrow forms; syntax to be finalized in spec) with compile-time exclusivity.
- No GC; deterministic destruction (`defer`/scope drop).
- `unsafe` blocks are explicit and auditable; safe code cannot trigger UB.
- Goal beyond Rust ergonomics: clearer borrow diagnostics and machine-readable ownership proofs.

## Toolchain components (planned/owned)

- `sabrec` - compiler
- `sabre` - driver/CLI (build/run/test/fmt/check/doc/pkg)
- `sabre-asm` / internal assembler
- `sabre-link` / internal PE linker
- `sabre-fmt` - formatter
- `sabre-lint` - lints
- `sabre-lsp` - language server
- `sabre-dbg` - debugger
- `sabre-pkg` - package manager

## Immediate implementation priorities

1. Stage0: module/import parsing (done partially), file I/O builtins, core operators/builtins.
2. Stage0: records/variants/contracts/extend/match/select completeness.
3. Stage0: enough language to run a SABRE-written assembler/PE emitter.
4. SABRE assembler + PE emitter (real binaries).
5. SABRE compiler front-end in SABRE (lexer/parser/typecheck).
6. Ownership checker + SIR + x64 backend.
7. Self-hosting proof.
