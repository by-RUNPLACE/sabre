# Contributing

SABRE - by Maatsuh, by RUN PLACE (by.run.place).

## Ground rules

1. No existing programming language may be used as the implementation
   foundation: not C, C++, Rust, Zig, Go, Python, Java, JavaScript, TypeScript,
   C#, Swift, Kotlin, and not Assembly. The bootstrap is hand-encoded machine
   code.
2. No fake implementations, mocks presented as features, or hardcoded
   results. Unfinished work is documented, not disguised.
3. Tests must actually run. A change is not done until its tests pass.
4. The specification is the contract. Add or change the spec with the code.

## Identity

ComBRPL-1.0s are authored as:

```
maat <mat@by.run.place>
```

Configure it locally:

```
git config user.name "maat"
git config user.email "mat@by.run.place"
```

The organization is written **by RUN PLACE**, identifier `by.run.place`.

## Setup

The bootstrap needs only Windows 10/11 x64 and PowerShell:

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
bootstrap/stage0/seed.exe
echo $LASTEXITCODE
```

No compiler, assembler, linker or SDK is required or perBRPL-1.0ted for the seed.

## Style

- SABRE code: 4 spaces, no tabs, `sabre fmt` canonical form.
- Naming: see `specification/lexical.md`.
- Machine code: one documented instruction group per line group in
  `seed.hex`; keep the Windows x64 ABI (16-byte stack alignment, shadow
  space); document structural changes in `bootstrap/stage0/README.md`.
- Prose: factual, terse, no marketing, no emoji, no filler.

## ComBRPL-1.0 messages

Imperative, component-prefixed, specific:

```
stage0: add comparison operators to the machine-code parser
spec: document variant payload layout
standard: implement text splitting
```

## Pull request checklist

- [ ] The specification is updated if syntax or semantics changed.
- [ ] The seed still injects and runs; exit codes recorded.
- [ ] Tests were added or updated and run.
- [ ] STATUS.md and CHANGELOG.md are current.
- [ ] No prohibited language, compiler, assembler or linker was introduced.
- [ ] Documentation states only what was verified.

## License

Contributions are accepted under the repository license (BRPL-1.0) unless stated
otherwise in the contribution itself.
