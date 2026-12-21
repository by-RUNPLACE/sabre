# SABRE compiler internals

Status: engineering reference, 2026-12-20; implementation facts re-checked
2026-12-21. The document is grounded in the repository at those dates. State labels (`NOT STARTED`, `PLANNED`,
`IN DEVELOPMENT`, `IMPLEMENTED`, `TESTED`, `STABLE`) are the vocabulary of
[`../STATUS.md`](../STATUS.md); nothing in the project is `STABLE`.

The specification is the language contract
([`../specification/README.md`](../specification/README.md)). Implementation
state is [`../STATUS.md`](../STATUS.md). Design intent is
[`architecture.md`](architecture.md) and
[`../compiler/README.md`](../compiler/README.md). This document connects the
three: for each pipeline stage it records inputs, outputs, invariants, the file
that owns the stage today, and what is missing.

Where `STATUS.md` has no row for a stage, the section says so and gives the
evidence instead of assigning a new state. A directory or a source file does
not make a component implemented.

## What runs today

One SABRE implementation executes: the stage0 seed.

| Item | State | Evidence |
| --- | --- | --- |
| stage0 seed (PE32+) | TESTED | hand-encoded PE32+ for Windows x64; built-in program exits 46; the stage0 suite in `tests/stage0/run_tests.ps1` |
| stage0 SABRE Core interpreter | IN DEVELOPMENT | subset listed in `STATUS.md` and [`../bootstrap/stage0/README.md`](../bootstrap/stage0/README.md) |
| Language specification | IN DEVELOPMENT | draft 0.1 in [`../specification/README.md`](../specification/README.md) |
| Everything else in the pipeline | NOT STARTED | `STATUS.md` |

Consequences that matter for the rest of this document:

- The stage0 seed is an interpreter. It parses and evaluates SABRE source
  directly; it produces no AST, IR, object file or executable. The final
  pipeline has no interpreter
  ([`../specification/semantics.md`](../specification/semantics.md), Execution
  model).
- The `.sabre` sources under `compiler/`, `assembler/`, `linker/` and
  `stdlib/core/` have no module build path: nothing compiles or links them.
  `tests/parse` does parse-check every unit with the seed, and the unit suite
  embeds stdlib and assembler routines verbatim, but `use` has no resolution
  and there is no compiler or linker driver.
- The only executable image writer is the hand-placed PE header inside the
  seed; `STATUS.md` records this as technical debt.
- CI is PLANNED. [`../.github/workflows/bootstrap.yml`](../.github/workflows/bootstrap.yml)
  exists, but `STATUS.md` records no run in this environment.

## Pipeline map

| Stage | State | Owner today |
| --- | --- | --- |
| Lexing | IN DEVELOPMENT (milestone C, stage0 front end; no separate lexer) | `specification/lexical.md`; stage0 |
| Parsing | IN DEVELOPMENT (stage0; milestone C) | `specification/grammar.ebnf`; stage0 |
| Name resolution (`unit`/`use`/`expose`) | NOT STARTED | `specification/semantics.md` |
| HIR (typed IR) | NOT STARTED (`IR and optimizer` row); AST-to-HIR lowering helpers exist in `compiler/src/hir.sabre` | `compiler/README.md`; `compiler/src/hir.sabre` |
| Type checking | NOT STARTED | `specification/types.md` |
| Ownership checking | NOT STARTED | `specification/ownership.md` |
| SIR (SABRE IR) | NOT STARTED (`IR and optimizer` row) | `docs/architecture.md` |
| Optimization | NOT STARTED | `compiler/README.md` |
| x64 lowering | NOT STARTED (milestone E; the `Native compiler` row is IN DEVELOPMENT for the front end only) | `specification/abi.md`; `targets/README.md` |
| SABRE assembler | IN DEVELOPMENT (`Assembler (x86-64 encoders)` row); no driver | `assembler/src/` |
| PE/COFF emission | IN DEVELOPMENT (`Object writer / linker` row) | `linker/src/emit.sabre`; `linker/src/pe.sabre` |
| Linking | IN DEVELOPMENT for the minimal emitter (`Object writer / linker` row); general linking NOT STARTED; milestone F NOT STARTED | `specification/abi.md`; `linker/src/` |
| Runtime and standard library | Runtime NOT STARTED; standard library IN DEVELOPMENT | `runtime/README.md`; `stdlib/core/` (11 modules, no build path); `standard/README.md` |
| Metadata and packages | NOT STARTED (`Package manager / build system`) | `specification/tooling.md` |
| Diagnostics | NOT STARTED (CLI); specification IN DEVELOPMENT | `specification/diagnostics.md` |

