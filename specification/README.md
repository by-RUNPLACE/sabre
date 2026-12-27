# SABRE specification

Specification version **0.1** (draft). This directory defines the language,
its ABI and its tooling interfaces. It is the normative reference for the
compiler and for every SABRE tool.

The specification describes the language, not the current state of the
implementation. What exists and what does not is recorded in
[`../STATUS.md`](../STATUS.md). A feature listed here is not implemented merely
because it is specified.

## Conformance keywords

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.

- A conforming compiler MUST reject every program the specification describes
  as ill-formed and MUST accept every well-formed program, subject to
  documented implementation limits.
- A conforming compiler MUST NOT silently change program semantics.
- A conforming standard library MUST implement every exposed routine with the
  documented signature and behavior.
- A conforming tool MUST use the diagnostic identifiers and machine-readable
  schemas defined here.

## Documents

The table follows the compiler pipeline, then the tooling documents.

| File | Contents |
| --- | --- |
| `grammar.ebnf` | surface grammar and precedence |
| `lexical.md` | source encoding, tokens, literals, naming |
| `types.md` | type system, contracts, conversions, numerics |
| `generics.md` | generic parameters, contracts, monomorphization |
| `ownership.md` | ownership, borrows, regions, initialization, cleanup, concurrency |
| `borrowck.md` | move/initialization dataflow, loans, region inference, drops on SIR |
| `memory-model.md` | memory model, aliasing, data races, undefined behavior |
| `semantics.md` | declarations, statements, expressions, modules, errors, meta |
| `patterns.md` | `select` patterns, binding modes, exhaustiveness, reachability |
| `modules.md` | module structure, naming, discovery, visibility |
| `hir.md` | HIR: owners, node inventory, invariants, dump |
| `type-inference.md` | inference variables, unification, checking |
| `const-eval.md` | compile-time evaluation and constant contexts |
| `macros.md` | the meta system, expansion, hygiene, attributes |
| `async.md` | `async` routines, `await`, coroutines, cancellation, executor |
| `concurrency.md` | `parallel` scopes, `within` resources, `defer`, shared state |
| `sir.md` | SIR: the SABRE intermediate representation between THIR and XIR |
| `optimizer.md` | SIR pass manager, dataflow framework, optimization passes |
| `codegen.md` | XIR, instruction selection, x64 ABI lowering, register allocation, frames, object emission |
| `assembler.md` | bootstrap assembly syntax, instruction forms and fixups |
| `abi.md` | data layout, calling conventions, symbols, targets, runtime |
| `mangling.md` | linker-level symbol names |
| `ffi.md` | foreign declarations, value passing, safety boundary |
| `runtime.md` | runtime services required by generated code |
| `debug-info.md` | emitted debug information and consumer conventions |
| `diagnostics.md` | identifiers, content and JSON schema of compiler messages |
| `lints.md` | lint catalog, levels and suppression |
| `compiler-api.md` | machine-readable compiler interface and schemas |
| `editor.md` | LSP 3.17 server and custom editor API |
| `tooling.md` | CLI, manifest, lockfile, registry, context file, docs output |
| `packages.md` | package model, resolution, lockfile, build system |
| `testing.md` | test harness, `check` blocks, test runner |
| `incremental.md` | queries, fingerprints, cache and invalidation |

## Versions

- Language version: `0.1` (unstable draft).
- Diagnostic schema version: `0.1`.
- Package manifest schema: `1`.
- Project context schema: `1`.

Language and tooling versions evolve together but are versioned separately.
A breaking language change increments the language minor while the draft is
unstable; after 1.0 it increments the major version.

## Conformance levels

1. **Core**: lexer, parser, resolver, type checker, ownership checker, meta
   system, code generator for one target.
2. **Full**: every required target, diagnostics catalog, standard library.
3. **Tooling**: `sabre`, `sabrec`, formatter, test runner, doc generator, LSP,
   analyzer, debugger, profiler.

## Open questions

These are deliberately unresolved and MUST NOT be assumed by implementations:

- The exact meta API (`TypeInfo` fields, `Declarations` representation).
- The async model: SABRE specifies structured `parallel` and tasks; the
  `await`-style syntax is owned by the standard library design, not yet
  fixed.
- Region inference for records that store borrows (the language has no
  explicit lifetime syntax; the limits of inference are not final).
- How a `borrow` or `mutate` value is produced for storage in a local or a
  borrowed field. Call-site borrows are implied by the parameter mode; the
  grammar has no borrow expression.
- `within` syntax for resources beyond the simple binding form.
- Whether specialization beyond monomorphization is exposed to users.

Resolutions are recorded in CHANGELOG.md and change this specification in the
same commit.

## Changing the specification

A specification change requires:

1. the edited document;
2. a note in CHANGELOG.md;
3. if the grammar changed, updated `tests/spec` examples;
4. if the ABI changed, the previous ABI version remains documented for
   compatibility.

Examples in this directory are normative unless marked "illustrative" or
contain `...`, which marks elided code.
