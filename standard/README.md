# standard library

SABRE source only. Modules are grouped by domain; each file is one module.

The library source lives in `stdlib/`. Eleven core modules are tracked:
`stdlib/core/prelude.sabre`, `array.sabre`, `math.sabre`, `sort.sabre`,
`bits.sabre`, `integer.sabre`, `stack.sabre`, `queue.sabre`, `set.sabre`,
`map.sabre` and `heap.sabre`. No compiler or runtime can link modules, so the
routines do not run as imports; stage0 runs each routine through the unit-test
programs in `tests/unit/`, which embed the routine source verbatim. Every one
of the 75 exposed routines has a matching program, and the suite passes on the
stage0 seed: 84 passed, 0 failed on 2026-12-21 (75 library programs plus 9
assembler-encoding probes that share the runner). `stack.sabre`, `queue.sabre`,
`set.sabre`, `map.sabre` and `heap.sabre` use caller-owned arrays for state and
capacity (no dynamic allocation exists in stage0); they stay under `core`
beside `array`/`sort` until module linking allows the planned `collections/`
layer.

## Inventory

Every exposed routine of the eleven core modules, with its signature as
written in the source. All are `expose routine`; every one returns `I64`.
Counts and sizes:

| Module | File | Routines | File size |
| --- | --- | ---: | ---: |
| `prelude` | `stdlib/core/prelude.sabre` | 5 | 1,114 B |
| `array` | `stdlib/core/array.sabre` | 10 | 3,948 B |
| `math` | `stdlib/core/math.sabre` | 10 | 4,072 B |
| `sort` | `stdlib/core/sort.sabre` | 6 | 4,085 B |
| `bits` | `stdlib/core/bits.sabre` | 7 | 3,734 B |
| `integer` | `stdlib/core/integer.sabre` | 6 | 3,988 B |
| `stack` | `stdlib/core/stack.sabre` | 6 | 2,193 B |
| `queue` | `stdlib/core/queue.sabre` | 7 | 2,900 B |
| `set` | `stdlib/core/set.sabre` | 6 | 3,238 B |
| `map` | `stdlib/core/map.sabre` | 7 | 3,805 B |
| `heap` | `stdlib/core/heap.sabre` | 5 | 3,162 B |
| Total | 11 files | 75 | 36,239 B |

### `core.prelude` - `stdlib/core/prelude.sabre`

- `identity(value: I64) -> I64` - the argument unchanged.
- `min(left: I64, right: I64) -> I64` - the smaller argument.
- `max(left: I64, right: I64) -> I64` - the larger argument.
- `clamp(value: I64, lower: I64, upper: I64) -> I64` - value limited to
  `[lower, upper]`.
- `abs(value: I64) -> I64` - magnitude of value; negating the minimum `I64`
  wraps.

### `core.array` - `stdlib/core/array.sabre`

An array value is a pointer to its elements and is not typed, so these
parameters are untyped. Routines that store elements change the caller's
array.

- `sum_array(items) -> I64` - sum of the elements; an empty array gives 0.
- `max_array(items) -> I64` - largest element; an empty array gives 0.
- `array_equal(left, right) -> I64` - 1 when both arrays have the same element
  count and equal elements, otherwise 0.
- `min_array(items) -> I64` - smallest element; an empty array gives 0.
- `array_contains(items, target) -> I64` - 1 when an element equals target,
  otherwise 0.
- `array_index_of(items, target) -> I64` - index of the first element equal to
  target, or -1.
- `array_count(items, target) -> I64` - number of elements equal to target.
- `array_reverse(items) -> I64` - reverses the elements in place and gives 0.
- `array_fill(items, value) -> I64` - stores value in every element in place
  and gives 0.
- `array_last_index_of(items, target) -> I64` - index of the last element
  equal to target, or -1.

### `core.math` - `stdlib/core/math.sabre`

- `is_zero(value: I64) -> I64` - 1 when value is 0, otherwise 0.
- `sign(value: I64) -> I64` - -1 for negative, 1 for positive, 0 for zero.
- `min3(a: I64, b: I64, c: I64) -> I64` - smallest of three values.
- `max3(a: I64, b: I64, c: I64) -> I64` - largest of three values.
- `abs_diff(left: I64, right: I64) -> I64` - non-negative distance between two
  values; the difference must fit in `I64`.
- `gcd(left: I64, right: I64) -> I64` - greatest common divisor of the
  magnitudes; `gcd(0, 0)` is 0.
- `lcm(left: I64, right: I64) -> I64` - least common multiple of the
  magnitudes; 0 when either value is 0.