## Lexing

State: no standalone lexer. Stage0 reads characters directly, so the only
existing front end is the stage0 parser (milestone C, IN DEVELOPMENT). A
token-producing lexer for the native compiler is NOT STARTED.

- Inputs: `.sabre` source, UTF-8, optional byte-order mark, LF/CRLF/CR line
  endings ([`../specification/lexical.md`](../specification/lexical.md)).
  Stage0 reads a source file from argv into a 4096-byte buffer or uses its
  built-in source.
- Outputs: specified: a token stream with spans, comments preserved for the
  formatter and documentation generator ([`architecture.md`](architecture.md),
  step 1). Stage0 produces no token stream: `read_word`, `expect_char` and
  `skip_ws` consume the source buffer in place. `compiler/src/token.sabre`
  defines token-kind constants, but no lexer consumes them.
- Invariants: the reserved-word table, `_` as the wildcard token rather than an
  identifier, nested block comments and the literal/escape forms are normative
  in `specification/lexical.md`. In stage0 the comment pre-pass must leave text
  literals untouched; it scans 4095 of the 4096 source bytes, leaving the last
  byte for the two-character lookahead (`STATUS.md`).
- Owner today: `specification/lexical.md` (rules);
  [`../bootstrap/stage0/seed.hex`](../bootstrap/stage0/seed.hex) routines
  `strip_comments2` (RVA 0x33A0), `read_word` (0x11FA) and `maybe_read_word`
  (0x3300), mapped in
  [`../bootstrap/stage0/README.md`](../bootstrap/stage0/README.md).
- Missing: the lexer itself, spans, non-ASCII handling, escapes, every literal
  form beyond decimal integers and unescaped text, and lexer tests.

## Parsing

State: IN DEVELOPMENT. Stage0 parses the SABRE Core subset; the native parser
(AST plus error recovery) is NOT STARTED (milestone C).

- Inputs: source characters in stage0; the specified token stream in the
  native compiler.
- Outputs: specified: an AST with recovery for diagnostics
  ([`architecture.md`](architecture.md), step 2). Stage0 produces no AST; it
  evaluates while parsing and re-parses a loop body on every iteration
  (`bootstrap/stage0/README.md`).
- Invariants: [`../specification/grammar.ebnf`](../specification/grammar.ebnf)
  is normative, including the precedence table. A dotted name is syntactically
  a type path; name resolution decides whether it is a module path, a variant
  case or a field/method chain (comment in the grammar). Stage0 adds its own
  limits: the unit name need not be `main`, type annotations are parsed and
  ignored, at most 128 routines, 4 parameters per routine and 8 arguments per
  call (`bootstrap/stage0/README.md`).
- Owner today: `specification/grammar.ebnf`;
  [`../bootstrap/stage0/seed.hex`](../bootstrap/stage0/seed.hex) (for example
  `parse_program` 0x102A, `parse_block` 0x108C, `parse_statement` 0x10AD,
  `parse_expr` 0x1374, `parse_top` 0x1900), mapped in
  [`../bootstrap/stage0/README.md`](../bootstrap/stage0/README.md).
  [`../compiler/src/token.sabre`](../compiler/src/token.sabre) contains token
  kinds only.
- Missing: AST, recovery, records, variants, contracts, `extend`, generics,
  modules (`use`/`expose`), patterns beyond integer literals and `_`,
  `defer`/`within`/`unsafe`/`parallel`, meta, and per-production parser tests.

## Name resolution: `unit`, `use`, `expose`

State: NOT STARTED. `STATUS.md` lists the native compiler as IN DEVELOPMENT
for its front end only; stage0 has no modules.

