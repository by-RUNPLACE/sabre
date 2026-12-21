# x64 code generation

Specification version 0.1. XIR format version `xir 0.1`.

Implementation state: not implemented. `STATUS.md` records "Native compiler
(SABRE to x86-64)" as NOT STARTED and "IR and optimizer" as NOT STARTED. The
only SABRE implementation is the stage0 seed: hand-encoded x86-64 machine code
that interprets a SABRE subset. It has no SIR producer and no code generator;
`seed.hex` is written by hand, not emitted by a compiler (§16).

## 1. Scope

This document specifies how lowered SIR becomes x86-64 machine code for the
`x86_64-windows` target (PE32+, COFF objects, Microsoft x64 calling
convention), and the contracts at every boundary of that translation:

- the machine IR, named XIR, between SIR and instruction encoding;
- instruction selection from SIR to XIR;
- calling-convention lowering for Microsoft x64;
- register allocation;
- stack frames, prologue and epilogue, unwind information and stack probing;
- constants, statics, vtables, jump tables and relocations;
- basic-block layout;
- intrinsic lowering and the inline-assembly boundary;
- the object emission contract;
- determinism, verification and diagnostics.

Related documents, which remain the authority for their subjects:

| Document | Authority |
| --- | --- |
| [`sir.md`](sir.md) | SIR structure, invariants, phases, lowering contracts |
| [`abi.md`](abi.md) | data layout, type sizes, calling-convention aggregates, symbols, image sections, debug information |
| [`runtime.md`](runtime.md) | runtime ABI, entry contract, panic/trap, stack probe rule, `.pdata` requirement |
| [`memory-model.md`](memory-model.md) | validity, provenance, padding, `Text`/`Bytes` ownership |
| [`ffi.md`](ffi.md) | foreign declarations and the C ABI details |
| [`diagnostics.md`](diagnostics.md) | diagnostic identifier scheme |
| [`../targets/windows-x64/target.md`](../targets/windows-x64/target.md) | target triple, data layout, PE image facts, Win64 registers |

Out of scope: SIR itself; front-end analysis; the runtime library; the
linker's PE layout (only the object-to-linker contract is defined here); the
Linux ELF64 backend (the XIR architecture is reusable, but its ABI lowering and
object format are not specified in this document); DWARF v5 content (no
debug-info specification exists; `abi.md` requires line tables and type
information, §17 C8); inline assembly (not in SABRE 0.1, §17 C10).

## 2. Reading this document

Every normative point carries one marker, with the meaning used in `sir.md`
§1.1:

- **[DECIDED]** - normative. It is stated by an existing normative document or
  follows directly from one, or this document establishes it as normative. The
  source is named. An implementation MUST follow it. "Decided" does not mean
  implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not normative,
  may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. Items prefixed `C` are this document's questions
  (§17); items prefixed `O`, `M`, `R` refer to `sir.md`, `memory-model.md` and
  `runtime.md`. An implementation MUST NOT assume an answer.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposal, not a requirement.

Terms:

| Term | Meaning |
| --- | --- |
| backend | the part of the compiler from lowered SIR to object code |
| XIR | the x64 machine IR defined in §4 |
| virtual register (vreg) | an XIR value with an unbounded name, assigned to a physical register or a spill slot by register allocation |
| physical register | one of the sixteen x86-64 GPRs or sixteen XMM registers |
| stack slot | a fixed-size, fixed-alignment region in the function's frame |
| pre-colored | an instruction operand fixed to a physical register by the ABI or an instruction constraint |
| tied operand | an operand that MUST be assigned the same location as another operand of the instruction |
| selected / abi / allocated / final | the XIR phases (§4.9) |
| drop glue | the compiler-generated code that destroys a value of a type |
| COMDAT | the COFF mechanism for discarding duplicate sections at link time |

## 3. Pipeline position and backend stages

[DECIDED, `sir.md` §2 and §11.2] The backend consumes only `lowered` SIR. The
stages of this document:

```
lowered SIR
  -> instruction selection, legalization          XIR (selected)
  -> calling-convention lowering                  XIR (abi)
  -> register allocation                          XIR (allocated)
  -> frame layout, prologue/epilogue, encoding     XIR (final), machine code bytes
  -> object writer                                COFF object
  -> linker                                       PE32+ image
```

[DECIDED] The backend MUST NOT read source syntax, source spans for
correctness, or HIR. It MAY read spans for debug information. It MUST assume
every SIR invariant of `sir.md` §9 holds for its input and MUST NOT emit code
for SIR that fails validation (`sir.md` §9.3).

[DECIDED] Each XIR phase boundary is verified (§14). The pipeline has no
optional pass: a pass that is present MUST be listed in the phase dump, and a
disabled optimization MUST leave the XIR byte-identical to the unoptimized
form.

## 4. XIR: the machine IR

### 4.1 Name and role

[DECIDED] The machine IR between SIR and x64 instruction encoding is **XIR**
(x64 IR), version `xir 0.1`.

Justification: SIR is target-independent and layout-agnostic (`sir.md` §3.2);
it has no notion of registers, stack slots, flags or instruction constraints.
Instruction selection, ABI lowering and register allocation need all four.
XIR is that representation. It is target-specific in the sense of `sir.md`
§11.2: another architecture would define its own machine IR against the same
SIR input. Sharing XIR across targets is [OPEN] C1.

[DECIDED] XIR is the only machine IR in the x64 backend. There is no second
IR between XIR and the instruction encoder. The object writer consumes encoded
bytes plus symbol, relocation and unwind records, not XIR.

[PROPOSED] XIR is also the unit of golden testing for the backend, like SIR
for the optimizer: one canonical dump per phase (§4.10).

`xir 0.1` is an independent format version, versioned like `sir 0.1`
(`sir.md` §12): any change to the dump grammar or the meaning of an opcode
bumps it, and readers MUST reject a major version they do not know.

### 4.2 Module, function, block

[DECIDED] An XIR module is the XIR image of one SIR module and carries the same
module id. Functions keep the SIR symbol. Blocks keep the SIR label numbering;
a new block introduced by lowering gets the next unused index in creation
order.

- A function has a symbol, a parameter list of vregs, an optional return class,
  a list of stack-slot declarations, and an ordered list of blocks.
- `bb0` is the entry and has no predecessors [mirrors SIR S1].
- Every block ends in exactly one terminator instruction.
- Block parameters replace phi nodes, as in SIR.
- [PROPOSED] XIR blocks are SSA until the register allocator; after allocation
  a vreg has one location and the SSA property is no longer expressible. The
  verifier's SSA checks apply to the `selected` and `abi` phases only.

### 4.3 Values: virtual registers and register classes

[DECIDED] XIR values are virtual registers with one class each:

| Class | Width | Physical aliases |
| --- | --- | --- |
| `gpr8` | 8 | `al cl dl bl spl bpl sil dil r8b..r15b` |
| `gpr16` | 16 | `ax cx dx bx sp bp si di r8w..r15w` |
| `gpr32` | 32 | `eax ecx edx ebx esp ebp esi edi r8d..r15d` |
| `gpr64` | 64 | `rax rcx rdx rbx rsp rbp rsi rdi r8..r15` |
| `xmm` | 128 | `xmm0..xmm15` |

[DECIDED] A vreg has exactly one class and one definition. Classes are not
subtyped: a `gpr32` value is not a `gpr64` value. Conversion is explicit
(`movzx`, `movsxd`, `mov` between classes) so that the canonical representation
rules of §5.2 are visible in the IR.

[DECIDED] Physical registers are operands, printed `$rax`, `$rcx`, ... They
appear only in the `abi` phase and later. `$rsp` is never an allocatable
operand; it is read and written only by frame instructions
(`push`, `pop`, `sub`, `lea`, `mov` in the prologue/epilogue and the probe
sequence).

[PROPOSED] The register allocator treats `gpr8`, `gpr16`, `gpr32` and `gpr64`
as one allocation class with aliasing: two values interfere if their assigned
physical registers overlap on any bit. This is required because `eax` and
`rax` share storage.

### 4.4 Stack slots

[DECIDED] A stack slot is a named region `ssN` with a size and an alignment.
It is declared in the function preamble. Before frame layout a slot is
symbolic; after frame layout it resolves to `[rsp + disp]` or
`[rbp - disp]` (§8). Stack slots hold:

- SIR locals that require storage (address-taken or not promoted);
- aggregate SSA values (§5.10);
- spill slots for vregs;
- outgoing stack arguments (one per call site, in the outgoing area);
- saved callee-saved XMM registers;
- home space for incoming arguments, if used (§6.5).

[PROPOSED] Slot assignment is deterministic: slots are numbered in creation
order, and the frame layout pass places them by descending alignment, then by
slot number. Spill slots may be reused between disjoint live ranges; SIR local
slots are not reused in 0.1 (`sir.md` O16).

### 4.5 Instruction form

[DECIDED] One instruction per line:

```
%dst = opcode operand, ...
opcode operand, ...
```

An instruction either defines one vreg (the first form) or defines none (the
second). Instructions with several results (e.g. `idiv`, which defines `rax`
and `rdx`) are represented with pre-colored physical-register operands and no
vreg result; the values are read from `$rax`/`$rdx` by a following `mov`.

[DECIDED] Operand kinds:

| Operand | Spelling | Meaning |
| --- | --- | --- |
| vreg | `%3` | SSA value |
| physical register | `$rax` | fixed location |
| stack slot | `ss4` | slot address or slot memory, depending on context |
| memory | `[%2 + 8]`, `[%2 + %3*8 + 16]`, `[rip + @sym]` | x86 effective address |
| immediate | `42`, `-1`, `0x8000000000000000` | integer, i64 range |
| float immediate | `f64(0x3ff0000000000000)` | exact IEEE-754 bits |
| symbol | `@sbr$pkg$mod$f` | function or data symbol |
| block | `bb3` | branch target |

[DECIDED] A memory operand has at most one base register, one index register,
a scale of 1, 2, 4 or 8, and a signed 32-bit displacement. A RIP-relative
operand is `[rip + @sym + disp]`. Any other x86 form is not XIR.

### 4.6 Addressing modes

