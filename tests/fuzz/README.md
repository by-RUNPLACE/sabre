# tests/fuzz

Random-input harness for the stage0 seed (`bootstrap/stage0/seed.exe`). The
goal is to find inputs that crash the parser or interpreter, minimize them and
keep them as committed reproducers. A crash is never treated as an expected
result.

## Run

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1 -Seed 7 -Iterations 300 -Minimize
powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1 -Mode structured -Seed 11 -Iterations 300
powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1 -Replay tests/fuzz/crashes
```

Parameters:

- `-Seed` (default 1): seed for `System.Random` used to generate inputs.
- `-Iterations` (default 100): number of inputs to generate and run.
- `-TimeoutMs` (default 3000): per-input timeout. A timeout is classified as a
  crash-class failure and the input is saved.
- `-Mode` (default `mixed`): `soup`, `structured` or `mixed`. `soup` is the
  original token generator, `structured` generates grammar-aware programs, and
  `mixed` picks per input, half soup and half structured. Every mode is
  deterministic for a given seed.
- `-Minimize`: shrink each crashing input (line removal, then character-chunk
  removal) while it still reproduces the same crash class, and save the
  minimized input as `crash_<mode>_<seed>_<n>.min.sabre`.
- `-KeepTemp`: keep the temporary working directory under `%TEMP%`.
- `-Replay <directory>`: run every `*.sabre` file in the directory through the
  same classification instead of generating new inputs, and print one line per
  file (class and exit code, plus the output for crash-class results) and a
  summary. Nothing is saved or deleted. The harness exits 1 if any file is
  still crash-class (crash or timeout) and 0 otherwise. A missing directory
  exits 2.

Generated inputs are written to a temporary directory under `%TEMP%`, never
into the repository. Only crashing inputs are saved, under `crashes/`, as
`crash_<mode>_<seed>_<n>.sabre`.

## Corpus

`corpus/` holds 30 curated structured-but-hostile inputs, one per file. Each
file starts with a comment naming its target. Unlike the generated inputs they
are not random: each one sits on a specific edge of the implemented subset.

| Group | Files | Examples |
| --- | --- | --- |
| contracts, extend, conforms | 6 | duplicate member, 17 members, dangling `+`, unknown contract, duplicate extend, `conforms C<I32>` |
| use alias paths | 3 | import table overflow, trailing dot, empty segment |
| integer literals | 5 | `0x`/`0o` without digits, 48 hex digits, `0x_1`, `1__0` |
| variant payload patterns | 3 | duplicate binding, nested array subpattern, trailing comma |
| array patterns | 2 | nested arrays, identifier element |
| Text escapes and indexing | 4 | `\u{ZZ}`, `\u{41`, escaped index, out-of-bounds index |
| deep nesting | 4 | 2500 parens, 800 unsafe blocks, 400 select arms, 512 nested array literals |
| generics | 3 | generic declaration, `f<I64>(1)` call, unclosed `<T` |

Run the whole corpus through the same classification with:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1 -Replay tests/fuzz/corpus
```

Recorded 2026-12-23 against the current seed:

```
files:      30
accepted:   9
rejected:   20
runtime:    1
timeout:    0
crashes:    0
```

The runtime input is `text_index_out_of_bounds.sabre` (exit 3, `SABRE: index
out of bounds`). No input crashes or hangs. The deep-nesting files are sized
to stay under the source capacity and under the observed parser stack limit;
`array_literal_512_levels.sabre` stresses nested array allocation.

## Generator

### soup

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

### structured

Grammar-aware programs for the stage0 subset documented in
`bootstrap/stage0/README.md`. Every choice comes from the same seeded
`System.Random`, so a seed reproduces the corpus. A program combines:

- a unit header (`unit main() -> I32` most of the time), optionally preceded
  by `use` lines, record declarations (0-2, up to 3 fields each) and routine
  declarations (0-2, 0-3 parameters);
- `value`/`change` bindings with an optional type, plain assignments, element
  stores and record field stores;
- select with literal, identifier-binding, array-literal and `_` arms;
- bounded repeat loops (top-tested counter, do-until counter, and
  `repeat item in [array]`), `defer` and `unsafe` blocks;
- routine calls with the declared arity, array literals and indexing, Text and
  Char literals with escapes, arithmetic, comparison, logic, bitwise operators
  and `as` casts.

Loops are bounded: the counter is incremented before the body and is protected
from assignment inside it. Routines only call routines declared before them,
so generated programs do not recurse.

`give` is emitted as `0 * (expr)`, `46 + 0 * (expr)`, `give 0` or `give 46`, so
a successful program exits 0 or 46 instead of an arbitrary value that the
classification below would call a crash. A trap inside `expr` is still a
documented runtime diagnostic.

About one structured input in eight gets one corruption (removed `;`,
truncated tail, inserted token or replaced character) and one in twenty gets a
`variant` declaration, which stage0 does not implement. Both are expected to
end in the documented parse error.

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
repro command. Exit 0 means no crash was found in that run. The `crashes` line
of the summary counts non-timeout crash-class exits; timeouts have their own
line and are crash-class as well.

## Recorded runs

2026-12-20, seed 45568 bytes (`bootstrap/stage0/seed.hex`), after the
quoted-path fix (argv[1] is passed as `"path"`) and the Text/Char/`unsafe`/
record extension:

```
fuzz stage0: seed=1 iterations=440 timeout_ms=3000
iterations: 440
accepted:   4
rejected:   436
runtime:    0
timeout:    0
crashes:    0
```

No crash was found in 440 inputs. `crashes/` is empty. The 4 accepted inputs
were token streams that happened to parse; all other inputs were rejected with
the documented parse error.

2026-12-21, same seed, two further seeds to look for crashes outside the
original corpus:

```
fuzz stage0: seed=2 iterations=400 timeout_ms=3000
iterations: 400
accepted:   8
rejected:   392
runtime:    0
timeout:    0
crashes:    0

fuzz stage0: seed=3 iterations=400 timeout_ms=3000
iterations: 400
accepted:   11
rejected:   389
runtime:    0
timeout:    0
crashes:    0
```

Earlier runs on the same seed, before the fix, passed argv[1] unquoted:
40 iterations (0 accepted, 40 rejected) and 400 iterations (4 accepted, 396
rejected); both had 0 crashes.

2026-12-21, after adding `-Mode`, the soup generator re-run on four fresh
seeds. The counts are identical to the pre-mode runs of the same seeds.

```
fuzz stage0: seed=4 iterations=400 timeout_ms=3000 mode=soup
iterations: 400
accepted:   5
rejected:   395
runtime:    0
timeout:    0
crashes:    0

fuzz stage0: seed=5 iterations=400 timeout_ms=3000 mode=soup
iterations: 400
accepted:   10
rejected:   390
runtime:    0
timeout:    0
crashes:    0

fuzz stage0: seed=6 iterations=400 timeout_ms=3000 mode=soup
iterations: 400
accepted:   7
rejected:   393
runtime:    0
timeout:    0
crashes:    0

fuzz stage0: seed=7 iterations=400 timeout_ms=3000 mode=soup
iterations: 400
accepted:   5
rejected:   395
runtime:    0
timeout:    0
crashes:    0
```

2026-12-21, `-Mode structured`, four fresh seeds, 300 inputs each:

```
fuzz stage0: seed=11 iterations=300 timeout_ms=3000 mode=structured
iterations: 300
accepted:   214
rejected:   52
runtime:    30
timeout:    4
crashes:    0

fuzz stage0: seed=12 iterations=300 timeout_ms=3000 mode=structured
iterations: 300
accepted:   204
rejected:   50
runtime:    38
timeout:    8
crashes:    0

fuzz stage0: seed=13 iterations=300 timeout_ms=3000 mode=structured
iterations: 300
accepted:   207
rejected:   49
runtime:    42
timeout:    2
crashes:    0

fuzz stage0: seed=14 iterations=300 timeout_ms=3000 mode=structured
iterations: 300
accepted:   218
rejected:   42
runtime:    34
timeout:    6
crashes:    0
```

The 20 timeouts (4 + 8 + 2 + 6) are saved as
`crashes/crash_structured_<seed>_<n>.sabre` and exit the harness with code 1.
They fall into the three hang classes below.

2026-12-21, `-Mode mixed`, seed 21, 300 inputs:

```
fuzz stage0: seed=21 iterations=300 timeout_ms=3000 mode=mixed
iterations: 300
accepted:   112
rejected:   155
runtime:    28
timeout:    5
crashes:    0
```

2026-12-21, `-Replay tests/fuzz/crashes` on the current seed (45568 bytes;
injecting `seed.hex` reproduces the existing `seed.exe` byte for byte). All 28
saved inputs finished, and none is still crash-class:

```
fuzz stage0 replay: dir=tests\fuzz\crashes files=28 timeout_ms=3000
rejected  crash_mixed_21_17.sabre  1 (0x00000001)
accepted  crash_mixed_21_260.sabre  46 (0x0000002E)
accepted  crash_mixed_21_264.sabre  0 (0x00000000)
accepted  crash_mixed_21_293.sabre  0 (0x00000000)
accepted  crash_mixed_21_69.sabre  0 (0x00000000)
accepted  crash_mixed_99_3.sabre  0 (0x00000000)
rejected  crash_structured_11_123.sabre  1 (0x00000001)
rejected  crash_structured_11_178.sabre  1 (0x00000001)
accepted  crash_structured_11_200.sabre  0 (0x00000000)
accepted  crash_structured_11_294.sabre  46 (0x0000002E)
accepted  crash_structured_12_102.sabre  0 (0x00000000)
rejected  crash_structured_12_197.sabre  1 (0x00000001)
accepted  crash_structured_12_210.sabre  0 (0x00000000)
accepted  crash_structured_12_243.sabre  0 (0x00000000)
rejected  crash_structured_12_287.sabre  1 (0x00000001)
runtime   crash_structured_12_290.sabre  3 (0x00000003)
accepted  crash_structured_12_45.sabre  0 (0x00000000)
accepted  crash_structured_12_89.sabre  0 (0x00000000)
accepted  crash_structured_13_201.sabre  46 (0x0000002E)
accepted  crash_structured_13_87.sabre  0 (0x00000000)
accepted  crash_structured_14_122.sabre  46 (0x0000002E)
runtime   crash_structured_14_130.sabre  3 (0x00000003)
accepted  crash_structured_14_148.sabre  46 (0x0000002E)
accepted  crash_structured_14_180.sabre  0 (0x00000000)
rejected  crash_structured_14_203.sabre  1 (0x00000001)
accepted  crash_structured_14_42.sabre  46 (0x0000002E)
rejected  crash_structured_8_16.sabre  1 (0x00000001)
accepted  crash_structured_8_25.sabre  0 (0x00000000)

files:      28
accepted:   19
rejected:   7
runtime:    2
timeout:    0
crashes:    0
```

Counts: 19 accepted, 7 rejected, 2 runtime (exit 3, `SABRE: index out of
bounds`), 0 timeout, 0 crash. No saved input still hangs or crashes, so there
is no remaining defect from this corpus. The saved inputs are kept as
regression files; replay never deletes them. The two runs of this replay
produced identical output.

2026-12-23, after adding `corpus/` and `crashes/crash_deep_parens_3000.sabre`:
the corpus replay is clean (30 files, 0 crashes, see Corpus), and the crashes
replay reports files=29, accepted=20, rejected=6, runtime=2, timeout=0,
crashes=1 and exits 1. The one crash-class input is the stack overflow
documented at the end of this file; it is kept as a reproducer.

## Finding: quoted source path (fixed)

While validating the harness, a direct run against the original seed showed
that it did not accept a quoted source path on the command line:

```
arg=C:\Users\0fxff\AppData\Local\Temp\fztest.sabre   -> exit 1, SABRE: parse error
arg="C:\Users\0fxff\AppData\Local\Temp\fztest.sabre" -> exit 46, no output
```

With quotes the original seed fell back to the built-in program (exit 46)
instead of reading the file, so a source path containing spaces could not be
passed.

Fixed in `bootstrap/stage0/seed.hex`: `load_source_file` jumps to
`quoted_path_copy` (0x3BB3) when argv[1] starts with `"`, copying the path
without the quotes into the 0x7408 scratch buffer (at most 259 bytes) before
`CreateFileA`. The harness now passes argv[1] quoted. Regression cases in
`tests/stage0/run_tests.ps1`: quoted path with spaces (exit 37), quoted path
without spaces (exit 38), quoted missing path (built-in fallback, exit 46).
The seed size stays 29184 bytes.

## Findings: hangs in the seed (saved inputs no longer reproduce)

The structured generator found three classes of hanging inputs. A hang is a
timeout, and the classification treats a timeout as a crash. Each repro was run
directly against `bootstrap\stage0\seed.exe` with a 3000 ms limit at the time it
was found. Replaying all saved inputs on 2026-12-21 (see Recorded runs) now
finishes every one of them with no timeout, so none of the repros below still
hangs; the descriptions are kept for history. The replay does not establish
that every possible input of each class is fixed, only that these saved inputs
no longer reproduce.

### 1. Parse error in an array binding initializer does not exit

```
unit main() { change v = [1, x]; }
```

The seed writes `SABRE: parse error` and then never exits (killed at the
timeout). `unit main() { change v = [1, 1]; }` exits 0, and
`unit main() { [1, x]; }` exits 1 with the message, so the hang needs the array
literal inside a binding initializer and an error after at least one element.
Saved inputs: `crashes/crash_structured_8_16.sabre`,
`crashes/crash_structured_11_123.sabre`,
`crashes/crash_structured_12_197.sabre`.

### 2. skip in a repeat-until body never evaluates until

```
unit main() { change j = 0; repeat { j = j + 1; skip; } until j >= 3; }
```

never exits. The same loop without `skip` exits, and with `stop` it exits.
`specification/semantics.md` says `skip;` starts the next iteration, which for
`repeat { ... } until cond;` must evaluate `cond`; the seed re-enters the body
without evaluating it. Saved input: `crashes/crash_structured_14_180.sabre`.

### 3. Text descriptor table overflow corrupts runtime state

The descriptor table holds 32 entries at 0x26B8 (512 bytes) and the count is
not checked. 32 escaped Text literals run; the 38th hangs:

```
unit main() { change j = 0; repeat j < 38 { j = j + 1; console.write("\u{41}"); } }
```

prints 37 `A`s and then never exits, while `j < 37` exits 0. The 38th entry
starts at 0x2908, the loop flag documented in `bootstrap/stage0/README.md`.
A loop with 40 plain (no escape) Text literals exits 0.
Saved input: `crashes/crash_structured_11_178.sabre`.

## Finding: stack overflow on deeply nested parentheses (fixed)

The parser recurses once per nesting level, so deeply nested parentheses
exhaust the 1 MB stack. Measured on the current seed with an initializer of N
nested parentheses (`unit main() { value x = (((...1...))); }`):

| N | Source bytes | Result |
| --- | --- | --- |
| 2000 | 4028 | exit 0 |
| 2500 | 5028 | exit 0 |
| 2650 | 5328 | exit 0 |
| 2700 | 5428 | exit 0xC00000FD (stack overflow) |
| 3000 | 6028 | exit 0xC00000FD (stack overflow) |

The boundary is between 2650 and 2700 levels, well under the observed source
capacity, and the overflow is deterministic (3/3 runs at 3000 levels). The
harness classifies 0xC00000FD as a crash. The reproducer is kept as
`crashes/crash_deep_parens_3000.sabre`; replaying `crashes/` reports it as the
one crash-class input.

Fixed in `bootstrap/stage0/seed.hex` with `paren_enter`/`paren_exit_*`
(0xFEE0..0xFF25), depth cell at 0xFFF8 and detours at 0x148A, 0x86F5 and
0x14A1: nesting above 512 levels jumps to `error_thunk` (0x1FF1), giving
`SABRE: parse error` and exit 1. Replaying `crashes/` now reports 0 crashes.
