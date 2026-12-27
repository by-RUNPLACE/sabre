# SABRE bootstrap

SABRE is built without using any pre-existing programming language as its
foundation, including assembly. The bootstrap starts from hand-encoded
x86-64 machine code and grows into SABRE itself.

Current state: **stage0 seed works**. It is a hand-encoded PE32+ executable
that parses and evaluates a growing subset of SABRE: integer and Text/Char
values, bindings with block scoping, assignment, control flow (`repeat`,
`select` with literal, binding, array and variant patterns), routines and
recursion, records, variants with payload fields, `defer`, `unsafe`, arrays
with bounds checks, file I/O and comments. The SABRE Core interpreter is
still growing. Its `--native` mode compiles an I32 subset, producing Windows
x64/ARM64 PE and Linux x64/AArch64 ELF. See the
[native bootstrap command and limits](stage0/README.md#native-compilation).
Producing a compiler that can build itself remains a separate milestone.

## Audit (2026-12-19)

The repository was cloned empty. No file in it is written in a prohibited
language. The only bootstrap implementation is `stage0/seed.hex`, a documented
hex listing of machine-code bytes. `stage0/inject.ps1` copies those bytes to
`seed.exe`; it contains no program logic of its own.

| Item | Language | Role | Classification |
| --- | --- | --- | --- |
| `bootstrap/stage0/seed.hex` | x86-64 machine code | bootstrap seed | SABRE-owned |
| `bootstrap/stage0/inject.ps1` | PowerShell | writes hex bytes to a file | OS file-writing mechanism, not part of SABRE |
| Windows NT loader | OS | loads and starts the PE | platform |
| Git | VCS | version control | development tool |
| GNU objdump | binary utility | disassembly checks during development | optional inspection only; never used to produce code |

No assembler, linker, compiler, interpreter or virtual machine is used to
produce the bootstrap. `as`, `ld`, `gcc` and `zig` on the development machine
are not part of the build and must not be invoked by it.

The Windows PE headers, import table and machine instructions in `seed.hex`
were written by hand. Section layout and byte offsets are documented in
`stage0/README.md`.

## Chain of trust

| Stage | Written in | Executed by | Output |
| --- | --- | --- | --- |
| 0 | hand-encoded machine code | Windows loader | runs a SABRE Core subset |
| 1 | SABRE Core | stage0 | larger SABRE compiler |
| 2 | SABRE | stage1 | native PE32+ executables |
| 3 | SABRE | stage2 | itself, reproducible |

Each stage must be able to build the next. A stage is only accepted when its
output runs and its test programs pass.

## Rules for growing stage0

1. `seed.hex` is the source of truth. `seed.exe` is generated and ignored by
   git. Never patch the executable.
2. Every added instruction is documented with its file offset, bytes,
   mnemonic and purpose in `stage0/README.md`.
3. Every feature added to the stage0 interpreter must be a real subset of the
   language described in `specification/`, not a private dialect.
4. No feature is added without a test program and a recorded result.
5. When a machine-code routine becomes too large, it is split into documented
   subroutines with a stack contract, not left as a tangle of jumps.

## SABRE Core

SABRE Core is the smallest subset of SABRE that can express the next compiler.
It is defined by inclusion in `specification/`, never by divergence. The first
milestone is:

```
unit main() -> I32 {
    give 40 + 2;
}
```

Stage0 must parse that source and exit with 42 before it gets any other
feature. After that, the subset grows in this order: integer expressions,
bindings and assignment, `repeat`/`until`, routines and calls, `Text` and
console output, records and variants, contracts and generics.

## Development loop

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
bootstrap/stage0/seed.exe
echo $LASTEXITCODE
```

## External dependencies

The final goal is a toolchain that runs without any external compiler or
assembler. The Windows operating system is not replaceable by this project and
is not counted as an implementation language. PowerShell is used only because
some mechanism must write the first bytes to disk; the byte stream, not the
script, is the implementation.
