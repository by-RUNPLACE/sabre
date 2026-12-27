# linux-x64

Target directory for `x86_64-linux`: Linux x86-64, ELF64 objects and images.

| File | Role |
| --- | --- |
| `target.md` | Normative target facts: triple, layout, image, ABI, relocations, unwind. |
| `target.sabre` | The same constants as SABRE routines, restricted to the stage0 subset. |

## Verification

`target.sabre` parses and runs with the stage0 seed:

```
.\bootstrap\stage0\seed.exe targets\linux-x64\target.sabre
echo $LASTEXITCODE   # 0
```

Recorded 2026-12-21: exit code 0. `main` returns 0 only when the integer
mirror agrees with `target.md`; a mismatch returns a non-zero sum.

## Consumers

`linker/src/elf_image.sabre` writes a static ELF image from machine code.
The contract below covers the intended compiler and linker integration
(`STATUS.md`).

- Driver: resolves `--target x86_64-linux` to this directory, selects the ELF64
  backend, the extensionless output, and the target defaults, and passes the
  description to the compiler, assembler and linker.
- Compiler: reads pointer width, data layout, aggregate rules and the calling
  convention from `target.md` when lowering and laying out types.
- Assembler: emits ELF64 `ET_REL` objects with the target's section flags and
  `sh_addralign`, `STB_GLOBAL`/`STT_FUNC` symbols, and `R_X86_64_*` `RELA`
  entries.
- Linker: lays out `PT_LOAD` segments with `p_offset` congruent to `p_vaddr`
  modulo `0x1000`, entry `_start`, static linking by default, optional dynamic
  linking, `.eh_frame`, and `R_X86_64_RELATIVE` base relocations for PIE.

`linker/src/elf.sabre` holds the ELF64 layout constants and
`linker/src/elf_check.sabre` their stage0 self-check.
`target.sabre` exists for bootstrap stages that can parse SABRE but not
Markdown. It does not replace `target.md`.
