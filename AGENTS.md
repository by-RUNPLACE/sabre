# AGENTS.md

Instructions for AI agents working in this repository. Humans should read
[CONTRIBUTING.md](CONTRIBUTING.md); the same rules apply.

## Identity

- Author: Maatsuh
- Organization: **by RUN PLACE** (always with the lowercase `by`), identifier
  `by.run.place`
- Git identity: `maat <mat@by.run.place>`
- Attribution line: `SABRE - by Maatsuh, by RUN PLACE`

Never rename the organization, the author or the project.

## Read first

1. `README.md` - what exists.
2. `STATUS.md` - what is actually done. Do not trust a component because a
   directory exists.
3. `specification/README.md` - the language contract.
4. `bootstrap/README.md` - how the bootstrap is built.

## Non-negotiable rules

1. **No existing programming language as a foundation.** This includes C,
   C++, Rust, Zig, Go, Python, Java, JavaScript, TypeScript, C#, Swift, Kotlin
   and Assembly. The bootstrap is hand-encoded machine code.
2. **No fake work.** Do not add stubs, mocks, placeholder commands or
   hardcoded results that pretend to be features. A component that cannot be
   finished gets a specification and a concrete plan, not a fake.
3. **Tests before claims.** Never report a feature as working without running
   it. Record the command and the result.
4. **The specification is the contract.** New syntax or semantics goes into
   `specification/` before or with the implementation.
5. **Keep the project compilable.** The seed must always build and run.
6. **Do not claim self-hosting** until a SABRE compiler rebuilt by itself is
   demonstrated.

## Machine code rules

- `bootstrap/stage0/seed.hex` is the source of truth. `seed.exe` is generated
  and ignored by git. Never patch the executable by hand as a fix.
- There is no assembler step. Bytes are written directly.
- Every instruction added to `seed.hex` carries an address and mnemonic
  comment. Structural changes are documented in `bootstrap/stage0/README.md`.
- Keep the Windows x64 ABI: 16-byte stack alignment before every call and 32
  bytes of shadow space.
- Reuse the documented IAT entries; adding imports means editing `.idata`
  coherently.
- Verify with the injector and by running the executable. Record exit codes.

## Language and code rules

- SABRE source uses the official naming conventions in
  `specification/lexical.md`.
- No feature outside the specification. If the design needs a new keyword, add
  it to the grammar, the lexical keyword table and the semantics document.
- The formatter is canonical: code in this repository is written as
  `sabre fmt` would write it (4 spaces, no tabs).
- Do not introduce a dependency on an existing compiler or assembler.
- Standard library and tools are written in SABRE. During bootstrap, the only
  non-SABRE component allowed is the documented machine-code stage0.

## Documentation rules

- Write facts: commands, paths, limits, decisions. No filler introductions, no
  marketing, no repeated summaries.
- Do not create a Markdown file that only repeats another file. Link instead.
- Use the voice of an engineer describing a system. Avoid stock AI phrasing
  ("In today's fast-paced world", "delve", "it is worth noting", "comprehensive
  solution") and avoid emoji.
- Update `STATUS.md` and `CHANGELOG.md` in the same change that alters state.
- Do not document a capability that does not exist.

## Workflow

```
# edit bootstrap/stage0/seed.hex
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
bootstrap/stage0/seed.exe
echo $LASTEXITCODE
```

Commit messages are imperative and specific:

```
stage0: parse repeat loops in machine code
spec: define contract object layout
tools: add sabre fmt check mode
```

## Where not to guess

- Current stage0 subset: `bootstrap/stage0/README.md`.
- Subsystem status: `STATUS.md`.
- Open design questions: `specification/README.md`.
- Target details: `specification/abi.md` and `targets/`.