- Inputs: AST declarations, `use` declarations, the package manifest and the
  module root.
- Outputs: a module graph, resolved names and visibility, per-module symbol
  tables. The resolver reports initialization cycles.
- Invariants ([`../specification/semantics.md`](../specification/semantics.md)):
  each `.sabre` file is a module; dotted module paths resolve from the package
  root; `use` imports a module under its last path segment or its `as` alias
  and does not import individual names; references are written `module.name`;
  module cycles are allowed only for type references, not for value
  initialization. Top-level declarations are private by default, `expose`
  makes them public and `private` states the default. A module has one routine
  per name (no overloading). Exactly one `unit main` is required to produce an
  executable; `unit` declares an executable routine, and an `I32` return from
  `main` is the process exit code.
- Owner today: `specification/semantics.md` (Modules, Declarations);
  [`../specification/grammar.ebnf`](../specification/grammar.ebnf) for
  `unit_decl`, `use_decl` and `visibility`;
  [`../compiler/src/token.sabre`](../compiler/src/token.sabre) has `kw_use`
  and `kw_expose` but no resolver.
  [`../compiler/src/main.sabre`](../compiler/src/main.sabre) is parse-checked
  by `tests/parse`: it contains `unit sabre.compiler;` and `use
  core.prelude;`. Stage0 accepts a bodyless dotted unit name and parses `use`
  without resolving it; there is no module resolution.
- Stage0 today: the only name handling is a flat 32-entry binding table
  scanned newest-first; duplicate names are allowed and a call restores the
  binding count on return (`STATUS.md`).
- Missing: resolver, module graph, visibility enforcement, cycle detection,
  symbol tables and tests.

## HIR: the typed IR

State: NOT STARTED. `STATUS.md` has no `HIR` row; the `IR and optimizer` row is
NOT STARTED.

HIR is the typed IR: a control-flow graph with SSA values
([`../compiler/README.md`](../compiler/README.md)). The specification uses
"typed HIR" for the form after type checking, "checked HIR" after ownership
checking, and THIR for the monomorphized, desugared form lowered to SIR
([`../specification/sir.md`](../specification/sir.md), Position in the
pipeline). The order is AST -> HIR -> checked HIR -> THIR -> SIR -> Machine IR.
This document uses HIR as the short name for the typed IR stage.

- Inputs: type-checked AST.
- Outputs: HIR; ownership checking produces checked HIR, which THIR lowering
  consumes before SIR construction.
- Invariants: the typed IR is verified before and after every optimization
  pass; code generation is deterministic (`compiler/README.md`).
- Owner today: `compiler/README.md` (pipeline description);
  [`../compiler/src/hir.sabre`](../compiler/src/hir.sabre) (AST-to-HIR lowering
  helpers, no resolution or type checking).
  [`../selfhost/README.md`](../selfhost/README.md) lists `ir/` in the planned
  layout.
- Missing: the full IR data model, builder, verifier, printer and tests. `sabrec ast`,
  `sabrec ir` and `--emit=ir|ast` are specified CLI surfaces
  ([`../specification/tooling.md`](../specification/tooling.md)), but the CLI
  is NOT STARTED.

## Type checking

State: NOT STARTED (`STATUS.md`, `Type checker`).

- Inputs: name-resolved AST.
- Outputs: typed AST/IR, monomorphized generic instances, `E3xxx`
  diagnostics.
- Invariants ([`../specification/types.md`](../specification/types.md)): every
  expression has exactly one type; there are no implicit conversions;
  inference is local and bidirectional; parameter and return types are always
  written; an unconstrained integer literal is `I32` and a float literal `F64`;
  an empty array or a unit variant with no context is an inference error; there
  is no whole-program inference. Generic declarations are checked abstractly
  and each use is monomorphized; infinite monomorphization is an error.
  `Copy`, `Sendable` and `Shareable` are compiler-understood marker contracts.
  Integer overflow traps by default, division by zero traps, and conditions
  require `Bool`.
- Owner today: `specification/types.md`. The stage0 behavior is documented in
  `bootstrap/stage0/README.md`: type annotations are parsed and ignored and
  every value is a 64-bit integer.
