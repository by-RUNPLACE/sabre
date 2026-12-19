# AGENTS - standard library

Read `../AGENTS.md` first. Rules specific to this directory:

- SABRE source only. No foreign implementation of a library module.
- One module per file, named after the file stem, grouped by the directories in
  `README.md`.
- Every exposed routine has a contract, documented ownership modes and tests.
- Cryptography uses reviewed implementations and test vectors, never an
  invented primitive. Language originality is not a reason to roll your own
  cipher.
- No hidden global state. Platform access goes through the documented runtime
  interface.
- Do not claim a module works because it compiles. Run its tests.
