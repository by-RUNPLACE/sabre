# CLAUDE.md

This project uses [AGENTS.md](AGENTS.md) as the single source of agent
instructions. Read it before doing anything.

The short version:

- SABRE - by Maatsuh, by RUN PLACE (`by.run.place`). Git identity
  `maat <mat@by.run.place>`.
- No existing programming language may be used as the implementation
  foundation, including Assembly. The bootstrap is hand-encoded machine code in
  `bootstrap/stage0/seed.hex`, injected to `seed.exe` by `inject.ps1`.
- Never fake a feature, a test result or a compiler capability. `STATUS.md`
  records reality.
- `STATUS.md`, `specification/` and `bootstrap/README.md` are the maps. Read
  them instead of guessing.
- Documentation is factual and terse. No filler Markdown, no marketing voice,
  no emoji.