- Missing: inference, unification, generic instantiation, contract checking
  and dispatch, `as` conversions, numeric semantics and every diagnostic.

## Ownership checking

State: NOT STARTED (`STATUS.md`, `Ownership / borrow checker`; milestone H is
NOT STARTED).

- Inputs: typed AST/IR and declared parameter modes.
- Outputs: ownership-checked IR with explicit drops and cleanup, `E4xxx`
  diagnostics, and the inspectable proof artifacts that
  [`architecture.md`](architecture.md) lists as a design goal.
- Invariants: the model below, `Sendable`/`Shareable` at `parallel` boundaries,
  and explicit atomic orderings (`Relaxed`, `Acquire`, `Release`,
  `AcquireRelease`, `Sequential`; default `Sequential`).
- Owner today: [`../specification/ownership.md`](../specification/ownership.md)
  (rules); [`../examples/language/ownership.sabre`](../examples/language/ownership.sabre)
  (design example, not executable).
- Stage0 today: no ownership analysis. Its parameter subset is `name: Type`
  only, so `borrow`, `mutate` and `take` modes are not implemented. `within`
  and `parallel` are not parsed; `defer` and `unsafe` blocks are parsed and run
  without ownership checks (`STATUS.md`, `bootstrap/stage0/README.md`).
- Missing: move and initialization analysis, borrow checking, region
  inference, drop elaboration, `Sendable`/`Shareable` checks, diagnostics, and
  the accepted/rejected corpus required by milestone H.

### Ownership model: move, borrow, mutate, take

| Concept | Rule |
| --- | --- |
| Owner | Every value has exactly one owner: a binding, a field, an array element or a temporary. Leaving scope releases it. |
| Move | Assignment and by-value pass move the value unless its type conforms to `Copy`. The moved-from place is uninitialized; reading it is `E4001` until it is assigned again. Moving a field out of a record or variant is not allowed. A value cannot contain a borrow of itself. |
| `Copy` | Primitives conform; records and variants conform when every field does. A `Copy` value is copied, not moved. |
| `borrow T` | Shared, read-only access. Any number may exist at once. The value cannot be changed through it. |
| `mutate T` | Exclusive access. At most one exists, and no shared borrow may exist at the same time. The value can be changed through it, but not read or moved through another path while it lives. |
| Borrow lifetime | A borrow may not outlive the value it refers to. Regions are non-lexical: a borrow ends at its last use, not at the end of its block. |
| `take` | Default mode for ordinary parameters. It copies a `Copy` type and moves a non-`Copy` type. `self` defaults to `borrow`. The mode belongs to the callee signature; a call site writes only the argument expression. |
| Regions | Inferred; version 0.1 has no region annotations. A returned borrow is tied to `self` or to the single borrowed parameter, otherwise it is an error. A record with borrowed fields is parameterized by an anonymous region. |
| Initialization | Locals must be initialized before use. `change x: T;` declares an uninitialized slot; a move makes it uninitialized again. Definite initialization is checked on every control-flow path. |
| Cleanup | One cleanup stack per scope. Locals, `defer` registrations and `within` acquisitions are pushed in order and run LIFO on normal exit, `give`, `stop`, `skip` or a propagated error. Process abort and `panic` do not run cleanup. |

### `defer`, `within`, `unsafe`, `parallel`

| Construct | Meaning |
| --- | --- |
| `defer { ... }` | Registers a block that runs when the current scope exits, in reverse order of registration, on the same cleanup stack as local destruction. |
| `within name = expression { ... }` | Acquires a resource whose type conforms to `Releasable`. `release(mutate self)` runs at scope exit on the same LIFO stack as `defer` and local destruction. |
| `unsafe { ... }` | Enables the four operations that require it: dereferencing a raw `Pointer<T>`, calling a routine declared in a `foreign` block, unchecked array access through the explicit unchecked API, and integer-to-pointer conversion. Validity, alignment, initialization, aliasing and thread safety become the programmer's responsibility. A safe routine may contain an unsafe block and documents the contract it upholds. |
| `parallel { ... }` | Structured concurrency. Each top-level statement in the block is one branch on its own task; there is no implicit order; the scope joins every branch before continuing. An error or panic in one branch cancels the rest. |
| `parallel item in items { ... }` | One branch per item, with the same join and cancellation rules. Values moved into a branch must conform to `Sendable`; values shared by reference must conform to `Shareable`. Mutation of shared data goes through synchronization types (`Mutex<T>`, `ReadWriteLock<T>`, atomics). |

