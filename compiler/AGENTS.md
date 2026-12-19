# AGENTS - compiler

Read `../AGENTS.md` first. Rules specific to this directory:

- The compiler architecture is a staged pipeline: lexer, parser, AST,
  resolver, type checker, ownership analysis, IR, optimizer, instruction
  selection, register allocation, code generation, object writer, linker.
  Every stage has its own tests.
- No LLVM, no Clang, no GCC backend, no transpilation to C, C++, Rust or any
  other language. Native machine code only.
- The bootstrap compiler is confined to `../bootstrap/`. Do not grow a second
  implementation elsewhere.
- The final compiler is written in SABRE (`selfhost/`). Until it is, do not
  describe it as self-hosted.
- Optimizations must be real transformations with tests showing the before and
  after IR. Never claim an optimization from a flag name.
- Every diagnostic has a stable identifier from
  `../specification/diagnostics.md`.