[DECIDED] The selector uses these forms only:

- register: `%v`
- immediate: `imm`
- RIP-relative: `[rip + @sym + disp]` for statics, constants and functions
- base + displacement: `[%base + disp]` for locals, slots and fields
- base + index*scale + displacement: `[%base + %index*S + disp]` for array
  elements

[DECIDED] RIP-relative addressing is the only absolute form in code. Every
static address is a RIP-relative reference with an `IMAGE_REL_AMD64_REL32`
relocation (§12.4), so object code is position-independent and works with ASLR.

### 4.7 Flags

[DECIDED] EFLAGS is not an XIR value. Instructions that set flags (`add`,
`sub`, `and`, `or`, `xor`, `cmp`, `test`, `imul`, `neg`, `shl`, `shr`, `sar`,
`ucomiss`, `ucomisd`, `idiv` undefined flags) define them implicitly.
Instructions that read flags (`jcc`, `setcc`, `jo`, `jno`) consume the flags of
the immediately preceding flag-setting instruction in the same block. The
verifier checks this (§14 V4). No instruction may be inserted between them by
a pass, including register-allocation spill code: spill code around a
flag-setting pair is forbidden, and the allocator MUST insert reloads before
the flag-setting instruction.

### 4.8 Instruction set by class

[DECIDED] XIR opcodes are the x86-64 forms the backend needs. The set is open
by version: a later `xir 0.x` may add forms, but an encoder MUST reject an
opcode it does not know (E5001). The classes and their required members:

| Class | Opcodes | x64 instruction |
| --- | --- | --- |
| Move | `mov` | `MOV r/m, r`, `MOV r, imm`, `MOV r/m, imm` |
| Address | `lea` | `LEA r64, m` |
| Integer ALU | `add`, `sub`, `and`, `or`, `xor`, `cmp`, `test` | `ADD`, `SUB`, `AND`, `OR`, `XOR`, `CMP`, `TEST` |
| Unary | `neg`, `not` | `NEG`, `NOT` |
| Multiply | `imul` | `IMUL r, r/m` (two-operand) |
| Divide | `idiv`, `div`, `cqo`, `cdq` | `IDIV`, `DIV`, `CQO`, `CDQ` |
| Shift | `shl`, `shr`, `sar` | `SHL`, `SHR`, `SAR` by imm8 or `cl` |
| Extend | `movsx`, `movzx`, `movsxd` | `MOVSX`, `MOVZX`, `MOVSXD` |
| Condition | `setcc`, `jcc`, `jo`, `jno` | `SETcc r8`, `Jcc`, `JO`, `JNO` |
| Control | `jmp`, `call`, `ret`, `nop` | `JMP`, `CALL`, `RET`, `NOP` |
| Stack | `push`, `pop` | `PUSH`, `POP` (prologue/epilogue only) |
| SSE move | `movss`, `movsd`, `movaps`, `movups`, `movd`, `movq` | `MOVSS`, `MOVSD`, `MOVAPS`, `MOVUPS`, `MOVD`, `MOVQ` |
| SSE arithmetic | `addss`, `addsd`, `subss`, `subsd`, `mulss`, `mulsd`, `divss`, `divsd` | `ADDSS` ... `DIVSD` |
| SSE compare | `ucomiss`, `ucomisd` | `UCOMISS`, `UCOMISD` |
| SSE convert | `cvtsi2ss`, `cvtsi2sd`, `cvttss2si`, `cvttsd2si`, `cvtss2sd`, `cvtsd2ss` | corresponding `CVT*` |
| SSE bitwise | `xorps`, `xorpd`, `andps`, `andpd` | `XORPS`, `XORPD`, `ANDPS`, `ANDPD` |
| Trap | `ud2`, `int3` | `UD2`, `INT3` |
| Pseudo | `copy`, `stack_arg`, `memcpy`, `trap`, `call.sabre`, `ret.sabre`, `probe` | expanded before encoding |

[DECIDED] The baseline is x86-64 with SSE2. No AVX, no x87, no MMX, no
`cmov` in 0.1. MXCSR is left at the process default: round to nearest, no
flush-to-zero, no denormals-are-zero. SABRE floating point has no fast-math
(`sir.md` §5.1); the backend MUST NOT reassociate, fuse or fold float
operations.

[DECIDED] Pseudo-instructions must be expanded before the `final` phase; the
verifier rejects them afterwards. `copy` is an SSA copy, coalesced by the
allocator or encoded as `mov`. `stack_arg` stores a value into the outgoing
argument area. `memcpy` copies a compile-time constant number of bytes.
`trap` carries a SIR trap reason. `call.sabre` and `ret.sabre` are the
pre-ABI-lowering call and return forms.

### 4.9 Phases

[DECIDED] XIR has four phases, recorded in the dump header:

| Phase | Produced by | Requires |
| --- | --- | --- |
| `selected` | SIR to XIR instruction selection and legalization | SSA, XIR typed, no physical registers |
| `abi` | calling-convention lowering | `call.sabre`/`ret.sabre` expanded; physical registers legal; shadow space reserved |
| `allocated` | register allocation and spill insertion | every vreg replaced by a physical register or a spill slot; no `%v` remains |
| `final` | frame layout, prologue/epilogue, relaxation, encoding | concrete stack offsets; encodable instructions; unwind records |

[PROPOSED] A phase is a property of the function, not of the module, so a
module dump may mix phases only while a pass is running; a committed dump has
one phase for every function.

### 4.10 Canonical dump

[PROPOSED] The textual XIR form is used by `sabrec ir --emit=xir` if the CLI
grows that surface (`tooling.md` owns the CLI; `sabrec ir` exists, the XIR
option does not) and by golden tests. It follows the SIR dump conventions:
ASCII, UTF-8, LF, one instruction per line, 4-space indentation, no trailing
whitespace, no timestamps, no absolute paths, no addresses.

```
dump        = header, { item } ;
header      = "xir", version, NL, "target", target, NL, "module", module_id, NL,
              "phase", phase, NL ;
version     = "0.1" ;
phase       = "selected" | "abi" | "allocated" | "final" ;
item        = fn_def ;
fn_def      = "fn", symbol, "(", [ param, { ",", param } ], ")", [ "->", class ],
              "{", NL, { slot_decl }, { block }, "}", NL ;
param       = value, ":", class ;
slot_decl   = "slot", slot, ":", integer, "align", integer, NL ;
block       = label, "(", [ param, { ",", param } ], ")", "{", NL,
              { inst }, "}", NL ;
inst        = [ value, "=" ], opcode, [ operand, { ",", operand } ], NL ;
operand     = value | physical | slot | immediate | symbol | label | mem ;
mem         = "[", address, "]" ;
address     = base, [ "+", addr_index, [ "*", scale ] ], [ "+", disp ]
            | "rip", [ "+", symbol ], [ "+", disp ] ;
base        = value | physical | slot ;
addr_index  = value | physical ;
class       = "gpr8" | "gpr16" | "gpr32" | "gpr64" | "xmm" ;
value       = "%", index ;
physical    = "$", reg_name ;
slot        = "ss", index ;
label       = "bb", index ;
symbol      = "@", symbol_char, { symbol_char } ;
immediate   = integer | float ;
float       = ( "f32" | "f64" ), "(", "0x", hexdigit, { hexdigit }, ")" ;
```

[PROPOSED] `index`, `integer`, `hexdigit`, `symbol_char`, `target` and
`module_id` are as in `sir.md` §10.2; `reg_name` is a register name from §4.3;
`opcode` is an XIR mnemonic from §4.8.

[PROPOSED] A `--spans` option adds `; span <file>:<line>:<col>-<line>:<col>`
comment lines before an instruction, with paths relative to the package root,
as in `sir.md` §10.4. Span comments are ignored by readers.

## 5. Instruction selection

### 5.1 Legalization

[DECIDED] The selector legalizes SIR types to XIR classes:

| SIR type | XIR representation |
| --- | --- |
| integers `I8`..`I64`, `U8`..`U64`, `Bool`, `Char`, pointer types | `gpr64` in canonical form (§5.2); the type's width is carried by the SIR type |
| `I128`, `U128` | two `gpr64` values, low half first; arithmetic is expanded per §5.3 |
| `F32` | `xmm` (low 32 bits) |
| `F64` | `xmm` (low 64 bits) |
| `Text`, `Bytes`, slice, contract object, record or variant of 16 bytes | aggregate value in memory (§5.10) |
| any aggregate of other size | aggregate value in memory (§5.10) |
| `Unit` | no value; instructions producing it are removed |
| `Never` | no value; the block ends in `unreachable`/`trap` (`sir.md` §3.6) |
| borrow/mutate | `gpr64` address [PROPOSED; representation is `sir.md` O9/M16] |

[DECIDED] `F16` is not a legalized code generation type in 0.1: the target
data layout lists it, but the x86-64 baseline has no F16 arithmetic
instruction (only conversions). A program that reaches code generation with
`F16` arithmetic is E5002; the lowering question is [OPEN] C17.

### 5.2 Canonical scalar representation

[DECIDED] Every integer value narrower than 64 bits is held in a `gpr64` in
canonical form:

- signed `I8`/`I16`/`I32`: sign-extended to 64 bits by `movsx`/`movsxd`;
- unsigned `U8`/`U16`/`U32`: zero-extended to 64 bits by `movzx`/`mov`;
- `Bool`: 0 or 1 in the low byte, upper 56 bits zero;
- `Char`: a Unicode scalar value in the low 32 bits, upper 32 zero.

Every instruction that produces a narrow value MUST re-canonicalize it. A
32-bit x86 operation zero-extends its result into the 64-bit register, which is
correct for unsigned types but not for signed ones; the selector therefore
emits an explicit `movsxd` after a signed 32-bit operation. 8- and 16-bit
operations write only the low bits and always need an explicit extension.

Justification: the canonical form makes every consumer (comparison, division,
call argument, store) independent of the producer's accidental upper bits.

### 5.3 Integer arithmetic

[DECIDED] Let `w` be the type's width. Checked operations are performed at the
type's own width (8, 16, 32 or 64) so that the hardware overflow flags mean
what the type means, and the result is canonicalized (§5.2). Wrapped
operations may be performed at 32 or 64 bits and truncated, because their
result is defined modulo `2^w`.

