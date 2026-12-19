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

## Planned suites

| Suite | What it measures |
| --- | --- |
| `compile/` | compiler throughput on generated and real modules |
| `runtime/` | integer, memory, collection and text kernels |
| `startup/` | process start to first output |
| `concurrency/` | thread and task scaling |

Results are stored as machine-readable JSON next to the run's environment
description.
