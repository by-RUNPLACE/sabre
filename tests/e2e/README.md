# tests/e2e

End-to-end tests for the stage0 seed. Each case is a complete SABRE program
that combines several language features, run as a real process by
`bootstrap/stage0/seed.exe`. The runner compares the exact exit code and the
exact stdout bytes with `manifest.txt`.

## Run

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/e2e/run_e2e_tests.ps1
```

The seed must exist. Generate it once with:

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
```

Options:

| Option | Effect |
| --- | --- |
| `-ScratchDir <path>` | Use `<path>` as the working directory instead of a fresh `%TEMP%` directory. The runner manages this directory: it creates it and removes it afterwards unless `-KeepScratch` is set. Do not point it at valuable data. |
| `-KeepScratch` | Keep the scratch directory and the files the programs wrote, for debugging. The path is printed at the end. |

Every program runs with the scratch directory as its working directory, so
`file.save`/`file.read` never touch the repository. File outputs are removed
between programs unless `-KeepScratch` is set.

Last recorded result (2026-12-21): **30 passed, 0 failed, 0 known failures,
30 programs run**, exit 0.

## Layout

| Path | Contents |
| --- | --- |
| `programs/` | one complete `.sabre` program per case, ASCII, LF line endings, well under the seed's 8192-byte source buffer |
| `manifest.txt` | expected exit code and exact stdout per program, observed from real runs |
| `run_e2e_tests.ps1` | runs every manifest program in a scratch directory and compares the result |

## Manifest format

```
<program file> | <expectation> | OUT <escaped stdout>
```

| Expectation | Meaning |
| --- | --- |
| `EXIT <code>` | the seed must exit with `<code>` and print exactly the `OUT` text |
| `KNOWN-FAIL EXIT <code>` | a documented stage0 defect: the recorded result must still reproduce; the case is reported as `KNOWN-FAIL`, never as `PASS` |

The `OUT` field is optional; a missing `OUT` field means empty stdout.
Escapes: `\\` backslash, `\0` NUL, `\n` LF, `\r` CR, `\t` tab. Everything else
is literal, including spaces, and trailing spaces are significant. `OUT` may
contain `|` because only the first two `|` characters separate fields.

The runner also fails when a program in `programs/` is missing from the
manifest, or a manifest entry has no program file.

## Programs

Each program is a genuine program, not a single construct. Exit code and
stdout below are the observed values in `manifest.txt`.

