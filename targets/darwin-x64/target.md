# Darwin x64 target

Status: the compiler emits scalar entries and recursive routines.
`linker/src/macho_object.sabre` writes relocatable text objects with symbols
and external branch relocations. `linker/src/macho_executable.sabre` links
position-independent entries to ad-hoc signed executable images. General
object linking remains pending. The current linker also resolves branches
between SABRE text objects (`STATUS.md`).

## Identity

| Fact | Value |
| --- | --- |
| SABRE target name | `darwin-x64` |
| Target triple | `x86_64-macos` |
| Triple form | `<arch>-<os>[-<environment>]`; `targets/README.md` uses `macos` as the OS component (`aarch64-macos`) |
| Object format | Mach-O 64-bit (`MH_OBJECT`) |
| Image format | Mach-O 64-bit (`MH_EXECUTE`), magic `0xFEEDFACF` |
| CPU type | `0x01000007` (`CPU_TYPE_X86_64`) |
| CPU subtype | `3` (`CPU_SUBTYPE_X86_64_ALL`); `8` is `CPU_SUBTYPE_X86_64_H` |
| Pointer width | 64 bits, 8-byte alignment |
| Endianness | little |

`specification/abi.md` lists "ARM64 Windows/Linux/macOS" as a future target
and has no x86-64 Darwin entry: its x86-64 call ABI sections cover Windows
and Linux only. The register facts below come from the System V AMD64 ABI
and the Mach-O format, not from a SABRE specification section. Where the
specification is silent, this file says so instead of stating a normative
rule.

## Data layout

The canonical data layout string for this target:

```
e-p64:64-i8:8-i16:16-i32:32-i64:64-i128:128-f16:16-f32:32-f64:64-a16-s16
```

`specification/abi.md` defines the data representation for all supported
targets: 64-bit, little-endian, 8-byte pointers, `Text`, `Bytes` and slices
16/8, `Char` 4/4, natural record alignment. The string is therefore the same
as `targets/windows-x64`. The specification has no Darwin-specific layout
rules, and none are added here.

## Image

| Fact | Value |
| --- | --- |
| Header | `mach_header_64`, 32 bytes |
| Segment alignment | `0x1000` (4096-byte pages on x86-64 Darwin) |
| Default `__TEXT` vmaddr | `0x100000000` (ld64 convention, not a SABRE specification fact) |
| Object file type | `MH_OBJECT` (1) |
| Executable file type | `MH_EXECUTE` (2) |
| Entry point | `LC_MAIN` (`0x80000028`) `entryoff`, a file offset |
| Entry stub | `__sabre_start` (`specification/abi.md`) |

A Mach-O section is named by a segment and a section, written
`__SEGMENT,__section`. `specification/abi.md` defines PE32+ and ELF64
sections but no Mach-O sections; the names below are the Mach-O convention,
not SABRE normative facts.

| Content | Segment, section | Flags |
| --- | --- | --- |
| Code | `__TEXT,__text` | `0x80000400` (`S_ATTR_PURE_INSTRUCTIONS` \| `S_ATTR_SOME_INSTRUCTIONS`) |
| Constants | `__TEXT,__cstring` | `S_CSTRING_LITERALS` (2) |
| Writable data | `__DATA,__data` | `S_REGULAR` (0) |
| Zero-filled data | `__DATA,__bss` | `S_ZEROFILL` (1) |
| Compact unwind | `__LD,__compact_unwind` | not specified |
| Unwind index | `__TEXT,__unwind_info` | not specified |
| Lazy import pointers | `__DATA,__la_symbol_ptr` | `S_LAZY_SYMBOL_POINTERS` (7) |
| Non-lazy import pointers | `__DATA,__got` | `S_NON_LAZY_SYMBOL_POINTERS` (6) |
| Import stubs | `__TEXT,__stubs` | `S_SYMBOL_STUBS` (8) |

Imports bind through dyld (`LC_LOAD_DYLIB`, usually
`/usr/lib/libSystem.B.dylib`); there is no IAT. Executables are position
independent by default (`MH_PIE`), so dyld fixes up pointers at load time.

## Calling convention