Checked operations (`add`, `sub`, `mul`, `neg`, `div`, `rem`) trap when the
mathematical result is not representable in the result type; wrapped
operations (`.wrap`) do not. Signed overflow is `OF` (`jo`), unsigned carry is
`CF` (`jc`). The signedness comes from the SIR type.

| SIR | x64 sequence (width `w`, signedness `s`) |
| --- | --- |
| `add %a, %b` | `add %a, %b`; `jo` (signed) or `jc` (unsigned) `trap(overflow)` |
| `sub %a, %b` | `sub %a, %b`; `jo` (signed) or `jc` (unsigned) |
| `mul %a, %b` (signed) | `imul %a, %b`; `jo trap(overflow)` |
| `mul %a, %b` (unsigned) | `mov $rax, %a`; `mul %b`; `test $rdx, $rdx`; `jnz trap(overflow)`; result `$rax` |
| `add.wrap`, `sub.wrap`, `mul.wrap` | the same without the check |
| `neg %a` (signed) | `neg %a`; `jo trap(overflow)` |
| `neg %a` (unsigned) | `test %a, %a`; `jnz trap(overflow)`; `neg %a` |
| `neg.wrap %a` | `neg %a` |
| `bit_and`, `bit_or`, `bit_xor` | `and`, `or`, `xor` |
| `bit_not %a` | `not %a`, then canonicalize |
| `not %a` (`Bool`) | `xor %a, 1` |
| `div %a, %b` (signed) | `test %b, %b`; `jz trap(divide_by_zero)`; `cmp %b, -1`; `jne ok`; `cmp %a, MIN`; `je trap(overflow)`; `ok:` `cqo`; `idiv %b`; result `$rax` |
| `rem %a, %b` (signed) | `test %b, %b`; `jz trap(divide_by_zero)`; if `%b == -1` the result is 0 (skip `idiv`); else `cqo`; `idiv %b`; result `$rdx` |
| `div`/`rem` (unsigned) | `test %b, %b`; `jz trap(divide_by_zero)`; `xor $rdx, $rdx`; `div %b` |
| `shl %a, %n` | `and %n, w-1` (narrow types only); `shl %a, %cl` or `shl %a, imm8` |
| `shr %a, %n` (signed) | `sar`, same masking |
| `shr %a, %n` (unsigned) | `shr`, same masking |

[DECIDED] Division and remainder execute in the 64-bit form on canonical
operands (`cqo`; `idiv %b` with a `gpr64` divisor), whatever the SIR width: the
operands are already extended, the pre-checks already reject every
out-of-range case, and the quotient or remainder is canonicalized afterwards.
8- and 16-bit `idiv` forms are not used.

[DECIDED] Shift counts are masked by SABRE semantics (`types.md`): for a type
of width `w`, the count is taken modulo `w`. x86 masks modulo 32 or 64
depending on operand size, so narrow types MUST mask explicitly with
`and %n, w-1`. The verifier cannot prove the mask; the selector always emits
it for `w < 32`.

[DECIDED] Division and `rem` check the zero divisor before `idiv` because the
hardware raises `#DE`, which would be an OS exception, not a SABRE trap.
`div` also checks `MIN / -1` and traps `overflow` (`types.md`: it traps).
`rem` does not trap for `MIN % -1`: `types.md` fixes no overflow for `%`, and
the remainder is 0. `idiv` would fault on that case, so the selector returns 0
without executing it.

[DECIDED] `I128`/`U128` operations are expanded into 64-bit halves: addition
and subtraction with carry (`add`/`adc`, `sbb`), multiplication by the
two-product decomposition, comparisons by high-half then low-half, shifts by
half-word moves. `adc`/`sbb` are added to the XIR instruction set by that
expansion. 128-bit division is a call to a runtime helper; the symbol is
[OPEN] C11.

### 5.4 Floating point

[DECIDED] F32 and F64 arithmetic use SSE scalar instructions:
`addss`/`addsd`, `subss`/`subsd`, `mulss`/`mulsd`, `divss`/`divsd`. `fneg` flips
the sign bit with `xorps`/`xorpd` against a `.rdata` mask
(`0x80000000`/`0x8000000000000000`). No operation uses x87. No operation sets
FTZ/DAZ. Rounding is the MXCSR default (round to nearest, ties to even).

[DECIDED] Float constants are materialized as exact bit patterns (§9.2), never
through decimal conversion. A float immediate operand is printed as
`f32(0x...)`/`f64(0x...)`, as in SIR.

### 5.5 Comparisons

[DECIDED] Integer comparison produces a `Bool`:

```
cmp %a, %b
setcc %d          ; cc per the table
movzx %d, %d      ; canonical Bool
```

and for a branch, `cmp %a, %b; jcc target` directly.

| SIR | signed cc | unsigned cc |
| --- | --- | --- |
| `eq` | `e` | `e` |
| `ne` | `ne` | `ne` |
| `lt` | `l` | `b` |
| `le` | `le` | `be` |
| `gt` | `g` | `a` |
| `ge` | `ge` | `ae` |

[DECIDED] Float comparison follows IEEE-754 and `types.md`. With `ucomis`
(operands ordered as `%a, %b`):

| SIR | x64 | NaN result |
| --- | --- | --- |
| `eq` | `sete`; `setnp %t`; `and` | false |
| `ne` | `setne`; `setp %t`; `or` | true |
| `lt` | `setb`; `setnp %t`; `and` | false |
| `le` | `setbe`; `setnp %t`; `and` | false |
| `gt` | `seta` | false |
| `ge` | `setae` | false |

The `Bool` result is canonicalized with `movzx`.

### 5.6 Casts

[DECIDED] `cast %v as T` uses the conversions of `types.md`; the backend only
implements the ones the type checker admits.

| Conversion | x64 |
| --- | --- |
| integer to integer, same width | `mov` |
| integer to wider integer | `movsx`/`movzx`/`movsxd` by source signedness |
| integer to narrower integer | `mov` of the low bits, then canonicalize |
| `Bool` to integer | `movzx` |
| integer to `Bool` | compare with 0/1; invalid values trap `invalid_bool` |
| integer to `Char` | range check (0..0x10FFFF, not a surrogate) then `mov` |
| `Char` to integer | `mov` |
| integer to float | `cvtsi2ss`/`cvtsi2sd` |
| float to integer | range check against the target's min/max as F64; `cvttss2si`/`cvttsd2si`; NaN or out-of-range traps `invalid_cast` |
| float to float | `cvtss2sd`/`cvtsd2ss` |
| pointer to integer, integer to pointer | `mov`; the provenance model is `memory-model.md` §3.2 |
| borrow/mutate to pointer | `mov` [PROPOSED] |

[DECIDED] Checked conversions are explicit compares and branches to `trap`;
the hardware's indefinite result (`0x80000000...`) is never accepted as a
value.

### 5.7 Branches and terminators

[DECIDED] Terminator selection:

| SIR terminator | XIR |
| --- | --- |
| `goto bb(args)` | copy args to bb parameters; `jmp bb` |
| `branch %c, bb1, bb2` | `test %c, %c`; `jne bb1`; `jmp bb2` |
| `switch %v { C => bb, ..., default => bb }` | compare chain in arm order, or a jump table (§10) |
| `match %b { Case(...) => bb, default => bb }` | load tag `mov %t, [%b]`; `cmp`; `je` per arm; `jmp default` |
| `match.move %v` | same tag test, plus payload extraction into the arm's block arguments (§5.9) |
| `return [%v]` | `ret.sabre %v` (expanded in the ABI phase, §6.5) |
| `trap reason` | `mov $rcx, <reason>`; `call @__sabre_trap`; `ud2` [PROPOSED] |
| `unreachable` | `ud2` |

[DECIDED] The trap reason is a numbered immediate with a fixed encoding: 0
`overflow`, 1 `divide_by_zero`, 2 `bounds`, 3 `invalid_cast`, 4 `invalid_bool`,
5 `null_deref`, 6 `alignment`, 7 `abort`. The encoding is part of the XIR
format. `__sabre_trap` is a runtime boundary symbol; its exact spelling and
availability are part of the runtime ABI [PROPOSED, `runtime.md` §7.3] and
[OPEN] C11. Until the runtime exists, the backend emits `ud2` after the call so
the sequence is noreturn either way.

[DECIDED] `unreachable` is an assertion, not a branch target: the block layout
places it out of line and no edge enters it.

### 5.8 Places, loads and stores

[DECIDED] A SIR place lowers to an address in a `gpr64`:

- local base: `lea %a, [slot]` (or the frame-relative address);
- `const` base: `lea %a, [rip + @sym]`;
- value base with `.deref`: the value itself is the address;
- field projection `.i`: `add %a, offset_of(T, i)` (ABI layout);
- array index `[i]`: bounds check, then
  `lea %a, [%a + %i*size(T)]`; the index is widened to 64 bits first;
- `.deref` after a borrow/pointer: the value is the address, no instruction.

[DECIDED] Bounds checks:

- fixed array `[T; N]`: `cmp %i, N`; `jae trap(bounds)`;
- slice `[T]`: load the length from the descriptor and compare the same way;
- a signed index is first checked non-negative (`test %i, %i`; `js trap`);
  the built-in index type is `sir.md` O14 and is not assumed.

[DECIDED] Then:

- `copy %p` -> `mov %v, [%a]` for scalars; `memcpy` from `%a` to the aggregate
  result slot for aggregates;
- `move %l` -> the same load/copy; the source is dead afterwards, so no
  instruction clears the source slot (the drop-flag discipline of `sir.md`
  §7.6 already guards any later conditional drop);
- `store %v, %p` -> `mov [%a], %v`;
- `assign %v, %p` -> drop glue for the old value at `%p`, then the store;
- `borrow shared/exclusive %p` -> `%v = %a` [PROPOSED; borrow representation is
  M16].

[DECIDED] The selector never emits a memory-to-memory `mov`; x86 has none.
Aggregate copies go through `memcpy`.

### 5.9 Aggregates, variants and match