| Program | Covers | Exit | Stdout |
| --- | --- | --- | --- |
| `01_array_calculator.sabre` | arrays, `repeat item in`, routine with parameters, `select` integer arms, `+ - * / %`, integer output | 68 | `91 77 588 12 0 ` |
| `02_text_report.sabre` | Text literals including multi-line, Text array, `console.write`, `file.save`, `file.read`, saving Text read from a file | 0 | three header/body lines and `report complete` |
| `03_recursive_math.sabre` | recursive `gcd`, `power`, `fib`, `select` arms that `give`, parameters | 5 | `12 1024 55` |
| `04_prime_count.sabre` | nested `repeat`, `stop`, comparisons, `%`, integer output | 10 | `2 3 5 7 11 13 17 19 23 29 ` |
| `05_select_dispatch.sabre` | `select` with integer arms and wildcard, first match, nested `select`, routine calls, array iteration | 4 | `1580` |
| `06_matrix.sabre` | nested array literals, chained index assignment, index expressions, nested loops | 18 | `14 9` |
| `07_collatz.sabre` | `repeat` condition, `skip`, `stop`, `%`, `/`, comparisons | 11 | `111` |
| `08_bank_ledger.sabre` | element assignment while iterating, `select` dispatch, signed integer output | 57 | `1000 225 4900 -410 ` |
| `09_digit_extract.sabre` | `%` and `/` digit extraction, element assignment by counter, array indexing | 39 | `4 5 6 7 8 9 39` |
| `10_mutual_recursion.sabre` | mutual recursion, forward reference, `give` inside a loop, array iteration | 5 | `5` |
| `11_large_number_report.sabre` | regression: printing a 5-digit integer | 45 | `n = 12345` |
| `12_text_order_bitwise_cast.sabre` | Text ordering, bitwise operators, integer casts, `select` on a comparison | 3 | `apple zebra 35 44` |
| `13_variant_payload_shapes.sabre` | variant declarations with payloads, positional/named/mixed construction, path patterns with payload binding, named literal subpattern, bare payload case, wildcard arm | 27 | `point dot 2 3x4 2x6 area 27` |
| `14_array_pattern_router.sabre` | array literal patterns: exact, nested, Text elements, empty array, arm order, wildcard fallback | 133 | `133` |
| `15_binding_arm_scope.sabre` | binding patterns, shadowing an outer binding, nested select, `defer` in an arm, scope restored after the arm and the loop | 8 | `5 \| 2 \| 1 \| 8 \| 999 16 8` |
| `16_record_chain_update.sabre` | chained record field assignment through three nested records, Text field, chain read feeding a chain store | 14 | `3 11 moved` |
| `17_loop_block_scoping.sabre` | loop body scoping, shadowed outer bindings restored per iteration, a binding declared on 40 iterations | 45 | `6 15 24 99 40` |
| `18_variant_op_log.sabre` | variant payloads in an array, payload bindings driving record field stores, a unit case | 5 | `grace 175` |
| `19_run_length_encode.sabre` | run-length encoding an array, nested `repeat` with `&&`, element assignment, decode and element-wise verification | 10 | `1x2 2x1 3x3 1x4 1` |
| `20_stack_calculator.sabre` | postfix stack machine, `select` with negative integer arms, stack element updates | 39 | `42 44 39 ` |
| `21_matrix_transpose.sabre` | 3x2 to 2x3 transpose with chained index assignment, `len` of rows, row sums | 21 | `1 3 5 \| 2 4 6 \| ` |
| `22_linked_list_records.sabre` | linked list as records in an array, `next` traversal, whole-record element assignment, in-place reversal | 108 | `4 8 15 16 23 42 \| 42 23 16 15 8 4 ` |
| `23_text_tokenizer.sabre` | Char array tokenizer, `' '`/`'\n'` comparisons, nested `select`, word lengths | 6 | `2 2 2 3 2 2 6` |
| `24_crc8_checksum.sabre` | CRC-8 (poly 0x07) in a routine taking a record with an array field, bitwise `^ << >> &`, standard check value 244 for `123456789` | 244 | `244 123` |
| `25_variant_expression_calculator.sabre` | pooled variant expression tree, recursive `select` on path patterns with payload bindings, alias as a parameter type | 25 | `5 20 -10 10 total 25` |
| `26_contract_shape_area.sabre` | contracts with required, default and associated-type members, `extend ... conforms A + B`, per-type method dispatch, `self` | 162 | `shape 12 shape 27 rect 20 rect 42 square 25 square 36 area 162 perimeter 74` |
| `27_module_alias_permissions.sabre` | `unit app.permissions;` header, `use ... as` alias, plain `use`, `expose`, alias calls inside and outside the module, octal literals | 3 | `640 417 385 601 7` |
| `28_packed_color_bits.sabre` | hex/binary literals with separators, `& \| ^ << >> ~`, `as I8`/`as U8`, popcount, byte reversal, XOR swap | 112 | `255 64 128 192 112 1082179839 -64 192 166 89 4 3 240 15` |
| `29_nested_scope_ledger.sabre` | 41 bindings across unit, routine, loop, inner loop and select-arm scopes, four-parameter routine | 10828 | `eng des sal sup q0=1207 eng des sal sup q1=1207 eng des sal sup q2=1207 eng des sal sup q3=1207 total 10828` |
| `30_record_priority_queue.sabre` | record min-heap with a nested record field and a record array, whole-record swaps, priority update by read-modify-store | 293 | `55 22 44 77 33 99 11 100 88 66 cost 293` |

Stdout for `01`, `04`, `08`, `20`, `21` and `22` ends with a space. `02` prints
`title: stage0 report`, `status: ok`, the two body lines read back from the
file, and `report complete`, separated by LF and with no trailing newline.

## Regression cases

`11_large_number_report.sabre` computes 12345 and prints it. It used to print
a NUL byte and `2345` because the integer digit buffer overlapped the
`WriteFile` byte-count slot; it is a normal `PASS` now and guards that fix.

## Notes

- Every expected value was observed from a real run; none was guessed. Each
  program was run five consecutive times before its values were recorded, and
  all runs agreed.
- Programs are ASCII with LF line endings, so a multi-line Text literal
  contains LF only.
- The programs stay inside the stage0 subset. They use `stop`/`skip` only
  directly in loop bodies, where stage0 acts on them immediately. See
  `tests/spec/README.md` and `STATUS.md` for the remaining limitations.
