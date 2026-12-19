# AGENTS - tests

Read `../AGENTS.md` first. Rules specific to this directory:

- A test executes real artifacts. No placeholder assertions, no `return 0`
  fakes, no tests that always pass.
- Never delete or skip a failing test to make a build green. Fix the code or
  record the failure.
- Compile-fail tests assert the exact diagnostic identifier, not just "fails".
- Every test file states what it covers and how to run it.
- Record the command and result when reporting a milestone.
- The stage0 harness patches a copy of the generated executable; it never
  modifies `seed.exe` in place and never edits `seed.hex`.
