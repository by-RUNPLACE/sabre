# SABRE assembler

`src/text.sabre` translates assembly source into records. `src/driver.sabre`
lays out and resolves the records before encoding x86-64 and AArch64
machine instructions. The driver reuses `src/aarch64.sabre` and the
register-based x64 routines in `src/memory.sabre`. `src/main.sabre`
reads a text file and writes the exact
byte extent of the assembled program.

The stage0 bundler concatenates the SABRE modules in declaration
order. The seed executes the assembler, and the SABRE ELF writer can wrap
its raw output in an executable. See the [linker guide](../linker/README.md)
for Windows PE32+ output from the same assembler.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/bundle_assembler.ps1 -Output sabre-asm.sabre
bootstrap/stage0/seed.exe sabre-asm.sabre x86_64 examples/assembler/exit42-x64.sasm entry.bin
bootstrap/stage0/seed.exe linker/src/elf_image.sabre x86_64-linux entry.bin example.elf
```

For AArch64, use `aarch64`, `examples/assembler/exit42-arm64.sasm`, and
`aarch64-linux`. Both examples pass 42 to the Linux exit syscall.

This command accepts up to 8192 source bytes, 128 instruction or label
records and up to 128 distinct names. Raw output can reach 1280 bytes on
x64 or 512 bytes on AArch64. Image writers apply their own limits.
The supported instruction forms are in
[the assembler specification](../specification/assembler.md).

`tests/assembler/run_asm_tests.ps1` checks the machine code and ELF images,
including forward and backward references, signed immediates and rejection
of malformed input. CI also runs the ELF examples under the two Linux loaders,
including register-based stack accesses and ARM64 conditional control flow.
`examples/assembler/arithmetic-x64.sasm` and `arithmetic-arm64.sasm` exercise
32-bit and 64-bit register arithmetic, variable shifts and rotation.
`examples/assembler/wide-arm64.sasm` checks move-wide constants, signed and
unsigned widening multiplication and 32-bit destination zero extension.
The two `call-frame` examples use register stack operations and pair
loads and stores to preserve state across nested calls.
The two `memory-width` examples verify that stores and loads use the selected
width and preserve adjacent values.
`examples/assembler/spill-xmm-x64.sasm` checks that `movq` preserves the full
64-bit value across general-purpose registers, XMM registers and stack memory.