System V AMD64. `specification/abi.md` defines the same register assignment
under "x86-64 Linux (System V)"; Darwin keeps it and changes the platform
details (Mach-O objects, leading underscore, no ELF).

| Role | Registers |
| --- | --- |
| Integer/pointer arguments | `rdi`, `rsi`, `rdx`, `rcx`, `r8`, `r9`, then stack |
| Float arguments | `xmm0`-`xmm7`, then stack |
| Integer/pointer return | `rax`/`rdx` |
| Float return | `xmm0`/`xmm1` |
| Callee-saved | `rbx`, `rbp`, `r12`-`r15` |
| Volatile | `rax`, `rcx`, `rdx`, `rsi`, `rdi`, `r8`-`r11`, `xmm0`-`xmm15` |

- `rsp` is 16-byte aligned before `call`; on entry `rsp+8` is 16-byte aligned
  because `call` pushed the return address.
- There is no shadow space, unlike Win64. The 128-byte red zone below `rsp`
  is available to leaf functions. `specification/abi.md` states the red zone
  only in the Linux row; Darwin follows the same System V rule.
- Stack arguments are placed right to left; the seventh integer argument is
  at `[rsp+8]` on entry.
- Variadic foreign calls set `al` to the number of vector registers used and
  spill the argument registers to the register save area on the stack.
- SABRE aggregate rules are unchanged (`specification/abi.md`): scalars of 8
  bytes or less in one integer register, 16-byte values in two registers,
  aggregates larger than 16 bytes by pointer, `Unit` omitted.

## Symbol naming

`specification/abi.md` defines the SABRE mangling
`sbr$<package>$<module path>$<name>[$<instantiation hash>]`. It does not
define a Darwin prefix. Mach-O symbol names are NUL-terminated strings in the
string table, and the Darwin convention prefixes C symbols with `_`, so an
emitted SABRE symbol is `_sbr$...`. `$` is legal in Mach-O symbol names.

The entry stub is `__sabre_start` in `specification/abi.md`. Whether the
Darwin object writer adds another underscore to that already underscored
name is not specified yet. `LC_MAIN` makes the entry a file offset, so the
symbol name does not control executable entry.

## Relocations

`specification/abi.md` does not define Mach-O relocations. The x86-64 Mach-O
relocation types are:

| Name | Value |
| --- | --- |
| `X86_64_RELOC_UNSIGNED` | 0 |
| `X86_64_RELOC_SIGNED` | 1 |
| `X86_64_RELOC_BRANCH` | 2 |
| `X86_64_RELOC_GOT_LOAD` | 3 |
| `X86_64_RELOC_GOT` | 4 |
| `X86_64_RELOC_SUBTRACTOR` | 5 |
| `X86_64_RELOC_SIGNED_1` | 6 |
| `X86_64_RELOC_SIGNED_2` | 7 |
| `X86_64_RELOC_SIGNED_4` | 8 |
| `X86_64_RELOC_TLV` | 9 |

A relocation entry is 8 bytes: `r_address` (4) and `r_info` (4). `r_info`
packs `r_symbolnum` (bits 0-23), `r_pcrel` (24), `r_length` (25-26),
`r_extern` (27) and `r_type` (28-31).

## Alignment

- Stack: 16 bytes.
- Maximum aggregate alignment: 16 bytes.
- Pointer, `Text`, `Bytes`, slice: 8 bytes.
- `Char`: 4 bytes.
- A Mach-O section's `align` field is the log2 of its byte alignment:
  `__text` commonly uses 4 (16 bytes), `__data` 3 (8 bytes).
- Segments are page-aligned; x86-64 Darwin pages are 4096 bytes.

## Unwind

`specification/abi.md` states that SABRE has no exceptions and panics abort,
so unwind tables are not needed for language semantics, and it discusses
PE32+ `.pdata`/`.xdata` only. On Darwin, compact unwind entries live in
`__LD,__compact_unwind` with an index in `__TEXT,__unwind_info`, and DWARF
CFI can go in `__TEXT,__eh_frame`. The SABRE specification does not define
what the Darwin backend must emit; that is open.
