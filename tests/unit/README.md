# tests/unit

Unit tests for the SABRE standard library in `stdlib/core`. Each program
embeds one exposed routine (plus its dependencies) and checks it against the
routine's documented semantics. Every check computes an expected value and an
actual call result and increments a failure counter when they differ, so the
program's exit code is the number of failed checks: 0 means every check
passed.

## Run

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/unit/run_unit_tests.ps1
```

The seed must exist at `bootstrap/stage0/seed.exe`. Generate it once with:

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
```

The runner executes every `programs/*.sabre` from the repository root, prints
`PASS` or `FAIL` per program, prints a final count, and exits non-zero when any
program fails (or when the seed or the programs are missing).

One program can also be run directly from the repository root:

```
bootstrap\stage0\seed.exe tests\unit\programs\math_gcd.sabre
echo $LASTEXITCODE
```

## Recorded result

2026-12-20, Windows, Windows PowerShell 5.1, with the current
`bootstrap/stage0/seed.exe`:

```
115 passed, 0 failed, 115 programs run
```

Exit code 0. The 14 `set_*`, `map_*` and `heap_*` programs were run
individually and as part of this suite; each embedded routine text
(including `map_find` inside `map_contains` and `map_get`) was checked to
contain the library routine verbatim. A temporary copy of
`set_set_add.sabre` with one expectation changed from 1 to 0 exited 1, so the
new checks are not vacuous. Earlier, the 11 `stack_*` and `queue_*` programs
were run individually and as part of this suite with the same verbatim check.
Earlier recorded evidence, 29 programs at the time: the suite was run twice
consecutively and every run agreed. A deliberately failing program added to
`programs/` was reported
`FAIL  zz_sanity_fail.sabre  exit 1 (1 failed checks)` with runner exit 1, and
the runner returned to exit 0 after it was removed. Mutating the routines under
test (min returning the wrong operand, pow starting from 2, max_array adding 1,
and changing one `pow_mod` expected value from 24 to 25 in a temporary copy)
made the corresponding programs exit 2, 10, 6 and 1, so the checks are not
vacuous. `sort_linear_search.sabre` itself initially exited 1 on an expectation
that contradicted the routine (a search for 2 in an array of negative values
was written as expected 2 instead of -1); the expectation was corrected against
the documented behavior and the program now exits 0. During authoring of the
queue programs, two checks failed (exit 2 in `queue_queue_push.sabre` and exit
1 in `queue_queue_pop.sabre`) because the test read ring slots instead of the
head-relative element order or used the wrong capacity; the expectations were
corrected against the documented ring layout and both programs now exit 0.

## Coverage

