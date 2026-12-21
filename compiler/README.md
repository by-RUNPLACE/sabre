# compiler

Architecture of the SABRE compiler. Two implementations exist in the plan:

- `../bootstrap/stage0/` - hand-encoded machine code that interprets a SABRE
  Core subset. It is the seed, not the final compiler.
- `selfhost/` - the compiler written in SABRE. It is the deliverable.

## Pipeline

```
source
  -> lexer        tokens
  -> parser       AST
  -> resolver     modules, names, visibility
  -> type checker types, inference, generics, contracts
  -> ownership    moves, borrows, regions, initialization
  -> lowering     typed IR (control-flow graph, SSA values)
  -> optimizer    constant folding, DCE, CSE, inlining, loop opts
  -> codegen      instruction selection, register allocation
  -> object       COFF/PE or ELF64 writer
  -> linker       native executable
```

Each stage has a separate module and its own tests. No stage is skipped and
no stage is a stub in a release build.

## Invariants

- The compiler never invokes another language's compiler, assembler or linker
  as part of SABRE's own build. During bootstrap, the machine-code seed is the
  only exception and is documented in `../bootstrap/`.
- Diagnostics are structured values, not formatted strings.
- The typed IR is verified before and after every optimization pass.
- Code generation is deterministic: same input, same bytes.
- Every target is described by data (registers, ABI, instruction selection),
  not by a fork of the frontend.

## Targets

`x86_64-windows` (PE32+) and `x86_64-linux` (ELF64) first. ARM64 and WASM are
architecture-level extensions described in `../targets/`.

## Status

Front-end source exists in `compiler/src`: token ids and predicates
(`token.sabre`), keyword lookup (`keyword.sabre`) and a recursive-descent
expression/statement-skeleton parser over an integer token stream
(`parser.sabre`), the AST node layer (`ast.sabre`) and AST-to-HIR lowering
(`hir.sabre`), SIR lowering (`sir.sabre`) and structured diagnostics (`diagnostics.sabre`). The stage0 seed parse-checks these units (`tests/parse`);
there is no compiler driver, HIR lowering or code generation yet. See
`../STATUS.md`.
