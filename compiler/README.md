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

`src/lexer.sabre` scans UTF-8 source into tokens and byte spans and
`src/parser.sabre` consumes the stream. The syntax command handles one
parameterless unit with an optional single-name return type. Its statements
are supported expression statements, `give`, `stop`, `skip` and nested
blocks. The AST retains literal and name source offsets. Name lookup,
type checking, ownership, lowering and code generation remain separate
components. See [project status](../STATUS.md).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/bundle_frontend.ps1 -Output sabrec.sabre
bootstrap/stage0/seed.exe sabrec.sabre --tokens input.sabre
bootstrap/stage0/seed.exe sabrec.sabre --check-syntax input.sabre
```

The CLI accepts source up to 3072 bytes and 128 tokens including EOF.
`--tokens` prints kind, start offset and exclusive end offset on each
line. Offsets start at zero and include any BOM. Base and keyword ids
are defined in `src/token.sabre`. Punctuation and operators use the ids
in `src/lexer.sabre`. On lexical or syntax failure the command prints
the diagnostic identifier and byte offset and exits 1.

`tests/parse/run_frontend_tests.ps1` executes the bundled frontend with
real source files. The parser token-stream fixture also checks AST
operator precedence and postfix forms directly.
