# targets

Target-specific backend notes. The target description is data in the compiler:
register file, ABI, instruction selection tables and object format.

| Target | Triple | Object | State |
| --- | --- | --- | --- |
| Windows x64 | `x86_64-windows` | PE32+ | seed exists (hand-built) |
| Linux x64 | `x86_64-linux` | ELF64 | specified |
| Windows ARM64 | `aarch64-windows` | PE32+ | planned |
| Linux ARM64 | `aarch64-linux` | ELF64 | planned |
| macOS ARM64 | `aarch64-macos` | Mach-O | planned |
| WebAssembly | `wasm32` | WASM | planned |
| Freestanding | `x86_64-none` | ELF64 | planned |

Rules:

- A target is only listed as supported when the conformance suite runs on it.
- Adding a target must not fork the frontend. If a change requires rewriting
  semantic analysis, the architecture is wrong.
- ABI details live in `../specification/abi.md`.

`windows-x64/` holds the current target notes and the target program. Per-target
directories are added as each backend is written.
