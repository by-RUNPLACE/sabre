# SABRE

SABRE is a compiled, statically typed programming language for systems and
application software: operating systems, services, games, desktop and mobile
applications, AI, and embedded targets.

## Design

- **Explicit ownership.** Every value has one owner. Parameters and bindings
  declare whether they borrow, mutate or take a value, and cleanup is
  deterministic: no tracing garbage collector.
- **Native execution.** SABRE compiles to machine code for the target. The
  final pipeline has no interpreter, no virtual machine and no translation to
  another language.
- **Static checking.** Types, initialization, borrows and data races are
  checked before the program runs. Unsafe operations are explicit and local.
- **One way to say it.** A small keyword set, consistent punctuation and a
  canonical formatter. `give`, not five spellings of return.
- **AI-first interfaces.** Every compiler message is structured, every project
  can describe itself in a machine-readable context file, and the toolchain
  speaks LSP.

```
record User {
    name: Text;
    age: U32;
}

extend User {
    routine describe(borrow self) -> Text {
        give "User: " + self.name;
    }
}

unit main() -> I32 {
    value user = User { name: "Ada", age: 36 };
    console.write(user.describe());
    give 0;
}
```

## Toolchain

| Tool | Role |
| --- | --- |
| `sabrec` | compiler |
| `sabre` | project CLI and package manager |
| `sabre-asm` | assembler |
| `sabre-link` | linker |
| `sabre-fmt` | formatter |
| `sabre-test` | test runner |
| `sabre-doc` | documentation generator |
| `sabre-lsp` | language server |
| `sabre-debug` | debugger |
| `sabre-prof` | profiler |
| `sabre-analyze` | static analyzer |

SABRE also owns its assembler, linker, runtime and standard library.

## Current state

The project is at the bootstrap stage. `bootstrap/stage0/` contains a working
hand-encoded Windows PE32+ interpreter for a growing subset of SABRE: integer
and Text/Char values, bindings with block scoping, assignment, control flow
(`repeat`, `select` with literal, binding, array and variant patterns),
routines and recursion, records, variants with payload fields, `defer`,
`unsafe`, arrays with bounds checks, Text concatenation, file I/O and
comments. The seed's `--native` mode compiles a subset of I32 programs with
recursive routines and definite initialization into Windows x64/ARM64 PE32+ or
Linux x64/AArch64 ELF64 images. These four native targets have executed the
bootstrap test programs.

The SABRE-written compiler tokenizes, parses and checks scalar programs
across explicitly supplied modules.
Its entry subset lowers integer, Bool, Char and Unit code, inlined
calls and direct tail recursion through HIR and the SABRE assembler. The SABRE linker emits Windows PE and Linux ELF
executables. The same frontend supports separate scalar recursive functions
in Windows PE, Linux ELF, macOS Mach-O, freestanding ELF objects and executable
WebAssembly modules.
The full compiler, native
runtime, CLI and package manager remain under development. A self-hosted
rebuild is pending.

See [STATUS.md](STATUS.md) for the subsystem-by-subsystem state.

## Repository layout

| Path | Contents |
| --- | --- |
| `bootstrap/` | machine-code seed and bootstrap chain |
| `specification/` | language, ABI and tooling specification |
| `compiler/` | compiler architecture and the SABRE implementation |
| `runtime/` | runtime and platform layer |
| `standard/` | standard library design notes |
| `stdlib/` | standard library modules |
| `assembler/` | SABRE assembler source |
| `linker/` | SABRE linker and PE, ELF and Mach-O writers |
| `packages/` | package manager source |
| `tools/` | official toolchain |
| `targets/` | per-architecture backend notes |
| `tests/` | stage0 harness and specification conformance cases |
| `examples/` | SABRE programs |
| `benchmarks/` | benchmark methodology and results |
| `selfhost/` | self-hosted compiler stages |
| `docs/` | project documentation |

## Bootstrap quick start

Windows 10/11 x64 and PowerShell are enough; no SDK is needed to run the seed.
The [Linux x64 seed](bootstrap/stage0/README.md#linux-x64-host) runs the
same interpreter and native compiler through direct Linux system calls.

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
bootstrap/stage0/seed.exe
echo $LASTEXITCODE
```

The built-in test program exits with 46. To run the stage0 test suite:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/stage0/run_tests.ps1
```

To build a program through the compiler and linker written in SABRE:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/bundle_frontend.ps1 -Output sabrec.sabre
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/bundle_pe_linker.ps1 -Output sabre-pe.sabre
bootstrap/stage0/seed.exe sabrec.sabre --emit-entry x86_64-windows examples/stage0/native_entry.sabre entry.bin
bootstrap/stage0/seed.exe sabre-pe.sabre x86_64-windows entry.bin example.exe
.\example.exe
echo $LASTEXITCODE
```

The example exits with 42. The [compiler guide](compiler/README.md) describes
the accepted entry subset and the other output targets.

## Documentation

- [Specification](specification/README.md)
- [Bootstrap](bootstrap/README.md)
- [Assembler](assembler/README.md)
- [Linker](linker/README.md)
- [Status](STATUS.md)
- [Contributing](CONTRIBUTING.md)
- [Changelog](CHANGELOG.md)

## License

BRPL-1.0. See [LICENSE](LICENSE).
