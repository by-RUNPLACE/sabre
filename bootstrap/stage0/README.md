# stage0

Hand-encoded machine code. No assembler is involved.

`seed.hex` is the source. `inject.ps1` turns it into `seed.exe`; the executable
is a build artifact and is ignored by git.

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
bootstrap/stage0/seed.exe
```

Verified on Windows 10/11 x64: prints `SABRE` and exits with code 0.

## File layout

| File offset | Size | Content |
| --- | --- | --- |
| 0x0000 | 0x40 | DOS header, `e_lfanew = 0x40` |
| 0x0040 | 0x18 | PE signature and COFF header |
| 0x0058 | 0xF0 | PE32+ optional header, 16 data directories |
| 0x0148 | 0x50 | two section headers (`.text`, `.idata`) |
| 0x0198 | 0x68 | zero padding to `SizeOfHeaders = 0x200` |
| 0x0200 | 0x1000 | `.text`, RVA 0x1000 |
| 0x1200 | 0x1000 | `.idata`, RVA 0x2000 |

Image base is `0x140000000`, so `.text` is loaded at `0x140001000` and
`.idata` at `0x140002000`. Section alignment is 0x1000, file alignment 0x200.
`SizeOfImage` is 0x3000. ASLR is disabled; the image has no base relocations.

## Imports

`.idata` imports three functions from `KERNEL32.dll`:

| IAT RVA | Function | Used for |
| --- | --- | --- |
| 0x2048 | `GetStdHandle` | standard output handle |
| 0x2050 | `WriteFile` | console output |
| 0x2058 | `ExitProcess` | process exit code |

Import descriptor at RVA 0x2000: ILT 0x2028, DLL name 0x2068, IAT 0x2048.
Hint/name entries: `GetStdHandle` at 0x2076, `WriteFile` at 0x2086,
`ExitProcess` at 0x2092. The data directory for imports points at
0x2000/0x28; the IAT directory at 0x2048/0x18.

## Machine code

Entry point is RVA 0x1000. Windows x64 ABI. `rsp` is aligned to 16 before
each call, and 32 bytes of shadow space are reserved.

| RVA | Bytes | Instruction | Purpose |
| --- | --- | --- | --- |
| 0x1000 | `48 83 E4 F0` | `and rsp, -16` | align the stack |
| 0x1004 | `48 83 EC 50` | `sub rsp, 0x50` | shadow space, 5th argument slot, locals |
| 0x1008 | `B9 F5 FF FF FF` | `mov ecx, -11` | `STD_OUTPUT_HANDLE` |
| 0x100D | `FF 15 35 10 00 00` | `call [rip+0x1035]` | `GetStdHandle` (IAT 0x2048) |
| 0x1013 | `48 89 C3` | `mov rbx, rax` | keep the handle |
| 0x1016 | `48 89 D9` | `mov rcx, rbx` | arg 1: handle |
| 0x1019 | `48 8D 15 22 00 00 00` | `lea rdx, [rip+0x22]` | arg 2: message at 0x1042 |
| 0x1020 | `41 B8 06 00 00 00` | `mov r8d, 6` | arg 3: length |
| 0x1026 | `4C 8D 4C 24 28` | `lea r9, [rsp+0x28]` | arg 4: bytes-written slot |
| 0x102B | `48 C7 44 24 20 00 00 00 00` | `mov qword [rsp+0x20], 0` | arg 5: no overlapped |
| 0x1034 | `FF 15 16 10 00 00` | `call [rip+0x1016]` | `WriteFile` (IAT 0x2050) |
| 0x103A | `31 C9` | `xor ecx, ecx` | exit code 0 |
| 0x103C | `FF 15 16 10 00 00` | `call [rip+0x1016]` | `ExitProcess` (IAT 0x2058) |
| 0x1042 | `53 41 42 52 45 0A` | data | `SABRE\n` |

Code ends at RVA 0x1048. The rest of `.text` is zero.

## Extending the seed

- Add instructions after the existing code, keep the 16-byte stack alignment,
  and reserve shadow space for every Windows call.
- Update the `.text` virtual size in the section header when the last used
  byte moves; the raw size is already 0x1000.
- New import names go in `.idata`; the IAT slots are 8-byte RVAs. Keep the
  hint/name strings two-byte aligned and update the IAT, ILT and descriptor
  together.
- Record every instruction in the table above in the same commit.

The target is a SABRE Core interpreter. The first source it must accept is
`unit main() -> I32 { give 40 + 2; }`, evaluated to exit code 42.
