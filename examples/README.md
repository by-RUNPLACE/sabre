# examples

SABRE programs.

- `stage0/` - programs in the subset the machine-code seed currently runs.
  No comments are allowed there yet because the seed has no comment lexer.
- `language/` - design examples for the full language (records, variants,
  contracts, ownership, concurrency). They are specifications of intent; they
  do not run until the compiler exists.

Every file is valid SABRE according to `../specification/`. If an example and
the specification disagree, the specification wins and the example is fixed.
