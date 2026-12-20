# Windows x64 target

Status: specified. The stage0 seed is the only implementation (`STATUS.md`).

## Identity

| Fact | Value |
| --- | --- |
| SABRE target name | `windows-x64` |
| Target triple | `x86_64-windows` |
| Triple form | `<arch>-<os>[-<environment>]`; environment omitted here |
| Object format | COFF (AMD64) |
| Image format | PE32+ (`0x20B`), machine `0x8664` |
| Pointer width | 64 bits, 8-byte alignment |
| Endianness | little |

The triple names architecture and OS only. `x86_64-windows` is the value used by
the driver and recorded in `../README.md`. A vendor or environment component is
not part of SABRE's target identity.

## Data layout

The canonical data layout string for this target:

```
e-p64:64-i8:8-i16:16-i32:32-i64:64-i128:128-f16:16-f32:32-f64:64-a16-s16
```

`e` = little-endian; `pN:A` = pointer size:alignment; `iN:A`/`fN:A` = scalar
size:alignment; `aN` = maximum aggregate alignment; `sN` = stack alignment.
`Bool` is 1/1, `Char` 4/4, `Text`, `Bytes` and slices 16/8. Records and variants
follow `specification/abi.md`.

## Image

| Fact | Value |
| --- | --- |
| Section alignment | `0x1000` |
| File alignment | `0x200` |
| Default image base | `0x140000000` |
| Subsystem | `3` (`IMAGE_SUBSYSTEM_WINDOWS_CUI`, console) |
| Stack reserve | `0x100000` (1 MiB) |
| Stack commit | `0x1000` (4 KiB) |
| Heap reserve / commit | `0x100000` / `0x1000` |
| Entry point | `__sabre_start` |

These are the values in the stage0 PE header. ASLR, when the linker enables it,
requires base relocations; the seed has none and a fixed base. Sections:
`.text` (RX), `.rdata` (R), `.data` (RW), `.pdata`/`.xdata` (R), `.idata`
(imports). No C runtime is linked; KERNEL32 functions are imported through the
IAT.

## Calling convention

Microsoft x64.

| Role | Registers |
| --- | --- |
| Integer/pointer arguments | `rcx`, `rdx`, `r8`, `r9`, then stack |
| Float arguments | `xmm0`-`xmm3`, then stack |
| Integer/pointer return | `rax` |
| Float return | `xmm0` |
| Callee-saved | `rbx`, `rbp`, `rdi`, `rsi`, `r12`-`r15`, `xmm6`-`xmm15` |
| Volatile | `rax`, `rcx`, `rdx`, `r8`-`r11`, `xmm0`-`xmm5` |

- The caller reserves 32 bytes of shadow space and aligns `rsp` to 16 bytes
  before `call`; on entry `rsp+8` is 16-byte aligned.
- Stack arguments are placed right to left above the shadow space; the fifth
  integer argument is at `[rsp+40]` on entry.
- Each 8-byte aggregate slot is classified INTEGER or SSE. For SABRE-internal
  calls (`specification/abi.md`): scalars of 8 bytes or less use one integer
  register or one `xmm`; 16-byte values (`Text`, `Bytes`, slices, two-field
  aggregates) use two integer registers in declaration order; aggregates
  larger than 16 bytes are passed by pointer to a caller-owned copy and
  returned through a hidden first pointer argument.
- Foreign calls use the Microsoft x64 rules exactly: INTEGER slots consume
  `rcx`, `rdx`, `r8`, `r9`; SSE slots consume `xmm0`-`xmm3`; overflow goes on
  the stack.
- There is no red zone. Memory below `rsp` may be clobbered by interrupts or
  exceptions.

## Unwind

PE32+ stack walking uses `.pdata` (`RUNTIME_FUNCTION`: function start, end,
unwind-info RVA) and `.xdata` (`UNWIND_INFO`: prolog size, unwind codes, frame
register). Every function with a prologue, stack allocation or nonvolatile
register saves needs an entry; leaf functions may omit it. SABRE has no
exceptions and panics abort, so the tables are not required for language
semantics (`specification/abi.md`); the linker emits them for OS and debugger
unwinding. Foreign frames use the same tables.