[DECIDED] An aggregate SIR value is a memory value (§4.4): its XIR representation
is a `gpr64` vreg holding the address of a stack slot of the aggregate's size
and alignment. ABI layout (`abi.md`) is computed by the backend from the SIR
type.

- `make record(%a, %b)`: allocate the slot; store each field at its ABI offset;
  define the address vreg.
- `make variant.Case(%a)`: store the 4-byte tag first, then the payload fields
  at the case's ABI offset.
- `make [T; N](...)`: store N elements at the stride.
- `match %b`: tag at offset 0 (`mov %t, [%b]`, 32-bit load), compare against
  case tags in declaration order, jump to the arm. The arm's bindings are
  passed as block arguments: a scalar field is loaded (`mov`), an aggregate
  field is the address of the payload field (`lea`), and for a borrowed
  scrutinee the binding is a reborrow (the same address).
- `match.move %v`: the same, plus the source local becomes uninitialized; the
  residual payload is dropped by the arm per the SIR cleanup chain
  (`sir.md` §7.5, O8).

[DECIDED] Variant tag values are declaration indices starting at 0
(`abi.md`); the selector never assumes a niche.

### 5.10 Text and Bytes

[DECIDED] `Text` and `Bytes` are 16-byte aggregates `{data, length}` and follow
§5.9. `len(t)` loads the second word; an operation that produces a sub-slice
builds a new descriptor with adjusted data and length [PROPOSED]. Text literal
constants live in `.rdata` (§9.3).

[DECIDED] Owned versus borrowed `Text` (drop glue) is `sir.md` O1 / `memory-model.md`
M5. The backend MUST NOT decide it: when SIR says a `Text` needs a drop, the
drop is a call to the standard library's release routine; when it does not,
the drop is empty. Both are resolved before code generation by `needs_drop`.

### 5.11 Calls and dispatch

[DECIDED] In the `selected` phase a call is a pseudo-instruction carrying the
SABRE signature:

```
call.sabre @sym(%a, %b) -> %r
call.sabre.indirect %f(%a) -> %r
call.sabre.virtual %obj, 3(%a) -> %r
call.foreign @ExitProcess(%code) -> ()
```

[DECIDED] The ABI phase expands them (§6). `call.virtual` loads the table
pointer from offset 8 of the contract object, then the routine pointer from
`table + 24 + slot*8`, passes the data pointer as the receiver argument, and
calls indirectly. The vtable prologue (size, alignment, release) is fixed at
three pointer-sized entries [PROPOSED; `abi.md` does not fix their widths].

[DECIDED] `fn @sym` lowers to `lea %v, [rip + @sym]` with a `REL32`
relocation.

### 5.12 Drops

[DECIDED] `drop %p` lowers to the drop glue of the type at `%p`:

- `needs_drop(T) = false`: no instruction;
- scalar with drop glue (e.g. an owning handle): the type's release routine;
- record: fields in declaration order, recursively;
- variant: tag switch, then the active case's payload fields;
- array `[T; N]`: N unrolled element drops in index order;
- contract object: `mov $rax, [%p+8]` (table); `mov $rax, [$rax+16]`
  (release); `mov $rcx, [%p]` (data); `call $rax` [PROPOSED widths];
- `Text`/`Bytes`: per §5.10.

[DECIDED] Field drop order is not fixed by the language; `sir.md` §7.1
proposes declaration order, and the backend follows declaration order.
Changing that order changes observable destructor side effects and is a SIR
question (`sir.md` O7), not a backend choice.

[PROPOSED] The backend synthesizes one drop routine per type that needs it and
is used, with a local deterministic symbol
`__sabre_cg_drop$<n>` (`n` in first-request order) and calls it at each drop
site when the glue is larger than an inlining threshold; small glue is
expanded inline. The naming scheme is [OPEN] C5.

### 5.13 Constants

[DECIDED] SIR constants lower as follows:

- integer/`Bool`/`Char`: an immediate operand when the instruction takes one,
  otherwise `mov %v, imm`;
- `F32`/`F64`: `movss/movsd %v, [rip + $LCn]` from an `.rdata` pool, or
  `mov $eax, imm32` + `movd` for F32 with a zero upper part; the pool form is
  the default [PROPOSED];
- `Text`/`Bytes`: an address of a `.rdata` descriptor (§9.3);
- aggregates: materialized in a slot, field by field;
- `fn @sym`: §5.11;
- `()`: no value.

Two constants with the same type and bit pattern are interned to one `.rdata`
entry within an object [PROPOSED].

### 5.14 Intrinsics

[DECIDED] Intrinsics are selected from the compiler registry (`sir.md` §5.3,
O13). The minimum the backend must handle, and its lowering:

| Intrinsic | Lowering |
| --- | --- |
| `size_of<T>()` | `mov %v, size` |
| `align_of<T>()` | `mov %v, align` |
| `ptr_offset(%p, %n)` | `lea %v, [%p + %n*size(T)]` when `size(T)` is 1, 2, 4 or 8; otherwise `imul %n, %n, size(T)` then `add` |
| `ptr_read<T>(%p)` | load `[%p]` |
| `ptr_write<T>(%p, %v)` | store `[%p]` |
| `volatile_read<T>` | `mov` with volatile marker; the backend may not delete, duplicate or reorder across another volatile access |
| `volatile_write<T>` | `mov` with volatile marker |
| `atomic_load/store/rmw` | `mov` / `xchg` / `lock`-prefixed forms per the ordering; the model is `memory-model.md` M1/M3 |
| `assume(%c)` | no machine instruction; the value may be used by SIR optimization passes only |

[DECIDED] An unknown intrinsic is a validator error in SIR (`sir.md` §5.3) and
MUST NOT reach code generation. If it does, it is E5002.

## 6. Calling convention lowering (Microsoft x64)

This section is for `x86_64-windows`. Facts marked [DECIDED] restate
`abi.md`, `ffi.md` §4.8-4.9, `runtime.md` §7.2 and `targets/windows-x64/target.md`.

### 6.1 Facts

[DECIDED] Integer/pointer arguments use `rcx`, `rdx`, `r8`, `r9`, then the
stack; float arguments use `xmm0`-`xmm3`, then the stack; return values use
`rax`/`xmm0`. The caller reserves 32 bytes of shadow space and aligns `rsp` to
16 bytes before `call`. On entry `rsp+8` is 16-byte aligned and the fifth
argument word is at `[rsp+40]`. Callee-saved: `rbx`, `rbp`, `rdi`, `rsi`,
`r12`-`r15`, `xmm6`-`xmm15`. Volatile: `rax`, `rcx`, `rdx`, `r8`-`r11`,
`xmm0`-`xmm5`. There is no red zone. Stack arguments are placed right to left
above the shadow space.

[DECIDED] Argument slots are positional and shared between classes: argument
`k` (0-based, counting every argument that occupies a slot) uses register
`rcx/rdx/r8/r9` if it is INTEGER and `k < 4`, `xmm0..3` if it is SSE and
`k < 4`, and the stack otherwise. This is the Microsoft x64 rule. Note:
`ffi.md` §4.8's sentence "each class has its own register sequence" describes
which register of a class is used, not independent counters; the example
`(I32, F64, I32)` places the `F64` in `xmm1`, not `xmm0`, because it is the
second argument. [This reading is DECIDED by the platform ABI; the wording of
`ffi.md` is ambiguous and should be corrected.]

### 6.2 SABRE-internal argument classification

[DECIDED, `abi.md` §Call ABI and SABRE aggregate rules]

| SIR type | Slots |
| --- | --- |
| `Unit` | none |
| integer/pointer/`Bool`/`Char`/borrow of size <= 8 | one INTEGER |
| `F32`/`F64` | one SSE |
| 16-byte value: `Text`, `Bytes`, slice, contract object, 16-byte record/variant | two INTEGER, first eightbyte first |
| aggregate > 16 bytes | one INTEGER: pointer to a caller-owned copy |
| return value > 16 bytes | one extra INTEGER in front: hidden return pointer |

[DECIDED] The hidden return pointer occupies positional slot 0 (`rcx`) and
therefore shifts every other argument by one slot, not only the INTEGER ones:
an `F64` argument that would use `xmm0` uses `xmm1`. This is stated for foreign
calls in `ffi.md` §4.8. [PROPOSED] The same rule applies to SABRE-internal
calls.

[PROPOSED] Argument slot indices are assigned in declaration order and do not
shift with where a value is passed. A two-slot 16-byte value that finds fewer
than two INTEGER slots free is passed entirely on the stack, never split
between register and stack: both words go to the stack area, in order, at its
two slot indices. The next argument keeps the next index.

### 6.3 Return values

[DECIDED] `Unit`: nothing. Integer/pointer/`Bool`/`Char` <= 8 bytes: `rax`.
`F32`/`F64`: `xmm0`. `Never`: no `ret` is emitted.

[PROPOSED] 16-byte values are returned in `rax:rdx` (first eightbyte in
`rax`). Aggregates > 16 bytes are returned through the hidden pointer; the
callee also returns the pointer in `rax`, matching the C ABI.

### 6.4 Caller sequence

[DECIDED] For every call, in this order:

1. Compute the outgoing stack area: 32 bytes of shadow space plus one 8-byte
   slot per stack argument word, rounded up to a multiple of 16. The function's
   outgoing area is the maximum over its calls and is part of the frame (§8.1).
2. Write stack arguments, in argument order, to `[rsp+32+8k]`. Stack words are
   written before any register move, so a source that currently lives in an
   argument register is still intact; other sources are vregs or slots.
3. Perform the register argument moves as a parallel copy: a move into
   `rcx`/`rdx`/`r8`/`r9`/`xmm0..3` must not clobber a source that another move
   still needs. [PROPOSED] The copy is ordered topologically; a cycle is broken
   with the volatile scratch register `r11` (or `xmm4`) by saving one element,
   rotating, and restoring it.
4. `call @sym` or `call %f`.
5. Copy the result from `rax`/`xmm0`/`rax:rdx` to the result vreg or slot
   before any other instruction clobbers it.

[PROPOSED] Arguments are evaluated in SIR order before the call; the parallel
copy only moves already-computed values. The 16-byte two-register arguments are
two independent words in the parallel copy.