Sources: [`../specification/ownership.md`](../specification/ownership.md) and
[`../specification/semantics.md`](../specification/semantics.md).

## SIR: the SABRE IR

State: NOT STARTED (`STATUS.md`, `IR and optimizer`).

SIR is the mid-level IR named in [`architecture.md`](architecture.md): a
control-flow graph with explicit drops and explicit calls. The same document
names Machine IR as the later form, and
[`../compiler/README.md`](../compiler/README.md) describes the lowering output
as typed IR with SSA values. The repository does not define whether SIR and the
typed IR are the same artifact.

- Inputs: the ownership-checked program form; the exact SIR boundary is not
  defined.
- Outputs: SIR consumed by the optimizer and by x64 lowering.
- Invariants: drops are explicit, calls are explicit, the CFG is well formed,
  the IR is verified before and after each pass, and output is deterministic
  (`compiler/README.md`).
- Owner today: [`../specification/sir.md`](../specification/sir.md) (format
  and rules); [`architecture.md`](architecture.md) (pipeline position);
  [`../compiler/README.md`](../compiler/README.md) (pipeline).
- Missing: an SIR definition (operations, types, textual or binary format), a
  builder, a verifier, drop elaboration, call lowering, a pass manager, tests,
  and the specified `sabrec ir` viewer
  ([`../specification/tooling.md`](../specification/tooling.md)).

## Optimization

State: NOT STARTED (`STATUS.md`, `IR and optimizer`).

- Inputs: verified SIR.
- Outputs: optimized SIR.
- Invariants: every pass preserves semantics; the IR is verified before and
  after each pass; an optimization is claimed only with before/after IR tests,
  never from a flag name (`compiler/README.md`); output is deterministic.
- Owner today: [`../compiler/README.md`](../compiler/README.md) lists constant
  folding, dead-code elimination, common-subexpression elimination, inlining
  and loop optimizations. [`architecture.md`](architecture.md) adds
  bounds-check elimination when proven and escape analysis. No pass source
  exists.
- Missing: all passes and their measurement.
  [`../benchmarks/README.md`](../benchmarks/README.md) exists, but milestone O
  is NOT STARTED.

## x64 lowering

State: NOT STARTED (milestone E; `STATUS.md` lists the native compiler as IN
DEVELOPMENT for its front end only).

- Inputs: optimized SIR.
- Outputs: machine IR, then x86-64 machine code for `x86_64-windows` (PE32+)
  or `x86_64-linux` (ELF64).
- Invariants: a target is described by data (registers, ABI, instruction
  selection), not by a frontend fork (`compiler/README.md`); code generation is
  deterministic; the Win64 ABI in
  [`../specification/abi.md`](../specification/abi.md) applies (`rcx`, `rdx`,
  `r8`, `r9` for integer arguments, `xmm0`-`xmm3` for floats, `rax`/`xmm0`
  return, 32 bytes of shadow space, 16-byte alignment before `call`,
  callee-saved registers); aggregate rules and the symbol mangling
  `sbr$<package>$<module path>$<name>[$<instantiation hash>]` are part of the
  ABI; no LLVM, Clang or GCC backend and no transpilation to another language
  is allowed (`compiler/AGENTS.md`), and the compiler never invokes another
  language's compiler, assembler or linker for SABRE's build
  (`compiler/README.md`).
- Owner today: `specification/abi.md`;
  [`../targets/README.md`](../targets/README.md);
  [`../compiler/README.md`](../compiler/README.md). No backend source exists.
