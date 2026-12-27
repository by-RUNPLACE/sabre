# tests

Every test executes a real artifact and asserts real behavior.

| Directory | Purpose |
| --- | --- |
| `stage0/` | bootstrap seed tests: patch a copy of `seed.exe` with a program, run it, assert the exit code |
| `native/` | compiles SABRE to native Windows PE and Linux ELF. Runs PE programs, checks ELF headers and instructions, and tests calls, arguments and definite initialization. |
| `spec/` | manifest-driven specification conformance suite (`run_spec_tests.ps1`) |
| `unit/` | standard library unit tests: each program embeds one `stdlib/core` routine verbatim and exits with its failed-check count |
| `e2e/` | whole SABRE programs run directly by the stage0 seed |
| `compile_fail/` | programs that must be rejected with the exact diagnostic |
| `fuzz/` | random-input harness for the stage0 parser/interpreter with crash saving and minimization |
| `assembler/` | textual assembly, exact instruction bytes, diagnostics and ELF output through the SABRE linker |
| `linker/` | PE execution, ELF64 assembly and image checks, Mach-O symbol and relocation checks, and WebAssembly module byte checks |
| `parse/` | Stage0 source-unit acceptance plus token-stream regressions using `compiler/src/parser.sabre` itself |
| `runtime/`, `packages/`, `tools/` | Stage0 programs checking runtime, package and tool helper behavior |

All suites run against the generated seed at `bootstrap/stage0/seed.exe`.
Generate it once with:

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
```

Commands (from the repository root):

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/stage0/run_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/native/run_native_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/spec/run_spec_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/e2e/run_e2e_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/unit/run_unit_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/compile_fail/run_compile_fail_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1 -Seed 1 -Iterations 100
powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_emit_test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_pe_image_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/parse/run_frontend_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/parse/run_entry_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/assembler/run_asm_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_elf_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_elf_object_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_macho_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_macho_entry_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_wasm_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/parse/run_parse_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/runtime/run_runtime_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/packages/run_packages_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/tools/run_tools_tests.ps1
```

The stage0 harness copies `seed.exe`, replaces the built-in source string, runs
the copy, and checks the exit code. It never edits `seed.hex` or the seed in
place. It also uses separate source files to exercise disk input limits
and source encodings.

The native harness accepts `-ElfOutputDirectory <new-directory>` and
`-WindowsArmOutputDirectory <new-directory>` to cross-compile the runnable
cases. Each target directory holds executable images and a tab-separated
manifest of filenames and expected exit codes. The bootstrap workflow
passes those artifacts to the Linux x64, Linux AArch64 and Windows ARM64
runners for execution under their system loaders.

`tests/spec/manifest.txt` lists every case with its expected exit code, exact
output or rejection.

`tests/fuzz/fuzz_stage0.ps1` generates random inputs, classifies every exit
code, saves crashing inputs under `tests/fuzz/crashes/`, minimizes them with
`-Minimize`, and exits non-zero when any crash is found. See its README for the
classification rules and recorded runs.

Rules:

- No hidden skips. A skipped test is reported as skipped with a reason.
- Compile-fail tests assert the exact diagnostic identifier.
- Nothing is deleted to make a run pass.
