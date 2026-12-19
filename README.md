# SABRE

SABRE is a compiled, statically typed programming language with its own
compiler, runtime, standard library and toolchain. It is designed for systems,
applications, games, web services, AI and embedded targets without depending on
another language as its foundation.

**SABRE - by Maatsuh, by RUN PLACE (by.run.place).**

- Language: SABRE
- Source extension: `.sabre`
- Compiler: `sabrec`
- Package manager and CLI: `sabre`
- Runtime: Sabre Runtime
- Standard library: Sabre Core and the Sabre Standard Library
- Author: Maatsuh
- Organization: by RUN PLACE
- Organization identifier: by.run.place

## Principles

1. **Independence.** SABRE is built from machine code upward. No C, C++, Rust,
   Zig, Go, Python, Java, JavaScript, TypeScript, LLVM, or any other existing
   language is used as its implementation language or foundation. Assembly is
   also excluded: the bootstrap is hand-encoded machine code.
2. **Safety by construction.** Ownership, borrow checking, initialization
   analysis and data-race freedom are part of the type system.
3. **Native execution.** SABRE compiles to native machine code. No interpreter,
   no transpiler, no VM in the final pipeline.
4. **AI-first.** The grammar, diagnostics, project context and tooling are
   machine-readable by design.
5. **One identity.** The syntax, naming and design are SABRE's own.

## Status

This repository is at the **bootstrap** stage. The only executable artifact is
`bootstrap/stage0/seed.exe`, generated from a hand-encoded machine-code listing:
a PE32+ Windows executable that parses a small SABRE subset (integer
expressions, `value`/`change` bindings, assignment, `give`) and evaluates it.

SABRE is **not** self-hosted yet. The final compiler, standard library and
tools are specified but not implemented. See [STATUS.md](STATUS.md) for the
subsystem-by-subsystem state.

## Repository map

| Path | Contents |
| --- | --- |
| `bootstrap/` | machine-code seed and the bootstrap chain |
| `specification/` | normative language, ABI and tooling specification |
| `compiler/` | compiler architecture; `selfhost/` for the SABRE implementation |
| `runtime/` | runtime design and platform layer |
| `standard/` | standard library modules |
| `tools/` | CLI, formatter, test runner, LSP, docs, debugger |
| `targets/` | per-architecture backend notes |
| `tests/` | unit, end-to-end and compile-fail tests |
| `examples/` | SABRE programs |
| `benchmarks/` | benchmark methodology and data |
| `packages/` | local package workspace |
| `selfhost/` | self-hosted compiler stages |
| `docs/` | project documentation |
| `.github/workflows/` | CI |

## Quick start

Requirements for the bootstrap: Windows 10/11 x64 and PowerShell (only to
write bytes to disk). No compiler, assembler or SDK is needed.

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
bootstrap/stage0/seed.exe
echo $LASTEXITCODE   # 46 for the built-in test program
```

Read [bootstrap/README.md](bootstrap/README.md) and
[bootstrap/stage0/README.md](bootstrap/stage0/README.md) before changing
machine code.

## Documentation

- [Specification](specification/README.md) - the language and its interfaces.
- [Bootstrap](bootstrap/README.md) - chain of trust and external dependencies.
- [Status](STATUS.md) - what is implemented, tested or planned.
- [Contributing](CONTRIBUTING.md) - workflow and rules.
- [Agents](AGENTS.md) - instructions for AI contributors.
- [Changelog](CHANGELOG.md)

## License

MIT. See [LICENSE](LICENSE).
