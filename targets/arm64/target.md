# ARM64 target

Status: `seed.exe --native` lowers an I32 subset to AArch64 instructions and
writes Linux ELF64 and Windows ARM64 PE32+. The tests check headers,
arithmetic and branch fixups, and verify the Windows PE import and unwind
structures. The Windows ARM64 runner passed the seed's compiler corpus,
an independently assembled executable and the SABRE compiler's entry cases.
The macOS backend emits relocatable objects and ad-hoc signed executables.
[Project status](../../STATUS.md)
`target.sabre` mirrors the target facts for stage0.

## Identity

| Fact | Value |
| --- | --- |
| SABRE target name | `arm64` |
| Target triple | `aarch64-windows` (primary); `aarch64-linux` and `aarch64-macos` share the instruction set |
| Triple form | `<arch>-<os>[-<environment>]`; the architecture name is `aarch64` |
| Object format | COFF (ARM64) on Windows; ELF64 on Linux; Mach-O on macOS |
| Image format | PE32+ (`0x20B`), machine `0xAA64`; ELF64 `EM_AARCH64` (183) |
| Pointer width | 64 bits, 8-byte alignment |
| Endianness | little (SABRE v1 is little-endian only, `specification/abi.md`) |
| Instruction width | 4 bytes, fixed |

The triple names architecture and OS only. The three ARM64 triples share one
backend for the register file, instruction encodings and call rules; only the
object writer, unwind format and platform runtime differ.

## Registers

| Register | Role |
| --- | --- |
| `x0`-`x30` | 64-bit general purpose |
| `w0`-`w30` | low 32 bits of the same register; a write zero-extends |
| `sp` | stack pointer |
| `xzr` / `wzr` | zero register |
| `x29` | frame pointer (FP) |
| `x30` | link register (LR), holds the return address |
| `x18` | platform register; reserved on Windows, do not use |
| `x16` / `x17` | intra-procedure scratch (IP0/IP1); linker veneers clobber them |
| `v0`-`v31` | SIMD/FP, viewed as `q`/`d`/`s`/`h`/`b` |

`x31` is not a register: each instruction class reads the 5-bit field as
either `sp` (add/sub immediate, loads and stores) or `xzr` (most other
encodings). The program counter is not a general register; `adr`/`adrp` and
branches are PC-relative.

## Data layout

Same as every SABRE target (`specification/abi.md`: 64-bit, little-endian,
8-byte pointers):

```
e-p64:64-i8:8-i16:16-i32:32-i64:64-i128:128-f16:16-f32:32-f64:64-a16-s16
```

`Text`, `Bytes` and slices are 16/8 `{ data, length }` pairs. Stack alignment
is 16. `Bool` is 1/1, `Char` 4/4.

## Image

PE32+ (Windows) follows the x86-64 image shape: section alignment `0x1000`,
file alignment `0x200`, subsystem 3, entry `__sabre_start`. Sections per
`specification/abi.md`: `.text` (RX), `.rdata` (R), `.data` (RW),
`.pdata`/`.xdata` (unwind), `.idata` (imports). ELF64 uses `.text`,
`.rodata`, `.data`, `.bss` with entry `_start`.

Relocation kinds:

- COFF ARM64: `IMAGE_REL_ARM64_ADDR32`, `ADDR32NB`, `BRANCH26`,
  `PAGEBASE_REL21`, `PAGEOFFSET_12A`, `PAGEOFFSET_12L`, `SECREL`, `ADDR64`,
  `BRANCH19`, `BRANCH14`, `REL32`.
- ELF64 AArch64: `R_AARCH64_ABS64`, `ABS32`, `PREL32`, `ADR_PREL_PG_HI21`,
  `ADD_ABS_LO12_NC`, `LDST64_ABS_LO12_NC`, `JUMP26`, `CALL26`, `CONDBR19`,
  `TSTBR14`.

`specification/abi.md` requires base relocations for absolute addresses in an
image that can relocate. Both PE emitters write DIR64 records. Code references use
`PAGEBASE_REL21` plus `PAGEOFFSET_12A`/`12L` (`adrp`/`add`), direct calls use
`BRANCH26` (`b`/`bl`), data and IAT pointers use `ADDR64`.

## Calling convention

AAPCS64 (the ARM Architecture Procedure Call Standard).

| Role | Registers |
| --- | --- |
| Integer/pointer arguments | `x0`-`x7`, then the stack |
| Indirect result location | `x8` |
| Integer/pointer return | `x0` (`x0`/`x1` for a 16-byte value) |
| Float arguments | `v0`-`v7`, then the stack |
| Float return | `v0` |
| Callee-saved | `x19`-`x28`, `x29`, `v8`-`v15` (low 64 bits) |
| Volatile | `x0`-`x18`, `x30`, `v0`-`v7`, `v16`-`v31` |
| Frame pointer | `x29` |
| Link register | `x30` |
| Stack pointer | `sp` |

- `sp` is 16-byte aligned at every public interface and whenever it is used
  for memory access.
- The frame record is the 16-byte pair `{x29, x30}` saved at the top of the
  frame; leaf routines may omit it.
- The return address is in `x30`; any routine that calls another must save it
  (frame record or stack).
- Arguments after `x7` are packed in 8-byte slots starting at `sp` on entry.
  A 16-byte aggregate needs two consecutive registers with the first one even.
- SABRE aggregate rules (`specification/abi.md`): 8-byte scalars in one
  register, 16-byte values (`Text`, `Bytes`, slices, two-field aggregates) in
  two integer registers, larger aggregates passed by pointer and returned
  through a hidden pointer - on ARM64 that pointer is in `x8`, the AAPCS64
  indirect result location register.
- AAPCS64 defines no red zone; Windows ARM64 also has none.
- Branches are PC-relative: `b`/`bl` reach +/-128 MiB (imm26 * 4).

## Unwind

PE32+ ARM64 uses 8-byte `.pdata` `RUNTIME_FUNCTION` entries and `.xdata` with
ARM64 unwind codes; Linux uses DWARF `.eh_frame`. `specification/abi.md`
requires no unwind data for language semantics (panics abort); the linker may
emit it for debuggers.
