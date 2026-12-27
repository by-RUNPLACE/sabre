# selfhost

The planned self-hosting stages and their compiler components.

## Stages

| Stage | Built by | Purpose |
| --- | --- | --- |
| 0 | hand-encoded machine code (`../bootstrap/stage0`) | evaluates a SABRE Core subset |
| 1 | stage0 | first compiler in SABRE, limited subset |
| 2 | stage1 | full compiler |
| 3 | stage2 | rebuild; must match stage2 byte for byte |

Self-hosting is only claimed when stage2 and stage3 are identical and the
compiler's own test suite passes when run from the self-built binary.

## Current implementation

`pipeline.sabre`, `dispatch.sabre` and `main.sabre` describe the planned
stage walk. This directory also contains separate type-checking and x64
code-generation routines.

The [working entry compiler](../compiler/README.md) runs from the stage0
interpreter. It tokenizes and parses source, lowers the supported I32
entry subset through HIR, and calls the SABRE assembler. The acceptance
criterion remains a reproducible rebuild by the compiler itself.
[Project status](../STATUS.md)
