# ABI, data layout and targets

Specification version 0.1.

## Targets

| Target | Status in spec |
| --- | --- |
| x86-64 Windows, PE32+ | primary |
| x86-64 Linux, ELF64 | required |
| ARM64 Windows/Linux/macOS | future |
| WebAssembly | future |
| Freestanding / embedded | future |

The compiler architecture separates target description, instruction
selection, object writing and linking. All supported targets are 64-bit,
little-endian, with 8-byte pointers. Big-endian is out of scope for v1.

## Data representation

| Type | Size | Align | Representation |
| --- | --- | --- | --- |
| `Bool` | 1 | 1 | 0 = false, 1 = true; other values are invalid |
| `I8`..`I128`, `U8`..`U128` | width | width | two's complement / unsigned |
| `F16/F32/F64` | 2/4/8 | 2/4/8 | IEEE-754 |
| `Char` | 4 | 4 | Unicode scalar value |
| `Text` | 16 | 8 | `{ Pointer<U8> data, U64 length }` |
| `Bytes` | 16 | 8 | `{ Pointer<U8> data, U64 length }` |
| `[T]` slice | 16 | 8 | `{ Pointer<T> data, U64 length }` |
| `[T; N]` | N * size(T) | align(T) | elements in order |
| `Unit` | 0 | 1 | no bits |
| `Never` | - | - | uninhabited |

Text and Bytes are not NUL-terminated by the language; the runtime appends a
terminator when it hands a string to a C API.

### Records

Fields are laid out in declaration order with natural alignment and tail
padding to the record's alignment. Example:

```
record Pair { a: U8; b: U64; c: U8; }
// a at 0, 7 bytes padding, b at 8, c at 16, size 24, align 8
```

### Variants

```
variant Example { A, B(value: U64), C(text: Text) }
```

Layout: a 4-byte tag at offset 0, padding to the maximum payload alignment,
then the payload union at that offset. Size is rounded up to the maximum
alignment. Case tags are assigned in declaration order starting at 0. Niche
optimizations are not part of ABI v1; `Maybe<Pointer<T>>` is not pointer-sized.
The layout is stable for a given declaration.

### Contract objects

A contract type is a fat pointer: `{ data: Pointer<Unit>, table: Pointer<VTable> }`.
The vtable starts with the concrete type's size, alignment and release
routine, followed by one pointer per contract routine in declaration order.
Associated types are resolved in each implementation and are not stored in the
vtable.

## Call ABI

SABRE uses the platform C ABI for calls that cross the platform boundary and a
SABRE convention internally. Both are defined per target.

### x86-64 Windows (Win64)

- Integer/pointer arguments: `rcx`, `rdx`, `r8`, `r9`, then the stack.
- Float arguments: `xmm0`-`xmm3`.
- Return: `rax` (integer/pointer), `xmm0` (float).
- 32 bytes of shadow space are reserved by the caller.
- `rsp` is 16-byte aligned before `call`.
- `rbx`, `rbp`, `rdi`, `rsi`, `r12`-`r15`, `xmm6`-`xmm15` are callee-saved.

### x86-64 Linux (System V)

- Integer/pointer arguments: `rdi`, `rsi`, `rdx`, `rcx`, `r8`, `r9`, then the
  stack.
- Float arguments: `xmm0`-`xmm7`.
- Return: `rax`/`rdx`, `xmm0`/`xmm1`.
- `rsp` is 16-byte aligned before `call`; the callee may use a 128-byte red
  zone.
- Callee-saved as per the System V AMD64 ABI.

### SABRE aggregate rules

- Integer and pointer scalars of 8 bytes or less: one integer register.
  Floating-point scalars use the target's floating-point argument registers.
- 16-byte values (`Text`, `Bytes`, slice, two-field aggregates): two integer
  registers in declaration order.
- Aggregates larger than 16 bytes: passed by pointer to a caller-owned copy;
  returned through a hidden first argument pointing at caller storage.
- `Unit` arguments are omitted. `Never`-returning routines do not return.

### Foreign calls

`foreign` declarations use the platform C ABI exactly. Only C-compatible types
are allowed at the boundary: integers, floats, `Bool` (as a 1-byte integer),
`Char` (as `u32`), raw pointers, `Unit`, and records of those. `Text` must be
converted explicitly to a pointer for C APIs.

## Symbol names

SABRE symbols are mangled as:

```
sbr$<package>$<module path>$<name>[ $<instantiation hash> ]
```

`$` separates components, `_` is escaped as `_u`, `$` as `_d`, `.` as `_p`.
The instantiation hash is the first 16 hex digits of the structural type
argument encoding. Foreign symbols are not mangled. `main`'s entry stub is
`__sabre_start` and is private to the runtime.

## Executable images

### Windows PE32+

The linker produces a PE32+ console or GUI image:

- Sections: `.text` (code, read+execute), `.rdata` (constants), `.data`
  (writable), `.pdata` (unwind, if used), `.idata` (imports).
- Imports from system DLLs (`KERNEL32.dll`, ...) go through the IAT.
- Entry point is the runtime stub `__sabre_start`, which sets up the process,
  calls `main`, and terminates with its exit code.
- No C runtime is required. `ExitProcess` and other system functions are
  imported directly.
- ASLR and relocations are supported by emitting base relocation entries when
  the image is position-independent. The bootstrap seed omits them; the
  specified linker emits them.

### Linux ELF64

- Sections: `.text`, `.rodata`, `.data`, `.bss`.
- Entry point `_start`: reads `argc/argv` from the stack, calls `main`, then
  `exit_group`.
- Static executable by default; dynamic linking against system libraries is a
  linker option.

## Runtime interface

The runtime is written in SABRE except for the entry stub and the raw
syscall instructions, which are generated by the backend. It provides:

- process start and exit;
- heap allocation (`VirtualAlloc`/`VirtualFree` on Windows,
  `mmap`/`munmap` on Linux);
- thread creation and joins;
- console, file, and time access through the platform module;
- panic and abort.

The exact symbol list is versioned in `runtime/README.md` when the runtime is
implemented.

## Debug information

The compiler emits DWARF v5 line tables and type information in a dedicated
debug section. Release builds may strip it. The format is a standard data
format, not an implementation language.

## Unwind

SABRE has no exceptions. Panics abort. PE images therefore need no `.pdata`
unwind tables for language semantics; they may be emitted for debugger
interoperability. A `defer` runs only on normal scope exits, `give`, `stop`,
`skip` and propagated errors, not on abort.
