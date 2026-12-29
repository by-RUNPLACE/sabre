# standard library

SABRE source only. Modules are grouped by domain; each file is one module.

The library source lives in `stdlib/`. Twenty-six modules are tracked across
seven domains, 180 exposed routines in total. No compiler or runtime can link
modules yet, so the routines do not run as imports; stage0 runs each routine
through the unit-test programs in `tests/unit/`, which embed the routine source
verbatim. The suite passes on the stage0 seed: 157 programs, 0 failed
(2026-12-23). Collections keep their state in caller-owned arrays because
stage0 has no dynamic allocation beyond its fixed array heap.

## Inventory

Module counts and file sizes. All routines are `expose routine` and return `I64`.

| Domain | Module | File | Routines | File size |
| --- | --- | --- | ---: | ---: |
| core | `prelude` | `stdlib/core/prelude.sabre` | 7 | 1,696 B |
| core | `array` | `stdlib/core/array.sabre` | 10 | 3,996 B |
| core | `math` | `stdlib/core/math.sabre` | 10 | 4,072 B |
| core | `sort` | `stdlib/core/sort.sabre` | 6 | 4,085 B |
| core | `bits` | `stdlib/core/bits.sabre` | 7 | 3,734 B |
| core | `integer` | `stdlib/core/integer.sabre` | 6 | 3,988 B |
| core | `stack` | `stdlib/core/stack.sabre` | 9 | 3,354 B |
| core | `queue` | `stdlib/core/queue.sabre` | 9 | 3,937 B |
| core | `set` | `stdlib/core/set.sabre` | 6 | 3,238 B |
| core | `map` | `stdlib/core/map.sabre` | 8 | 4,013 B |
| core | `heap` | `stdlib/core/heap.sabre` | 7 | 3,971 B |
| collections | `bit_set` | `stdlib/collections/bit_set.sabre` | 7 | 3,805 B |
| collections | `deque` | `stdlib/collections/deque.sabre` | 5 | 3,717 B |
| collections | `dynamic_array` | `stdlib/collections/dynamic_array.sabre` | 6 | 3,802 B |
| collections | `list` | `stdlib/collections/list.sabre` | 8 | 3,769 B |
| collections | `ordered_map` | `stdlib/collections/ordered_map.sabre` | 5 | 3,064 B |
| collections | `ordered_map_ops` | `stdlib/collections/ordered_map_ops.sabre` | 1 | 2,436 B |
| io | `path` | `stdlib/io/path.sabre` | 5 | 2,770 B |
| io | `buffer` | `stdlib/io/buffer.sabre` | 11 | 4,042 B |
| math | `matrix` | `stdlib/math/matrix.sabre` | 4 | 2,959 B |
| math | `matrix_ops` | `stdlib/math/matrix_ops.sabre` | 4 | 4,008 B |
| math | `rng` | `stdlib/math/rng.sabre` | 6 | 4,063 B |
| math | `stats` | `stdlib/math/stats.sabre` | 9 | 4,051 B |
| random | `random` | `stdlib/random/random.sabre` | 8 | 4,080 B |
| text | `text` | `stdlib/text/text.sabre` | 8 | 3,624 B |
| text | `utf8` | `stdlib/text/utf8.sabre` | 8 | 4,087 B |
| Total | 26 modules | | 180 | 94,361 B |

Each module's header comment documents its state conventions, guards and
overflow limits; the source is the reference for every routine signature
(`sabre-doc` will generate the published reference once the tool exists).

`stdlib/crypto/sha256.sabre` provides SHA-256 over a byte span packed into
caller-owned I64 words. Its known-answer tests include an empty message, a
message at an unaligned byte offset, and a message whose padding uses a
second block. [NIST Secure Hash Standard](https://csrc.nist.gov/pubs/fips/180-4/upd1/final)

## stage0 subset constraints that shape the API

- No module imports or linking. Each file is self-contained; where a helper
  would cross modules it is repeated instead.
- Arrays are pointers. An array value points at its elements, so an array
  parameter is an alias and in-place routines mutate the caller's storage;
  element stores through a parameter are rejected by the parser, so routines
  alias the parameter into a `change` local first. Arrays are fixed size
  (no run-time allocation beyond the seed's array heap), so no routine
  returns a new array.
- `Text` is byte-indexable (`text[i]`), with `len`, literals, `console.write`,
  `file.save`/`file.read`, `==`/`!=` and ordering; no slicing or mutation
  (parse errors), and `+` is not a defined operation between `Text` values.
- No `Bool` type. Comparisons produce 0 or 1, select arms match `_`,
  integer, Text, Char, boolean or array literal patterns, and routines
  return `I64` flags.
- Generic parameter lists and explicit generic arguments parse and are
  ignored; there is no type checker. Parameters are untyped unless written
  with `I64`, and there is no `Option`/`Result` type yet: failures are 0/-1
  returns or out-parameters.
- Collections keep state in a caller-owned `I64` array. Slot 0 (and 1 for the
  queue) is metadata, capacity is derived from `len(array)`, and routines
  validate capacity and count and return a status flag or sentinel.
- Arithmetic is signed 64-bit. Shift amounts are masked modulo 64, `>>` is
  arithmetic, and routines document where intermediate values can overflow.

## Domain layout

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

Implemented domains: `core`, `collections`, `io`, `math`, `random`, `text`.

## Rules

- `core` is the only layer every other module may depend on. Higher layers
  depend downward, never upward.
- Public API is documented in source; `sabre-doc` generates the reference.
- Every algorithm has tests, including edge cases and property tests where
  practical.
- Cryptography uses reviewed implementations and published test vectors.

Status: 26 modules and 180 exposed routines; the stage0 unit suite runs 157
programs and passes; the modules are not buildable as imports yet. Subsystem
state is tracked in `../STATUS.md`.
