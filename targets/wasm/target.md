# WebAssembly target

Status: `sabrec --emit-wasm` compiles the constant I32 entry subset and
uses `assembler/src/wasm.sabre` to produce a module exporting
`main() -> I32`. The subset uses no pointers, linear memory or imports.
General source lowering and host runtime integration are pending.

## Identity

| Fact | Value |
| --- | --- |
| SABRE target name | `wasm32` |
| Target triple | `wasm32` |
| Triple form | `<arch>[-<os>[-<environment>]]`; no OS component: WebAssembly is a virtual ISA hosted by an engine |
| Object format | WASM module (binary format, version 1) |
| Image format | WebAssembly binary module: magic `\0asm`, version `1` |
| Pointer width | 32 bits, 4-byte alignment (wasm32) |
| Endianness | little |

`specification/abi.md` v1 restricts supported targets to 64-bit with 8-byte
pointers. wasm32 is a future target: the 32-bit pointer width follows the
`wasm32` name in `../README.md` and the target is only supported once the
specification admits it.

## Value model

| SABRE values | wasm type | Code | Size | Align |
| --- | --- | --- | --- | --- |
| `Bool`, `I8`-`I32`, `U8`-`U32`, `Char`, wasm32 pointer | `i32` | `0x7F` | 4 | 4 |
| `I64`, `U64` | `i64` | `0x7E` | 8 | 8 |
| `F32` | `f32` | `0x7D` | 4 | 4 |
| `F64` | `f64` | `0x7C` | 8 | 8 |
| SIMD vector (future) | `v128` | `0x7B` | 16 | 16 |
| Function reference | `funcref` | `0x70` | 4 | 4 |

`I128`/`U128` and `F16` have no wasm value type; the backend lowers them to a
pair of `i64` and to `f32` bit patterns. `v128` needs SIMD, `funcref` needs
reference types, both part of WebAssembly 2.0. The codes are the ones in
`assembler/src/wasm.sabre`.

## Stack machine

- The instruction set is a typed stack machine. Each instruction pops its
  operand types and pushes its result types on the operand stack.
- `block`, `loop` and `if` carry a block type (empty, one value type, or a type
  index); branches (`br`, `br_if`, `br_table`) target labels by depth.
- Locals are per call frame: parameters first (locals `0..n-1` in declaration
  order), then locals declared in the code section as type groups.
  `local.get`, `local.set` and `local.tee` index them.
- Functions have a signature (parameter types, result types). One result is
  the MVP limit; multi-value is WebAssembly 2.0.
- There are no registers and no callee-saved set. The VM owns the operand
  stack, locals and the call stack; the compiler maps SABRE locals to wasm
  locals and keeps temporaries on the operand stack.
- Control flow is structured: `block`, `loop`, `if`/`else`, `br`, `br_if`,
  `br_table`, `return`, `call`, `call_indirect`. There is no computed jump into
  arbitrary code.
- `unreachable`, integer division by zero, `i32.div_s` overflow and
  out-of-bounds memory access trap and abort the instance. SABRE traps map to
  wasm traps.

## Data layout

The canonical data layout string for this target:

```
e-p32:32-i8:8-i16:16-i32:32-i64:64-i128:128-f16:16-f32:32-f64:64-a16-s16
```

Same field meanings as `../windows-x64/target.md`. `Text` stays 16/8:
`{ Pointer<U8> data, U64 length }` is a 4-byte pointer plus a 8-byte length at
offset 8, size 16. `Bytes`, slices, records, variants and contract objects
follow `specification/abi.md` with 4-byte pointers.

## ABI

`specification/abi.md` lists WebAssembly as a future target and does not
define its call ABI yet. The planned mapping:

- Arguments: SABRE parameters become wasm function parameters, that is locals.
  Integer and pointer scalars of 8 bytes or less use `i32` (32-bit-or-smaller
  integers, `Bool`, `Char`, wasm32 pointer) or `i64` (64-bit integers); floats
  use `f32`/`f64`. 16-byte values (`Text`, `Bytes`, slice, two-field
  aggregates) pass as two values in declaration order (`Text`: `i32` data
  pointer, `i64` length). Aggregates larger than
  16 bytes pass by pointer to a caller-owned copy (`i32`). `Unit` arguments are
  omitted.
- Results: the result is pushed on the operand stack. Multiple results use
  multi-value; aggregates larger than 16 bytes return through a hidden first
  pointer parameter.
- Locals: the parameters are locals `0..n-1`; the backend declares the
  remaining locals grouped by type.
- Foreign calls: imported and exported functions use the wasm boundary ABI
  exactly, `i32`/`i64`/`f32`/`f64` only.

## Memory and alignment

- Linear memory is one flat byte array, little-endian, addressed by `i32`,
  page size 65536, at most 65536 pages (4 GiB) on wasm32, grown with
  `memory.grow`.
- Natural alignment from `specification/abi.md`: `Bool`/`I8` 1, `I16` 2,
  `I32`/`F32`/`Char` 4, `I64`/`F64`/`Text` 8, `v128` 16. Records and variants
  follow abi.md.
- Loads and stores carry an alignment hint (log2 of the expected alignment).
  Unaligned access is valid; the hint is a performance promise, not a check.
- There is no red zone and no addressable stack: the operand stack and locals
  live inside the engine.

## Sections and limits

The module starts with the 4-byte magic and the version as a `u32`
little-endian. Every section is `id: byte, size: u32 LEB128, payload`.
Non-custom sections appear at most once, in the order below; custom sections
may appear anywhere.

| Id | Section | Contents |
| --- | --- | --- |
| 1 | type | function type entries `0x60, vec(params), vec(results)` |
| 2 | import | imported functions, tables, memories, globals |
| 3 | function | type index per defined function |
| 4 | table | tables (one `funcref` table for indirect calls) |
| 5 | memory | linear memory limits (initial pages, optional maximum) |
| 6 | global | globals |
| 7 | export | export entries: name, kind, index |
| 8 | start | start function index |
| 9 | element | table initializers |
| 12 | data count | data segment count (ordered before code) |
| 10 | code | function bodies (locals, instructions, `end`) |
| 11 | data | data segments |
| 0 | custom | name and arbitrary bytes |

Export kinds: 0 function, 1 table, 2 memory, 3 global. Vector lengths and
section sizes are `u32` LEB128. MVP modules have at most one memory and one
table; the host engine may enforce lower limits.

## Unwind

There are no exceptions and no unwinding: SABRE panics abort (trap or
`unreachable`). The wasm exception-handling proposal is not used. `defer`
runs on normal scope exits as in `specification/abi.md`.
