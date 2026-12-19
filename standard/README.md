# standard library

SABRE source only. Modules are grouped by domain; each file is one module.

```
standard/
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
- Public API is documented in source; `sabredoc` generates the reference.
- Every algorithm has tests, including edge cases and property tests where
  practical.
- Cryptography uses reviewed implementations and published test vectors.

Status: not implemented. See `../STATUS.md`.