| Routine | Module | Program |
| --- | --- | --- |
| `identity` | `stdlib/core/prelude.sabre` | `programs/prelude_identity.sabre` |
| `min` | `stdlib/core/prelude.sabre` | `programs/prelude_min.sabre` |
| `max` | `stdlib/core/prelude.sabre` | `programs/prelude_max.sabre` |
| `clamp` | `stdlib/core/prelude.sabre` | `programs/prelude_clamp.sabre` |
| `abs` | `stdlib/core/prelude.sabre` | `programs/prelude_abs.sabre` |
| `is_zero` | `stdlib/core/math.sabre` | `programs/math_is_zero.sabre` |
| `sign` | `stdlib/core/math.sabre` | `programs/math_sign.sabre` |
| `min3` | `stdlib/core/math.sabre` | `programs/math_min3.sabre` |
| `max3` | `stdlib/core/math.sabre` | `programs/math_max3.sabre` |
| `abs_diff` | `stdlib/core/math.sabre` | `programs/math_abs_diff.sabre` |
| `gcd` | `stdlib/core/math.sabre` | `programs/math_gcd.sabre` |
| `lcm` | `stdlib/core/math.sabre` | `programs/math_lcm.sabre` |
| `pow` | `stdlib/core/math.sabre` | `programs/math_pow.sabre` |
| `sum_array` | `stdlib/core/array.sabre` | `programs/array_sum_array.sabre` |
| `max_array` | `stdlib/core/array.sabre` | `programs/array_max_array.sabre` |
| `min_array` | `stdlib/core/array.sabre` | `programs/array_min_array.sabre` |
| `array_equal` | `stdlib/core/array.sabre` | `programs/array_equal.sabre` |
| `array_contains` | `stdlib/core/array.sabre` | `programs/array_contains.sabre` |
| `array_index_of` | `stdlib/core/array.sabre` | `programs/array_index_of.sabre` |
| `array_count` | `stdlib/core/array.sabre` | `programs/array_count.sabre` |`r`n| `array_last_index_of` | `stdlib/core/array.sabre` | `programs/array_last_index_of.sabre` |
| `array_reverse` | `stdlib/core/array.sabre` | `programs/array_reverse.sabre` |
| `array_fill` | `stdlib/core/array.sabre` | `programs/array_fill.sabre` |
| `bubble_sort` | `stdlib/core/sort.sabre` | `programs/sort_bubble_sort.sabre` |
| `insertion_sort` | `stdlib/core/sort.sabre` | `programs/sort_insertion_sort.sabre` |
| `sort_array` | `stdlib/core/sort.sabre` | `programs/sort_sort_array.sabre` |
| `binary_search` | `stdlib/core/sort.sabre` | `programs/sort_binary_search.sabre` |
| `linear_search` | `stdlib/core/sort.sabre` | `programs/sort_linear_search.sabre` |
| `popcount` | `stdlib/core/bits.sabre` | `programs/bits_popcount.sabre` |
| `leading_zeros` | `stdlib/core/bits.sabre` | `programs/bits_leading_zeros.sabre` |
| `trailing_zeros` | `stdlib/core/bits.sabre` | `programs/bits_trailing_zeros.sabre` |
| `bit_length` | `stdlib/core/bits.sabre` | `programs/bits_bit_length.sabre` |
| `is_power_of_two` | `stdlib/core/bits.sabre` | `programs/bits_is_power_of_two.sabre` |
| `isqrt` | `stdlib/core/integer.sabre` | `programs/integer_isqrt.sabre` |
| `pow_mod` | `stdlib/core/integer.sabre` | `programs/integer_pow_mod.sabre` |
| `stack_size` | `stdlib/core/stack.sabre` | `programs/stack_stack_size.sabre` |
| `stack_is_empty` | `stdlib/core/stack.sabre` | `programs/stack_stack_is_empty.sabre` |
| `stack_push` | `stdlib/core/stack.sabre` | `programs/stack_stack_push.sabre` |
| `stack_pop` | `stdlib/core/stack.sabre` | `programs/stack_stack_pop.sabre` |
| `stack_peek` | `stdlib/core/stack.sabre` | `programs/stack_stack_peek.sabre` |
| `queue_size` | `stdlib/core/queue.sabre` | `programs/queue_queue_size.sabre` |
| `queue_is_empty` | `stdlib/core/queue.sabre` | `programs/queue_queue_is_empty.sabre` |
| `queue_push` | `stdlib/core/queue.sabre` | `programs/queue_queue_push.sabre` |
| `queue_pop` | `stdlib/core/queue.sabre` | `programs/queue_queue_pop.sabre` |
| `queue_peek` | `stdlib/core/queue.sabre` | `programs/queue_queue_peek.sabre` |
| `queue_clear` | `stdlib/core/queue.sabre` | `programs/queue_queue_clear.sabre` |
| `set_size` | `stdlib/core/set.sabre` | `programs/set_set_size.sabre` |
| `set_contains` | `stdlib/core/set.sabre` | `programs/set_set_contains.sabre` |
| `set_add` | `stdlib/core/set.sabre` | `programs/set_set_add.sabre` |
| `set_remove` | `stdlib/core/set.sabre` | `programs/set_set_remove.sabre` |
| `map_size` | `stdlib/core/map.sabre` | `programs/map_map_size.sabre` |
| `map_find` | `stdlib/core/map.sabre` | `programs/map_map_find.sabre` |
| `map_contains` | `stdlib/core/map.sabre` | `programs/map_map_contains.sabre` |
| `map_get` | `stdlib/core/map.sabre` | `programs/map_map_get.sabre` |
| `map_put` | `stdlib/core/map.sabre` | `programs/map_map_put.sabre` |
| `map_remove` | `stdlib/core/map.sabre` | `programs/map_map_remove.sabre` |
| `heap_size` | `stdlib/core/heap.sabre` | `programs/heap_heap_size.sabre` |
| `heap_peek` | `stdlib/core/heap.sabre` | `programs/heap_heap_peek.sabre` |
| `heap_push` | `stdlib/core/heap.sabre` | `programs/heap_heap_push.sabre` |
| `heap_pop` | `stdlib/core/heap.sabre` | `programs/heap_heap_pop.sabre` |
| `parity` | `stdlib/core/bits.sabre` | `programs/bits_parity.sabre` |
| `rotate_left` | `stdlib/core/bits.sabre` | `programs/bits_rotate_left.sabre` |
| `digit_count` | `stdlib/core/integer.sabre` | `programs/integer_digit_count.sabre` |
| `digit_sum` | `stdlib/core/integer.sabre` | `programs/integer_digit_sum.sabre` |
| `midpoint` | `stdlib/core/math.sabre` | `programs/math_midpoint.sabre` |
| `div_floor` | `stdlib/core/math.sabre` | `programs/math_div_floor.sabre` |
| `lower_bound` | `stdlib/core/sort.sabre` | `programs/sort_lower_bound.sabre` |
| `stack_clear` | `stdlib/core/stack.sabre` | `programs/stack_stack_clear.sabre` |
| `queue_is_full` | `stdlib/core/queue.sabre` | `programs/queue_queue_is_full.sabre` |
| `set_is_empty` | `stdlib/core/set.sabre` | `programs/set_set_is_empty.sabre` |
| `set_max` | `stdlib/core/set.sabre` | `programs/set_set_max.sabre` |
| `map_key_at` | `stdlib/core/map.sabre` | `programs/map_map_key_at.sabre` |
| `heap_is_empty` | `stdlib/core/heap.sabre` | `programs/heap_heap_is_empty.sabre` |
| `is_square` | `stdlib/core/integer.sabre` | `programs/integer_is_square.sabre` |
| `reverse_digits` | `stdlib/core/integer.sabre` | `programs/integer_reverse_digits.sabre` |
| `is_empty` | `stdlib/text/text.sabre` | `programs/text_is_empty.sabre` |
| `byte_at` | `stdlib/text/text.sabre` | `programs/text_byte_at.sabre` |
| `starts_with` | `stdlib/text/text.sabre` | `programs/text_starts_with.sabre` |
| `ends_with` | `stdlib/text/text.sabre` | `programs/text_ends_with.sabre` |
| `equals` | `stdlib/text/text.sabre` | `programs/text_equals.sabre` |
| `index_of_byte` | `stdlib/text/text.sabre` | `programs/text_index_of_byte.sabre` |
| `count_byte` | `stdlib/text/text.sabre` | `programs/text_count_byte.sabre` |
| `is_ascii` | `stdlib/text/text.sabre` | `programs/text_is_ascii.sabre` |
| `is_separator` | `stdlib/io/path.sabre` | `programs/io_is_separator.sabre` |
| `basename_start` | `stdlib/io/path.sabre` | `programs/io_basename_start.sabre` |
| `extension_start` | `stdlib/io/path.sabre` | `programs/io_extension_start.sabre` |
| `has_extension` | `stdlib/io/path.sabre` | `programs/io_has_extension.sabre` |
| `join_size` | `stdlib/io/path.sabre` | `programs/io_join_size.sabre` |

