# standard library

SABRE source only. Modules are grouped by domain; each file is one module.

The library source lives in `stdlib/`. Eleven core modules are tracked:
`stdlib/core/prelude.sabre`, `array.sabre`, `math.sabre`, `sort.sabre`,
`bits.sabre`, `integer.sabre`, `stack.sabre`, `queue.sabre`, `set.sabre`,
`map.sabre` and `heap.sabre`. No compiler or runtime can link modules, so the
routines do not run as imports; stage0 runs each routine through the unit-test
programs in `tests/unit/`, which embed the routine source verbatim. All 54
exposed routines are covered. `stack.sabre`, `queue.sabre`, `set.sabre`,
`map.sabre` and `heap.sabre` use caller-owned arrays for state and capacity
(no dynamic allocation exists in stage0); they stay under `core` beside
`array`/`sort` until module linking allows the planned `collections/` layer.

The planned domain layout under `stdlib/`:

```
stdlib/
  core/           primitives, Option/Result, traits, memory, console
  collections/    arrays, lists, maps, sets, trees, queues, heaps
  text/           TextBuffer, UTF-8/16, parsing, formatting, regex
  io/             streams, files, stdin/stdout, async I/O
  networking/     TCP, UDP, HTTP, HTTPS, WebSocket, DNS, TLS
  data/           JSON, XML, CSV, TOML, YAML, binary serialization
  math/           linear algebra, complex, statistics, numerics, random
  time/           dates, durations, clocks, time zones
  crypto/         hashing, signatures, keys, randomness
  concurrency/    threads, tasks, mutex, channels, atomics
  testing/        expect, assertions, test helpers
```

Rules:

- `core` is the only layer every other module may depend on. Higher layers
  depend downward, never upward.
- Public API is documented in source; `sabre-doc` generates the reference.
- Every algorithm has tests, including edge cases and property tests where
  practical.
- Cryptography uses reviewed implementations and published test vectors.

Status: eleven core modules, 54/54 routines covered by stage0-run unit tests;
not buildable as modules. See `../STATUS.md`.
