# targets

Target-specific backend notes. The target description is data in the compiler:
register file, ABI, instruction selection tables and object format.

| Target | Triple | Object | State |
| --- | --- | --- | --- |
| Windows x64 | `x86_64-windows` | PE32+ | hand-encoded seed and runnable native subset |
| Linux x64 | `x86_64-linux` | ELF64 | native subset emission and assembler probe |
| Windows ARM64 | `aarch64-windows` | PE32+ | native subset executed on a hosted Windows ARM64 runner |
| Linux ARM64 | `aarch64-linux` | ELF64 | native subset emission and encoder probe |
| macOS ARM64 | `aarch64-macos` | Mach-O | source-to-object I32 entry subset, plus branch relocations in the object writer |
| WebAssembly | `wasm32` | WASM | I32 or Unit entry programs with typed locals, loops and `select` compile to modules and run in a WebAssembly engine |
| Freestanding x64 | `x86_64-none` | ELF64 | OS-independent I32 leaf objects. Startup and freestanding runtime pending. |
| Freestanding ARM64 | `aarch64-none` | ELF64 | OS-independent I32 leaf objects. Startup and freestanding runtime pending. |
| macOS x64 | `x86_64-macos` | Mach-O | source-to-object I32 entry subset, plus branch relocations in the object writer |

Rules:

- A target is only listed as supported when the conformance suite runs on it.
- Adding a target must not fork the frontend. If a change requires rewriting
  semantic analysis, the architecture is wrong.
- ABI details live in `../specification/abi.md`.

`windows-x64/` holds the current target notes and the target program. Per-target
directories are added as each backend is written.