All 106 exposed routines are covered. Nine further programs (`asm_modrm`, `asm_memory`, `asm_bytes`, `asm_encoder`, `asm_encoder_more`, `asm_memory_rip`, `asm_memory_base`, `asm_memory_sib`, `asm_memory_pushpop`) embed the `assembler/src` helpers verbatim and check hand-computed encodings; they cover assembler code, not stdlib routines. `prelude_clamp.sabre` also embeds `min`
and `max` because `clamp` calls them; `math_lcm.sabre` also embeds `gcd`
because `lcm` calls it; `sort_sort_array.sabre` also embeds `insertion_sort`
because `sort_array` calls it; `queue_queue_clear.sabre` also embeds
`queue_push` because its test pushes after clearing; `map_map_contains.sabre`
and `map_map_get.sabre` also embed `map_find` because those routines call it.

Edge cases covered across the suite: zero, positive and negative values, equal
arguments, mixed signs, bounds exactly at the lower and upper limit, empty
arrays (where the routine documents a result), single-element arrays and
all-negative or all-positive arrays. Stack and queue tests also cover metadata
layouts (length-1 stacks of capacity 0, length-2 queues of capacity 0),
capacity-1 rings, full-push rejection leaving the state unchanged, empty pops
and peeks that leave state unchanged, ring wrap-around, stale slots after
`queue_clear`, stored zero and negative values, and negative or oversized
counts treated as empty without being repaired. Set tests cover sorted
insertion at the start, middle and end, duplicate rejection, full-set
rejection leaving order unchanged, removal shifting later elements,
absent-value no-ops, negative counts and zero/negative elements. Map tests
cover insertion order, in-place update of an existing key (including when at
capacity), full rejection for new keys, pair shifting on removal, absent keys
where a stored value equals the searched key, fallback values including
negative ones and stored zeros, even-length arrays using
`(len(map) - 1) / 2`, capacity 0 and negative counts. Heap tests cover
upward sift across several levels, downward sift with both children and with
only a left child, choosing the smaller right child, repeated pop down to
empty, equal keys and duplicates, zero and negative keys, empty peek/pop, and
capacity-0 or negative-count rejection. Overflow edges are not tested: the
sources state that arithmetic is 64-bit without overflow checks and that
negating the minimum `I64` wraps.

