# benchmarks

Benchmark methodology and recorded results. No performance number is written
here unless it was measured.

## Rules

- Same workload, same optimization level, same hardware for every compared
  implementation.
- Report the compiler and version of every compared language, the command line
  and the machine.
- Record compilation time, executable size, peak memory and runtime.
- Separate cold and warm runs; report medians of at least 20 runs.
- Never extrapolate or estimate a missing number.

## stage0 benchmarks

Eleven small SABRE programs in this directory run on the only runnable
implementation today: `bootstrap/stage0/seed.exe`, the hand-encoded seed. Each
is a `unit main() -> I32` that does the work and returns a checksum as the
process exit code; the three newest also print the checksum with
`console.write`.

### Run

```
powershell -NoProfile -ExecutionPolicy Bypass -File benchmarks/run_benchmarks.ps1
```

`-Runs N` changes the repetition count (default 20). The runner exits 0 only
when every benchmark exits with its expected code and writes exactly the
expected output: nothing for the first eight, the checksum text for the three
that print it. A wrong exit code, unexpected output or a missing source exits
1.

The seed must exist. Generate it once with:

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
```

### What each benchmark exercises

| File | Workload | Exercises | Expected exit | Expected output |
| --- | --- | --- | --- | --- |
| `fib_recursive.sabre` | `fib(20)` computed 8 times | recursion, routine parameters, `select`, a call inside a loop | 54120 | none |
| `gcd_pairs.sabre` | 1000 sweeps of 5 pairs through an iterative Euclidean `gcd` | routines with two parameters, `repeat` conditions, `%`, nested arrays and indexing, nested loops | 50000 | none |
| `array_sum_max.sabre` | 4000 sweeps of a 10-element literal array, tracking sum and max | array literals, `repeat item in array`, indexing, `change` bindings | 544000029 | none |
| `nested_loops.sabre` | 300 x 300 inner iterations with arithmetic | loop nesting, re-parsing a loop body, `%`, bindings declared inside a loop body | 321169 | none |
| `variant_machine.sabre` | 96 transitions of a three-state machine driven by `select` | variant payload construction, path patterns that bind payload fields, a nested select, arm-scoped bindings in a loop | 7047 | none |
| `record_chain.sabre` | 2000 rounds of updates through `Top -> Mid -> Leaf` | field assignment three records deep, field reads in the same expression, checked arithmetic | 185407 | none |
| `pattern_dispatch.sabre` | 2 sweeps of 7 literal arrays classified by an 8-arm `select` | array literal patterns, nested array patterns, the empty array, wildcard, first-match skipping | 114 | none |
| `defer_scopes.sabre` | 600 iterations with two deferred blocks and a shadowing arm | `defer` LIFO at loop-body end, block scoping, a select arm shadowing a loop binding | 23915 | none |
| `text_scan.sabre` | 25 sweeps over a 447-byte Text literal, counting vowels and word starts | Text byte indexing, Char literals, comparison results as integers, `len` on Text | 265357 | `265357` |
| `record_deep_chain.sabre` | 1500 rounds of six stores and reads through `Root -> Branch -> Twig -> Leaf` | four-level field assignment, two branches of one tree, field reads on both sides, nested record literals | 102543391 | `102543391` |
| `variant_dispatch.sabre` | 1000 rounds of an 8-op program dispatched by a 5-arm `select` | payload bindings, a literal payload subpattern, path patterns re-parsed every iteration, array element stores | 3491037 | `3491037` |

The exit codes are checksums, not guessed values:

- `fib(20) = 6765`; `6765 * 8 = 54120`.
- `gcd(1071, 462) + gcd(270, 192) + gcd(462, 1071) + gcd(17, 5) + gcd(1836311903, 1134903170) = 21 + 6 + 21 + 1 + 1 = 50`; `50 * 1000 = 50000`.
- The array sums to 136 per sweep and its maximum is 29: `136 * 4000 * 1000 + 29 = 544000029`.
- The nested-loop checksum was recomputed independently in PowerShell from the same formula and agrees: 321169.
- `variant_machine`: `total` adds `seed` on an Idle step, `n + acc` on a Work step and 1 on a Halt step, and the final arm adds the last `n + acc`. The recurrence was simulated independently in PowerShell and agrees: 7047.
- `record_chain`: starting from `v = 3`, `w = 7`, each of 2000 rounds does `v = (v * 5 + i) % 97`, `w = (w + v) % 89`, `total = total + v + w`. The independent simulation ends with `v = 96`, `w = 2` and `total = 185407`.
- `pattern_dispatch`: the seven cases match their arms in order with weights 1, 3, 5, 7, 11, 13, 17, so one sweep adds 57 and two sweeps give 114.
- `defer_scopes`: for `x = i % 7` one iteration adds 102 when `x = 0` and `5 * x + 12` otherwise (arm, outer read and the two deferred blocks). Over 600 iterations, where residues 0-4 occur 86 times and 5-6 occur 85 times, the sum is 23915. The seed agrees; the per-iteration formula was checked by hand.
- `text_scan`: the 447-byte text has 131 vowels and 84 word starts per sweep, so 25 sweeps give 3275 vowels and 2100 words. An independent PowerShell scan of the same text, same arithmetic, computes the same final checksum: 265357.
- `record_deep_chain`: starting `cv = 3`, `ch = 0`, `slv = 17`, `srh = 0`, `cw = 7`, each round does `cv = (cv * 3 + i) % 97`, `ch = ch + cv`, `slv = (slv + ch) % 89`, `srh = srh + slv`, `cw = (cw + cv) % 83` and `total = total + cv + ch + slv + srh + cw`. The independent simulation ends `cv = 27`, `ch = 71806`, `slv = 63`, `srh = 65236`, `cw = 18`, `total = 102543391`.
- `variant_dispatch`: the eight ops are `Add(3)`, `Mul(5)`, `Neg`, `Add(7)`, `Mul(2)`, `Halt`, `Add(11)`, `Mul(3)`; `Add(3)` matches the literal arm `Op.Add(n: 3)`, which adds 100 instead of the payload. An independent simulation of the same 5-arm dispatch over 1000 rounds ends `acc = 871` with registers 491466, 992323, 1505731, 1000 and total 3491037.

### stage0 limits that shape these benchmarks

Documented in `bootstrap/stage0/README.md`:

- The source text is read into a 4096-byte buffer, so every file stays well
  under 4 KB.
- At most 128 routine declarations, 4 parameters per routine and 32 bindings in
  one flat table. `fib_recursive` keeps recursion depth at 20.
- Arrays live on a 4096-byte bump-allocated heap with no bounds checks.
- Integers are 64-bit with no overflow checks; division by zero faults.
- A `repeat` body is re-parsed on every iteration, so loop benchmarks measure
  parse plus evaluation, not native code speed.

Observed on this seed while writing the benchmarks (not documented in
`bootstrap/stage0/README.md` yet):

- Routine parameters are immutable: assigning to a parameter is a parse error.
  Copy them into `change` bindings first, as `gcd` does.
- A routine call inside an assignment right-hand side loses the other operand:
  `t = t + f(x);` stores the wrong value. Bind the call result first:
  `change r = f(x); t = t + r;`. A call inside `give` works
  (`give 5 + f(x);`), and that is what `fib_recursive` relies on.
- After a `select` arm that does not `give`, a following wildcard arm can fail
  to parse. `fib_recursive` uses the exact shape proven by
  `tests/spec/cases/04_routine_recursion.sabre`.
- Variant construction and array literals share the one heap. Each state
  transition of `variant_machine` constructs a tagged array, so 128
  transitions still fit with the current seed while 136 exit 6; the benchmark
  keeps 96 for margin.
- An arm's array literal pattern is allocated again on every re-parse. With
  the 8-arm select in `pattern_dispatch`, 2 sweeps of the 7 cases fit and a
  third sweep exits 6, so that benchmark is bounded by the heap.

### Recorded runs

Exact output of one run on 2026-12-21 with the current seed, before the four
feature benchmarks were added (4 programs):

Environment: Windows 11 Home Single Language (10.0.26300), Intel Core i5-1135G7
@ 2.40 GHz, 8 GB RAM, Windows PowerShell 5.1.26100.10248, `seed.exe` 45568 bytes.

Command:

```
powershell -NoProfile -ExecutionPolicy Bypass -File benchmarks/run_benchmarks.ps1
```

```
PASS  fib_recursive.sabre  runs=20  min=85.5 ms  median=89.6 ms  exit=54120
PASS  gcd_pairs.sabre  runs=20  min=41.1 ms  median=42.5 ms  exit=50000
PASS  array_sum_max.sabre  runs=20  min=33.4 ms  median=35.1 ms  exit=544000029
PASS  nested_loops.sabre  runs=20  min=73.2 ms  median=76.0 ms  exit=321169

