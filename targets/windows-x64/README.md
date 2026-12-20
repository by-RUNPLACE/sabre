# windows-x64

Target directory for `x86_64-windows`: Windows x64, PE32+ console images.

| File | Role |
| --- | --- |
| `target.md` | Normative target facts: triple, layout, image, ABI, unwind. |
| `target.sabre` | The same constants as SABRE routines, restricted to the stage0 subset. |

## Verification

`target.sabre` parses and runs with the stage0 seed:

```
.\bootstrap\stage0\seed.exe targets\windows-x64\target.sabre
echo $LASTEXITCODE   # 0
```

Recorded 2026-12-20: exit code 0. `main` returns 0 only when the integer
mirror agrees with `target.md`; a mismatch returns a non-zero sum.

## Consumers

No driver, assembler or linker exists yet (`STATUS.md`); this is the intended
consumption contract.

- Driver: resolves `--target x86_64-windows` to this directory, selects the
  PE32+ backend, the `.exe` output suffix and the target defaults, and passes
  the description to the compiler, assembler and linker.
- Compiler: reads pointer width, data layout, aggregate rules and the calling
  convention from `target.md` when lowering and laying out types.
- Assembler: emits AMD64 COFF objects with the target's section flags and
  alignment, symbol naming and `IMAGE_REL_AMD64_*` relocations (`REL32`,
  `ADDR64`, `ADDR32NB`).
- Linker: lays out PE32+ with section alignment `0x1000`, file alignment
  `0x200`, image base `0x140000000`, subsystem 3, stack reserve/commit
  `0x100000`/`0x1000`, entry `__sabre_start`, IAT imports, `.pdata`/`.xdata`
  and base relocations when ASLR is enabled.

`target.sabre` exists for bootstrap stages that can parse SABRE but not
Markdown. It does not replace `target.md`.
