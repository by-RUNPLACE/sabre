# Changelog

All notable changes to SABRE are recorded here. The format follows Keep a
Changelog; versions follow semantic versioning.

## [Unreleased]

### Added

- Bootstrap stage0: hand-encoded x86-64 PE32+ seed for Windows, written in
  machine code with no assembler.
- stage0 SABRE Core subset: `unit` declarations, blocks, `value`/`change`
  bindings with optional type annotations, assignment, `give`, identifiers,
  integer expressions with `+ - * /`, precedence and parentheses, comparison
  operators `== != < <= > >=`, `repeat condition { ... }` with binding scope
  restoration per iteration, `select` with integer literal and wildcard
  patterns, and parameterless `routine` declarations with real calls and
  returns through an explicit call stack.
- `Text` literals with static descriptors, `console.write`, and expression
  statements.
- Structured `parse error` path with exit code 1.
- Language specification draft 0.1: grammar, lexical structure, types,
  ownership, semantics, ABI, diagnostics and tooling interfaces.
- Repository documentation: README, AGENTS, CLAUDE, STATUS, CONTRIBUTING.
- Symbol table in the seed's writable section for up to 32 bindings.

### Verified

- 19/19 stage0 programs evaluated to the expected exit codes, including
  comparison operators and `repeat` loops.
- 3/3 invalid programs rejected with `SABRE: parse error` and exit code 1.
- Windows x64 PE image loads and runs with a fixed image base.

### Known limitations

- No compiler, runtime, standard library, package manager, LSP or tooling
  implementation yet.
- stage0 covers a small subset of SABRE; see STATUS.md.
- Windows PE only; Linux ELF is specified but not implemented.
- Not self-hosted.
