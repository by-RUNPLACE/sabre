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
`src/parser.sabre` consumes the stream. The syntax command handles module
headers, imports, routines, units, records, variants, aliases, contracts,
extensions, foreign blocks, checks and meta declarations. Type forms include
paths, nested generics, constrained parameters, slices, arrays, routine
types, references and Unit. In a body it accepts bindings, compound
assignments, all four `repeat` forms, `select` with payload and array
patterns, `within`, `parallel`, `unsafe`, `defer`, blocks and jumps.
Expressions include calls with named or explicit generic arguments, field access, indexing,
arrays, record literals, the unit literal and casts to a simple type name.
These commands validate syntax. The AST retains literal and name source offsets.
The entry path lowers the AST with `src/hir.sabre`, resolves local and
routine names, and checks scalar types for native and wasm32 output.
The general resolver, type checker, ownership analysis and IR remain
separate components. See [project status](../STATUS.md).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/bundle_frontend.ps1 -Output sabrec.sabre
bootstrap/stage0/seed.exe sabrec.sabre --tokens input.sabre
bootstrap/stage0/seed.exe sabrec.sabre --check-syntax input.sabre
```

The CLI accepts source up to 8192 bytes and 512 tokens including EOF.
`--tokens` prints kind, start offset and exclusive end offset on each
line. Offsets start at zero and include any BOM. Base and keyword ids
are defined in `src/token.sabre`. Punctuation and operators use the ids
in `src/lexer.sabre`. On lexical or syntax failure the command prints
the diagnostic identifier and byte offset and exits 1.

### Semantic checking

`sabrec check <source.sabre> [module.sabre ...]` resolves names and checks scalar types, calls,
pattern coverage and definite initialization without creating an output file.
It accepts 62 live source locals per routine and is independent of the native
emitter's register and instruction capacities. Compile-time errors exit 1,
and checked operations that can trap at runtime are valid source.

```powershell
bootstrap/stage0/seed.exe sabrec.sabre check examples/stage0/native_entry_wide.sabre
bootstrap/stage0/seed.exe sabrec.sabre check examples/stage0/check_routines.sabre
```

The checker collects routine and unit signatures across the supplied files before
checking bodies. Forward calls, recursive signatures and library files
without a `main` are valid. It checks value parameters and evaluates argument
types in source order. Named arguments bind the specified parameter, and
positional arguments bind the next unused parameter in declaration order.
When compiling several files, put the root source first and give each
additional file a `unit` module header. A `use` path binds the last segment
or the name after `as`, and calls may reach an exposed routine through an
exposed module alias. The compiler checks the supplied sources and emits
reachable routines. Package discovery, generic signatures and JSON diagnostics
remain pending.

```powershell
bootstrap/stage0/seed.exe sabrec.sabre check examples/stage0/modules/main.sabre examples/stage0/modules/facade.sabre examples/stage0/modules/math.sabre
```

For `--emit-entry`, `--emit-wasm` and `--emit-pe`, place any additional source
paths after the output argument.

### Native entry compilation

`--emit-entry` compiles a zero-argument `unit main` returning I32 or Unit
and any reachable scalar routines in the root or imported sources.
Omitting the result type, writing `-> Unit`, or writing `-> ()` selects Unit.
A Unit entry returns status zero on `give;`, on a Unit-valued `give`, or on
reaching the end of the body. The constant I32 path folds
immutable bindings and expressions, including division, remainder and
shifts. Linux and Windows use status 4 for zero division and 5 for
overflow, as in the seed's native compiler.

The runtime path compiles signed and unsigned 8-, 16-, 32- and 64-bit integer,
Bool, Unit and Char local bindings, assignments, nested blocks,
and pre-test, post-test and indefinite `repeat` loops with `stop` and
`skip`. It emits checked I32 addition, subtraction, multiplication and
negation, plus bitwise complement, AND, OR and XOR. Division and remainder
check the divisor. `I32::MIN / -1` exits with status 5 on Linux and Windows,
and `I32::MIN % -1` returns zero as specified. Variable shifts mask the
count to five bits and use an arithmetic right shift. Loop guards combine
typed comparisons, Boolean literals and Bool locals with `!` and
short-circuiting `&&` and `||`. Local reads require definite
initialization. The compiler intersects initialized slots at loop exits
and at the post-test condition reached through `skip`.
Unreachable statements and loop guards still undergo name and type checks
and emit no instructions.

Integer literals take their width and signedness from context. Checked
arithmetic traps at the 8-, 16-, 32- or 64-bit type boundary. Unsigned division,
remainder and comparisons operate on unsigned values, and right shifts
zero-fill for unsigned operands. A shift accepts any supported integer count
and masks it to three, four, five or six bits according to the left operand's
width. An unconstrained count defaults to I32.

Explicit integer casts keep the low destination bits when narrowing.
Widening extends the source according to its signedness. Casts at the same
width reinterpret the bits. A `Char` can be converted to `U32` and back.
Converting an invalid Unicode scalar traps.
The bootstrap entry convention uses exit status 7 for invalid casts on
Windows and Linux. Leaf objects and WebAssembly emit an instruction trap.

`select` evaluates an integer, Bool, Unit or Char scrutinee once and tries
patterns in source order. Integer, Unit and Char selections require a
wildcard or immutable binding arm in the bootstrap compiler.
Bool also accepts an exhaustive `false` and `true` pair. E3003 names the type
and an uncovered value. A covered arm reports W3001 with the relevant pattern
offsets, is checked for validity, and contributes no code or initialization
edges. The compiler intersects definite initialization across reachable arms
that continue after the `select`.

Char comparisons follow Unicode scalar order. Raw UTF-8, named escapes and
`\u{...}` spellings of the same scalar compare equal and match the same literal
pattern.

`defer` runs registered blocks in reverse order on normal scope exit and
through `give`, `stop` and `skip`. A deferred block resolves names visible
at registration and reads their values at cleanup. A `give` evaluates and
saves its result before cleanup begins. Definite initialization includes
assignments on cleanup edges. Control that escapes a deferred body is
outside this subset. `unsafe` provides a scoped block here, while raw
pointers and foreign operations remain outside the entry compiler.

Routines and units can pass and return the supported scalar types and Unit
by value. The compiler checks every body in the file and evaluates arguments
from left to right at runtime. Inlining gives the callee a separate scope and
defer chain. Each `give` preserves its result through cleanup and resumes at
the call site. The emitter also supports an inlined routine calling itself as
the entire expression in `give` when its defer chain is empty. This tail call
evaluates all new arguments before rebinding parameters and branches back to
the routine body. When recursion or inlining capacity requires separate
functions, Linux, macOS and freestanding output use native x64 or ARM64 calls
with their own stack frames. The bootstrap convention passes scalar arguments
in the compiler's local registers, saves the caller's live registers, and
preserves a return value while a deferred block calls another routine. Linux
uses a process entry shim and shared abort paths. Use `--emit-pe` for
Windows code with separate functions. The compiler and SABRE PE linker emit
a complete executable with x64 or ARM64 unwind metadata. The raw Windows
`--emit-entry` path supports acyclic calls and the direct tail form.

The runtime path supports eight live locals and three expression temporaries.
x64 keeps four locals in general-purpose registers and four in volatile
XMM registers. AArch64 uses eight volatile general-purpose registers. Inlined
calls share those eight slots with the caller's locals, saved temporaries,
parameters and the result. The bootstrap buffers hold 128 instruction and
label records total and up to 1280 native output bytes. The image and object
writers apply their own size limits. Aggregate patterns, arrays and full
program linking remain outside this entry subset.

```powershell
bootstrap/stage0/seed.exe sabrec.sabre --emit-entry x86_64-linux examples/stage0/native_entry.sabre entry.bin
bootstrap/stage0/seed.exe linker/src/elf_image.sabre x86_64-linux entry.bin example.elf
```

Use `examples/stage0/native_entry_loop.sabre` to exercise a runtime loop.
It adds seven six times and exits with 42. `native_entry_select.sabre` exits
with 42 after initializing an I32 binding in a matched arm.
`native_entry_bool.sabre` uses an exhaustive Boolean selection.
`native_entry_char.sabre` matches a raw UTF-8 character with a Unicode escape.
`native_entry_defer.sabre` initializes the result on a `stop` cleanup edge.
`native_entry_unsigned.sabre` uses a logical right shift and returns the
result of unsigned subtraction as I32.
`native_entry_narrow.sabre` checks that a U8 shift masks its count to three bits.
`native_entry_wide.sabre` shifts a high-bit U64 and returns its low result as I32.
`check_routines.sabre` calls forward-declared routines using named arguments
and returns a U64 result as I32. The same example runs with `--emit-wasm`.
`native_entry_tail_call.sabre` accumulates a U64 sum using a named tail self-call.
`entry_recursive_routines.sabre` computes a Fibonacci value using two calls
at each recursive step and runs on the targets with separate functions.

```powershell
bootstrap/stage0/seed.exe sabrec.sabre --emit-pe x86_64-windows examples/stage0/entry_recursive_routines.sabre fibonacci.exe
```

Use `aarch64-windows` for ARM64. Checked arithmetic traps propagate across
the Windows call frames and return the same process status as a leaf program.

Use the same target at both steps. The supported targets are
`x86_64-linux`, `aarch64-linux`, `x86_64-windows` and
`aarch64-windows`. Windows uses the [SABRE PE linker](../linker/README.md#pe32-image-writer).

The `x86_64-macos` and `aarch64-macos` targets produce a callable entry
that the SABRE [Mach-O writer](../linker/README.md#mach-o-object-writer)
packages as the external `_main` symbol. An arithmetic trap emits
`ud2` on x64 or `brk` on ARM64. The same linker accepts `--execute` to produce
an ad-hoc signed macOS image with an `LC_MAIN` entry.

`x86_64-none` and `aarch64-none` emit a callable entry with an I32 result and
no system calls. The [ELF object writer](../linker/README.md#relocatable-elf64-objects)
exports it as `main` for a separate freestanding startup environment.

`tests/parse/run_frontend_tests.ps1` executes the bundled frontend with
real source files. The parser token-stream fixture also checks AST
operator precedence and postfix forms directly.
`tests/parse/run_entry_tests.ps1` compiles and links the constant and runtime
fixtures, checks the loop's machine-code back edge, and executes the
Windows x64 output. The suite exports the other three targets to their CI
execution jobs.

### WebAssembly entry compilation

```powershell
bootstrap/stage0/seed.exe sabrec.sabre --emit-wasm examples/stage0/native_entry_loop.sabre example.wasm
```

This command emits a wasm32 module exporting `main() -> I32` as a status
function. A Unit source entry produces status zero. The compiler shares
the native entry subset's type checks, scoped locals, assignments,
short-circuit guards, loops, `select`, scalar calls and scope cleanup. When
recursion or inlining capacity requires separate functions, the compiler emits
typed WebAssembly calls and a function-local register set for each reachable
body. Direct and mutual recursion use the WebAssembly call stack. Named
arguments retain source evaluation order, and a wide result remains valid
through deferred cleanup. `examples/stage0/entry_recursive_routines.sabre`
demonstrates non-tail recursion. The backend maps labeled control flow to
structured blocks selected by `br_table`. Checked arithmetic traps compile to
`unreachable`. The module has no imports, memory or host runtime. The encoder packs its 4096-byte
workspace into 512 bootstrap words and writes the finished module through
the bootstrap's packed file output. The entry suite checks bytes and executes the modules with
the WebAssembly engine in Node.js. CI requires the engine for these tests.