- Missing: instruction selection, register allocation, stack-frame layout,
  prologue/epilogue, call lowering, aggregate passing, bounds checks, drop
  placement, DWARF v5 debug information
  ([`../specification/abi.md`](../specification/abi.md)) and tests. Stage0 does
  not lower to x64; it is an interpreter written in machine code.

## The SABRE assembler

State: IN DEVELOPMENT (`STATUS.md`, `Assembler (x86-64 encoders)`). There is no
driver and no module build path; the header of
[`../assembler/src/encoder.sabre`](../assembler/src/encoder.sabre) records that
stage0 cannot link modules yet. The encoder routines run embedded verbatim in
the assembler probe programs of `tests/unit`.

- Inputs: register numbers, ALU and opcode ids, immediates and relative
  displacements, all as `I64` values.
- Outputs: byte arrays, lowest address first, for multi-byte encodings; a
  single byte for one-byte encodings.
- Invariants: x86-64 encoding rules live in helpers.
  [`../assembler/src/modrm.sabre`](../assembler/src/modrm.sabre) defines
  register numbers (`RAX`=0 through `R15`=15), REX bits, ModRM, SIB,
  displacement-size selection and little-endian byte extraction.
  `encoder.sabre` defines opcode tables and encoders for the listed forms:
  mov, ALU register/register, test, jmp, jcc, call, ret, push, pop and nop.
  `rexWFor` sets REX.W plus the R and B bits; a memory base of `RSP` or `R12`
  needs a SIB byte; `RBP` or `R13` as base needs `disp8` 0 (`memMod`).
  `memory.sabre` and `memory_alu.sabre` add memory operands (mov/lea/ALU/push/
  pop, RIP-relative, disp8/disp32); there is no SSE encoder.
- Owner today: [`../assembler/src/`](../assembler/src) (`modrm`, `encoder`,
  `encoder_extra`, `encoder_more`, `memory`, `memory_alu`). There is no driver
  or README; the tests are the probe programs in `tests/unit`.
- Missing: an assembly language syntax (the SABRE specification defines none),
  a driver, label and relocation resolution, SSE and more instruction forms,
  and a way to execute the source as a module.
  [`../bootstrap/stage0/README.md`](../bootstrap/stage0/README.md) records why
  the assembler is required: the seed is hand-assembled, and every address
  move requires recomputing displacements by hand.

## PE/COFF emission

State: IN DEVELOPMENT (`STATUS.md`, `Object writer / linker`).
[`../linker/src/emit.sabre`](../linker/src/emit.sabre) emits a 1536-byte
Windows x64 console PE32+ executable from SABRE, covered by
`tests/linker/run_emit_test.ps1` (36 checks). The other linker units are
parse-checked helpers.

- Inputs: sections with bytes, symbol and import information, image base and
  entry point.
- Outputs: a PE32+ image (specified), and later COFF objects.
- Invariants: PE32+ field offsets and layout constants must match the target
  ABI. The working seed layout is documented in
  [`../bootstrap/stage0/README.md`](../bootstrap/stage0/README.md) (DOS header,
  PE signature, optional header, section headers, `.text` at RVA 0x1000,
  `.idata` at 0x2000, image base 0x140000000, section/file alignment
  0x1000/0x200). The specified image has `.text`, `.rdata`, `.data`, `.pdata`
  and `.idata`, imports through the IAT, an entry stub `__sabre_start`, no C
  runtime, and base relocations when position-independent
  ([`../specification/abi.md`](../specification/abi.md)).
- Owner today: [`../linker/src/emit.sabre`](../linker/src/emit.sabre) (the
  minimal emitter); [`../linker/src/pe.sabre`](../linker/src/pe.sabre) (header
  offsets, alignment constants, data-directory indices, section flags);
  [`../linker/src/imports.sabre`](../linker/src/imports.sabre) (import
  descriptor, ILT, IAT and hint/name sizes);
  [`../linker/src/layout.sabre`](../linker/src/layout.sabre) (alignment and
  RVA-to-file-offset arithmetic). The helper units are constant and arithmetic
  helpers with no consumer; `pe.sabre` states that full binary emission needs
  stage1+ language and standard-library support (byte buffers, `file.write`).
