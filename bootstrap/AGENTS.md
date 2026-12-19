# AGENTS - bootstrap

Read `../AGENTS.md` first. Rules specific to this directory:

- Only hand-encoded machine code. No Assembly source, no assembler, no linker,
  no compiler. `stage0/seed.hex` is the source of truth.
- The injector writes bytes; it is not part of the language. Do not move
  language logic into it.
- Keep the Windows x64 ABI: 16-byte stack alignment before calls, 32 bytes of
  shadow space.
- Every instruction group in `seed.hex` has an address and mnemonic comment.
  Structural layout lives in `stage0/README.md` and must be updated in the same
  change.
- A change is accepted only after injecting and running the seed with recorded
  exit codes.
- The stage0 subset must remain a subset of `../specification/`. Never invent
  syntax that the specification does not define.
- Do not claim any later stage exists. The chain is documented in README.md.
