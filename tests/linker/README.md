# tests/linker

`run_emit_test.ps1` is the regression test for `linker/src/emit.sabre`.

It runs the emitter with the stage0 seed in a scratch working directory and
checks 36 facts:

- emitter parse/run exit 0 with no diagnostics; `emit.tmp` and
  `sabre_min.exe` are 1536 bytes; the carrier is 1536 `A` bytes;
- SHA-256 of `sabre_min.exe` equals
  `939BB7CADB1A36BCB838ECB2F778BC30E27447443649AF21F85CF4853A546160`;
- DOS/PE/optional header fields and the import, exception, relocation and IAT
  data directory entries;
- stored checksum 0x7730 and an independent recomputation over the file with
  the checksum field treated as zero;
- exact bytes of the `RUNTIME_FUNCTION`, `UNWIND_INFO`, base relocation block
  and the relocated message pointer slot;
- running `sabre_min.exe`: stdout `SABRE OK\n`, stderr empty, exit 42.

Recorded run (2026-12-20): `36 passed, 0 failed`, exit 0.

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_emit_test.ps1
```

Options: `-ScratchDir <dir>` uses that working directory instead of a fresh
temp directory; `-KeepScratch` keeps it. The emitter source path is passed
quoted as argv[1], so a repository path containing spaces works.

`run_elf_tests.ps1` feeds records to the SABRE x64 assembler and uses the
SABRE AArch64 encoders. Both results are written with `elf_image.sabre`.
The harness compares machine code, checks program headers and tests the
4096-byte raw entry limit. It rejects an AArch64 entry with a partial
instruction and verifies that oversized input preserves the existing ELF.
With `-ExecutionDirectory` it exports large images for Linux x64 and ARM64
runners. Each image branches beyond the previous capacity before exiting.

`run_pe_image_tests.ps1` uses the textual SABRE assembler and the SABRE
PE linker. It checks both machine types, entry bytes, section permissions,
ASLR flags, the base relocation and the checksum. It verifies that invalid
input preserves an existing destination, checks entries through 4088 bytes,
and executes the x64 results. The optional Windows ARM64 export adds the ARM64 samples to the
workflow's execution manifest.

`run_wasm_tests.ps1` invokes the SABRE module builder, then compares the
files against byte fixtures with one-byte and multibyte section lengths.