- Missing: a byte-buffer type, a general section builder, header
  serialization, general import table construction, symbol and relocation
  tables, and loader tests for arbitrary inputs. Two PE writers exist:
  the hand-placed header in `bootstrap/stage0/seed.hex` (`STATUS.md` technical
  debt) and the minimal `emit.sabre`.

## Linking

State: general linking is NOT STARTED; the minimal PE emitter is IN
DEVELOPMENT (`STATUS.md`, `Object writer / linker`; milestone F is NOT
STARTED).

- Inputs: object files, compiled libraries, the runtime, import libraries and
  a target description.
- Outputs: a native executable, PE32+ on Windows and ELF64 on Linux.
- Invariants: builds are deterministic (`architecture.md`); imported functions
  resolve through the IAT; the entry point is the runtime stub
  (`__sabre_start` on Windows, `_start` on Linux ELF); the core needs no C
  runtime; symbol names follow the SABRE mangling; ELF is static by default
  with dynamic linking as an option
  ([`../specification/abi.md`](../specification/abi.md)). The specified linker
  supports ASLR and relocations; the seed has a fixed image base and no
  relocations.
- Owner today: `specification/abi.md`;
  [`../linker/src/emit.sabre`](../linker/src/emit.sabre) (minimal emitter);
  [`../linker/src/imports.sabre`](../linker/src/imports.sabre),
  [`../linker/src/layout.sabre`](../linker/src/layout.sabre) and
  [`../linker/src/pe.sabre`](../linker/src/pe.sabre) (helpers only). The
  seed's import table is hand-built
  ([`../bootstrap/stage0/README.md`](../bootstrap/stage0/README.md)).
- Missing: an object file format, symbol resolution, section merging,
  relocation processing, library/archive handling, entry-stub generation, a
  linker driver and tests for general linking. No SABRE object format is
  defined anywhere in the repository.

## Metadata, packages and library artifacts (`rlibs`)

State: NOT STARTED (`STATUS.md`, `Package manager / build system` and `CLI`).

`rlib` is not a SABRE concept in this repository: no compiled-library
container format is defined. The archives that are specified are registry
package tarballs ([`../specification/tooling.md`](../specification/tooling.md)).

Specified metadata:

- `sabre.json` manifest: name, version, entry, source/test/doc paths,
  dependencies, profiles.
- `sabre.lock.json` lockfile: resolved packages with source, integrity hash
  and dependencies.
- `sabre.context.json`: project description for agents (language and compiler
  versions, targets, dependencies, entry points, conventions, libraries).
- `api.json`: documentation output generated from the AST.
- Diagnostic JSON: `schemaVersion`, compiler identity, files, diagnostics and
  summary ([`../specification/diagnostics.md`](../specification/diagnostics.md)).
- DWARF v5 line tables and type information for debuggers
  ([`../specification/abi.md`](../specification/abi.md)).
- Symbol names carrying package, module path and instantiation hash
  (`specification/abi.md`).

Package flow and ownership:

- Inputs/outputs: manifest -> dependency resolution -> lockfile -> build
  plan; sources -> package archive -> registry.
- Invariants: deterministic topological resolution; integrity hashes verified
  on every build; a lockfile never silently resolves to a different version;
  unknown fields are an error in schema 1; network commands have explicit
  offline behavior; JSON schemas are stable and versioned.
- Owner today: `specification/tooling.md`; `specification/abi.md` (mangling,
  debug information).
- Missing: the package manager, build system, registry service, manifest and
  lockfile readers/writers, a compiled-library artifact format with its
  metadata, and the `sabre context` command. The compiler cannot yet produce a
  library artifact to put in one.

## Diagnostics: the AI-first goal

State: the specification is IN DEVELOPMENT
([`../specification/diagnostics.md`](../specification/diagnostics.md)); the
CLI and LSP are NOT STARTED (`STATUS.md`).

Goal: every compiler message is a structured value with a stable identifier,
not a formatted string (`compiler/README.md`). The JSON form is designed to be
consumed by agents and tools as much as by people.

- Inputs: source spans and semantic facts from every stage.
- Outputs: structured diagnostics in human and JSON form, and the explain
  catalog.
