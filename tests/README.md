# tests

Every test executes a real artifact and asserts real behavior.

| Directory | Purpose |
| --- | --- |
| `stage0/` | bootstrap seed tests: patch a copy of `seed.exe` with a program, run it, assert the exit code |
| `spec/` | manifest-driven specification conformance suite (`run_spec_tests.ps1`) |
| `unit/` | standard library unit tests: each program embeds one `stdlib/core` routine verbatim and exits with its failed-check count |
| `e2e/` | whole SABRE programs run directly by the stage0 seed |
| `compile_fail/` | programs that must be rejected with the exact diagnostic |
| `fuzz/` | random-input harness for the stage0 parser/interpreter with crash saving and minimization |
| `linker/` | PE emitter regression: runs `linker/src/emit.sabre` on the seed, checks output size, SHA-256, PE fields, checksum, unwind and relocation bytes, then runs the emitted exe (stdout `SABRE OK\n`, exit 42) |
| `parse/` | parse-check: every `.sabre` unit under `assembler/`, `linker/`, `compiler/`, `stdlib/`, `selfhost/` and `targets/` must be accepted by the seed (exit 0) |

All suites run against the generated seed at `bootstrap/stage0/seed.exe`.
Generate it once with:

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
```

Commands (from the repository root):

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/stage0/run_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/spec/run_spec_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/e2e/run_e2e_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/unit/run_unit_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/compile_fail/run_compile_fail_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1 -Seed 1 -Iterations 100
powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_emit_test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/parse/run_parse_tests.ps1
```

The stage0 harness copies `seed.exe`, replaces the built-in source string, runs
the copy, and checks the exit code. It never edits `seed.hex` or the seed in
place.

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
