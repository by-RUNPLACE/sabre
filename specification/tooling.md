# Tooling interfaces

Specification version 0.1. Author: Maatsuh - by RUN PLACE.

This file defines the contracts between SABRE tools. Implementation status is
tracked separately in STATUS.md; nothing here is claimed as implemented.

## Command line

### `sabre` - project CLI

```
sabre new <name> [--library]
sabre build [--release] [--target <triple>] [--jobs <n>]
sabre run [--] [program arguments]
sabre test [filter]
sabre check
sabre clean
sabre add <package>[@<version>]
sabre remove <package>
sabre update [package]
sabre install
sabre publish
sabre doc [--json]
sabre fmt [--check]
sabre audit
sabre tree
sabre context
```

Global options: `--manifest-path <file>`, `--offline`, `--json`, `--verbose`,
`--color <auto|always|never>`, `--help`, `--version`.

Every command that touches the network has an offline behavior with a clear
error, never a silent fallback. Every command supports `--json` with a stable
schema except `run` (which streams the program's own output).

### `sabrec` - compiler

```
sabrec build <file.sabre> [-o <output>] [--target <triple>] [--emit <obj|exe|ir|ast|json>]
sabrec check [--diagnostics=json] <path>
sabrec run <file.sabre> [--] [args]
sabrec explain <id|topic> [--json]
sabrec inspect <file.sabre> [symbols|types|imports|ownership|references|signatures]
sabrec symbols <file.sabre> [--json]
sabrec ast <file.sabre> [--json]
sabrec ir <file.sabre> [--json]
```

`--version` prints:

```
sabrec 0.1.0 - SABRE compiler
SABRE by Maatsuh, by RUN PLACE (by.run.place)
target: x86_64-windows
```

All tools print the same attribution in `--help`.

## Package manifest

`sabre.json` at the package root:

```json
{
  "schema": 1,
  "name": "sabre-json",
  "version": "0.1.0",
  "authors": ["Maatsuh <mat@by.run.place>"],
  "organization": "by RUN PLACE",
  "description": "JSON parsing and encoding for SABRE",
  "license": "BRPL-1.0",
  "entry": "src/lib.sabre",
  "paths": { "source": "src", "tests": "tests", "docs": "docs" },
  "dependencies": {
    "sabre-text": "^0.1.0"
  },
  "devDependencies": {},
  "profiles": {
    "debug":   { "optimize": "none", "debugInfo": true, "overflow": "trap" },
    "release": { "optimize": "full", "debugInfo": false, "overflow": "trap" }
  }
}
```

Rules:

- `name`: kebab-case, unique in the registry.
- `version`: semantic versioning `MAJOR.MINOR.PATCH[-pre][+build]`.
- `entry`: file containing the package's root module.
- Dependencies use ranges: `^1.2.3`, `~1.2.3`, `>=1.2.3 <2.0.0`, `1.2.3`,
  or a local path `{ "path": "../other" }`.
- Unknown fields are an error in schema 1.
- Workspaces list member paths under `"workspace": ["packages/a", ...]`.

## Lockfile

`sabre.lock.json` is generated and committed:

```json
{
  "schema": 1,
  "packages": [
    {
      "name": "sabre-text",
      "version": "0.1.2",
      "source": "registry",
      "integrity": "sha256-<hex>",
      "dependencies": []
    }
  ]
}
```

Resolution is a deterministic topological order. Integrity hashes are verified
on every build. A lockfile never resolves to a different version silently:
`sabre update` changes it explicitly.

## Registry interface

The registry is an HTTP service defined by this interface:

```
GET /index/<name>              -> version list with checksums
GET /packages/<name>/<ver>.tar  -> package archive
PUT /packages/<name>/<ver>      -> publish (authenticated)
DELETE /packages/<name>/<ver>   -> yank (authenticated)
```

Archives are tar files containing `sabre.json`, `sabre.lock.json` (optional),
sources and an `integrity` file. Published packages are content-addressed by
SHA-256 and may carry a detached signature. The client rejects a package whose
hash or signature does not match the index.

## Language server

`sabre-lsp` speaks JSON-RPC over stdio (LSP 3.17). Supported capabilities:

- incremental text synchronization;
- diagnostics (push and pull);
- completion with snippets;
- hover with type and documentation;
- go to definition, declaration, implementation;
- find references, document highlights;
- rename (including prepareRename);
- document and workspace symbols;
- signature help;
- code actions (machine-applicable diagnostics suggestions);
- formatting and range formatting;
- semantic tokens and inlay hints;
- folding ranges;
- workspace configuration from `sabre.context.json`.

The server is stateless across files except for the project index. An AI client
can use it exactly like an editor.

## Project context file

`sabre context` writes `sabre.context.json`, the machine-readable description
of a project for agents:

```json
{
  "schema": 1,
  "language": { "name": "SABRE", "version": "0.1" },
  "compiler": { "name": "sabrec", "version": "0.1.0", "commit": "..." },
  "project": { "name": "sabre", "root": "C:/work/sabre", "manifest": "sabre.json" },
  "targets": ["x86_64-windows"],
  "dependencies": [ { "name": "sabre-text", "version": "0.1.2" } ],
  "architecture": {
    "entryPoints": ["compiler/selfhost/main.sabre"],
    "modules": [ { "path": "standard/core", "modules": ["console", "memory"] } ]
  },
  "conventions": {
    "indent": 4,
    "naming": "specification/lexical.md",
    "formattedBy": "sabre fmt"
  },
  "configuration": { "profiles": ["debug", "release"] },
  "libraries": ["standard/core", "standard/collections"]
}
```

Agents must be able to answer "where is the entry point", "which target is
configured", "which libraries are available" and "which conventions apply"
from this file without scanning the repository.

## Documentation output

`sabredoc` reads real declarations from a compiled project and writes:

- human pages: one page per module and one index;
- `--json`: `api.json` with

```json
{
  "schema": 1,
  "package": { "name": "sabre-json", "version": "0.1.0" },
  "modules": [
    {
      "name": "json",
      "symbols": [
        {
          "name": "parse",
          "kind": "routine",
          "signature": "routine parse(borrow text: Text) -> Result<Value, ParseError>",
          "contracts": [],
          "documentation": "..."
        }
      ]
    }
  ],
  "dependencyGraph": [ { "from": "json", "to": "text" } ],
  "diagnosticsSchema": "specification/diagnostics.md"
}
```

Documentation is generated from the AST, never from comments alone. A symbol
without a doc comment is still listed with an empty documentation string.

## Formatter

`sabre fmt` is canonical and idempotent:

- 4 spaces per level, no tabs;
- one statement per line, semicolons kept;
- opening brace on the same line for declarations and control flow;
- binary operators surrounded by one space; unary operators attached;
- one blank line between top-level declarations, none inside blocks except
  between logical groups;
- max line width 100; longer argument lists break one per line with a trailing
  comma;
- `select` arms separated by a blank line when their bodies are multiline;
- comments preserved verbatim in place.

The formatter refuses to format a file with syntax errors and never changes
token order. `--check` exits 1 if any file would change.

## Test runner

`sabretest` (also `sabre test`) discovers every `check "name" { ... }` block,
runs each in isolation, and reports:

```
PASS  addition
FAIL  parser::empty input
       tests/parser.sabre:12:5: expected 1, found 0
1 passed, 1 failed
```

Exit codes: 0 all passed, 1 failures, 2 internal error. `--json` emits one
record per test with name, file, span, status, message and duration.

## Debugger and profiler

`sabre-debug` consumes DWARF line tables and type information. On Windows it
uses the Debug API; on Linux, `ptrace`. `sabre-prof` is a sampling profiler
using the same symbols. Both are separate executables with stable machine
readable output; their protocols are versioned with the compiler.

## Static analysis

`sabre-analyze` runs lint rules over the AST and typed IR. Rules have stable
identifiers (`L001` unused import, ...), severity, explanation and optional
automatic fix. Rules never rewrite source without an explicit `--fix`.