## How a program is written

```
expose routine min(left: I64, right: I64) -> I64 {
    select left < right {
        1 => { give left; }
        0 => { give right; }
    }
}

unit main() -> I64 {
    change failures: I64 = 0;
    change actual: I64 = 0;
    change expected: I64 = 0;

    actual = min(3, 5);           // call bound to its own statement
    expected = 3;                // derived from the routine's documentation
    failures = failures + (actual != expected);

    give failures;
}
```

## Adding tests

1. Pick an exposed routine in `stdlib/core`.
2. Create `programs/<module>_<routine>.sabre` (for example
   `math_gcd.sabre`).
3. Copy the routine declaration verbatim from the library, including
   `expose`, and copy any routine it calls.
4. Omit the library's `unit <module>;` header. stage0 has no module linking,
   and it executes the first unit: a bodyless module unit would run nothing.
5. Add a `unit main() -> I64` block. Keep one fixed set of three check
   bindings and reuse them; every `change` adds a binding to stage0's flat
   32-entry table. Older programs use `failures`, `actual`, `expected`; the
   stack and queue programs use `chk`, `got`, `want` to stay under the source
   buffer limit.
6. For each case write the call, the expected value and the failure update
   (`failures = failures + (actual != expected);`, or
   `chk = chk + (got != want);`). Cover zero, negatives, equal
   values and the empty input when the routine allows it.
7. Derive every expected value from the routine's comment and documented
   semantics - never from what the routine happens to return. If a routine
   disagrees with its documentation, report the defect; do not adjust the
   expectation.
8. Run the suite. A new program is picked up automatically by the runner.

## stage0 limits that shape these programs

Documented in `bootstrap/stage0/README.md` and `STATUS.md`:

- At most 4 parameters per routine, 8 arguments per call, 128 routines and 32
  live bindings in one flat table. Bindings are not lexically scoped: lookup
  scans newest first and a call restores the binding count on return.
- The source text is read into a 4096-byte buffer. Every program here fits
  (largest: `heap_heap_pop.sabre`, 4067 bytes; then `heap_heap_push.sabre`,
  3945 bytes).
- Arrays live on a 4096-byte bump-allocated heap; every array literal in a
  program consumes part of it.
- Text values are limited to 32 descriptors.
- A `repeat` body is re-parsed on every iteration; the array programs use
  short arrays.
- Routine parameters are immutable: assign to a `change` copy instead.

Call-in-assignment: the quirk documented in `benchmarks/README.md`
(`t = t + f(x)` storing the wrong value) did not reproduce on this seed. A
probe with `t = 1` and `f(2) = 20` returned 21 across repeated runs, and a bare
`t = f(2);` returned 20. The test programs avoid the shape anyway: they bind a
call result on its own (`actual = routine(...);`) and never combine a call with
another operand in one assignment. If the quirk reappears, the tests fail and
the failure is visible in the exit code.

## Defects

None found. Every routine agreed with its documentation on the tested inputs.