- `pow(base: I64, exponent: I64) -> I64` - base raised to exponent by repeated
  squaring; a negative exponent gives 0.
- `midpoint(left: I64, right: I64) -> I64` - halfway between left and right,
  rounded toward negative infinity.
- `div_floor(left: I64, right: I64) -> I64` - `left / right` rounded toward
  negative infinity; zero divisors and `MIN / -1` behave as `/`.

### `core.sort` - `stdlib/core/sort.sabre`

Every sort is in place and fixed size: there is no run-time array allocation.

- `bubble_sort(items) -> I64` - in-place bubble sort; gives 0.
- `insertion_sort(items) -> I64` - in-place insertion sort; gives 0.
- `sort_array(items) -> I64` - insertion sort in place and gives the same
  array back.
- `binary_search(sorted, needle) -> I64` - index of needle in the sorted
  elements, or -1; with duplicates the index is some matching position.
- `linear_search(values, needle) -> I64` - index of the first element equal to
  needle, or -1.
- `lower_bound(sorted, needle) -> I64` - first index whose element is >=
  needle in the sorted elements, or `len` when every element is smaller.

### `core.bits` - `stdlib/core/bits.sabre`

Values are 64-bit two's-complement words; `>>` is an arithmetic shift.

- `popcount(value: I64) -> I64` - number of set bits in the 64-bit word.
- `leading_zeros(value: I64) -> I64` - zero bits before the most significant
  set bit; zero has 64, a negative value 0.
- `trailing_zeros(value: I64) -> I64` - zero bits before the least significant
  set bit; zero has 64.
- `bit_length(value: I64) -> I64` - minimum number of bits to represent value;
  zero is 0, negative values are 64.
- `is_power_of_two(value: I64) -> I64` - 1 when value is a positive power of
  two, otherwise 0.
- `parity(value: I64) -> I64` - 1 when an odd number of bits are set,
  otherwise 0.
- `rotate_left(value: I64, amount: I64) -> I64` - rotates the 64-bit word left
  by amount bit positions, taken modulo 64.

### `core.integer` - `stdlib/core/integer.sabre`

- `isqrt(value: I64) -> I64` - floor of the square root of a non-negative
  value; a negative value gives 0.
- `digit_count(value: I64) -> I64` - number of decimal digits in the
  magnitude; 0 has 1.
- `digit_sum(value: I64) -> I64` - sum of the decimal digits of the magnitude.
- `pow_mod(base: I64, exponent: I64, modulus: I64) -> I64` - `base` raised to
  `exponent` modulo `modulus` by repeated squaring; a negative exponent or a
  non-positive modulus gives 0; the modulus must not exceed 3037000499.
- `is_square(value: I64) -> I64` - 1 when value is a perfect square, otherwise
  0; negative values give 0.
- `reverse_digits(value: I64) -> I64` - decimal digits of the magnitude
  reversed, keeping the sign; the reversed magnitude must fit in `I64`.

### `core.stack` - `stdlib/core/stack.sabre`

State is one caller-owned array: slot 0 is the element count, slots 1..count
are the elements bottom to top, capacity is `len(stack) - 1`.

- `stack_size(stack) -> I64` - number of elements.
- `stack_is_empty(stack) -> I64` - 1 when the stack holds no elements,
  otherwise 0.
- `stack_push(stack, value) -> I64` - pushes value; gives 1 when stored, 0 when
  full or the count is negative.
- `stack_pop(stack) -> I64` - removes and gives the top element; an empty stack
  gives 0 and changes nothing.
- `stack_peek(stack) -> I64` - top element without removing it; an empty stack
  gives 0.
- `stack_clear(stack) -> I64` - drops every element by resetting the count;
  gives 0.

### `core.queue` - `stdlib/core/queue.sabre`

State is one caller-owned array used as a ring: slot 0 is the head index,
slot 1 the element count, slots 2.. hold the ring; capacity is
`len(queue) - 2`.

- `queue_size(queue) -> I64` - number of elements.
- `queue_is_empty(queue) -> I64` - 1 when the queue holds no elements,
  otherwise 0.
- `queue_push(queue, value) -> I64` - appends value at the tail; gives 1 when
  stored, 0 when full or the count is negative.
- `queue_pop(queue) -> I64` - removes and gives the front element; an empty
  queue gives 0 and changes nothing.
- `queue_peek(queue) -> I64` - front element without removing it; an empty
  queue gives 0.
- `queue_clear(queue) -> I64` - resets head and count; gives 0.
- `queue_is_full(queue) -> I64` - 1 when the queue cannot accept another push,
  otherwise 0.

### `core.set` - `stdlib/core/set.sabre`

