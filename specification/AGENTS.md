# AGENTS - specification

Read `../AGENTS.md` first. Rules specific to this directory:

- These documents are normative. Write what SABRE is, not what currently
  exists; implementation state belongs in `../STATUS.md`.
- Use MUST/SHOULD/MAY deliberately (RFC 2119).
- Grammar and lexical changes are made together with `grammar.ebnf`,
  `lexical.md`, the semantics document and an example under `../tests/spec`.
- Examples must be valid SABRE or explicitly marked illustrative. Never put a
  program in the specification that contradicts the grammar.
- Keep SABRE's identity: keywords, naming and design are its own. Do not
  quietly borrow another language's conventions without a stated reason.
- Version the change: update `../CHANGELOG.md` and the version line when the
  meaning changes.
- Open questions stay listed as open. Do not invent an answer to look complete.