### 6.5 Callee sequence

[DECIDED] At entry the function executes the prologue (§8.4), then copies each
incoming parameter from its ABI location to a fresh vreg or stack slot before
any call can clobber it. [PROPOSED] Parameters are copied rather than keeping
pre-colored vregs live across the body; the register allocator coalesces the
copy when possible.

[DECIDED] `ret.sabre %v` is expanded to:

1. move `%v` into the return location (§6.3);
2. `jmp .Lepilogue` (one shared epilogue, §8.4).

### 6.6 Shadow space and alignment

[DECIDED] The caller always reserves the 32-byte shadow space for every call,
even when the callee takes no register arguments, because the callee may home
them and the ABI reserves it unconditionally.

[DECIDED] `rsp` is 16-byte aligned at every `call`. The frame layout pass proves this statically: there is no dynamic stack adjustment in SABRE 0.1 (no `alloca`), so a single frame size satisfies the invariant at every call site.

### 6.7 Callee-saved registers

[DECIDED] The register allocator MAY assign `rbx`, `rbp`, `rdi`, `rsi`,
`r12`-`r15` and `xmm6`-`xmm15`. Whatever it assigns, the prologue saves and the
epilogue restores, and the unwind codes describe every save (§8.5).

[PROPOSED] The save order is fixed for determinism: GPRs in the order
`rbx, rbp, rdi, rsi, r12, r13, r14, r15` (only those used), pushed before the
frame allocation; XMM registers `xmm6..xmm15` (only those used) saved with
`movaps` into 16-byte-aligned frame slots after the allocation. The epilogue is
the exact mirror.

### 6.8 Foreign calls

[DECIDED, `ffi.md` §4.9] Foreign calls use the Microsoft x64 rules exactly:

- aggregates of 1, 2, 4 or 8 bytes: one INTEGER register;
- any other aggregate: pointer to a caller-allocated copy, one INTEGER slot;
- aggregate return of 1, 2, 4 or 8 bytes: `rax`; any other aggregate: hidden
  pointer in `rcx`, also returned in `rax`;
- scalar `F32`/`F64`: `xmm`;
- no SABRE 16-byte-in-two-registers rule, no SABRE hidden-pointer exception.

[PROPOSED] Variadic foreign calls (not in grammar 0.1, `ffi.md` §5) would
require duplicating each float argument in the corresponding integer register
(`xmmN` and the integer slot) and setting `al` to the number of vector
registers, per the Microsoft variadic convention. Not implemented in 0.1.

### 6.9 Virtual calls and function pointers

[DECIDED] `call.virtual %obj, slot(args)`:

```
mov  %data, [%obj]          ; data pointer
mov  %tab,  [%obj + 8]      ; table pointer
mov  %fn,   [%tab + 24 + slot*8]
mov  $rcx,  %data          ; receiver: first INTEGER slot
<other arguments per §6.2, shifted by one>
call %fn
```

[PROPOSED] The vtable header is three 8-byte entries: size, alignment, release.
The receiver is passed as the data pointer, not as a 16-byte contract object,
because the callee is the concrete method.

[DECIDED] Indirect calls through function values (`call.indirect`) use the SABRE
convention of §6.2; the function value is a `gpr64` code pointer.

### 6.10 Entry stub and runtime boundary

[DECIDED, `runtime.md` §2.3] The backend generates the PE entry stub
`__sabre_start` as machine code with an unwind entry. [PROPOSED] On Win64 it:

```
sub  rsp, 40            ; 32 shadow + 8 to align (entry rsp % 16 == 8 -> after sub, % 16 == 0)
call __sabre_runtime_start
int3                    ; or ud2; the routine is declared Never
```

The stub has no frame pointer and one unwind code (`UWOP_ALLOC_SMALL` with
OpInfo 4, since `40/8 - 1 = 4`, or `UWOP_ALLOC_LARGE` if the size changes). Its
`.pdata` entry is emitted like any other function's.

[DECIDED] Raw system instructions on Windows are not needed: the platform
module imports KERNEL32 functions. On Linux the backend generates `syscall`
sequences; that is out of scope for this document.

## 7. Register allocation

### 7.1 Classes, aliasing and reserved registers

[DECIDED] There are two allocation classes: GPR (with 8/16/32/64-bit
aliasing) and XMM. `$rsp` is reserved for the frame and never allocated.
`$rbp` is allocated only when the frame pointer is omitted; when the frame
pointer is used it is reserved (§8.3).

[DECIDED] Pre-colored operands are constraints, not suggestions: the allocator
MUST place the vreg in the named register or insert a copy to/from it.

### 7.2 Constraints

[DECIDED] The allocator handles:

- pre-colored operands (call arguments, return registers, `idiv`'s
  `rax`/`rdx`, `cl` shift counts);
- tied operands: the result of a two-address instruction is the same location
  as its first source (`add %d, %s` means `%d = %d + %s`);
- implicit defs/uses (`cqo` reads `rax`, writes `rdx`; `idiv` reads/writes
  `rax`/`rdx`);
- fixed scratch registers where the selector requires one.

[PROPOSED] Tied operands are satisfied by coalescing when the two vregs do not
interfere; otherwise a `copy` is inserted before the instruction and the
allocator coalesces the copy if possible.

### 7.3 Liveness and interference

[DECIDED] Liveness is computed on the CFG by backward dataflow over the XIR
blocks with standard `live-in`/`live-out` sets. Two vregs interfere when one is
live at a definition of the other, or when they are simultaneously live across
an instruction. Block parameters are defined at entry; an edge argument is
live at the end of the predecessor.

### 7.4 Allocation algorithm

[PROPOSED] Linear scan over a fixed linear order:

1. Number blocks in layout order.
2. Build one live interval per vreg: a sorted list of ranges `[start, end)` in
   instruction numbers, with holes for blocks where the value is not live.
3. Process intervals by increasing start. Maintain an active set ordered by
   end. When a new interval starts, expire active intervals that ended.
