# tests/runtime

Unit tests for the SABRE runtime sources in `runtime/src`. Each program
embeds routines verbatim from one runtime unit (module header omitted: stage0
has no module linking and the first unit is the entry) and checks them
against their documented semantics. Every check computes an expected value
and an actual call result and increments a failure counter when they differ,
so the program's exit code is the number of failed checks: 0 means every
check passed.

All ten runtime units are covered: `exit`, `panic`, `trap`, `memory`,
`start`, `allocator`, `format`, `sync`, `wait` and `thread`.

## Run

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/runtime/run_runtime_tests.ps1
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
bootstrap\stage0\seed.exe tests\runtime\programs\exit_codes.sabre
echo $LASTEXITCODE
```

## Recorded result

2026-12-21, Windows, Windows PowerShell 5.1, with the current
`bootstrap/stage0/seed.exe`:

```
18 passed, 0 failed, 18 programs run
```

Exit code 0. Each probe was also copied to a temp directory with one
expectation changed; all 18 mutated copies exited 1, so no probe passes
vacuously.

## Coverage

| Runtime unit | Probed routine | Probe |
| --- | --- | --- |
| `exit.sabre` | `exit_code_from_main` | `programs/exit_codes.sabre` |
| `exit.sabre` | `exit_code_success` | `programs/exit_codes.sabre` |
| `exit.sabre` | `exit_code_abnormal` | `programs/exit_codes.sabre` |
| `exit.sabre` | `observed_exit_code_windows` | `programs/exit_codes.sabre` |
| `exit.sabre` | `observed_exit_code_linux` | `programs/exit_codes.sabre` |
| `panic.sabre` | `payload_needs_release` | `programs/panic_info.sabre` |
| `panic.sabre` | `panic_hook_allowed` | `programs/panic_info.sabre` |
| `panic.sabre` | `panic_exit_code` | `programs/panic_info.sabre` |
| `panic.sabre` | `panic_message_prefix` | `programs/panic_info.sabre` |
| `panic.sabre` | `panic_location_open` | `programs/panic_info.sabre` |
| `panic.sabre` | `panic_location_separator` | `programs/panic_info.sabre` |
| `panic.sabre` | `panic_location_close` | `programs/panic_info.sabre` |
| `trap.sabre` | `trap_reason_name` | `programs/trap_reasons.sabre` |
| `trap.sabre` | `trap_exit_code` | `programs/trap_reasons.sabre` |
| `memory.sabre` | `is_valid_alignment` | `programs/memory_alignment_valid.sabre` |
| `memory.sabre` | `rounding_fits` | `programs/memory_alignment_valid.sabre` |
| `memory.sabre` | `align_up` | `programs/memory_align_up.sabre` |
| `memory.sabre` | `realloc_preserved` | `programs/memory_allocation.sabre` |
| `memory.sabre` | `realloc_releases` | `programs/memory_allocation.sabre` |
| `memory.sabre` | `zero_size_pointer` | `programs/memory_allocation.sabre` |
| `memory.sabre` | `can_set_allocator` | `programs/memory_allocator_state.sabre` |
| `memory.sabre` | `dealloc_arguments_valid` | `programs/memory_allocator_state.sabre` |
| `start.sabre` | `runtime_abi_version` | `programs/start_contract.sabre` |
| `start.sabre` | `stack_alignment` | `programs/start_contract.sabre` |
| `start.sabre` | `windows_shadow_space` | `programs/start_contract.sabre` |
| `start.sabre` | `align_stack` | `programs/start_contract.sabre` |
| `start.sabre` | `stack_probe_pages` | `programs/start_contract.sabre` |
| `allocator.sabre` | `allocator_operation_count` | `programs/allocator_ops.sabre` |
| `allocator.sabre` | `operation_alloc` | `programs/allocator_ops.sabre` |
| `allocator.sabre` | `operation_dealloc` | `programs/allocator_ops.sabre` |
| `allocator.sabre` | `operation_realloc` | `programs/allocator_ops.sabre` |
| `allocator.sabre` | `operation_alloc_zeroed` | `programs/allocator_ops.sabre` |
| `allocator.sabre` | `is_allocator_operation` | `programs/allocator_ops.sabre` |
| `allocator.sabre` | `allocator_operation_name` | `programs/allocator_ops.sabre` |
| `allocator.sabre` | `allocator_vtable_fields` | `programs/allocator_ops.sabre` |
| `allocator.sabre` | `vtable_reads_per_allocation` | `programs/allocator_ops.sabre` |
| `allocator.sabre` | `allocation_failure_message` | `programs/allocator_ops.sabre` |
| `format.sabre` | `decimal_digits` | `programs/format_decimal_digits.sabre` |
| `format.sabre` | `hex_digits` | `programs/format_hex_digits.sabre` |
| `format.sabre` | `signed_decimal_bytes` | `programs/format_bytes.sabre` |
| `format.sabre` | `panic_line_bytes` | `programs/format_bytes.sabre` |
| `sync.sabre` | `default_ordering` | `programs/sync_ordering_names.sabre` |
| `sync.sabre` | `ordering_name` | `programs/sync_ordering_names.sabre` |
| `sync.sabre` | `ordering_allows_load` | `programs/sync_ordering_table.sabre` |
| `sync.sabre` | `ordering_allows_store` | `programs/sync_ordering_table.sabre` |
| `sync.sabre` | `ordering_has_acquire` | `programs/sync_ordering_semantics.sabre` |
| `sync.sabre` | `ordering_has_release` | `programs/sync_ordering_semantics.sabre` |
| `sync.sabre` | `ordering_has_total_order` | `programs/sync_ordering_semantics.sabre` |
| `sync.sabre` | `accesses_conflict` | `programs/sync_race.sabre` |
| `sync.sabre` | `accesses_are_ordered` | `programs/sync_race.sabre` |
| `sync.sabre` | `is_data_race` | `programs/sync_race.sabre` |
| `wait.sabre` | `wait_result_name` | `programs/wait_rules.sabre` |
| `wait.sabre` | `wait_address_is_aligned` | `programs/wait_rules.sabre` |
| `wait.sabre` | `wait_values_differ` | `programs/wait_rules.sabre` |
| `wait.sabre` | `wake_requires_waiter` | `programs/wait_rules.sabre` |
| `thread.sabre` | `tls_destructor_rounds` | `programs/thread_state.sabre` |
| `thread.sabre` | `tls_initial_value` | `programs/thread_state.sabre` |
| `thread.sabre` | `tls_key_delete_runs_destructors` | `programs/thread_state.sabre` |
| `thread.sabre` | `tls_destructors_run` | `programs/thread_state.sabre` |
| `thread.sabre` | `join_is_valid` | `programs/thread_state.sabre` |

All 58 exposed routines are covered. The variants they dispatch on
(`PanicPayload`, `TrapReason`, `AtomicOrdering`, `WaitResult`,
`ThreadExitKind`) are exercised through every case. `PanicInfo` and
`AllocatorVTable` are data declarations with no routine, so no probe uses
them.

Edge cases covered: exit values 0, 255, 256, -1 and -256; every trap reason;
every ordering in every table column; payload kinds that own memory and kinds
that do not; alignment 0, non-powers of two, and the highest tested power of
two (2^62); the last size that rounds without overflowing `I64::MAX` and one
past it; zero sizes; 4-byte wait-address alignment; and non-zero flags other
than 1.

## Limits

- A stage0 value is one 64-bit word, so the probes check pure rules only.
  Actual allocation, thread creation, waits, TLS storage and I/O need foreign
  calls the seed does not have.
- `is_valid_alignment(2^63)` is not probed: the routine computes `align - 1`,
  which is a checked subtraction that traps on `I64::MIN`. The highest tested
  power of two is 2^62.
- `rounding_fits` and `align_up` are not probed with alignment 0: `mask` is
  then -1 and `I64::MAX - mask` overflows, which traps. Alignment 0 is
  invalid input (rejected by `is_valid_alignment`).
- `align_stack` and `stack_probe_pages` are probed with ordinary pointers and
  sizes, not near `I64::MAX`, where the routines would trap or wrap by their
  own comments.
- Text routines are compared by content; the probes cannot check rendered
  output because stage0 cannot build a `Text` value.

## stage0 limits that shape these programs

Documented in `bootstrap/stage0/README.md`:

- At most 4 parameters per routine, 8 arguments per call, 128 routines and 32
  live bindings in one flat table.
- The source text is read into a 4096-byte buffer, so probes are split by
  unit (and `memory`, `format` and `sync` into several files). The largest
  probe is `sync_race.sabre`, 3939 bytes.
- Arrays and variant values live on a 4096-byte bump-allocated heap.
- Text values are limited to 32 descriptors; probes with many string
  expectations keep below that.
