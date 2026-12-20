# tools

SABRE's official toolchain. Every tool is written in SABRE once the compiler
can build it; during bootstrap only the documented machine-code seed exists.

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

Status: not implemented. See `../STATUS.md`.