4. If a register of the class is free, assign the lowest-numbered free
   register in the target's allocation order (`rax, rcx, rdx, rsi, rdi, r8,
   r9, r10, r11, rbx, rbp, r12, r13, r14, r15` for GPR when `rbp` is not the
   frame pointer, `xmm0..xmm15` for XMM, minus reserved and pre-colored ones at
   that point).
5. If none is free, spill the interval with the farthest end (or the new one if
   it ends sooner), preferring to spill a vreg that is not pre-colored and not
   an argument.

[PROPOSED] The allocation order and the spill heuristic are fixed, and every
tie is broken by vreg number. The allocator MUST be deterministic: the same
XIR input yields the same assignment.

[OPEN] C2: whether linear scan is the final algorithm or graph coloring with
coalescing is used. The determinism requirement and the constraint set of
§7.2 do not depend on the choice.

### 7.5 Spilling and reloading

[DECIDED] A spilled vreg gets one stack slot of its class size and alignment.
At every use, a reload is inserted before the instruction; at every def, a
store after it. Reloads are placed outside flag-consuming pairs (§4.7). Spill
slots may be shared between vregs whose live ranges do not overlap.

[DECIDED] Spill code is ordinary XIR (`mov` between a vreg-class temporary and
the slot) and is itself subject to allocation: the reload temporary is a new
vreg with a very short live range. [PROPOSED] If the function spills at all,
the allocator reserves one reload scratch register per class for the whole
function: `r11` for GPR and `xmm5` for XMM. They are not allocated to vregs.

### 7.6 Rematerialization

[DECIDED] A vreg whose only definition is a constant `mov`, a `lea` of a
RIP-relative address, or a `mov` of a pre-colored argument that has not been
clobbered MAY be rematerialized at a use instead of spilled: the defining
instruction is re-emitted at the reload point. Rematerialization MUST NOT
cross a flag-consuming pair and MUST NOT duplicate an instruction with side
effects. [PROPOSED] The allocator rematerializes before spilling when the
defining instruction is marked rematerializable.

### 7.7 Two-address fixup

[PROPOSED] After allocation, a tied operand whose vregs got different
registers is fixed by inserting `mov dst, src` before the instruction (or
after, when the source dies). This pass runs before spill code insertion so
that copies are also allocatable.

### 7.8 Post-allocation verification

[DECIDED] After allocation the verifier checks that no vreg remains, that no
two values live at the same point share a physical register, that every
pre-colored and tied constraint holds, and that spill slots are within the
frame (§14 V6-V8).

### 7.9 Debug information

[DECIDED, `abi.md` §Debug information] The compiler emits DWARF v5 line tables
and type information. Register allocation is the point where a source variable
acquires a location, so:

- every vreg that represents a source local or parameter carries a debug id;
- after allocation the debug pass emits one location per range: a register
  name, a spill-slot address, or a DWARF expression for a rematerialized
  constant;
- a range ends at every redefinition or move of the location; no range may
  span a point where the location is stale;
- values eliminated by coalescing keep the surviving location;
- a value with no location (optimized away) gets no range.

[OPEN] C8: the DWARF section set, the location-list encoding, the handling of
inlined frames and the type descriptor format. No debug-info specification
exists; `abi.md` fixes only the requirement.

## 8. Stack frames

### 8.1 Layout

[DECIDED] The frame of a function on Win64, from low to high address after the
prologue:

| Offset | Content |
| --- | --- |
| `[rsp+0]` | 32 bytes shadow space for the outgoing call |
| `[rsp+32]` | outgoing stack arguments (max over calls) |
| ... | local and aggregate slots, spill slots, XMM save area |
| `[rsp+N]` | saved callee-saved GPRs (pushes, if any) |
| `[rsp+N+8p]` | return address |

The frame size `N` is the allocation made by `sub rsp, N` (before align
padding). Local slots are addressed `[rsp+disp]` or `[rbp-disp]`.

[DECIDED] The outgoing area is allocated even when the function is a leaf only
if the leaf makes a call; a leaf with no calls has no outgoing area and no
shadow space.

### 8.2 Alignment

[DECIDED] Entry: `rsp % 16 == 8`. Before every call: `rsp % 16 == 0`. With `p`
pushed GPRs and a frame allocation `N` (including outgoing area and locals):

```
8 + 8p + N  ==  0 (mod 16)
```

so `N % 16 == 8` when `p` is even and `N % 16 == 0` when `p` is odd. The frame
layout pass rounds `N` up to satisfy this, adding padding at the top of the
local area.

[DECIDED] The outgoing area size is rounded to 16 bytes.

### 8.3 Frame pointer policy

[PROPOSED] The default is no frame pointer: locals and slots are
`rsp`-relative, and `rbp` is an allocatable callee-saved register. A debug
profile (`--debug-frame-pointer`) uses `rbp` as the frame pointer for
debugger and backtrace compatibility; then `rbp` is reserved, the prologue is
`push rbp; mov rbp, rsp; sub rsp, N`, the fixed allocation `N` is a multiple of
16, and only `rbp` is pushed (other callee-saved GPRs are saved with
`mov [rsp+off], reg` and `UWOP_SAVE_NONVOL`) so that `FrameOffset = N/16` is
exact.

[DECIDED] Whatever the policy, `.pdata`/`.xdata` fully describe the prologue;
the frame pointer is never required for unwinding on Win64. Whether the
compiler guarantees a frame pointer for backtraces is `runtime.md` R10 and
remains [OPEN].

### 8.4 Prologue and epilogue

[PROPOSED] Without a frame pointer:

```
push <callee-saved GPRs>     ; fixed order, each UWOP_PUSH_NONVOL
sub  rsp, N                 ; UWOP_ALLOC_SMALL / UWOP_ALLOC_LARGE; the probe replaces this if N >= 4096
movaps [rsp+off], <xmm>      ; each UWOP_SAVE_XMM128
```

[PROPOSED] With a frame pointer (`rbp` is the only GPR pushed):

```
push rbp                    ; UWOP_PUSH_NONVOL rbp
mov  rbp, rsp
sub  rsp, N                 ; N is a multiple of 16; the probe replaces this if N >= 4096
mov  [rsp+off], <gpr>        ; other callee-saved GPRs, each UWOP_SAVE_NONVOL
movaps [rsp+off], <xmm>      ; each UWOP_SAVE_XMM128
```

Epilogue, exact mirror of the chosen form, one per function:

```
movaps <xmm>, [rsp+off]
mov  <gpr>, [rsp+off]        ; only with a frame pointer
add  rsp, N                 ; or: mov rsp, rbp with a frame pointer
pop  <callee-saved GPRs>    ; reverse order
pop  rbp                    ; only with a frame pointer
ret
```

[DECIDED] Without a frame pointer the epilogue is `add rsp, N` followed by
the reverse pops. All `ret.sabre` sites jump to the single epilogue; the
function has exactly one `ret` instruction. This keeps `.pdata` exact and
avoids multiple epilogue descriptions.

[DECIDED] The prologue is a contiguous instruction sequence at the start of
the function; no user code precedes it. The `SizeOfProlog` field covers it
exactly.

### 8.5 Unwind information

[DECIDED, `abi.md`, `runtime.md` §9.1, `target.md` §Unwind] Every function
with a prologue, a stack allocation or nonvolatile saves has a `.pdata`
entry of 12 bytes `{BeginAddress, EndAddress, UnwindInfoAddress}` (RVAs), and a
`.xdata` `UNWIND_INFO`. Entries are 4-byte aligned and sorted by
`BeginAddress`; the linker builds the PE exception directory from them. Leaf
functions without a prologue and without saves may omit the entry.

[DECIDED] `UNWIND_INFO`:

```
byte 0: Version (3 bits) = 1, Flags (5 bits) = 0
byte 1: SizeOfProlog
byte 2: CountOfCodes
byte 3: FrameRegister (4 bits), FrameOffset (4 bits)
then CountOfCodes * 2 bytes of unwind codes, in reverse prologue order
then padding to a multiple of 4
```

[DECIDED] Unwind codes used: `UWOP_PUSH_NONVOL` (0) for each GPR push,
`UWOP_ALLOC_SMALL` (2) with `OpInfo = N/8 - 1` when `8 <= N <= 128`,
`UWOP_ALLOC_LARGE` (1) with `OpInfo = 0` and a following 16-bit `N/8` (or
`OpInfo = 1` with a 32-bit `N`), `UWOP_SET_FPREG` (3) with `OpInfo = 0` when a
frame pointer is established, `UWOP_SAVE_NONVOL` (4) with a following 16-bit
`offset/8` for a GPR saved with `mov`, `UWOP_SAVE_XMM128` (8) with
`OpInfo = offset/16` for each saved XMM register. Codes appear from the last
prologue instruction to the first. The extra 16-bit size word of
`UWOP_ALLOC_LARGE` occupies one more entry of the code array, and
`CountOfCodes` counts it; the array is padded to a multiple of 4 bytes.

[DECIDED] Unwind data describes the prologue only; there are no codes for the
epilogue and the `UWOP_EPILOG` code is not used. The OS unwinder reconstructs
a frame from the prologue codes, and an epilogue is handled because it is one
of the standard forms it recognizes. The backend MUST emit exactly one
epilogue, at the end of the function, in one of the forms of §8.4, with no
other code between an epilogue instruction and the `ret`; all returns jump to
it. A second epilogue is not emitted.

[PROPOSED] A function with no prologue and no calls (a leaf) has no `.pdata`
entry. The entry stub and every function that touches `rsp` do.

### 8.6 Stack probes

[DECIDED, `runtime.md` §9.4] A function whose frame allocation is one page
(4096 bytes) or more MUST touch every page between the current stack pointer
and the new one, in order, before using the frame. The PE loader grows the
stack on a guard-page fault; jumping over the guard page corrupts memory.

[PROPOSED] The probe sequence replaces `sub rsp, N`, with `rax` as scratch,
when `N >= 4096`:

```
mov  rax, N
probe_loop:
  sub  rsp, 4096
  test byte ptr [rsp], 0
  sub  rax, 4096
  cmp  rax, 4096
  jae  probe_loop
