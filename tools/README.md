# tools

SABRE's toolchain is written in SABRE and runs on the documented
machine-code seed during bootstrap.

| Tool | Purpose |
| --- | --- |
| `sabre` | project CLI: new, build, run, test, check, add, remove, update, install, publish, doc, fmt, audit, tree, context |
| `sabrec` | compiler driver: build, check, run, explain, inspect, symbols, ast, ir |
| `sabre-asm` | assembler |
| `sabre-link` | linker |
| `sabre-fmt` | canonical formatter |
| `sabre-test` | test runner |
| `sabre-doc` | documentation generator (human and JSON) |
| `sabre-lsp` | language server (LSP 3.17 over stdio) |
| `sabre-debug` | debugger |
| `sabre-prof` | sampling profiler |
| `sabre-analyze` | static analyzer |

Interfaces are specified in `../specification/tooling.md`. Commands must do
real work; output schemas are stable and versioned.

## Source

`src/` defines the command-line surface of `sabre` and `sabrec` in SABRE:

| Unit | Contents |
| --- | --- |
| `src/cli_args.sabre` | argument helpers over `[Text]`: `argument_count`, `argument_at`, `argument_index`, `has_flag`, `flag_count`, `option_value_index`, `value_of_option`, `has_option_value`, `is_separator`, `separator_index`, `first_word` |
| `src/cli_exit.sabre` | exit code constants 0/1/2, test-run mapping and predicates |
| `src/sabre_cli.sabre` | `sabre` subcommand ids and word lookup |
| `src/sabre_cli_args.sabre` | `sabre` global and command option accessors, subcommand position |
| `src/sabre_cli_dispatch.sabre` | `sabre` handler, usage and error ids and the subcommand mappings |
| `src/sabrec_cli.sabre` | `sabrec` subcommand ids and word lookup |
| `src/sabrec_cli_args.sabre` | `sabrec` option accessors (`-o`, `--target`, `--emit`, `--diagnostics=json`, ...) |
| `src/sabrec_cli_dispatch.sabre` | `sabrec` handler, usage and error ids and the subcommand mappings |

These units define command names, option parsing and dispatch tables.
The bundled compiler runs `--tokens`, `--check-syntax`,
`--emit-entry` and `--emit-wasm`. The assembler and executable or object
writers use separate SABRE entry commands. Package orchestration,
formatting, test discovery and language server integration remain in
development.
[Compiler](../compiler/README.md)
[Assembler](../assembler/README.md)
[Linker](../linker/README.md)
[Project status](../STATUS.md)