all 4 benchmarks passed
```

A second run on 2026-12-21, after the four feature benchmarks were added
(8 programs, same environment and 45568-byte seed):

```
PASS  fib_recursive.sabre  runs=20  min=87.2 ms  median=94.0 ms  exit=54120
PASS  gcd_pairs.sabre  runs=20  min=40.7 ms  median=42.9 ms  exit=50000
PASS  array_sum_max.sabre  runs=20  min=33.7 ms  median=35.3 ms  exit=544000029
PASS  nested_loops.sabre  runs=20  min=72.5 ms  median=78.2 ms  exit=321169
PASS  variant_machine.sabre  runs=20  min=8.3 ms  median=9.8 ms  exit=7047
PASS  record_chain.sabre  runs=20  min=11.4 ms  median=12.5 ms  exit=185407
PASS  pattern_dispatch.sabre  runs=20  min=7.3 ms  median=9.0 ms  exit=114
PASS  defer_scopes.sabre  runs=20  min=8.8 ms  median=9.6 ms  exit=23915

all 8 benchmarks passed
```

The run right before it, same day and seed, recorded higher medians
(`fib_recursive` 145.9 ms, `gcd_pairs` 67.8 ms, `array_sum_max` 50.7 ms,
`nested_loops` 112.7 ms, `variant_machine` 12.3 ms, `record_chain` 22.7 ms,
`pattern_dispatch` 17.5 ms, `defer_scopes` 15.5 ms) with the same exit codes,
so wall times vary between runs.

The earlier run on 2026-12-20 used a 29184-byte seed and recorded
`fib_recursive` median 60.8 ms, `gcd_pairs` 29.8 ms, `array_sum_max` 23.3 ms
and `nested_loops` 42.9 ms, all with the same exit codes. Wall time includes
process startup (about 10 ms), so these numbers describe the stage0 seed on
this machine and are not comparable with another language or another
implementation of SABRE.

A run on 2026-12-23 with the three new benchmarks added (11 programs, same
environment, 61952-byte seed, `-Runs 3`). The three new programs print their
checksum, shown as `out=` and compared exactly by the runner:

Command:

```
powershell -NoProfile -ExecutionPolicy Bypass -File benchmarks/run_benchmarks.ps1 -Runs 3
```

```
PASS  fib_recursive.sabre  runs=3  min=145.2 ms  median=145.6 ms  exit=54120
PASS  gcd_pairs.sabre  runs=3  min=51.1 ms  median=60.1 ms  exit=50000
PASS  array_sum_max.sabre  runs=3  min=51.8 ms  median=61.6 ms  exit=544000029
PASS  nested_loops.sabre  runs=3  min=90.9 ms  median=111.0 ms  exit=321169
PASS  variant_machine.sabre  runs=3  min=9.5 ms  median=11.1 ms  exit=7047
PASS  record_chain.sabre  runs=3  min=11.8 ms  median=14.4 ms  exit=185407
PASS  pattern_dispatch.sabre  runs=3  min=11.4 ms  median=11.9 ms  exit=114
PASS  defer_scopes.sabre  runs=3  min=13.5 ms  median=14.2 ms  exit=23915
PASS  text_scan.sabre  runs=3  min=65.5 ms  median=67.7 ms  exit=265357  out=265357
PASS  record_deep_chain.sabre  runs=3  min=19.5 ms  median=21.9 ms  exit=102543391  out=102543391
PASS  variant_dispatch.sabre  runs=3  min=26.6 ms  median=28.8 ms  exit=3491037  out=3491037

all 11 benchmarks passed
```

## Planned suites

| Suite | What it measures |
| --- | --- |
| `compile/` | compiler throughput on generated and real modules |
| `runtime/` | integer, memory, collection and text kernels |
| `startup/` | process start to first output |
| `concurrency/` | thread and task scaling |

These are planned, not present. When they exist, results go as
machine-readable JSON next to the run's environment description.