State is one caller-owned array: slot 0 is the element count, slots 1..count
hold distinct elements in strictly ascending order, capacity is
`len(set) - 1`.

- `set_size(items) -> I64` - number of elements.
- `set_contains(items, value) -> I64` - 1 when value is in the set, otherwise
  0.
- `set_add(items, value) -> I64` - inserts value keeping ascending order; gives
  1 when inserted, 0 when value is present, the set is full or the count is
  negative.
- `set_remove(items, value) -> I64` - removes value keeping ascending order;
  gives 1 when removed, 0 when absent.
- `set_is_empty(items) -> I64` - 1 when the set holds no elements, otherwise 0.
- `set_max(items) -> I64` - largest element; an empty set gives 0.

### `core.map` - `stdlib/core/map.sabre`

State is one caller-owned array of key/value pairs in insertion order: slot 0
is the pair count, pair `i` has its key at slot `1 + 2*i` and its value at slot
`2 + 2*i`; capacity is `(len(map) - 1) / 2`.

- `map_size(m) -> I64` - number of key/value pairs.
- `map_find(m, key) -> I64` - pair index of key, or -1 when absent.
- `map_contains(m, key) -> I64` - 1 when key is present, otherwise 0.
- `map_get(m, key, fallback) -> I64` - value stored for key, or fallback when
  key is absent.
- `map_put(m, key, value) -> I64` - stores value for key, updating an existing
  pair in place or appending a new one; gives 1 when stored, 0 when a new key
  has no capacity or the count is negative.
- `map_remove(m, key) -> I64` - removes the pair for key keeping the order of
  the remaining pairs; gives 1 when removed, 0 when absent.
- `map_key_at(m, index) -> I64` - key of pair index, or 0 when index is
  outside `0..count-1`.

### `core.heap` - `stdlib/core/heap.sabre`

State is one caller-owned array holding a binary min-heap: slot 0 is the
element count, slots 1..count are the heap with the root at slot 1, capacity
is `len(heap) - 1`.

- `heap_size(h) -> I64` - number of elements.
- `heap_peek(h) -> I64` - minimum element without removing it; an empty heap
  gives 0.
- `heap_push(h, value) -> I64` - inserts value and restores the heap property
  upward; gives 1 when stored, 0 when full or the count is negative.
- `heap_pop(h) -> I64` - removes and gives the minimum element, moving the last
  element to the root and restoring the heap property downward; an empty heap
  gives 0 and changes nothing.
- `heap_is_empty(h) -> I64` - 1 when the heap holds no elements, otherwise 0.

## stage0 subset constraints that shape the API

- No module imports or linking. Each file is self-contained; where a helper
  would cross modules it is repeated instead (`math.sabre` repeats comparisons
  rather than calling `core.prelude`).
- Arrays are pointers. An array value points at its elements, so an array
  parameter is an alias and in-place routines (`array_reverse`, `array_fill`,
  the sorts) mutate the caller's storage; `len(array)` is the element count.
  Arrays are fixed size because stage0 has no run-time allocation, so no
  routine returns a new array (`sort_array` gives its argument back).
- `Text` is not indexable. It supports literals, `console.write`,
  `file.save`/`file.read`, `len`, `==`/`!=` and ordering only - no
  concatenation, slicing or mutation. Array routines therefore compare
  elements with `==`, which compares `Text` by content; core has no
  text-processing routine yet.
- No `Bool` type. Comparisons produce 0 or 1, select arms match integer
  literals, and routines return `I64` flags.
- No generics or type checker. Parameters are untyped unless written with
  `I64`, every routine returns `I64`, and there is no `Option`/`Result` yet:
  failures are 0/-1 returns or out-parameters.
- Collections keep state in a caller-owned `I64` array. Slot 0 is metadata
  (the queue uses slots 0 and 1), capacity is derived from `len(array)`, and
  the remaining slots hold elements. Routines validate capacity and count and
  return a status flag or sentinel instead of raising.
- Arithmetic is signed 64-bit. Shift amounts are masked modulo 64, `>>` is
  arithmetic, and routines document where intermediate values can overflow
  (negating the minimum `I64`, `abs_diff`, `reverse_digits`, and `pow_mod`'s
  modulus bound).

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

## Rules

- `core` is the only layer every other module may depend on. Higher layers
  depend downward, never upward.
- Public API is documented in source; `sabre-doc` generates the reference.
- Every algorithm has tests, including edge cases and property tests where
  practical.
- Cryptography uses reviewed implementations and published test vectors.

Status: eleven core modules and 75 exposed routines, all covered by the
passing stage0 unit suite; not buildable as modules. Subsystem state is
tracked in `../STATUS.md`.
