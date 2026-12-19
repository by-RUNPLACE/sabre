# AGENTS - tools

Read `../AGENTS.md` first. Rules specific to this directory:

- Tools are written in SABRE. The only non-SABRE helpers allowed are documented
  bootstrap mechanisms under `../bootstrap/`.
- Every command must do real work. A command that prints a simulated result is
  forbidden.
- Machine-readable output follows `../specification/tooling.md` and uses stable
  schemas. Adding a field is minor; removing one is major.
- `--json` output is deterministic and quiet on stdout.
- The formatter is idempotent and must never change program semantics.
- The LSP follows LSP 3.17 over stdio.
- Exit codes are part of the contract: 0 success, 1 user error or failing
  tests, 2 internal error.
