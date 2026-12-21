# selfhost

The SABRE compiler written in SABRE.

## Stages

| Stage | Built by | Purpose |
| --- | --- | --- |
| 0 | hand-encoded machine code (`../bootstrap/stage0`) | evaluates a SABRE Core subset |
| 1 | stage0 | first compiler in SABRE, limited subset |
| 2 | stage1 | full compiler |
| 3 | stage2 | rebuild; must match stage2 byte for byte |

Self-hosting is only claimed when stage2 and stage3 are identical and the
compiler's own test suite passes when run from the self-built binary.

## Layout

```
selfhost/
  main.sabre        driver
  lexer/
  parser/
  types/
  ownership/
  ir/
  backend/
```

Status: the driver skeleton exists - `pipeline.sabre` (stage ids and a pipeline
record), `dispatch.sabre` (stage name/handler tables) and `main.sabre` (driver
argument record and a stage walk that reads a source file). They are
parse-checked by the seed and probe-tested; no stage does real compilation yet.
See `../STATUS.md`.