sub  rsp, rax
test byte ptr [rsp], 0
```

`test [rsp], 0` is a read that cannot be optimized away. The probe is described
by the same `UWOP_ALLOC_*` code as the allocation it belongs to. The exact
threshold and whether a runtime `__sabre_stack_probe` is called instead are
`runtime.md` R3 and [OPEN] C9.

### 8.7 Limits

[DECIDED] The maximum frame size is bounded by the PE stack reserve
(1 MiB default, `target.md`) and by the displacement encoding: `rsp`-relative
operands use a signed 32-bit displacement, so a frame larger than 2 GiB is E5005.
Stack exhaustion is an OS termination, not a SABRE trap (`runtime.md` §3.1).

## 9. Constants, statics and data

### 9.1 Section assignment

[DECIDED] Per object file:

| Data | Section | Alignment |
| --- | --- | --- |
| machine code, drop glue, stubs | `.text` | 16 |
| `Text`/`Bytes` payloads, float masks, jump tables, vtables, const items | `.rdata` | natural, min 1 |
| writable statics | `.data` | natural |
| unwind info | `.xdata` | 4 |
| function table | `.pdata` | 4 |
| DWARF | `.debug_*` | 1 |

[DECIDED] SIR 0.1 has no mutable module state (`sir.md` §3.1: module-level
`change` is an error), so the backend emits no `.data` for SIR input. `.data`
exists in the object contract for runtime objects and future module
initialization (`sir.md` O18).

### 9.2 Scalars and aggregates

[DECIDED] Integer constants are emitted as their exact two's-complement bytes
of the type's ABI size. Float constants are emitted as their exact IEEE-754 bit
patterns at the type's size and alignment. Aggregate constants are emitted
field by field with ABI padding left as zero [PROPOSED; padding contents are
unobservable, `memory-model.md` §5.3].

[DECIDED] Constants are emitted in first-use order, deduplicated by (type,
bytes) [PROPOSED]. Their labels are local symbols `$LC0`, `$LC1`, ... in that
order.

### 9.3 Text and Bytes

[DECIDED, `abi.md`] `Text` and `Bytes` constants are 16-byte descriptors
`{data pointer, length}` in `.rdata`, 8-byte aligned. The payload bytes are
emitted separately, 1-byte aligned, with no NUL terminator (the language does
not require one; the runtime appends one when calling a C API). The descriptor's
pointer field carries an `ADDR64` relocation to the payload.

[PROPOSED] Identical payloads are interned once per object. The empty text uses
a shared one-byte `.rdata` zero as its data pointer with length 0, so the
pointer is non-null; whether empty `Text` may have a dangling pointer is
`memory-model.md` M8 and remains [OPEN].

### 9.4 Function addresses

[DECIDED] A function value is the address of the function's code, materialized
with `lea %v, [rip + @sym]` (`REL32`) or as an 8-byte pointer in `.rdata`
(`ADDR64`) for tables.

### 9.5 Vtables

[DECIDED, `abi.md` §Contract objects] A contract object is a fat pointer
`{data, table}`. The vtable starts with the concrete type's size, alignment
and release routine, followed by one pointer per contract routine in
declaration order. [PROPOSED] Each header entry is 8 bytes:

```
+0   size      (U64)
+8   alignment (U64)
+16  release   (code pointer)
+24  routine 0
+32  routine 1
...
```

[DECIDED] Vtables live in `.rdata`, 8-byte aligned, with `ADDR64` relocations
for every code pointer. One vtable is emitted per (concrete type, contract)
pair that is used; unused vtables are not emitted.

### 9.6 Jump tables

[PROPOSED] A jump table is an array of 8-byte absolute code addresses in
`.rdata`, 8-byte aligned, each with an `ADDR64` relocation to its target block
(and therefore base relocations when ASLR is enabled, like vtable entries).
Dispatch:

```
sub  %i, min
cmp  %i, count
jae  bb_default
lea  %base, [rip + $LJ0]
jmp  qword ptr [%base + %i*8]
```

A 4-byte-entry variant with `REL32` relocations and per-entry addends is the
size-optimized alternative [OPEN] C6.

### 9.7 Relocations

[DECIDED] Object relocations used:

| Kind | IMAGE_REL_AMD64_* | Use |
| --- | --- | --- |
| 64-bit absolute | `ADDR64` (1) | pointers in `.rdata`: Text data, vtable entries, function pointers |
| 32-bit RVA | `ADDR32NB` (3) | `.pdata` to `.text`/`.xdata`; PE-relative references |
| 32-bit PC-relative | `REL32` (4) | calls, jumps, RIP-relative data references |
| 32-bit PC-relative with trailing bytes | `REL32_1..REL32_5` | a RIP-relative reference followed by 1-5 bytes in the same instruction |
| section index | `SECTION` (10) | DWARF section references |
| section-relative | `SECREL` (11) | DWARF symbol references |

[DECIDED] Relocation offsets are relative to the start of the section and
each relocation names a symbol. A `REL32` displacement is computed as
`S + A - P`, where `S` is the symbol address, `A` the addend stored in the
field and `P` the field's address plus 4 (the x86 RIP-relative convention).
Overflow of a 32-bit displacement is E6002.

## 10. Block layout and branches

[DECIDED] The XIR block order after selection is the SIR layout order
(`sir.md` §3.5: layout order is the dump order). It is deterministic because
SIR is. The layout pass does not reorder blocks in 0.1; an optimization that
wants a different order MUST produce a new SIR or a documented XIR pass, and
the order is part of the golden output.

[DECIDED] Consequence: a branch whose taken target is the next block emits
only the `jcc` (fallthrough); a branch whose fallthrough target is not next
emits `jcc taken; jmp fallthrough`. `goto` to the next block emits nothing.

[PROPOSED] A later layout optimization may order blocks by reverse postorder
and place cold blocks (`trap`, `unreachable`, blocks ending in a noreturn
call) last. It MUST be a deterministic function of the CFG and MUST NOT depend
on hash iteration or profile data outside the build inputs.

[DECIDED] Branch relaxation: after layout the encoder computes displacements
through the SABRE assembler interface (§11.3). Short (`rel8`) forms are used
when they fit, near (`rel32`) otherwise. The algorithm starts with all branches
short, computes addresses, widens every branch whose displacement does not fit,
and repeats until no branch changes. Widening only increases distances, so the
loop converges. The result is deterministic for a fixed block order.

[DECIDED] `switch` lowering:

- fewer than 4 arms: a compare-and-branch chain in arm order;
- 4 or more arms whose values span a range at most twice the arm count: a
  jump table (§9.6) after a range check;
- otherwise: a compare chain.

The threshold is a fixed rule, not a heuristic with hidden state.

[DECIDED] `jmp` to a block in another function does not exist in XIR; calls
are calls.

## 11. Intrinsics and inline assembly

### 11.1 Intrinsics

[DECIDED] Intrinsics are SIR operations selected from the compiler registry
(`sir.md` §5.3). XIR has no intrinsic opcode: each intrinsic is fully expanded
by instruction selection into XIR instructions (§5.14). A later phase cannot
see the intrinsic's identity, so anything that depends on it (volatile
ordering, atomic ordering) must be encoded in the selected instructions or in
their markers.

[PROPOSED] Volatile and atomic accesses carry an XIR instruction attribute
printed as a suffix (`mov.volatile`, `xchg.acq_rel`). Attributes are part of
the opcode spelling and versioned with `xir 0.1`.

### 11.2 Inline assembly

[DECIDED, `sir.md` §5.4] SABRE 0.1 has no inline assembly construct, so there
is no inline asm in SIR and none in XIR. If the language gains one (`sir.md`
O12), it enters SIR as an opaque intrinsic with template, operands, clobbers and
an unsafe requirement; the backend would then hand the template to the SABRE
assembler, map operands to XIR vregs with their constraints, and mark clobbered
registers. Nothing of that is specified today ([OPEN] C10).

### 11.3 The SABRE assembler interface

[DECIDED] The instruction encoder consumes the assembler interface defined in
`assembler/src/`:

- `modrm.sabre`: register numbers (`RAX=0` ... `R15=15`), `regLow`, `regHigh`,
  REX construction (`rexWFor`, `rexW`), ModRM/SIB construction (`modrm`,
  `modrmReg`, `sib`, `sibNoIndex`), displacement-size selection (`fitsI8`,
  `memMod`, `dispSize`, `memHasSib`) and little-endian byte extraction
  (`byteAt`);
- `encoder.sabre`: opcode tables and encoders for `mov`, ALU register forms,
  `test`, `jmp`, `jcc`, `call`, `ret`, `push`, `pop` and `nop`.

[PROPOSED] The encoder is the only component that turns XIR instructions into
bytes. Every XIR opcode maps to one assembler entry point; an opcode with no
mapping is E5001. The current interface has no memory-operand encoder and no
SSE encoders, so it must grow before the backend can encode real functions;
`encoder.sabre`'s header records the same limit.

## 12. Object emission contract

### 12.1 COFF object

[DECIDED, `targets/windows-x64/target.md`] The target object format is COFF
(AMD64). The writer emits one COFF object per codegen unit with:

- `Machine = 0x8664`, `TimeDateStamp = 0`, no optional header;
- a section table containing the sections of §12.2 and their COMDAT chunks;
- a symbol table with the symbols of §12.3;
- a string table for names longer than 8 bytes;
- per-section relocation records (§12.4).

[DECIDED] Section names longer than 8 characters are stored as `/nnn`
references into the string table, as COFF requires (`abi.md` does not state
it; it is a format rule).

### 12.2 Sections

[DECIDED] Section order is fixed: `.text`, `.rdata`, `.data`, `.pdata`,
`.xdata`, then `.debug_*` sorted by name. Characteristics:

| Section | Characteristics | Value | Alignment |
| --- | --- | --- | --- |
| `.text` | code, execute, read | `0x60000020` | 16 |
| `.rdata` | initialized data, read | `0x40000040` | 8 |
| `.data` | initialized data, read, write | `0xC0000040` | 8 |
| `.pdata` | initialized data, read | `0x40300040` | 4 |
| `.xdata` | initialized data, read | `0x40300040` | 4 |
| `.debug_*` | initialized data, read, discardable | `0x42100040` | 1 |

[DECIDED] `.idata` is not an object section: it is produced by the linker from
the import references of the objects (`abi.md` §Executable images).

### 12.3 Symbols

[DECIDED] Symbol kinds:

| Kind | Storage class | Use |
| --- | --- | --- |
| section symbol | `STATIC` (3), one aux record | every section |
| external definition | `EXTERNAL` (2) | mangled SABRE functions and const items with external linkage |
| external reference | `EXTERNAL` (2), undefined | foreign functions, runtime symbols, symbols defined elsewhere |
| local definition | `STATIC` (3) | constants, jump tables, drop glue unless COMDAT, compiler labels |
| COMDAT key | `EXTERNAL` (2) + aux record | first symbol of each COMDAT chunk |
| file symbol | `FILE` (103) | optional; omitted for determinism |

[DECIDED] Names use the SABRE mangling of `abi.md`; foreign symbols are not
mangled. Compiler-generated symbol naming is [OPEN] C5.

[DECIDED] Symbol order is deterministic: section symbols in section order,
then COMDAT keys, then defined symbols in SIR item order, then undefined
symbols in first-use order. The string table is filled in the same order.

### 12.4 Relocations

[DECIDED] Each section's relocations are sorted by `VirtualAddress`. Relocation
records are 10 bytes: `{VirtualAddress, SymbolTableIndex, Type}`. The kinds
are those of §9.7. A relocation against an undefined symbol is legal in an
object and resolved by the linker; a relocation against an undefined symbol
that the linker cannot resolve is E6001.

### 12.5 COMDAT

[DECIDED] Monomorphized function instantiations, and the vtables and drop glue
that belong to them, are emitted as COMDAT sections with
`IMAGE_COMDAT_SELECT_ANY`: the linker keeps one copy of each key and discards
the rest. The COMDAT key is the mangled symbol (§12.3), which already contains
the instantiation hash, so two different instantiations never collide.

[PROPOSED] `.pdata` and `.xdata` chunks that describe a COMDAT function are
themselves COMDAT sections with `IMAGE_COMDAT_SELECT_ASSOCIATIVE`, associated
with the function's COMDAT symbol, so a discarded function leaves no unwind
entry behind.

[DECIDED] A COMDAT conflict (same key, different contents) is not an error at
object level; the linker keeps one copy. The object writer MUST NOT emit two
COMDAT sections with the same key in one object (E6004 [PROPOSED]).

### 12.6 PE image boundary

[DECIDED, `abi.md`, `target.md`] The linker produces the PE32+ image: sections
`.text`, `.rdata`, `.data`, `.pdata`, `.xdata`, `.idata`; entry point
`__sabre_start`; subsystem 3; image base `0x140000000` by default; stack reserve
`0x100000`, commit `0x1000`; imports through the IAT; base relocations when
ASLR is enabled. The object writer's obligations end at correct section,
symbol and relocation records; it does not write the PE header.

## 13. Determinism

[DECIDED] Code generation is deterministic: the same lowered SIR, the same
target, the same build profile and the same codegen options produce the same
XIR dump, the same instruction bytes, the same relocation records and the same
object file bytes. This restates `compiler/README.md`.

Rules an implementation MUST follow:

1. Every pass iterates over ordered sequences (SIR item order, block order,
   vreg number, slot number, section order, symbol order), never over the
   iteration order of a hash map or set.
2. Names are interned in first-encounter order.
3. Relocations are sorted by section and offset; symbols by the order of
   §12.3.
4. No timestamp, no random seed, no absolute path, no host user name, no file
   metadata is embedded in the object. COFF `TimeDateStamp` is 0. The PE
   timestamp is the linker's business; `abi.md` does not fix it, and a
   reproducible build uses 0 or `SOURCE_DATE_EPOCH` [PROPOSED].
5. Floating-point values are never formatted through decimal or through
   host-dependent code; constants are bit patterns.
6. Size and alignment computations use the target data layout, not the host's.
7. Hash-based deduplication uses a fixed, documented hash and resolves
   collisions by full comparison; collision order never affects output.
8. Register allocation and branch relaxation use the fixed orders of §7.4
   and §10, with all ties broken by number.

[DECIDED] The XIR dump is part of the deterministic output: `selected`, `abi`,
`allocated` and `final` dumps are byte-identical for identical inputs.

## 14. Verification

[DECIDED] The codegen validator runs at every XIR phase boundary (§4.9) and on
the object tables before writing. A failure is a family 5 diagnostic
(`diagnostics.md`), and the compiler MUST NOT emit object code from invalid
XIR (mirrors `sir.md` §9.3). `structured` SHOULD carry the violated check id,
the function symbol and the block label.

Checks:

| Id | Check |
| --- | --- |
| V1 | `bb0` is the entry, has no predecessors, every block ends in exactly one terminator, every branch target is defined |
| V2 | Each vreg is defined once and dominates every use; block arguments are defined at entry (phases `selected`, `abi`) |
| V3 | Every vreg has one class; every operand's class and width match the instruction form |
| V4 | Every flag consumer (`jcc`, `setcc`, `jo`, `jno`) directly follows a flag producer in the same block; no instruction between them |
| V5 | Tied operands and pre-colored operands are declared and satisfied |
| V6 | In `allocated` and `final`: no vreg remains; every operand is a physical register, a stack slot, a memory operand, an immediate or a symbol |
| V7 | In `allocated` and `final`: no two values live at the same point share a physical register; no value uses a reserved register |
| V8 | Stack slots do not overlap, are within the frame, and respect their alignment |
| V9 | At every call site: `rsp` is 16-byte aligned, 32 bytes of shadow space and the outgoing argument area are allocated, and argument words/registers match the ABI classification |
| V10 | In `final`: all pseudo-instructions are expanded, every instruction has an encoder mapping, every stack operand has a concrete offset |
| V11 | Every non-leaf function has a `.pdata` entry and `.xdata` whose prologue size and codes match the emitted prologue; `.pdata` entries are sorted and in range |
| V12 | Every relocation names a defined or external symbol; `REL32` addends are in range; COMDAT keys are unique per object |
| V13 | The dump is canonical: deterministic order, no addresses in place of symbols, no timestamps or absolute paths (`sir.md` L3) |

[DECIDED] The validator is not a substitute for SIR validation: it assumes its
input is valid lowered SIR and checks only the properties that code generation
can break.

## 15. Diagnostics

Identifiers follow `diagnostics.md`: family 5 for IR, optimization and code
generation; family 6 for object file and linker. Numbers not yet registered are
placeholders and MUST NOT be relied on.

Existing (registered or used as examples in `diagnostics.md`/`runtime.md`):

| Id | Name | Trigger |
| --- | --- | --- |
| E5001 | unsupported instruction | the encoder cannot encode a selected XIR instruction |
| E6001 | unresolved symbol | a relocation's symbol is not defined at link time |

Proposed by this document (unregistered):

| Id | Name | Trigger |
| --- | --- | --- |
| E5002 | unsupported-sir-operation | no selection rule for a SIR operation, or an illegalized type reaches codegen (should be a compiler defect) |
| E5003 | invalid-xir | an XIR verifier check (V1-V13) fails |
| E5004 | register-allocation-failed | the allocator cannot produce a valid assignment (should be a compiler defect) |
| E5005 | frame-too-large | the frame exceeds the displacement or stack-reserve limit |
| E5006 | abi-lowering-unsupported | an argument or return shape cannot be classified |
| E5007 | unwind-info-invalid | prologue and unwind codes disagree |
| E5008 | inline-asm-invalid | only if `sir.md` O12 is adopted |
| E6002 | relocation-overflow | a `REL32`/`ADDR32NB` displacement does not fit |
| E6003 | duplicate-symbol | two definitions of one symbol in an object |
| E6004 | comdat-conflict | two COMDAT chunks with one key in an object |

Existing proposals that apply: E6005 `runtime-abi-mismatch`, E6006
`runtime-feature-unavailable` (`runtime.md` §10.1).

## 16. Implementation state

### 16.1 stage0 today

[DECIDED] The stage0 seed is the only SABRE implementation: a 49664-byte
(0xC200) hand-encoded PE32+ executable for Windows x64 that parses and
interprets a SABRE Core subset (`STATUS.md`, `bootstrap/stage0/README.md`).
`bootstrap/stage0/seed.hex` is its source of truth; bytes are written directly,
there is no assembler step and no compiler that produces them. Every
instruction was written by hand with an address and mnemonic comment.

It is an interpreter, not a code generator: the body of a `unit` declaration
executes while it is parsed, `routine main` is not called automatically, all
values are 64-bit integers, and there is no SIR, no XIR, no register allocator
and no object writer. The seed contains one hand-built PE image; it does not
link objects. It has no `.pdata`, no relocations and a fixed image base
(`runtime.md` §11.1).

Recorded results: 475/475 stage0 tests, 129/129 spec cases and 18/18
end-to-end programs (`tests/` suite runs, 2026-12-21).

### 16.2 Existing pieces

| Piece | State |
| --- | --- |
| `assembler/src/*.sabre` (`modrm`, `encoder`, `encoder_extra`, `encoder_more`, `memory`, `memory_alu`) | Source exists; no module build path (stage0 cannot link modules). Memory-operand encoders exist; no SSE encoders. Hand-computed encoding probes run as unit tests |
| `linker/src/emit.sabre` | Emits a 1536-byte PE32+ executable from SABRE; covered by `tests/linker/run_emit_test.ps1` (36 checks) |
| `linker/src/*.sabre` (`pe`, `imports`, `layout`, `image`, `image_header`, `header_check`, `layout_check`, ...) | PE32+ layout arithmetic and header-field helpers only, parse-checked; no object writer or general linking |
| `targets/windows-x64/target.md`, `target.sabre` | Target facts; `target.sabre` runs on the seed |
| `specification/sir.md` | SIR specified; no SIR producer or consumer |
| This document | XIR and the x64 backend specified |

### 16.3 Specified only

Everything in this document other than the facts of §16.1-16.2:

- XIR and its dump and phases;
- instruction selection and legalization;
- calling-convention lowering;
- register allocation;
- stack frames, prologue/epilogue, unwind records and stack probes;
- constant, vtable and jump-table emission;
- block layout and branch relaxation;
- the object writer and COMDAT emission;
- the codegen validator and the E5xxx diagnostics;
- DWARF emission (only its requirement exists, `abi.md`).

`STATUS.md` records the IR and optimizer as NOT STARTED and the object
writer/linker as IN DEVELOPMENT (the 1536-byte emitter); the native compiler is
IN DEVELOPMENT for its front end only. Milestone E (native x86-64 backend) is
NOT STARTED. No code in this document has been executed.

## 17. Open questions

- **C1. Machine IR scope.** Whether XIR is shared with other targets or each
  target has its own machine IR, whether it is ever serialized or cached
  (`sir.md` O11, O17), and whether the name XIR is kept.
- **C2. Register allocator.** Linear scan versus graph coloring, the final
  spill heuristic, and whether copy coalescing is a separate pass.
- **C3. Block layout.** Whether a layout optimization is added, what heuristic
  it uses, and whether profile data is allowed to influence it.
- **C4. Frame pointer.** Whether a frame pointer is guaranteed for backtraces
  (`runtime.md` R10); this document proposes an optional debug-profile frame
  pointer.
- **C5. Compiler-generated symbol names.** The scheme for drop glue, vtables,
  jump tables and local labels, and whether the `__sabre_` prefix is reserved
  for them as well as for the runtime boundary.
- **C6. Jump tables.** Relative 4-byte entries versus absolute 8-byte entries,
  and the exact density threshold.
- **C7. COMDAT for unwind data.** Associative COMDAT chunks for `.pdata`
  and `.xdata` versus another deduplication scheme.
- **C8. Debug information.** The DWARF v5 sections, line-table and
  location-list encoding, type descriptors, inlined frames, and how vreg
  locations are tracked through allocation. No debug-info specification
  exists.
- **C9. Stack probing.** The exact threshold and whether the probe is an inline
  loop or a runtime call (`runtime.md` R3).
- **C10. Inline assembly.** Whether it is added (`sir.md` O12) and how its
  template, operands and clobbers map onto XIR and the SABRE assembler.
- **C11. Trap and runtime helpers.** The trap-reporting symbol, 128-bit
  division helpers, and any other runtime routine the backend calls; the
  runtime ABI is [PROPOSED] and the symbol list is versioned in
  `runtime/README.md` when the runtime is implemented.
- **C12. `Text`/`Bytes` drop.** Whether these types have drop glue
  (`sir.md` O1, `memory-model.md` M5); the backend emits a drop call only if
  SIR says the type needs one.
- **C13. Borrow representation.** Whether borrows are addresses in codegen
  (`sir.md` O9, `memory-model.md` M16).
- **C14. XIR as a public artifact.** Whether the CLI exposes an XIR dump
  (`tooling.md` owns `sabrec ir`) and whether `--emit` gains a codegen form.
- **C15. 16-byte return registers.** Whether `rax:rdx` is the final rule for
  16-byte returns from SABRE-internal calls.
- **C16. Local promotion.** Whether SIR locals are promoted to vregs before or
  during instruction selection, and how stack-slot reuse interacts with
  `sir.md` O16.
- **C17. `F16` lowering.** `F16` is a language type but has no x64 baseline
  arithmetic. Whether it is rejected (E5002), computed in `F32` with a
  documented double-rounding risk, or implemented in software.

Existing questions this document depends on: `sir.md` O1 (Text drop), O8
(match payload binding), O9 (region erasure), O11 (machine IR), O12 (inline
assembly), O13 (intrinsic registry), O14 (check lowering and index type), O16
(storage liveness), O17 (SIR as cache); `memory-model.md` M5, M8, M16;
`runtime.md` R3, R10; `ffi.md` §11 (foreign memory and callbacks).

## 18. Versioning

[DECIDED] `xir 0.1` is independent of the language version and the diagnostic
schema version. A change to the XIR dump grammar, a normative layout rule or
the meaning of an opcode bumps it; readers MUST reject a major version they do
not know. Verifier checks V1-V13 are normative. The sections marked [PROPOSED]
are excluded from the compatibility rule until they are made normative.
