# SABRE production queue

Rule: whenever a subagent slot frees, launch the next area with the broadest
verifiable mandate, verify its result, commit it, and mark it here. Production
never stops while areas remain. "Everything" is reached by completing areas in
order, not by declaring it done.

Every area entry: scope, status, evidence (commit / test result).

## Running

- stage0 seed: comment pre-pass bug (quotes/backslashes inside comments)
- specification/sir.md
- specification/patterns.md
- repo consistency audit (docs/audit-report.md)

## Next areas (in order)

1. stage0 seed: program entry and `console.write` semantics; Text equality by
   content; `len`; unary and logical operators.
2. stage0 seed: `expose name;` export lines; module validation.
3. HIR and type checking in SABRE (compiler source, then runnable).
4. Ownership/borrow checking and SIR lowering.
5. x64 lowering and the SABRE assembler/linker as real emitters.
6. Runtime, stdlib completion, driver `sabre`, formatter, LSP, debugger, package
   manager.
7. Cross-targets (ELF/Linux, ARM64), incremental compilation, debug info.

## Done

- stage0: routine tables grown to 128 entries (208d106)
- compiler token kinds in SABRE (ccde3ac)
- linker PE32+ offset tables + layout unit (a85e1d6)
- linker import directory constants (996bf19)
- stdlib integer math and array helpers (0b75d23)
- assembler ModRM/SIB + opcode encoders (5de235e)
- spec reconciliation (d2aae85)
- tests/spec conformance suite, 55 cases (2defe37)
- docs/compiler-internals.md (414d3b6)
- targets/windows-x64 definition (38628af)
- stage0 file.save / file.read (e7c8b3c), verified 98/98 at the time; the
  harness now has 103 cases

## Known open defects

- console.write with a Text literal produced no visible output in a probe
  (withdrawn example 9f42c97); needs a decision: entry model or write bug.
- git push to origin has been timing out; commits are local and intact.
