# Diagnostics

Specification version 0.1. Author: Maatsuh - by RUN PLACE.

Every compiler message is a structured diagnostic. Identifiers are stable:
once published, an identifier is never reused for a different meaning.

## Identifier scheme

```
E<family><3 digits>   error
W<family><3 digits>   warning
N<family><3 digits>   note
```

| Family | Area |
| --- | --- |
| 0 | lexical |
| 1 | syntax |
| 2 | names, modules, imports |
| 3 | types, generics, contracts |
| 4 | ownership, borrow, initialization |
| 5 | IR, optimization, code generation |
| 6 | object file, linker |
| 7 | package, manifest, build |
| 8 | meta system |

Examples: `E1001` unexpected token, `E2001` unknown name, `E3001` type
mismatch, `E4001` use after move, `E4002` cannot mutably borrow, `E4003`
borrow does not live long enough, `E4004` cannot assign to immutable binding,
`E5001` unsupported instruction, `E6001` unresolved symbol.

`W` identifiers follow the same families; `N` notes are attached to a parent
diagnostic and do not appear alone.

## Required content

Every diagnostic carries:

- stable `id`;
- `severity` (`error`, `warning`, `note`);
- `category` (family name, e.g. `ownership`);
- `message`: one sentence, imperative or declarative;
- `file` and `span` with byte start/end and one-based line/column;
- `snippet`: the source lines and the underlined span;
- `explanation`: a few sentences on why this happened;
- `structured`: a JSON object with machine-readable details
  (e.g. `{ "expected": "I32", "found": "Text" }`);
- `suggestions`: zero or more machine-applicable edits
  (`{ "label", "file", "span", "replacement" }`);
- `related`: zero or more `{ "message", "file", "span" }` locations.

## JSON output

```
sabrec check --diagnostics=json path/to/file.sabre
```

Top level:

```json
{
  "schemaVersion": "0.1",
  "compiler": { "name": "sabrec", "version": "0.1.0", "commit": "..." },
  "command": "check",
  "files": ["path/to/file.sabre"],
  "diagnostics": [
    {
      "id": "E4001",
      "severity": "error",
      "category": "ownership",
      "message": "use of moved value `buffer`",
      "file": "path/to/file.sabre",
      "span": {
        "start": { "byte": 120, "line": 7, "column": 5 },
        "end":   { "byte": 126, "line": 7, "column": 11 }
      },
      "snippet": "    sink(buffer);\n    ^^^^^^",
      "explanation": "`buffer` was moved into `consume` at line 5. A moved value cannot be used again until it is reassigned.",
      "structured": { "name": "buffer", "movedAt": "path/to/file.sabre:5:5" },
      "suggestions": [
        {
          "label": "borrow instead of move",
          "file": "path/to/file.sabre",
          "span": { "start": 120, "end": 126 },
          "replacement": "borrow buffer"
        }
      ],
      "related": [
        {
          "message": "value moved here",
          "file": "path/to/file.sabre",
          "span": { "start": 90, "end": 96 }
        }
      ]
    }
  ],
  "summary": { "errors": 1, "warnings": 0, "notes": 0 }
}
```

Rules:

- `diagnostics` is ordered by file, then byte offset, then id.
- Paths are as given on the command line, normalized to forward slashes.
- Byte offsets are zero-based; line and column are one-based, counted in
  Unicode scalar values.
- Unknown optional fields are omitted, never emitted as null.
- The schema is versioned by `schemaVersion`; consumers must ignore unknown
  fields.

## Human output

```
error[E4001]: use of moved value `buffer`
 --> src/main.sabre:7:5
  |
5 |     consume(buffer);
  |             ------ value moved here
7 |     sink(buffer);
  |     ^^^^^^ use after move
  |
  = help: borrow instead of move: `borrow buffer`
```

## Explain system

```
sabrec explain E4001
sabrec explain ownership
sabrec explain type-mismatch --json
```

`explain` resolves either an identifier or a topic name. It prints the same
explanation stored in the compiler's diagnostic catalog, with examples that
compile (or fail) under `tests/compile_fail`. The catalog is part of the
compiler source and is checked by a test that every emitted identifier exists
and every catalog entry is referenced.

## Stability

- Identifiers and their meanings are stable across minor versions.
- Message wording, spans and suggestions may improve without notice.
- JSON field names are stable within a major schema version.
- Adding a diagnostic is a minor change; removing one requires a major change.
