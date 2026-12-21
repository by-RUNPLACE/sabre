# tests/tools

Unit tests for the SABRE toolchain sources in `tools/src`. Each program embeds
routines verbatim from one source unit (module header omitted: stage0 has no
module linking and the first unit is the entry), then a `unit main()` that
calls them and compares every result with a hand-computed expected value. The
exit code is the number of failed checks: 0 means every check passed.

These units are parse-checked by the seed, but nothing else executed their
routines. These programs do.

## Run

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/tools/run_tools_tests.ps1
```

The seed must exist at `bootstrap/stage0/seed.exe`. Generate it once with:

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
```

The runner executes every `programs/*.sabre` from the repository root, prints
`PASS` or `FAIL` per program, prints a final count, and exits non-zero when any
program fails (or when the seed or the programs are missing).

One program can also be run directly:

```
bootstrap\stage0\seed.exe tests\tools\programs\cli_args_lookup.sabre
echo $LASTEXITCODE
```

## Recorded result

2026-12-21, Windows, Windows PowerShell 5.1, with the current
`bootstrap/stage0/seed.exe`:

```
26 passed, 0 failed, 26 programs run
```

Exit code 0. Every probe was also proved non-vacuous: a temporary copy of each
program with one expectation changed exits non-zero (24 probes by flipping the
first 0/1 expectation, 2 by hand: `sabre_cli_args_positional` and
`sabre_cli_lookup_b`). The `tests/packages` suite records the same check for
its own 30 probes.

## Coverage

| Source unit | Routines | Programs |
| --- | --- | --- |
| `tools/src/cli_args.sabre` | `argument_count`, `argument_at`, `first_word` | `programs/cli_args_access.sabre` |
| | `argument_index`, `has_flag`, `flag_count`, `is_separator`, `separator_index` | `programs/cli_args_lookup.sabre` |
| | `option_value_index`, `value_of_option`, `has_option_value` | `programs/cli_args_options.sabre` |
| `tools/src/cli_exit.sabre` | all six exit helpers | `programs/cli_exit_codes.sabre` |
| `tools/src/sabre_cli.sabre` | 17 `cmd_*` ids | `programs/sabre_cli_ids.sabre` |
| | `command_id` (split by word length) | `programs/sabre_cli_lookup_a.sabre`, `_b`, `_c` |
| `tools/src/sabre_cli_args.sabre` | `global_flag` | `programs/sabre_cli_args_flags.sabre` |
| | `global_value_option`, `manifest_path`, `color` | `programs/sabre_cli_args_global_values.sabre` |
| | `offline`, `json_output`, `verbose`, `help_requested`, `version_requested` | `programs/sabre_cli_args_global.sabre` |
| | `color_mode` | `programs/sabre_cli_args_color_mode.sabre` |
| | `command_index` | `programs/sabre_cli_args_index.sabre` |
| | `positional` | `programs/sabre_cli_args_positional.sabre` |
| | `command_of` | `programs/sabre_cli_args_command.sabre` |
| | `library`, `release`, `target`, `jobs`, `check_only` | `programs/sabre_cli_args_command_options.sabre` |
| `tools/src/sabre_cli_dispatch.sabre` | 17 handler and 7 error ids | `programs/sabre_cli_dispatch_ids.sabre` |
| | `handler_for` | `programs/sabre_cli_dispatch_handler.sabre` |
| | `usage_for`, `required_error_for`, `error_for` | `programs/sabre_cli_dispatch_errors.sabre` |
| `tools/src/sabrec_cli.sabre` | 9 `cmd_*` ids | `programs/sabrec_cli_ids.sabre` |
| | `command_id`, `command_of` | `programs/sabrec_cli_lookup.sabre` |
| `tools/src/sabrec_cli_args.sabre` | `output`, `target`, `emit`, `diagnostics_json`, `json_output` | `programs/sabrec_cli_args_emit.sabre` |
| | `emit_id` | `programs/sabrec_cli_args_emit_id.sabre` |
| | `inspect_topic`, `inspect_topic_id`, `program_argument_start`, `version_requested`, `help_requested` | `programs/sabrec_cli_args_inspect.sabre` |
| `tools/src/sabrec_cli_dispatch.sabre` | 9 handler and 6 error ids | `programs/sabrec_cli_dispatch_ids.sabre` |
| | `handler_for`, `usage_for`, `required_error_for`, `error_for` | `programs/sabrec_cli_dispatch_map.sabre` |

## stage0 limits that shape these programs

- The source text is read into a 4096-byte buffer. Every probe is smaller.
- Text values are limited to 32 descriptors; every Text literal parsed counts,
  and a routine body is parsed again on every call. Probes are split so each
  stays under the cap (the largest programs are around 3.4 KB).
- At most 32 bindings live at once, and a binding shadows a routine of the same
  name: probes name Text bindings so they do not shadow the routine under test
  (`vFlag`, not `verbose`).
- Numeric exit checks use the seed's documented trap behavior; nothing here
  indexes an out-of-range element or divides by zero.
