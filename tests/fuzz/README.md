# tests/fuzz

Random-input harness for the stage0 seed (`bootstrap/stage0/seed.exe`). The
goal is to find inputs that crash the parser or interpreter, minimize them and
keep them as committed reproducers. A crash is never treated as an expected
result.

## Run

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1 -Seed 7 -Iterations 300 -Minimize
```

Parameters:

- `-Seed` (default 1): seed for `System.Random` used to generate inputs.
- `-Iterations` (default 100): number of inputs to generate and run.
- `-TimeoutMs` (default 3000): per-input timeout. A timeout is classified as a
  crash-class failure and the input is saved.
- `-Minimize`: shrink each crashing input (line removal, then character-chunk
  removal) while it still reproduces the same crash class, and save the
  minimized input as `crash_<seed>_<n>.min.sabre`.
- `-KeepTemp`: keep the temporary working directory under `%TEMP%`.

Generated inputs are written to a temporary directory under `%TEMP%`, never
into the repository. Only crashing inputs are saved, under `crashes/`.

## Generator

Inputs are built from a weighted token alphabet: SABRE keywords (implemented and
not yet implemented), identifiers, small and out-of-range number literals
(including `9223372036854775808`, 30-digit literals, hex, underscores), Text
literals (with quotes, comment markers, escapes, tabs and unterminated forms),
punctuation and operators, comment starts and endings, and Unicode characters.
Four shapes are mixed:

- deep, sometimes unbalanced brace/parenthesis nesting (8-60 levels);
- long token streams of 400-1200 tokens that can exceed the 4096-byte source
  buffer;
- mostly valid program skeletons with random holes;
- general token soup of 1-14 tokens, weighted to start with a keyword.

## Classification

Each run captures the exit code and combined stdout/stderr:

| Observed | Class |
| --- | --- |
| exit 0 | accepted |
| exit 46 | accepted (program returned 46; also the built-in program's code) |
| exit 1 with `SABRE: parse error` | rejected |
| exit 2..6 with the matching documented message | runtime diagnostic |
| documented code without its message, any other exit code (including negative codes such as access violation `0xC0000005`), or timeout | crash |

The harness exits 1 when any crash was found and prints the saved file and a
repro command. Exit 0 means no crash was found in that run.

## Recorded runs

2026-12-20, seed 29.184 bytes (`bootstrap/stage0/seed.hex`):

```
fuzz stage0: seed=1 iterations=40 timeout_ms=3000
iterations: 40
accepted:   0
rejected:   40
runtime:    0
timeout:    0
crashes:    0
```

```
fuzz stage0: seed=1 iterations=400 timeout_ms=3000
iterations: 400
accepted:   4
rejected:   396
runtime:    0
timeout:    0
crashes:    0
```

No crash was found in 440 inputs. `crashes/` is empty. The 4 accepted inputs
were token streams that happened to parse; all other inputs were rejected with
the documented parse error.

## Finding: quoted source path

While validating the harness, a direct run against the seed showed that the
seed does not accept a quoted source path on the command line:

```
arg=C:\Users\0fxff\AppData\Local\Temp\fztest.sabre   -> exit 1, SABRE: parse error
arg="C:\Users\0fxff\AppData\Local\Temp\fztest.sabre" -> exit 46, no output
```

With quotes the seed falls back to the built-in program (exit 46) instead of
reading the file. The harness therefore passes the temp path unquoted and
requires a temp directory without spaces. A source path containing spaces
cannot currently be passed to the seed at all.
