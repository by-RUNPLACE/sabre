# compiler

Architecture of the SABRE compiler. Two implementations exist in the plan:

- `../bootstrap/stage0/` - hand-encoded machine code with an interpreter and
  a native I32 compiler for x64 and AArch64.
- `../selfhost/` and `src/` - compiler units written in SABRE. Linking them
  into a compiler and using it to rebuild itself are pending.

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

`compiler/src` contains token and keyword tables, the AST node layer, HIR
and SIR helpers and structured diagnostics. The parse suite invokes
`parser.sabre` on prebuilt token arrays to check precedence, postfix forms
and rejection of malformed syntax. The driver handles CLI options.
Connecting it to source tokenization, checking, lowering and code
generation is pending. See `../STATUS.md`.