- Invariants: an id is never reused for a different meaning; JSON field names
  are stable within a schema major version; diagnostics are ordered by file,
  byte offset and id; unknown optional fields are omitted, never null; the
  human form is a rendering of the structured value.
- Identifier scheme: `E`, `W` or `N`, a family digit and three digits.
  Families 0-8 are lexical, syntax, names/modules, types, ownership,
  IR/code generation, object/linker, package/build and meta.
- Required content: id, severity, category, message, file and span (byte
  offset, one-based line/column), snippet, explanation, structured JSON
  details, zero or more machine-applicable suggestions and related locations.
- JSON output: `sabrec check --diagnostics=json` emits `schemaVersion`,
  compiler identity, command, files, diagnostics ordered by file, byte offset
  and id, and a summary. Unknown optional fields are omitted, never emitted as
  null.
- Explain system: `sabrec explain <id|topic> [--json]` reads the compiler's
  diagnostic catalog. A test must check that every emitted id exists and every
  catalog entry is referenced.
- Human output is a rendering of the same diagnostic, not the source of truth.

What exists today: stage0 prints fixed strings, `SABRE: parse error` (exit 1)
and `SABRE: io error` (exit 2), with no id, span, JSON or suggestion
([`../bootstrap/stage0/README.md`](../bootstrap/stage0/README.md)). There is no
diagnostic type or catalog in `compiler/src`. The stage0 compile-fail suite
(`tests/compile_fail`, 30 cases) pins those exact strings, but there is no
structured diagnostic, id, span, JSON form or suggestion.

- Owner today: `specification/diagnostics.md`; `compiler/README.md` (the
  invariant).
- Missing: the diagnostic data type, catalog, human and JSON renderers,
  `explain`, span plumbing through every stage, structured compile-fail tests,
  and LSP
  diagnostic push/pull ([`../specification/tooling.md`](../specification/tooling.md)).

## Bootstrap and self-hosting gates

State: stage0 seed TESTED; stage0 interpreter IN DEVELOPMENT; self-hosting NOT
STARTED (`STATUS.md`).

- The chain is stage0 (hand-encoded machine code) -> stage1 (SABRE Core) ->
  stage2 (SABRE) -> stage3 (rebuild). Each stage must build the next, and its
  output must run and pass its tests
  ([`../bootstrap/README.md`](../bootstrap/README.md)).
- Stage0 is the only implementation that runs. It interprets the Core subset;
  it is not the final compiler. The final pipeline has no interpreter
  ([`../specification/semantics.md`](../specification/semantics.md)).
- Self-hosting is claimed only when stage2 and stage3 are byte-identical and
  the compiler test suite passes from the self-built binary
  ([`../selfhost/README.md`](../selfhost/README.md)).
- `compiler/README.md` names two implementations in the plan: stage0 (the
  seed) and `selfhost/` (the deliverable). `compiler/src` holds SABRE source
  for the compiler, but no build path compiles it: stage0 has no module
  support and the stage0/stage1 bridge is not complete
  ([`../compiler/src/main.sabre`](../compiler/src/main.sabre) comment).
- Owner today: `bootstrap/` and `selfhost/README.md`.
- Missing: stage1, stage2, stage3, and the compiler they are supposed to
  build.

## Structural gaps

Ordered by what blocks the next stage:

1. No SABRE compiler can compile SABRE source. Stage0 parses and interprets
   only the Core subset and cannot link modules.
2. No IR is defined. HIR/typed IR and SIR exist only as pipeline sketches and
   names.
3. No object file format or general linker exists (only the minimal PE emitter
   `linker/src/emit.sabre`), so no compiled library artifact can be produced or
   consumed.
4. No ownership analysis exists; the ownership model is specification only.
5. No diagnostic infrastructure exists; every stage will need span plumbing
   before its errors can meet the AI-first goal.
6. Test infrastructure runs on the stage0 seed: `tests/stage0`, the manifest-driven specification suite in `tests/spec`, and the `tests/unit`, `tests/e2e`, `tests/compile_fail`, `tests/linker` and `tests/parse` suites ([`../tests/README.md`](../tests/README.md)).
