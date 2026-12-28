# tests/compile_fail

Compile-fail (diagnostics) cases for the SABRE compiler. Each case is a program
that must be rejected. The only runnable implementation today is
`bootstrap/stage0/seed.exe`, so that is the implementation under test.

stage0 does not have diagnostic identifiers yet: most rejects print
`SABRE: parse error` and exit 1, and some EOF paths exit 1 silently. The
expected files capture exactly that, so this suite pins the current stage0
diagnostics. When a compiler with the `specification/diagnostics.md` schema
exists, the expected files will carry the structured `E####` diagnostics and
the cases can stay as they are.

## Run

The seed must exist. Generate it once with:

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
```

Then run the suite from the repository root:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/compile_fail/run_compile_fail_tests.ps1
```

Last recorded result (2026-12-21): **37 passed, 0 failed, 37 cases run**,
exit 0.

## Layout

| Path | Contents |
| --- | --- |
| `cases/` | one rejected `.sabre` program per case, named `NN_short_reason.sabre` |
| `expected/` | one `<case>.out` per case: the exact captured output |
| `run_compile_fail_tests.ps1` | runs the seed on every case and diffs against `expected/` |

## What is asserted

For every `cases/*.sabre`:

1. the seed exits with a non-zero code;
2. the captured output equals `expected/<case>.out` byte for byte, after
   normalizing CRLF to LF in both.

The output is stdout followed by stderr. The seed writes diagnostics to stdout
and currently nothing to stderr. An expected file of zero bytes is meaningful:
it means the seed rejects that program silently (an EOF path). File
`14_unclosed_arm_block.out` is intentionally empty.

The runner also fails when a `cases/` file has no `expected/` file, when an
`expected/` file has no case, and when the seed exits 46 with no output (that is
the seed's built-in program, which it runs when the source file cannot be
loaded, so it must never be mistaken for a rejection).

Each case is copied into a per-run scratch directory and run as
`seed.exe <case name>`; this keeps `file.save`/`file.read` cases away from the
repository. The case file name contains no spaces, so the path is passed
unquoted.

## Expected file format

The raw bytes the seed writes, with CRLF normalized to LF. Do not hand-write
these files: they come from a real run. Today the content is
`SABRE: parse error\n` (19 bytes) or empty.

## Adding a case

1. Add `cases/NN_short_reason.sabre` with one rejected construct. Keep it under
   4096 bytes (the seed's source buffer) and make sure it terminates.
2. Run the suite with `-Bless`:

   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File tests/compile_fail/run_compile_fail_tests.ps1 -Bless
   ```

   For each new or changed case it prints the diff between the old expected
   text and the actual output, then writes `expected/NN_short_reason.out`.
3. Read the diff. `-Bless` only refreshes cases that still exit non-zero; a
   case that exits 0 stays a failure and gets no expected file.
4. Run the suite without `-Bless` and check that it passes.

`-Bless` is for accepting a reviewed change in the seed's diagnostics, not for
making red tests green. If the seed's output changed unexpectedly, fix the seed
or the case instead.

## Cases

| Case | Rejected because |
| --- | --- |
| `01_unclosed_brace` | the block opened by `unit` is never closed |
| `02_unknown_keyword` | `while` is not a SABRE keyword |
| `03_give_at_module_level` | `give` is only valid inside a routine or unit body |
| `04_missing_expression` | the right operand of `+` is missing |
| `05_bad_array_index` | an index expression is empty |
| `06_too_many_parameters` | a routine has five parameters; stage0 allows four |
| `07_routine_table_overflow` | 129 routine declarations; the stage0 table holds 128 |
| `08_module_level_stop` | `stop` is only valid inside a loop |
| `09_unclosed_paren` | the parenthesized expression is never closed |
| `10_missing_semicolon` | a binding statement is not terminated by `;` |
| `11_immutable_assignment` | a `value` binding cannot be assigned |
| `12_unknown_name` | `x` is not declared |
| `13_value_without_initializer` | `value` bindings require an initializer |
| `14_unclosed_arm_block` | the block opened by a select arm is never closed (silent EOF reject) |
| `15_module_level_change` | mutable state is not allowed at module level |
| `16_call_too_many_arguments` | the routine takes one argument and is called with two |
| `17_assign_to_literal` | an integer literal is not assignable |
| `18_unclosed_index` | the index bracket is never closed |
| `19_unclosed_array_literal` | the array literal is never closed |
| `20_select_arm_without_block` | a select arm body must be a block |
| `21_file_save_non_text_content` | `file.save` content must be `Text`, not an integer |
| `22_len_non_text` | `len` accepts a `Text` or an array, not an integer |
| `23_bare_operator` | `*` has no left operand |
| `24_bad_repeat` | `repeat in { }` is not a repeat form |
| `25_empty_select` | a `select` has no arms |
| `26_binding_table_overflow` | The prebound booleans and 170 recursive frames fill the 512-entry table. The select arm attempts the 513th binding. |
| `27_payload_missing_field` | a payload pattern omits the field `second` |
| `28_payload_duplicate_field` | the named payload field `first` is covered twice |
| `29_payload_unknown_field` | the named payload field `bogus` does not exist |
| `30_bare_payload_case` | a payload case is constructed as `Pair.Two` without its field list |
| `31_unknown_record_type` | a record literal names the undeclared type `Missing` |
| `32_duplicate_record_field` | a record literal gives field `x` twice |
| `33_variant_empty_case_list` | a variant declaration lists no cases |
| `34_variant_payload_trailing_comma` | a payload field list ends with a trailing comma |
| `35_unknown_module_segment` | `a.b.C` names no declared module or type |
| `36_defer_without_block` | `defer` is not followed by a block |
| `37_number_above_i64_max` | `9223372036854775808` is above I64::MAX |

## Not covered

These candidate cases could not be made to fail as a deterministic rejection
and were dropped instead of asserted:

| Candidate | Actual stage0 behavior |
| --- | --- |
| unterminated `Text` inside a unit body | exits with an access violation (0xC0000005) after printing `SABRE: parse error`, not a clean reject; at top level the same input is rejected because of the unexpected top-level token, not the text |
| duplicate parameter name (`routine f(a: I32, a: I32)`) | accepted: stage0 does not reject duplicate bindings, the later parameter shadows the earlier one |
