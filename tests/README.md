# tests

Every test executes a real artifact and asserts real behavior.

| Directory | Purpose |
| --- | --- |
| `stage0/` | bootstrap seed tests: patch a copy of `seed.exe` with a program, run it, assert the exit code |
| `spec/` | manifest-driven specification conformance suite (`run_spec_tests.ps1`) |
| `unit/` | empty placeholder: compiler and library unit tests (SABRE) |
| `e2e/` | empty placeholder: compile and run whole SABRE programs |
| `compile_fail/` | empty placeholder: programs that must be rejected with a specific diagnostic identifier |

`unit/`, `e2e/` and `compile_fail/` hold no files; git tracks no content in
them.

## Running the stage0 tests

Requires Windows x64 and the generated seed:

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/stage0/run_tests.ps1
```

The harness copies `seed.exe`, replaces the built-in source string, runs the
copy, and checks the exit code. It never edits `seed.hex` or the seed in place.

## Running the specification tests

Requires Windows x64 and the generated seed:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/spec/run_spec_tests.ps1
```

`tests/spec/manifest.txt` lists every case with its expected exit code, exact
output or rejection.

Rules:

- No hidden skips. A skipped test is reported as skipped with a reason.
- Compile-fail tests assert the exact diagnostic identifier.
- Nothing is deleted to make a run pass.
