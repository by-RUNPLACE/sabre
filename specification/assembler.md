# SABRE assembler

The bootstrap assembler accepts a flat instruction stream for `x86_64` or
`aarch64` and writes a raw binary. Labels have byte offsets from the start
of the stream. The assembler resolves all references before writing an
output file. The linker can place a position-independent stream in an
executable image.

Each line contains one instruction, one label definition, or whitespace.
A `//` comment extends to the end of the line. Comments may follow an
instruction or label. Line endings are LF, CRLF or CR. Mnemonics and
register names use lowercase ASCII. Labels are case-sensitive and use ASCII
letters, digits and underscores, with a letter or underscore first.
Definitions end with `:` and may precede or follow references.

Operands are separated by commas. Integers use decimal or the `0x`, `0b`
and `0o` prefixes, with optional sign and single underscores separating
digits. AArch64 immediates may begin with `#`.

| x86-64 | Operands |
| --- | --- |
| `mov` | register and immediate, two registers of the same width, or a 32- or 64-bit register and a memory address |
| `movq` | an XMM register and either a 64-bit general-purpose register or a memory address, in either direction |
| `lea` | register and memory address |
| `add`, `sub` | two registers of the same width, or a 64-bit register and a signed 8-bit immediate |
| `or`, `and`, `xor`, `cmp`, `test`, `imul` | two registers of the same width |
| `div`, `idiv` | one register |
| `rol`, `ror`, `shl`, `shr`, `sar` | register and `cl` or an unsigned 8-bit immediate |
| `push`, `pop` | one 64-bit general-purpose register |
| `jmp`, `jmp8`, `call` | label |
| `je`, `jne`, `jl`, `jle`, `jg`, `jge` | label |
| `cdq`, `cqo`, `nop`, `ret`, `syscall`, `ud2` | none |

The 64-bit register set is `rax rcx rdx rbx rsp rbp rsi rdi r8` through `r15`.
The corresponding 32-bit registers are `eax ecx edx ebx esp ebp esi edi r8d`
through `r15d`. The signed I64 range applies to 64-bit `mov` immediates.
For 32-bit `mov`, literals may range from −2147483648 to 4294967295.
Memory addresses use `[base]`, `[base + displacement]` or
`[base - displacement]`. The base register has 64-bit width. Displacements fit in signed 32 bits. The
encoder selects the appropriate displacement size and emits a SIB byte
when the base requires one.
`movq` transfers the low 64 bits of `xmm0` through `xmm15`. Loading an XMM
register clears its upper 64 bits. Memory operands need no width prefix.
[Intel MOVD/MOVQ](https://intel.github.io/SDM/instruction/MOVD-MOVQ.html)
`jmp8` uses a signed 8-bit displacement. The other branch and call forms
use signed 32-bit displacements from the end of the instruction.

| AArch64 | Operands |
| --- | --- |
| `movn`, `movz`, `movk` | data register, unsigned 16-bit immediate and optional shift |
| `mov` | two registers |
| `add`, `sub` | three registers, or two registers and an unsigned 12-bit immediate |
| `udiv`, `sdiv`, `lslv`, `lsrv`, `asrv`, `rorv` | three data registers of the same width |
| `madd`, `msub` | four data registers of the same width |
| `smull`, `umull` | one X destination and two W sources |
| `cmp` | two registers |
| `ldr`, `str` | W or X data register and `[base]` or `[base, #offset]` |
| `ldrb`, `strb`, `ldrh`, `strh` | W data register and `[base]` or `[base, #offset]` |
| `ldp`, `stp` | two W or two X data registers and a pair address |
| `b`, `bl` | label |
| `b.<condition>` | label |
| `cbz`, `cbnz` | register and label |
| `svc`, `brk` | unsigned 16-bit immediate |
| `nop`, `ret` | none |

Registers are `x0` through `x30`. Use `sp` as a load or store base, or
as a register in the immediate forms of `add` and `sub`. Each instruction
uses four bytes in little-endian order.

Single-register loads and stores accept `wzr` and `xzr` as data registers.
Their nonnegative byte offsets are scaled by the access size. The maximum
offsets are 4095 for bytes, 8190 for halfwords, 16380 for W words and
32760 for X doublewords. Byte and halfword loads zero-extend to W.
[Arm LDR](https://support.arm.com/documentation/ddi0602/2025-06/Base-Instructions/LDR--immediate---Load-register--immediate--), [Arm LDRB](https://support.arm.com/documentation/ddi0602/2025-06/Base-Instructions/LDRB--immediate---Load-register-byte--immediate--)

Move-wide, divide, variable shift and rotate, and multiply-add/subtract
forms also accept `w0` through `w30`. Use `xzr` or `wzr` for the zero register
in these forms and in long multiplication. The assembler rejects mixed widths
where the instruction requires equal widths. It rejects stack-pointer operands
in these forms.

Move-wide shifts may be written as `#shift` or `lsl #shift`. W destinations
accept 0 or 16. X destinations also accept 32 and 48. An omitted shift is zero.
`movz` zeroes the other halfwords, `movn` complements the shifted immediate,
and `movk` replaces a single halfword while keeping the other halfwords.
`smull` sign-extends both W sources before multiplication. `umull` zero-extends
both sources. The full product fits in the 64-bit destination.

Pair addresses are `[base]`, `[base, #offset]`, `[base, #offset]!` or
`[base], #offset`. An exclamation mark updates the base before the
transfer. An offset after the closing bracket updates it after the transfer.
The base is an X register or `sp`. W pairs use multiples of four from
−256 through 252. X pairs use multiples of eight from −512 through 504.
The assembler rejects duplicate load destinations and writeback that would
overlap a data register. [Arm LDP](https://support.arm.com/documentation/ddi0602/2024-03/Base-Instructions/LDP--Load-Pair-of-Registers-), [Arm STP](https://support.arm.com/documentation/ddi0602/2022-12/Base-Instructions/STP--Store-Pair-of-Registers-)

Branch displacements are signed words measured from the branch
instruction. `b` and `bl` use a 26-bit displacement. Conditional
branches and compare-and-branch instructions use a 19-bit displacement.
Conditions are `eq ne hs lo mi pl vs vc hi ls ge lt gt le`.
The aliases `cs` and `cc` are equivalent to `hs` and `lo`.

The assembler reports malformed source with E1001, unsupported
instructions with E5001, invalid operands with E5003, insufficient buffer
capacity with E5009, unresolved labels with E6001, out-of-range branch
displacements with E6002 and duplicate labels with E6003. The bootstrap
executable-output commands support Linux ELF64 and Windows PE32+ on both
architectures. For PE32+, the raw entry is a position-independent leaf
routine conforming to the target Windows ABI. It returns the exit status
in EAX or W0. The PE linker accepts 1 through 504 bytes of entry code and
requires complete four-byte instructions on ARM64.
