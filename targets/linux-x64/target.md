# Linux x64 target

Status: `seed.exe --native` compiles an I32 subset to a static ELF image.
`linker/src/elf_image.sabre` also writes an ELF image from raw x64 entry
code. General linking, Linux execution and target conformance remain
pending (`STATUS.md`).

## Identity

| Fact | Value |
| --- | --- |
| SABRE target name | `linux-x64` |
| Target triple | `x86_64-linux` |
| Triple form | `<arch>-<os>[-<environment>]`; environment omitted here |
| Object format | ELF64 relocatable (`ET_REL`) |
| Image format | ELF64 (`ET_EXEC` or PIE `ET_DYN`), machine `EM_X86_64` = 62 |
| Pointer width | 64 bits, 8-byte alignment |
| Endianness | little (`ELFDATA2LSB`) |

The triple names architecture and OS only; a vendor or environment component is
not part of SABRE's target identity. ELF header facts are `e_ident` magic
`0x464C457F` (`0x7F 'E' 'L' 'F'` little-endian), class 2 (ELF64), data 1.

## Data layout

The canonical data layout string for this target:

```
e-p64:64-i8:8-i16:16-i32:32-i64:64-i128:128-f16:16-f32:32-f64:64-a16-s16
```

`e` = little-endian; `pN:A` = pointer size:alignment; `iN:A`/`fN:A` = scalar
size:alignment; `aN` = maximum aggregate alignment; `sN` = stack alignment.
`Bool` is 1/1, `Char` 4/4, `Text`, `Bytes` and slices 16/8. Records and variants
follow `specification/abi.md`; the data model is the same on every 64-bit
target.

## Image

| Fact | Value |
| --- | --- |
| Section alignment | `0x1000` (4 KiB page) for `PT_LOAD` |
| File alignment | `p_offset` congruent to `p_vaddr` modulo `0x1000` |
| Default image base | `0x400000` (`ET_EXEC`); `0` plus ASLR for `ET_DYN` |
| Entry point | `_start` (runtime), which calls `__sabre_start` then `main` |
| Stack alignment | 16 bytes at the call boundary |
| Red zone | 128 bytes below `rsp` for leaf functions |
| ELF header | 64 bytes |
| Program header | 56 bytes per entry |
| Section header | 64 bytes per entry |
| Symbol entry | 24 bytes (`Elf64_Sym`) |
| RELA entry | 24 bytes (`Elf64_Rela`) |

`specification/abi.md` ("Linux ELF64") fixes the section set: `.text` (RX),
`.rodata` (R), `.data` (RW), `.bss` (SHT_NOBITS, RW). Debug builds add
`.eh_frame`, `.symtab`, `.strtab`, `.shstrtab`, `.rela.*` and `.debug_*`
(`specification/debug-info.md` 3.2). Entry `_start` reads `argc/argv` from the
initial stack, calls `main`, then `exit_group`. Static executables are the
default; dynamic linking against system libraries is a linker option.

Program header types used: `PT_PHDR`, `PT_INTERP` (dynamic only), `PT_LOAD`,
`PT_DYNAMIC` (dynamic only), `PT_GNU_EH_FRAME`, `PT_GNU_STACK`, `PT_GNU_RELRO`.
Section header types used: `SHT_PROGBITS`, `SHT_SYMTAB`, `SHT_STRTAB`,
`SHT_RELA`, `SHT_NOBITS`, plus `SHT_NULL` as entry 0.

## Calling convention

System V AMD64.

| Role | Registers |
| --- | --- |
| Integer/pointer arguments | `rdi`, `rsi`, `rdx`, `rcx`, `r8`, `r9`, then stack |
| Float arguments | `xmm0`-`xmm7`, then stack |
| Integer/pointer return | `rax`, `rdx` |
| Float return | `xmm0`, `xmm1` |
| Callee-saved | `rbx`, `rbp`, `r12`-`r15`, `rsp` |
| Volatile | `rax`, `rcx`, `rdx`, `rsi`, `rdi`, `r8`-`r11`, `xmm0`-`xmm15` |

- `rsp` is 16-byte aligned before `call`; on entry `rsp+8` is 16-byte aligned.
- There is no shadow space. Stack arguments are placed right to left above the
  return address; the seventh integer argument is at `[rsp+8]` on entry.
- The direction flag is clear on entry and must be clear on return.
- A callee may use the 128-byte red zone below `rsp`; the caller may not rely
  on memory below `rsp` surviving a call.
- Each 8-byte aggregate slot is classified INTEGER or SSE. For SABRE-internal
  calls (`specification/abi.md`): scalars of 8 bytes or less use one integer
  register or one `xmm`; 16-byte values (`Text`, `Bytes`, slices, two-field
  aggregates) use two integer registers in declaration order; aggregates
  larger than 16 bytes are passed by pointer to a caller-owned copy and
  returned through a hidden first pointer argument.
- Foreign calls use the System V AMD64 rules exactly.

## Relocations

ELF64 uses `SHT_RELA`: each 24-byte entry is `{ r_offset, r_info, r_addend }`
with `r_info = symbol << 32 | type`. Offsets are relative to the section start.
`linker/src/elf.sabre` names the `R_X86_64_*` ids. `specification/codegen.md`
9.7 defines the object relocation kinds on COFF; the ELF64 equivalents are:

| SABRE object kind | COFF (`IMAGE_REL_AMD64_*`) | ELF64 (`R_X86_64_*`) |
| --- | --- | --- |
| 64-bit absolute | `ADDR64` (1) | `R_X86_64_64` (1) |
| 32-bit PC-relative | `REL32` (4) | `R_X86_64_PC32` (2) |
| 32-bit PC-relative call | `REL32` (4) | `R_X86_64_PLT32` (4) |
| 32-bit absolute | `ADDR32NB` (3) | `R_X86_64_32` (10) / `R_X86_64_32S` (11) |
| GOT data reference | - | `R_X86_64_GOTPCREL` (9), `GOTPCRELX` (41), `REX_GOTPCRELX` (42) |
| Base relocation (PIE) | `DIR64` (10) | `R_X86_64_RELATIVE` (8) |
| Dynamic symbol | - | `R_X86_64_GLOB_DAT` (6), `R_X86_64_JUMP_SLOT` (7) |

## Unwind

`.eh_frame` carries a CIE and one FDE per function with a prologue; the CFI
must compute the CFA and restore registers at every PC. No LSDA or personality
routine is emitted because SABRE has no exceptions. `.eh_frame` is allocated
and kept at run time; `.debug_frame` is optional and stripped
(`specification/debug-info.md` 10.3). The runtime may use the unwind tables or
frame pointers for backtraces.
