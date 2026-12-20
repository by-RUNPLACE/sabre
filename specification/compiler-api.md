# Compiler API: machine-readable interface

Specification version 0.1. Compiler API schema version **1**.

Implementation state: not implemented. The stage0 seed emits no
machine-readable output (§14), and `STATUS.md` records the compiler, CLI and
LSP as NOT STARTED. This document is a design contract for the compiler and
its tools; it does not describe existing behavior.

Related documents: [`README.md`](README.md) (versions and conformance),
[`tooling.md`](tooling.md) (CLI, context file, LSP),
[`diagnostics.md`](diagnostics.md) (identifier scheme and diagnostic JSON),
[`sir.md`](sir.md) (SIR format and phases),
[`modules.md`](modules.md) (module identity, export map, metadata),
[`incremental.md`](incremental.md) (query graph JSON, stable keys),
[`abi.md`](abi.md) (symbol mangling), [`mangling.md`](mangling.md) (symbol
graph and link diagnostics), [`../STATUS.md`](../STATUS.md) (implementation
state).

## 1. Scope and conventions

### 1.1 Decided, proposed, open

Every normative point carries one marker, with the meaning used in
[`sir.md`](sir.md) §1.1:

- **[DECIDED]** - normative. An implementation MUST follow it. It means
  decided by this document, not implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not
  normative, may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The A-numbers refer to §16. An implementation
  MUST NOT assume an answer.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposed design, not a normative
requirement.

### 1.2 Scope

This document specifies the machine-readable interface between the SABRE
compiler and the tools, agents and services that consume it:

- versioning and compatibility of every JSON document the toolchain emits;
- the diagnostic object and the diagnostic document;
- the SIR JSON dump;
- the query graph JSON (adopting [`incremental.md`](incremental.md) §9.2);
- the symbol graph and export map JSON;
- the compiler message stream (NDJSON) and artifact records;
- the build part of the project context file;
- the LSP mapping of the diagnostic object;
- determinism rules;
- the JSON Schema files shipped with the compiler.

It does not specify the language ([`grammar.ebnf`](grammar.ebnf)), the SIR
semantics ([`sir.md`](sir.md)), the cache format
([`incremental.md`](incremental.md)), package resolution
([`tooling.md`](tooling.md)), or the metadata artifact's binary format
([`modules.md`](modules.md) §7, open).

The AST JSON promised by `sabrec ast --json` is not specified here; it has no
schema yet (A12).

### 1.3 Terms

| Term | Meaning |
| --- | --- |
| document | One complete JSON value produced by one command invocation. |
| stream | A sequence of NDJSON records produced by one invocation. |
| record | One line of a stream, a JSON object with `reason` and `schema`. |
| stable field | A field whose content is fixed by a schema version and the build inputs. |
| volatile field | A field explicitly excluded from byte-identity comparison and from content hashes (§11.3). |
| schema version | The integer major version in a document's `schema` field. |
| content version | The `schemaVersion` string of [`diagnostics.md`](diagnostics.md) or the SIR format version. |
| DefPath | The stable textual item identity of [`incremental.md`](incremental.md) §3.2. |
| module key | `<package>@<version>/<module path>` with the package name normalized as in [`modules.md`](modules.md) §6.5. |
| canonical order | The order defined for each array by this document. |
| consumer | A program that reads a document. |
| producer | A program that writes a document. |

## 2. Versioning and compatibility

### 2.1 Independent version lines [DECIDED]

Versions evolve independently, as [`README.md`](README.md) already states for
the language and tooling:

| Line | Field | Current | Owner |
| --- | --- | --- | --- |
| language | `language.version` | `0.1` | [`README.md`](README.md) |
| compiler API document | `schema` | `1` | this document |
| diagnostic content | `schemaVersion` | `0.1` | [`diagnostics.md`](diagnostics.md) |
| SIR format | `sirVersion` | `0.1` | [`sir.md`](sir.md) §12 |
| query graph | `schema` | `1` | [`incremental.md`](incremental.md) §9.2 |
| project context | `schema` | `1` | [`tooling.md`](tooling.md) |
| package manifest | `schema` | `1` | [`tooling.md`](tooling.md) |
| lockfile | `schema` | `1` | [`tooling.md`](tooling.md) |

A document MAY carry more than one line. The SIR JSON dump carries `schema`
and `sirVersion`; the diagnostics document carries `schema` and
`schemaVersion`; the context file carries `schema` and, inside `build`,
another `schema`. The diagnostics `schema` is the proposed addition of §2.4;
every other entry is already stated by its owner document.

### 2.2 The `schema` field [DECIDED]

Every document and every stream record defined or adopted by this document
has a top-level `schema` field. For the documents defined here it is required;
for the diagnostics document it is the addition proposed in §2.4:

- It is a JSON integer, the **major** version of that document type. There is
  no minor component; `1.2` is not a value, and `"1"` is not a value.
- It is required. A document without it is invalid.
- Each document type versions independently: a `diagnostics` document and a
  `sir` document may both be major 1 and change for unrelated reasons.
- The version identifies the shape, not the content. It does not change when
  a new diagnostic id is added, when a message is reworded, or when the same
  shape carries different data.
- The value is also the last component of the schema's `$id`
  (`urn:sabre:schema:<name>:<major>`, §12).

### 2.3 Compatibility rules [DECIDED]

Within one major version:

- A producer MUST emit every required field.
- A producer MUST NOT remove a field, rename a field, change a field's JSON
  type, or change the meaning of an existing value.
- A producer MAY add new optional fields, new record types in an open union,
  and new values to an enum marked open.
- An optional field that has no value MUST be omitted. It MUST NOT be emitted
  as `null` (the rule [`diagnostics.md`](diagnostics.md) already states).
- A consumer MUST ignore unknown fields, in every object, at every depth.
  This is what makes additive change safe.
- A consumer MUST reject a document whose `schema` major it does not
  implement. Rejection is an error, never a best-effort parse. The proposed
  identifier is E7007 `unsupported-schema-version` (§13).
- A consumer MAY accept an older major if it ships a reader for it. Schema 1
  is the only major defined by this document.
- An enum is **closed** unless its definition says **open**. A consumer MUST
  fail on an unknown value of a closed enum and MUST skip an unknown record
  whose discriminator is an unknown value of an open enum.
- Array order is part of the contract wherever this document defines it. A
  consumer MUST NOT reorder arrays before comparing or hashing.
- Removing a field or changing an enum's meaning requires a major bump.
  Deprecation: a field is marked deprecated for at least one compiler release
  before it is removed in the next major.

Compatibility does not cover:

- the content of `structured` (it is free-form JSON with per-id keys, §4.2);
- message wording, spans and suggestions, which may improve without notice
  ([`diagnostics.md`](diagnostics.md), Stability);
- anything listed as volatile (§11.3).

### 2.4 Relationship to `schemaVersion` [PROPOSED]

[`diagnostics.md`](diagnostics.md) versions the diagnostic content with the
string `schemaVersion: "0.1"` and says the schema is versioned by it. This
document adds the integer envelope field `schema` to the same document:

```json
{ "schema": 1, "schemaVersion": "0.1", "compiler": { "name": "sabrec", "version": "0.1.0", "commit": "" }, "diagnostics": [] }
```

The two fields describe different things: `schema` versions the compiler API
document (top-level fields, ordering, deduplication, transport), and
`schemaVersion` versions the diagnostic content (`id`, `span`, `severity`,
and their meanings). Both are emitted until
[`diagnostics.md`](diagnostics.md) is revised to one policy, which is open
(A1). A consumer MUST treat either field as authoritative only for its own
line.

### 2.5 Version negotiation [DECIDED]

- `sabrec --version` prints the compiler version and target
  ([`tooling.md`](tooling.md)). The API schema majors are reported by
  `sabrec schema --list` (§12.3, proposed).
- The compiler MUST NOT emit a document whose `schema` it does not implement.
- A tool that reads a document from an unknown compiler version MAY still read
  it if the `schema` major is supported, because the shape is the contract.
  It MUST NOT infer the shape from the `compiler.version` string.
- There is no negotiation handshake in 0.1: the producer emits its highest
  supported major, and the consumer accepts or rejects.

## 3. Transport

### 3.1 Streams and exit codes [DECIDED]

- Machine output goes to stdout. Human-readable text, progress and notes go
  to stderr when a machine format is selected. `--json` output is deterministic
  and quiet on stdout (`tools/AGENTS.md`).
- Without a machine format, human output goes to stdout as specified in
  [`diagnostics.md`](diagnostics.md).
- Exit codes: 0 success, 1 user error or failing tests, 2 internal error.
  `build-finished.exitCode` (§8) equals the process exit code.
- A command either writes one complete document to stdout or no document at
  all. A partial document is never valid output. Dump commands
  (`sabrec ir --json`, `sabrec symbols --json`) write nothing on failure; the
  diagnostics go to the diagnostic output.
- `sabre run` is excluded: it streams the program's own output
  ([`tooling.md`](tooling.md)).

### 3.2 Document and stream modes [DECIDED]

| Mode | Selected by | Output |
| --- | --- | --- |
| document | `--json`, `sabrec check --diagnostics=json` | one pretty-printed JSON document |
| stream | `--message-format=json` | NDJSON records, one per line |

The two modes MUST carry the same facts. Concatenating all `compiler-message`
records of a stream and sorting them canonically MUST yield exactly the
`diagnostics` array of the equivalent document, and the artifact records MUST
describe exactly the work products of the invocation.

### 3.3 Canonical serialization [DECIDED]

To make byte-identical output possible (§11):

- Encoding is UTF-8 without a byte-order mark. Line endings are LF.
- Documents are pretty-printed with two spaces of indentation, one space after
  `:`, one space after `,` inside a line, and a single trailing newline.
- Stream records are compact: no insignificant whitespace, one record per
  line, each line terminated by `\n`.
- Object members appear in the order this document's field tables define,
  not in hash order. A consumer MUST NOT depend on member order, but a
  producer MUST be stable.
- Strings are UTF-8. `"` and `\` and control characters are escaped as JSON
  requires; `/` is not escaped. Non-ASCII text is written as UTF-8, except
  inside SIR constant spellings, which are ASCII with SABRE escapes
  ([`sir.md`](sir.md) §8.1).
- Duplicate object keys are forbidden.
- Stable documents contain no JSON floating-point numbers. Integers are
  written in decimal without exponent, leading `+` or leading zeros, and `-0`
  is normalized to `0`. Exact floating-point values appear only as strings
  (`"f64(0x3ff0000000000000)"`).
- Hash values are strings of the form `sha256-` followed by 64 lowercase hex
  digits.
- Paths use `/` as separator and are package-relative unless a rule says
  otherwise (§11.2).
- No field contains a timestamp, duration, process id, thread id, host name,
  user name, absolute path (except the volatile fields of §11.3), or
  hash-map iteration order.

### 3.4 Command surface [PROPOSED]

The existing command surface is [`tooling.md`](tooling.md):

```
sabrec check [--diagnostics=json] <path>
sabrec ir <file.sabre> [--json]
sabrec symbols <file.sabre> [--json]
sabrec build <file.sabre> [-o <output>] [--target <triple>] [--emit <obj|exe|ir|ast|json>]
sabre build [--release] [--target <triple>] [--jobs <n>]
sabre context
```

This document adds the following options, which do not exist yet:

```
sabrec check --diagnostics=json --rendered           # include rendered text
sabrec build --message-format=json                        # NDJSON stream
sabrec build --query-json <file>                          # incremental.md §9.2
sabrec build --context <file>                             # write build record (§9)
sabrec ir --json --spans                                 # spans in the SIR dump (§5.8)
sabrec symbols --json [--public-only]                     # symbol graph (§7)
sabrec schema --list [--json]                             # §12.3
sabrec schema <name>                                     # print one schema
```

Option spelling is a presentation detail and is not part of any build key
([`incremental.md`](incremental.md) §3.7). The document shapes, not the flags,
are the contract.

## 4. Diagnostics JSON

### 4.1 Document [DECIDED base, PROPOSED additions]

The document is the top-level object of [`diagnostics.md`](diagnostics.md)
("JSON output"), with the additions of this section:

```json
{
  "schema": 1,
  "schemaVersion": "0.1",
  "compiler": { "name": "sabrec", "version": "0.1.0", "commit": "" },
  "command": "check",
  "files": ["src/main.sabre"],
  "diagnostics": [],
  "summary": { "errors": 0, "warnings": 0, "notes": 0 }
}
```

- `files` lists every file the command read, one entry per file, sorted
  byte-wise by the normalized path [PROPOSED; the existing example is
  unordered].
- `summary` counts every diagnostic object, including nested children
  (§4.4), once.
- The document is emitted even when the command fails with user errors, so a
  consumer always gets the diagnostics. It is not emitted for an internal
  error (exit 2), which may leave no valid document.

### 4.2 Diagnostic object [DECIDED base, PROPOSED extensions]

One object per diagnostic. A diagnostic is never a formatted string, never
split across objects, and `rendered` is never its substitute. The base fields
are those of [`diagnostics.md`](diagnostics.md); this document adds the marked
fields.

| Field | Type | Required | Status | Meaning |
| --- | --- | --- | --- | --- |
| `id` | string `^[EWN][0-8][0-9]{3}$` | yes | existing | stable code |
| `name` | string, kebab-case | no | proposed | stable symbolic name, e.g. `use-after-move` |
| `severity` | `"error"`, `"warning"`, `"note"` | yes | existing | the level |
| `category` | string | yes | existing | family name; normalized here to one word: `lexical`, `syntax`, `names`, `types`, `ownership`, `ir`, `linker`, `build`, `meta` [PROPOSED normalization] |
| `message` | string | yes | existing | one sentence |
| `file` | path | yes | existing | primary file |
| `span` | Span | yes | existing | primary span |
| `snippet` | string | yes | existing | source lines and underline; derived, not identity |
| `explanation` | string | yes | existing | why it happened |
| `structured` | object | yes | existing | per-id machine details; may be `{}` |
| `suggestions` | array | yes | existing | may be empty; extended in §4.5 |
| `related` | array | yes | existing | cross-reference locations |
| `labels` | array | no | proposed | annotations rendered with the snippet |
| `children` | array | no | proposed | nested note diagnostics |
| `rendered` | string | no | proposed | human rendering, §4.6 |

Rules:

- `severity` is the level field; the name follows
  [`diagnostics.md`](diagnostics.md).
- `id` is the code. `name`, when present, is the symbolic form of the same
  diagnostic. The pair is fixed: one id has one name and one name has one id,
  enforced by the catalog. A consumer MUST key on `id`; `name` is for humans
  and for `sabrec explain`.
- `structured` is free-form JSON, but its keys are stable per id. Values are
  scalars, arrays or objects; no absolute paths, no session-local ids
  ([`incremental.md`](incremental.md) §3.5).
- `explanation` may be empty only when the catalog has no explanation yet;
  `snippet` may be empty when the source is unavailable.
- A note attached to a parent is encoded as a child, not as a separate
  top-level entry (§4.4).

### 4.3 Spans [DECIDED]

The Span shape is exactly [`diagnostics.md`](diagnostics.md):

```json
{
  "start": { "byte": 120, "line": 7, "column": 10 },
  "end":   { "byte": 126, "line": 7, "column": 16 }
}
```

- `byte` is a zero-based offset into the raw file bytes. Line endings are not
  normalized ([`incremental.md`](incremental.md) §3.3).
- `line` and `column` are one-based and count Unicode scalar values
  ([`diagnostics.md`](diagnostics.md)). `column` counts from the start of the
  line.
- Invariants: `0 <= start.byte <= end.byte <= file length`; a position at
  `end.byte` maps to the same line and column the source text gives; a
  zero-width span is allowed (`start == end`).
- `byte` is authoritative. A consumer that needs to trust line and column MAY
  recompute them from the source text; a producer MUST compute them from the
  same bytes it reports.
- The same shape is used for the primary span, every label, related location,
  suggestion, import record, item record and SIR instruction.
- Byte offsets are JSON integers in the safe-integer range; a source file
  larger than 2^53-1 bytes is outside the implementation limits.

### 4.4 Labels, related locations and children [PROPOSED]

`labels` annotate the source text shown by the diagnostic's snippet:

```json
{ "message": "value moved here", "file": "src/main.sabre", "span": { "start": { "byte": 90, "line": 5, "column": 13 }, "end": { "byte": 96, "line": 5, "column": 19 } }, "style": "secondary" }
```

- `style` is `"primary"` or `"secondary"`; default `"secondary"`.
- A label in a different file is allowed; the renderer then shows that file's
  lines.
- A label has no effect on identity or deduplication.

`related` keeps its [`diagnostics.md`](diagnostics.md) shape
`{ "message", "file", "span" }` and means a cross-reference, not an
annotation.

`children` is an array of diagnostic objects:

- A child MUST have `severity: "note"` and MUST NOT itself appear in the
  top-level `diagnostics` array.
- A child has the same fields as a top-level diagnostic, may have children of
  its own, and is counted once in `summary`.
- The `N` family exists for notes ([`diagnostics.md`](diagnostics.md)); a
  child's `id` follows the same scheme.
- The driver flattens nothing: the nesting is preserved in the document and
  in the stream.

`labels`, `related` and `children` are each sorted by `(file, span.start.byte,
id or message)`; suggestions are sorted by `(file, span.start.byte, label)`.

### 4.5 Suggestions and applicability [DECIDED base, PROPOSED applicability]

The [`diagnostics.md`](diagnostics.md) suggestion is

```json
{ "label": "borrow instead of move", "file": "src/main.sabre", "span": { "start": { "byte": 120, "line": 7, "column": 10 }, "end": { "byte": 126, "line": 7, "column": 16 } }, "replacement": "borrow buffer" }
```

This document adds:

| Field | Type | Required | Meaning |
| --- | --- | --- | --- |
| `applicability` | enum | no | how safe the edit is |

Values:

| Value | Meaning | Tool behavior |
| --- | --- | --- |
| `machine-applicable` | the edit is exact and compiles | may be applied automatically |
| `maybe-incorrect` | the edit is a plausible fix but may not preserve intent | offer, never auto-apply |
| `has-placeholder` | the replacement contains a placeholder the user must fill | offer as a template only |
| `display-only` | not an edit; shown as help | never applied |

- The default when the field is absent is `machine-applicable`, matching the
  existing text "machine-applicable edits" in
  [`diagnostics.md`](diagnostics.md).
- A suggestion with `span.start == span.end` is an insertion; `replacement`
  may be empty, which is a deletion.
- `replacement` is the exact replacement text for the span.
- Only `machine-applicable` suggestions become LSP quick fixes (§10.3).

### 4.6 Rendered text [PROPOSED]

`rendered` is the human form of the "Human output" section of
[`diagnostics.md`](diagnostics.md), without ANSI escapes, always, independent
of `--color`.

- It is omitted by default and included only with an explicit option
  (`--rendered`).
- It is derived from the diagnostic and the source text. It is not part of
  identity, ordering, deduplication or any hash, and a cache MAY omit it
  ([`incremental.md`](incremental.md) §6.2).
- Its exact layout is [`diagnostics.md`](diagnostics.md)'s human output; this
  document does not define a second rendering.
- A consumer MUST NOT parse `rendered` when the structured fields exist.

### 4.7 Deduplication and ordering [DECIDED base, PROPOSED refinement]

Deduplication follows [`incremental.md`](incremental.md) §6.2. The key is

```
(id, file, span.start.byte, span.end.byte, message, canonical(structured))
```

Rules:

- Two diagnostics with the same key describe the same event. They MUST agree
  on `severity`, `category`, `name` (if present) and `explanation`; a
  disagreement is a compiler defect.
- They are merged into one object [PROPOSED]: `labels`, `related`,
  `suggestions` and `children` are unioned, each deduplicated by its own
  canonical encoding and sorted as in §4.4. The alternative - keeping both
  objects - is open (A4).
- No other filtering is allowed. Suppressing warnings is a driver option
  (diagnostic level filter), not deduplication, and it MUST be recorded in the
  document (for example with a `filters` field) if it is added.

Ordering of the top-level `diagnostics` array:

1. `file`, byte-wise by UTF-8 of the normalized path;
2. `span.start.byte`, ascending;
3. `id`, byte-wise;
4. `span.end.byte`, ascending;
5. `message`, byte-wise.

The first three keys are [`diagnostics.md`](diagnostics.md)'s rule
(file, byte offset, id); 4 and 5 are tie-breakers added here [PROPOSED]. The
same order applies to children within their array and to the `files` array
(which is ordered by path).

### 4.8 Streaming [PROPOSED]

In stream mode (§8):

- Each diagnostic is wrapped in a `compiler-message` record, in the same
  object form as the document.
- The stream order is canonical: the driver buffers diagnostics per file,
  emits each file's diagnostics in §4.7 order, and emits files in §4.7 path
  order. Parallelism MUST NOT change the order
  ([`incremental.md`](incremental.md) §8.1).
- A record is written as one complete line and flushed before the next record.
- Deduplication happens before emission, so a consumer never sees the same
  key twice.
- A consumer reads until `build-finished` (§8) or EOF. EOF without
  `build-finished` means the producer crashed; the exit code is non-zero and
  the partial stream is not a valid result.
- `--rendered` adds the `rendered` field to each streamed object.
- Cache replay and recomputation MUST produce the same records
  ([`incremental.md`](incremental.md) §6.2).

### 4.9 Example

The full example in [`diagnostics.md`](diagnostics.md) is valid schema 1.
Abbreviated, with the added fields:

```json
{
  "schema": 1,
  "schemaVersion": "0.1",
  "compiler": { "name": "sabrec", "version": "0.1.0", "commit": "" },
  "command": "check",
  "files": ["src/main.sabre"],
  "diagnostics": [
    {
      "id": "E4001",
      "name": "use-after-move",
      "severity": "error",
      "category": "ownership",
      "message": "use of moved value `buffer`",
      "file": "src/main.sabre",
      "span": {
        "start": { "byte": 120, "line": 7, "column": 10 },
        "end":   { "byte": 126, "line": 7, "column": 16 }
      },
      "labels": [
        {
          "message": "value moved here",
          "file": "src/main.sabre",
          "span": {
            "start": { "byte": 90, "line": 5, "column": 13 },
            "end":   { "byte": 96, "line": 5, "column": 19 }
          },
          "style": "secondary"
        }
      ],
      "children": [
        {
          "id": "N4001",
          "severity": "note",
          "category": "ownership",
          "message": "the move happened in `consume`",
          "file": "src/main.sabre",
          "span": {
            "start": { "byte": 90, "line": 5, "column": 13 },
            "end":   { "byte": 96, "line": 5, "column": 19 }
          },
          "snippet": "    consume(buffer);\n            ------",
          "explanation": "`consume` takes ownership of its argument.",
          "structured": {},
          "suggestions": [],
          "related": []
        }
      ],
      "snippet": "    sink(buffer);\n         ^^^^^^",
      "explanation": "`buffer` was moved into `consume` at line 5.",
      "structured": { "name": "buffer" },
      "suggestions": [
        {
          "label": "borrow instead of move",
          "file": "src/main.sabre",
          "span": {
            "start": { "byte": 120, "line": 7, "column": 10 },
            "end":   { "byte": 126, "line": 7, "column": 16 }
          },
          "replacement": "borrow buffer",
          "applicability": "machine-applicable"
        }
      ],
      "related": []
    }
  ],
  "summary": { "errors": 1, "warnings": 0, "notes": 1 }
}
```

## 5. SIR JSON dump

### 5.1 Relation to sir.md [DECIDED]

`sabrec ir --json` emits the same SIR module as the textual dump of
[`sir.md`](sir.md) §10: same items, same functions, same blocks in layout
order, same instructions, same constants, same phase and target. The JSON is a
structural encoding of that dump, not a second IR.

- The textual dump remains the golden format of [`sir.md`](sir.md) §10.6
  until this schema is adopted.
- The JSON grammar mirrors [`sir.md`](sir.md) §10.2; where this document and
  [`sir.md`](sir.md) disagree about SIR content, [`sir.md`](sir.md) wins.
- The JSON form has no schema in [`sir.md`](sir.md) today (O10). This section
  is the proposed schema, so the whole encoding is [PROPOSED] until O10 is
  resolved (A6).

### 5.2 Envelope [PROPOSED]

```json
{
  "schema": 1,
  "sirVersion": "0.1",
  "target": "x86_64-windows",
  "phase": "analyzed",
  "module": "example$demo",
  "items": []
}
```

| Field | Type | Required | Meaning |
| --- | --- | --- | --- |
| `schema` | integer | yes | this document's SIR JSON major |
| `sirVersion` | string | yes | the `sir 0.1` format version of [`sir.md`](sir.md) §12 |
| `target` | string | yes | target triple |
| `phase` | enum | yes | `built`, `analyzed`, `optimized`, `lowered` |
| `module` | string | yes | the text header's `module_id` |
| `items` | array | yes | items in textual order |

`phase` is a closed enum. `target` is open (a new target does not change the
schema). The dump carries no compiler identity: it is an internal artifact
whose compatibility line is `sirVersion`, and adding `compiler.version` would
make every golden file change on every compiler release (A12).

### 5.3 Items and signatures [PROPOSED]

An item has `kind` and `symbol`. `symbol` is the mangled name of
[`abi.md`](abi.md) **without** the `@` sigil the text dump prints.

```json
{ "kind": "const", "symbol": "LIMIT", "type": "I32", "value": { "kind": "int", "value": "10" } }
{ "kind": "extern-fn", "symbol": "ExitProcess", "signature": { "params": [ { "mode": "take", "type": "U32" } ], "returns": "()" } }
{ "kind": "fn", "symbol": "sbr$example$demo$f", "defPath": "sbr:example@0.1.0/demo::value:f", "signature": { "params": [ { "index": 0, "mode": "take", "type": "I32" } ], "returns": "I32" }, "attributes": [], "locals": [ { "index": 0, "type": "I32" } ], "blocks": [] }
```

Rules:

- `kind` is `"const"`, `"extern-fn"` or `"fn"`. It is a closed enum.
- A `fn` with a body has `blocks`; a declaration has no `blocks` and its
  parameters have no `index` ([`sir.md`](sir.md) §10.3).
- `signature.params[].mode` is `take`, `borrow` or `mutate`; `returns` is the
  return type, `()` when none.
- Types are the canonical type strings of [`sir.md`](sir.md) §3.2.
- `attributes` is an array of `{ "name": string, "value": Constant }` in
  textual order; `value` is present only when the attribute has one.
- `locals` lists every index in the function's index space, in index order:
  parameters first, then declared locals, then block arguments and
  instruction results in layout order ([`sir.md`](sir.md) §3.4). Each entry is
  `{ "index": n, "type": "T" }`.

### 5.4 Function bodies [PROPOSED]

```json
{
  "label": "bb0",
  "params": [],
  "body": [
    { "op": "store", "value": { "kind": "value", "index": 0 }, "place": { "base": { "kind": "value", "index": 1 }, "projections": [] } },
    { "op": "goto", "target": { "target": "bb1", "args": [] } }
  ]
}
```

- Blocks appear in layout order; `bb0` is first.
- `params` are `{ "index": n, "type": "T" }`.
- `unsafe` is an optional boolean (default false); it is [PROPOSED] because
  [`sir.md`](sir.md) O15 is open.
- `body` contains statements followed by exactly one terminator, which is the
  last element.

A function item MAY carry an `ownership` member after its last block; its
shape mirrors [`sir.md`](sir.md) §6.3. The whole block is [PROPOSED] in
[`sir.md`](sir.md); the JSON is:

```json
"ownership": {
  "params": [ { "value": 0, "borrowKind": "shared", "region": "'0" } ],
  "borrows": [
    {
      "value": 2,
      "borrowKind": "shared",
      "place": { "base": { "kind": "value", "index": 1 }, "projections": [ { "kind": "field", "index": 0 } ] },
      "region": "'1"
    }
  ],
  "regions": [
    { "region": "'0", "origin": "caller" },
    { "region": "'1", "origin": "local", "live": [ "bb0@1", "bb0@2" ] }
  ]
}
```

`params`, `borrows` and `regions` are arrays in that order; entries keep the
order of the text block. `live` positions are `"bbN@K"` strings. The member is
present in `analyzed` and `optimized` dumps, MAY be present in `lowered`, and
is absent in `built` ([`sir.md`](sir.md) §9.1).

### 5.5 Instructions [PROPOSED]

Every instruction object has `op`, the same keyword the text dump prints. The
table lists the additional fields. The op set is exactly the rvalues of
[`sir.md`](sir.md) §5.1 and the terminators of §3.6; adding an op follows the
SIR version, not this schema.

| `op` | Fields |
| --- | --- |
| `const` | `result`, `value` (Constant), `type` |
| `copy`, `move` | `result`, `place` |
| `borrow` | `result`, `borrowKind` (`shared`/`exclusive`), `place` |
| `make` | `result`, `ctor`, `args` |
| `fn` | `result`, `symbol` |
| `neg`, `neg.wrap`, `not`, `bit_not`, `fneg` | `result`, `operand` |
| `add`, `add.wrap`, `sub`, `sub.wrap`, `mul`, `mul.wrap`, `div`, `rem`, `fadd`, `fsub`, `fmul`, `fdiv`, `bit_and`, `bit_or`, `bit_xor`, `shl`, `shr`, `eq`, `ne`, `lt`, `le`, `gt`, `ge` | `result`, `lhs`, `rhs` |
| `cast` | `result`, `operand`, `type` |
| `call`, `call.foreign` | `result`, `symbol`, `args` |
| `call.indirect` | `result`, `callee`, `args` |
| `call.virtual` | `result`, `object`, `slot`, `args` |
| `intrinsic` | `result`, `name`, `typeArgs`, `args` |
| `store`, `assign` | `value`, `place` |
| `drop` | `place` |
| `goto` | `target` (Edge) |
| `branch` | `condition`, `then` (Edge), `else` (Edge) |
| `switch` | `value`, `arms`, `default` (optional Edge) |
| `match`, `match.move` | `value`, `arms`, `default` (optional MatchDefault) |
| `return` | `value` (optional) |
| `trap` | `reason` |
| `unreachable` | none |

- `result` is an integer index into the function's index space. Every rvalue
  has one; terminators and `store`/`assign`/`drop` do not.
- `args` is an array of Operand.
- `intrinsic.name` is the dotted name without `@`
  (`"sbr.core.size_of"`); `typeArgs` is an array of type strings (may be
  empty).
- `switch.arms` is `[ { "value": Constant, "target": Edge } ]`; `default`,
  when present, is an Edge.
- `match.arms` is an array of
  `{ "case": "Type.Case", "bindings": [value index, ...], "target": Edge }`;
  `default` is `{ "binding": value index, "target": Edge }`.
- `trap.reason` is the closed enum of [`sir.md`](sir.md) §10.2.
- `Edge` is `{ "target": "bb1", "args": [Operand] }`.

### 5.6 Constants, operands and places [PROPOSED]

`Constant` is typed and fully evaluated ([`sir.md`](sir.md) §8.1):

```json
{ "kind": "int",    "value": "-42" }
{ "kind": "float",  "value": "f64(0x3ff0000000000000)" }
{ "kind": "bool",   "value": true }
{ "kind": "char",   "value": "'a'" }
{ "kind": "text",   "value": "\"abc\"" }
{ "kind": "bytes",  "value": "b\"abc\"" }
{ "kind": "unit" }
{ "kind": "fn",     "symbol": "sbr$example$demo$f" }
{ "kind": "ctor",   "ctor": "Type.Case", "fields": [ ] }
{ "kind": "array",  "elements": [ ] }
```

- `kind` is a closed enum.
- `int.value` is a decimal string with optional leading `-`. It is a string
  so no JSON consumer loses 64-bit precision.
- `float.value`, `char.value`, `text.value` and `bytes.value` are the exact
  text-dump spellings, ASCII, with SABRE escapes
  ([`sir.md`](sir.md) §8.1), JSON-escaped on serialization. Floats keep exact
  bit patterns.
- `ctor.fields` are positional in declaration order; `array.elements` are in
  order and carry their type from context.

`Operand` is one of:

```json
{ "kind": "value", "index": 3 }
{ "kind": "constant", "value": { "kind": "int", "value": "1" } }
```

A constant operand is restricted to the scalar kinds `int`, `float`, `bool`
and `char` ([`sir.md`](sir.md) §4.3).

`Place` is:

```json
{
  "base": { "kind": "value", "index": 1 },
  "projections": [
    { "kind": "field", "index": 0 },
    { "kind": "index", "operand": { "kind": "value", "index": 2 } },
    { "kind": "deref" }
  ]
}
```

- `base` is `{ "kind": "value", "index": n }` or
  `{ "kind": "symbol", "symbol": "LIMIT" }`.
- `projections` is in source order: `field` (`index` is the declaration
  index), `index` (`operand`), `deref`.
- An empty `projections` array is allowed.

### 5.7 Stable IDs [PROPOSED]

| Entity | ID | Stability |
| --- | --- | --- |
| function | `defPath` (§5.3) | stable across sessions, machines and compiler versions for the same source |
| function (fast) | `defPathHash` | optional; encoding and width open ([`incremental.md`](incremental.md) I1) |
| item | `symbol` | stable for a given program and mangling version; carries package, module and instantiation |
| module | `module` string | the declared module identity of [`modules.md`](modules.md) |
| block | `bbN` | local numbering, canonical for one dump |
| value / local | `%N` index | local numbering, canonical for one dump |
| region | `'N` | local numbering |
| source file | package-relative path in `file` | stable for the package |

Derived node IDs, for tools that diff two dumps:

```
nodeId = <defPath> "#bb" <block index> "@" <0-based position in the block body>
```

A `nodeId` is not serialized; it is derivable. It is stable only while the
function's DefPath, block layout and instruction order are unchanged. It
MUST NOT be stored in a cache ([`incremental.md`](incremental.md) §3.5).

`defPathHash` is optional in the dump. When present it is lowercase hex; its
width is not fixed by schema 1.

### 5.8 Spans [PROPOSED]

By default the JSON dump has no `file` or `span` fields, mirroring the
canonical text dump ([`sir.md`](sir.md) §10.4). With `--spans`:

- an item, block or instruction MAY carry `"file": "src/main.sabre"` and
  `"span": { "start": Position, "end": Position }` (§4.3);
- paths are package-relative so the output stays deterministic;
- spans are metadata: a consumer MUST ignore them for SIR semantics, and
  golden comparisons run with and without them;
- whether spans belong in the JSON at all is part of [`sir.md`](sir.md) O10
  (A6).

### 5.9 Canonical form [PROPOSED]

- Items, blocks, statements and operands appear in the order of the text dump.
- No JSON array in this schema is a set: `attributes`, `args`, `typeArgs`,
  `arms` and `elements` are in textual or positional order, so no sorting is
  invented.
- Object keys appear in the order of the tables in §5.2-§5.6.
- The dump is byte-comparable like a SIR golden file: CRLF is normalized to
  LF, nothing else.

Example fragment, matching the illustrative SIR of [`sir.md`](sir.md) §10.5:

```json
{
  "schema": 1,
  "sirVersion": "0.1",
  "target": "x86_64-windows",
  "phase": "analyzed",
  "module": "example$demo",
  "items": [
    {
      "kind": "fn",
      "symbol": "sbr$example$demo$merge_demo",
      "defPath": "sbr:example@0.1.0/demo::value:merge_demo",
      "signature": {
        "params": [ { "index": 0, "mode": "take", "type": "I32" } ],
        "returns": "I32"
      },
      "attributes": [],
      "locals": [
        { "index": 0, "type": "I32" },
        { "index": 1, "type": "I32" },
        { "index": 2, "type": "Bool" }
      ],
      "blocks": [
        {
          "label": "bb0",
          "params": [],
          "body": [
            { "op": "store", "value": { "kind": "value", "index": 0 }, "place": { "base": { "kind": "value", "index": 1 }, "projections": [] } },
            { "op": "goto", "target": { "target": "bb1", "args": [] } }
          ]
        },
        {
          "label": "bb1",
          "params": [],
          "body": [
            { "op": "eq", "result": 2, "lhs": { "kind": "value", "index": 1 }, "rhs": { "kind": "constant", "value": { "kind": "int", "value": "0" } } },
            {
              "op": "branch",
              "condition": { "kind": "value", "index": 2 },
              "then": { "target": "bb2", "args": [] },
              "else": { "target": "bb3", "args": [] }
            }
          ]
        }
      ]
    }
  ]
}
```

The example is illustrative and partial: it is not a complete, validated
module. A real dump has every local, every block and every terminator.

## 6. Query graph JSON

The query and dependency graph document is exactly
[`incremental.md`](incremental.md) §9.2. It is adopted by reference, not
redefined:

- produced by `sabrec build --query-json <file>` and `sabrec query <kind>
  <key> --json` ([`incremental.md`](incremental.md) §9.1);
- `schema: 1`, nodes sorted by `(kind, key)`, edges by `(from, to, kind)`,
  fixed field order, no durations, timestamps, absolute paths, host names or
  thread ids;
- the full diagnostic object appears in `diagnostics` with
  `--diagnostics=json`, otherwise ids only;
- it is a debugging and agent interface; the compiler MUST NOT read it as an
  input.

This document adds only the schema file name and id:
`query-graph.schema.json`, `urn:sabre:schema:query-graph:1` (§12).

## 7. Symbol graph and export map JSON

### 7.1 Purpose and envelope [PROPOSED]

`sabrec symbols --json` emits the public symbol graph of a compiled package:
modules, imports, items and export maps. It is the JSON projection of the
metadata content required by [`modules.md`](modules.md) §7. The binary
metadata artifact format is open ([`modules.md`](modules.md) §11,
[`incremental.md`](incremental.md) I14, A7); this JSON is not that artifact.

```json
{
  "schema": 1,
  "compiler": { "name": "sabrec", "version": "0.1.0", "commit": "" },
  "language": "0.1",
  "package": { "name": "sabre-json", "version": "0.1.0" },
  "modules": []
}
```

`compiler`, `language` and `package` are required. `package.name` is the
manifest spelling (kebab-case); ids inside the document normalize `-` to `_`
([`modules.md`](modules.md) §6.5).

### 7.2 Module record [PROPOSED]

```json
{
  "id": "sabre_json@0.1.0/json",
  "package": { "name": "sabre-json", "version": "0.1.0" },
  "path": "json",
  "file": "src/json.sabre",
  "root": true,
  "headerVisibility": "expose",
  "declaredHeader": true,
  "sourceHash": "sha256-...",
  "dependencies": ["sabre_text@0.1.2/text"],
  "imports": [
    { "alias": "text", "target": "sabre_text@0.1.2/text", "visibility": "private", "file": "src/json.sabre", "span": { "start": { "byte": 24, "line": 3, "column": 1 }, "end": { "byte": 42, "line": 3, "column": 19 } } }
  ],
  "exports": { "names": [], "modules": [] },
  "items": []
}
```

| Field | Type | Meaning |
| --- | --- | --- |
| `id` | module key | `(package, module path)` as a string |
| `package` | object | manifest name and version |
| `path` | string | declared module path |
| `file` | path | package-relative source path |
| `root` | boolean | root module of the package |
| `headerVisibility` | `private`/`expose` | module header visibility |
| `declaredHeader` | boolean | false when the name is path-derived |
| `sourceHash` | hash | content hash of the module source |
| `dependencies` | array of module keys | `use` edges, deduplicated, sorted |
| `imports` | array | one entry per `use`, sorted by `alias` |
| `exports` | object | export map, §7.3 |
| `items` | array | item records, §7.3 |

The module graph is not duplicated: nodes are the `modules` array and edges
are `imports`/`dependencies`. Consumers compute reachability and transitive
re-exports themselves ([`modules.md`](modules.md) §7).

### 7.3 Item and export map records [PROPOSED]

`items` is sorted by `(namespace, name)`, one entry per declared item:

```json
{
  "name": "parse",
  "namespace": "value",
  "kind": "routine",
  "defPath": "sbr:sabre_json@0.1.0/json::value:parse",
  "signature": "routine parse(borrow text: Text) -> Result<Value, ParseError>",
  "visibility": "expose",
  "exported": true,
  "file": "src/json.sabre",
  "span": { "start": { "byte": 100, "line": 8, "column": 1 }, "end": { "byte": 160, "line": 12, "column": 2 } }
}
```

- `namespace` is the closed enum `type`, `value`, `meta`, `member`; for
  `member`, `memberOf` names the type.
- `kind` is the [`modules.md`](modules.md) item kind (`routine`, `value`,
  `record`, `variant`, `contract`, `alias`, `unit`, `foreign-routine`,
  `extend-item`, `check`, `meta-routine`).
- `defPath` is the stable item id ([`incremental.md`](incremental.md) §3.2).
  `defPathHash` is optional, for the same reason as in §5.7.
- `visibility` is `private` or `expose`. `exported` is true exactly when the
  item is addressable from another module.
- Private items MAY be included, marked `private`; they MUST NOT appear in
  `exports`. `--public-only` omits them from `items`.

`exports` stores direct edges only:

```json
{
  "names": [
    {
      "namespace": "value",
      "name": "parse",
      "kind": "routine",
      "defPath": "sbr:sabre_json@0.1.0/json::value:parse",
      "visibility": "expose",
      "definingModule": "sabre_json@0.1.0/json"
    }
  ],
  "modules": [
    { "alias": "utf8", "target": "sabre_text@0.1.2/utf8" }
  ]
}
```

- `names` is sorted by `(namespace, name)`; `modules` by `alias`.
- `names` contains exactly the exposed, addressable items, keyed once per
  `(namespace, name)` ([`modules.md`](modules.md) §8 invariant).
- `modules` contains exposed `use` re-exports.
- A downstream resolver MUST reject a reference to a private item (E2014)
  and MUST NOT re-export it.

### 7.4 Determinism and privacy [PROPOSED]

- Modules are sorted by `id` (byte-wise), imports by `alias`, items by
  `(namespace, name)`, dependencies by module key.
- No timestamps, absolute paths, host names or hash-map order.
- The document contains no fields that depend on how many files were scanned
  or in which order.
- The same source inputs produce byte-identical documents (§11).
- Private items are marked, never silently dropped when included, never
  promoted to `exports`.

## 8. Compiler message stream (NDJSON)

### 8.1 Framing [PROPOSED]

Selected with `--message-format=json` on build, check, test and doc commands
(not `sabre run`, §3.1):

- One JSON object per line, compact, LF-terminated, UTF-8.
- Every record has `"reason"` (discriminator) and `"schema": 1`.
- `reason` is an open enum: a consumer MUST ignore a record whose `reason` it
  does not know.
- No record is split across lines and no line contains more than one record.
- The stream is ordered canonically (§8.4); it is not a set of interleaved
  parallel writes.

### 8.2 Record types [PROPOSED]

Examples abbreviate unchanged fields and use `sha256-...` where a real hash
appears.

`build-started`, first:

```json
{"reason":"build-started","schema":1,"package":{"name":"sabre-json","version":"0.1.0"},"triple":"x86_64-windows","profile":"debug","unitHash":"sha256-...","envHash":"sha256-..."}
```

`compiler-message`, per diagnostic:

```json
{"reason":"compiler-message","schema":1,"message":{"id":"E4001","name":"use-after-move","severity":"error","category":"ownership","message":"use of moved value `buffer`","file":"src/main.sabre","span":{"start":{"byte":120,"line":7,"column":10},"end":{"byte":126,"line":7,"column":16}},"snippet":"    sink(buffer);\n         ^^^^^^","explanation":"","structured":{},"suggestions":[],"related":[]}}
```

`compiler-artifact`, per produced or reused work product:

```json
{"reason":"compiler-artifact","schema":1,"package":{"name":"sabre-json","version":"0.1.0"},"target":{"name":"main","kind":"bin"},"triple":"x86_64-windows","profile":"debug","fresh":false,"artifacts":[{"kind":"object","path":"build/main.o","sha256":"sha256-...","bytes":1234},{"kind":"executable","path":"build/main.exe","sha256":"sha256-...","bytes":29184}],"executable":"build/main.exe"}
```

`build-finished`, last:

```json
{"reason":"build-finished","schema":1,"success":true,"exitCode":0}
```

Rules:

- `fresh` is true when the artifact was reused from cache without
  recomputation.
- `target.kind` is `bin` or `lib`; `triple` is the target triple (the same
  string as `build-started.triple`). `profile` is the manifest profile name.
- `success` is `exitCode == 0`. `exitCode` equals the process exit code.
- `package`, `target` and `profile` use the manifest identity, not a
  filesystem path.
- A record may gain fields in a minor change; consumers ignore them.

### 8.3 Artifact records and paths [PROPOSED]

`artifacts` is sorted by `path`. Each artifact is:

| Field | Type | Meaning |
| --- | --- | --- |
| `kind` | open enum | `object`, `library`, `executable`, `sir`, `query-graph`, `symbol-graph`, `context`, `doc`, `test-report` |
| `path` | path | where the driver wrote it |
| `sha256` | hash | content hash |
| `bytes` | integer | byte length |

Path rules:

- Forward slashes, no duplicate separators, no trailing slash.
- A path inside the package root is package-relative.
- A path outside it (for example `-o C:/out/app.exe`) is reported as the
  user spelled it, normalized to forward slashes. It is an input to the
  invocation, not volatile output.
- Cache-internal paths are never reported; only work products and requested
  dumps are.
- The executable artifact, when one is produced, is also named by
  `executable`. The field is omitted for a library build.

### 8.4 Ordering and completion [PROPOSED]

1. `build-started`.
2. For each compilation unit in dependency order: its `compiler-message`
   records in §4.7 order, then its `compiler-artifact` records sorted by
   artifact path.
3. `build-finished`.

Parallel work is buffered by the driver so the emitted order is the canonical
order, never the completion order. A stream that ends without
`build-finished` is incomplete; the consumer MUST treat it as a crash and
MUST NOT use its artifacts as validated.

## 9. Context file

### 9.1 Project part [DECIDED by tooling.md]

`sabre.context.json` is defined by [`tooling.md`](tooling.md) ("Project
context file"): `schema: 1`, language, compiler, project, targets,
dependencies, architecture, conventions, configuration and libraries. An
agent answers "where is the entry point", "which target", "which libraries",
"which conventions" from it without scanning the repository.

This document does not restate it. `project.root` is an absolute path in that
schema and is the one volatile field of the context file (§11.3).

### 9.2 Build record [PROPOSED]

The context file gains an optional `build` member describing the last build:

```json
{
  "schema": 1,
  "language": { "name": "SABRE", "version": "0.1" },
  "compiler": { "name": "sabrec", "version": "0.1.0", "commit": "" },
  "project": { "name": "sabre", "root": "C:/work/sabre", "manifest": "sabre.json" },
  "targets": ["x86_64-windows"],
  "dependencies": [],
  "architecture": { "entryPoints": ["compiler/selfhost/main.sabre"], "modules": [] },
  "conventions": { "indent": 4, "naming": "specification/lexical.md", "formattedBy": "sabre fmt" },
  "configuration": { "profiles": ["debug", "release"] },
  "libraries": [],
  "build": {
    "schema": 1,
    "target": "x86_64-windows",
    "profile": "debug",
    "settings": { "optimize": "none", "debugInfo": true, "overflow": "trap", "features": [] },
    "flags": [],
    "inputs": [
      { "path": "sabre.json", "sha256": "sha256-..." },
      { "path": "src/main.sabre", "sha256": "sha256-..." }
    ],
    "outputs": [
      { "kind": "executable", "path": "build/main.exe", "sha256": "sha256-...", "bytes": 29184 }
    ],
    "envHash": "sha256-...",
    "unitHash": "sha256-...",
    "success": true,
    "exitCode": 0,
    "diagnostics": { "errors": 0, "warnings": 0, "notes": 0 }
  }
}
```

| Field | Type | Meaning |
| --- | --- | --- |
| `schema` | integer | build record major |
| `target` | string | target triple |
| `profile` | string | manifest profile name |
| `settings` | object | resolved semantic settings: `optimize`, `debugInfo`, `overflow` and `features` (sorted strings); the first three use exactly the manifest profile values of [`tooling.md`](tooling.md) |
| `flags` | array of strings | semantic command-line options, normalized and sorted; presentation flags excluded |
| `inputs` | array | `{path, sha256}` for every file that participated: manifest, lockfile when present, compiled sources, generated inputs |
| `outputs` | array | `{kind, path, sha256, bytes}` for every work product and dump |
| `envHash` | hash | environment key of [`incremental.md`](incremental.md) §3.6 |
| `unitHash` | hash | unit key of [`incremental.md`](incremental.md) §3.6 |
| `success` | boolean | build succeeded |
| `exitCode` | integer | process exit code |
| `diagnostics` | object | counts, same rule as §4.1 |

Rules:

- `inputs` and `outputs` are sorted by `path`; `flags` and `features` are
  sorted and deduplicated.
- Hashes are `sha256-<hex>`. `envHash` and `unitHash` are the cache keys, so
  an agent can correlate a context file with `.sabre-cache/`.
- The record is written on failure too, with the partial outputs and the
  diagnostic counts. An agent reads `success`, `exitCode` and `diagnostics`
  first.
- No timestamps, durations or absolute paths other than `project.root`.
- The record is regenerated, never appended; it describes the last build.

### 9.3 Writing rules [PROPOSED]

- `sabre context` writes the project part and preserves an existing `build`
  member.
- `sabre build --context <file>` writes or updates the `build` member
  atomically (temporary file in the same directory, flush, rename).
- `sabre build --json` prints the same `build` object to stdout.
- A failed write is W7006-class (`cache-write-failed` is about the cache; a
  separate context-write warning is open, A8).
- The context file is never a build input: changing it MUST NOT change any
  compiled output.

## 10. JSON-RPC and LSP

### 10.1 Protocol [DECIDED by tooling.md]

`sabre-lsp` speaks JSON-RPC 2.0 over stdio for LSP 3.17
([`tooling.md`](tooling.md), Language server). This document does not
redefine the protocol, framing, capabilities or method set; it defines only
how the SABRE diagnostic object maps onto LSP.

### 10.2 Diagnostic mapping [PROPOSED]

| SABRE | LSP |
| --- | --- |
| `severity: "error"` | `DiagnosticSeverity.Error` (1) |
| `severity: "warning"` | `DiagnosticSeverity.Warning` (2) |
| `severity: "note"` | `DiagnosticSeverity.Information` (3) |
| `id` | `code` (string) |
| `name` | `codeDescription.href` is not used; the name goes in `data.name` |
| `message` | `message` |
| `file`, `span` | `range` in the document |
| `related`, `labels` | `relatedInformation` |
| whole object | `data` |

- The server declares `positionEncoding: "utf-8"`. With that encoding an LSP
  `character` is the UTF-8 byte offset within the line, and `line` is
  `span.start.line - 1`. The server derives both from `byte`, which is
  authoritative; `column` is not used for the conversion because it counts
  Unicode scalar values, not bytes.
- `source` is `"sabre"`.
- Both push (`textDocument/publishDiagnostics`) and pull
  (`textDocument/diagnostic`) carry the same set for a file: the §4 dedup and
  order rule applies, and the file's diagnostics are exactly the entries of
  the CLI document with that `file`.
- No LSP tag (`Unnecessary`, `Deprecated`) is emitted in 0.1.

### 10.3 Code actions [PROPOSED]

Only `machine-applicable` suggestions become quick fixes
(`textDocument/codeAction`, `CodeActionKind.QuickFix`). `maybe-incorrect` and
`has-placeholder` suggestions may be offered with their applicability in the
title and MUST NOT be applied automatically. `display-only` suggestions are
not code actions.

### 10.4 No separate JSON-RPC API in 0.1 [OPEN]

No JSON-RPC surface for the compiler itself is defined. Whether `sabrec`
should expose one (for agents that do not need editor semantics) is open
(A9). The LSP is the only JSON-RPC interface specified by the project
([`tooling.md`](tooling.md)).

## 11. Determinism

### 11.1 Requirements [DECIDED]

For the same inputs ([`incremental.md`](incremental.md) §7.1) and the same
compiler version, every document and stream defined here MUST be
byte-identical regardless of:

- cache hit or miss;
- parallelism and `--jobs`;
- machine, CPU and core count;
- working directory and path spelling (subject to §11.2 path rules);
- file mtimes and creation order;
- environment and locale;
- hash seeds and process identity;
- the order in which independent work ran.

A difference is a compiler defect, not a formatting variation. This extends
[`incremental.md`](incremental.md) §8.1 from query values and work products
to the JSON interface.

### 11.2 Canonical rules [DECIDED]

- Serialization: §3.3.
- Ordering: the per-array rule of each section; unordered sets are sorted by
  their documented key before output.
- Paths: package-relative with `/` for files under the package root. The
  command-line spelling is not part of the output. Where an existing document
  says otherwise ([`diagnostics.md`](diagnostics.md): "as given on the
  command line"), the conflict is open (A2).
- Hashes: `sha256-<hex>`; a hash is never rendered from a truncated value in
  a stable field.
- Text: no locale-dependent number or text formatting.
- The same canonical serializer is used for output and for any hash over a
  document.

### 11.3 Volatile fields [DECIDED]

A field is volatile only if this table lists it. Volatile fields are excluded
from byte-identity comparison and from content hashes; everything else is
stable.

| Document | Field | Why |
| --- | --- | --- |
| `sabre.context.json` | `project.root` | absolute machine path ([`tooling.md`](tooling.md)) |

Nothing else is volatile. In particular, `compiler.commit`, `-o` paths,
artifact paths and hashes are stable inputs or outputs, not volatility. A
document that wants to carry timings or durations MUST put them in a separate
output that is explicitly not part of this schema (for example
`--timings`, [`incremental.md`](incremental.md) §9.2), never in the stable
document.

### 11.4 Verification [DECIDED]

- Golden-file tests compare documents byte-exactly after CRLF-to-LF
  normalization, like SIR golden files ([`sir.md`](sir.md) §10.6).
- A determinism test runs the same command twice with different `--jobs`,
  working directories, locales and a cold/warm cache, and compares bytes.
- The self-hosting gate ([`incremental.md`](incremental.md) §8.2) remains the
  acceptance test for artifacts; these tests cover the JSON interface.
- A schema validation of every emitted document against the shipped schema is
  part of the test suite.

## 12. Shipped JSON Schema files

### 12.1 Names and locations [DECIDED]

The schemas are JSON Schema documents shipped with the compiler:

- source of truth in the repository: `compiler/schema/v1/`;
- installed: `<toolchain-root>/share/sabre/schema/v1/`;
- embedded in the `sabrec` binary: the same files, so `sabrec schema <name>`
  works without an install tree.

The directory is versioned by the API major (`v1`); a future major adds
`v2/` and keeps `v1/` for at least one release cycle.

| File | Document | `$id` | Owner |
| --- | --- | --- | --- |
| `diagnostic.schema.json` | one diagnostic object (§4.2) | `urn:sabre:schema:diagnostic:1` | this document with [`diagnostics.md`](diagnostics.md) |
| `diagnostics.schema.json` | the diagnostics document (§4.1) | `urn:sabre:schema:diagnostics:1` | this document with [`diagnostics.md`](diagnostics.md) |
| `compiler-message.schema.json` | one NDJSON record (§8) | `urn:sabre:schema:compiler-message:1` | this document |
| `sir.schema.json` | SIR JSON dump (§5) | `urn:sabre:schema:sir:1` | this document with [`sir.md`](sir.md) |
| `query-graph.schema.json` | query graph (§6) | `urn:sabre:schema:query-graph:1` | [`incremental.md`](incremental.md) §9.2 |
| `symbol-graph.schema.json` | symbol graph (§7) | `urn:sabre:schema:symbol-graph:1` | this document with [`modules.md`](modules.md) |
| `context.schema.json` | context file including `build` (§9) | `urn:sabre:schema:context:1` | this document with [`tooling.md`](tooling.md) |
| `manifest.schema.json` | `sabre.json` | `urn:sabre:schema:manifest:1` | [`tooling.md`](tooling.md) |
| `lockfile.schema.json` | `sabre.lock.json` | `urn:sabre:schema:lockfile:1` | [`tooling.md`](tooling.md) |
| `doc-api.schema.json` | `api.json` | `urn:sabre:schema:doc-api:1` | [`tooling.md`](tooling.md) |

The last three are listed because they ship in the same directory; this
document does not define their content. The test-runner JSON
([`tooling.md`](tooling.md), Test runner) has no schema yet and is not listed
(A12).

### 12.2 Schema content rules [DECIDED]

- Every file begins with `$schema` (dialect is open, A10), `$id`, `title`,
  `description` and `type`.
- `$id` is the URN in §12.1. It is stable for the major version.
- `additionalProperties` is `true` (or omitted) in every object, because
  consumers must ignore unknown fields (§2.3). A producer-side lint MAY warn
  on unknown fields, but the schema does not reject them.
- Required fields are exactly those marked required in this document.
- Enums are spelled out, with a comment (in `description`) when open.
- Definitions shared by several files are duplicated or referenced by
  relative `$ref`; cross-file references resolve inside the same `v1`
  directory.
- A schema file is immutable per major except for additive changes; a change
  that removes or retypes anything requires a new major directory.

### 12.3 Discovery [PROPOSED]

```
sabrec schema --list [--json]
sabrec schema <name> [--major <n>]
```

`--list --json` prints:

```json
{
  "schema": 1,
  "compiler": { "name": "sabrec", "version": "0.1.0", "commit": "" },
  "schemas": [
    { "name": "diagnostic", "id": "urn:sabre:schema:diagnostic:1", "major": 1, "title": "SABRE diagnostic" }
  ]
}
```

The list is sorted by `name`. `sabrec schema <name>` prints the schema
document itself; the output is deterministic. An unknown name is a usage
error. The command does not exist yet.

## 13. Diagnostic names and codes

### 13.1 Naming [DECIDED]

- The code is `id`, the stable identifier of
  [`diagnostics.md`](diagnostics.md): `E`, `W` or `N`, family digit, three
  digits.
- The name is `name`, kebab-case, derived from the code's meaning. Names are
  stable once published and are never reused for a different meaning.
- One code has exactly one name and one name exactly one code, enforced by
  the compiler's catalog ([`diagnostics.md`](diagnostics.md), Explain
  system).
- A name is normative only when its source document spells it. For ids whose
  source gives a prose description, the kebab-case name here is [PROPOSED].

### 13.2 Existing

Named in [`diagnostics.md`](diagnostics.md) (examples) and
[`modules.md`](modules.md)/[`mangling.md`](mangling.md) as existing. The
catalog is not implemented; "existing" means named by the specification.

| ID | Name | Family | Source |
| --- | --- | --- | --- |
| E1001 | `unexpected-token` | syntax | diagnostics.md |
| E2001 | `unknown-name` | names | diagnostics.md, modules.md |
| E3001 | `type-mismatch` | types | diagnostics.md |
| E4001 | `use-after-move` | ownership | diagnostics.md, incremental.md |
| E4002 | `cannot-mutably-borrow` | ownership | diagnostics.md |
| E4003 | `borrow-does-not-live-long-enough` | ownership | diagnostics.md |
| E4004 | `cannot-assign-to-immutable-binding` | ownership | diagnostics.md |
| E5001 | `unsupported-instruction` | ir | diagnostics.md |
| E6001 | `unresolved-symbol` | linker | diagnostics.md, mangling.md |

### 13.3 Proposed by other documents

Every id below MUST be registered in the catalog before use.

| ID | Name | Family | Source |
| --- | --- | --- | --- |
| E2002, E2003 | pattern path diagnostics (names not restated here) | names | [`patterns.md`](patterns.md), cited by modules.md |
| E2010 | `module-not-found` | names | modules.md §9 |
| E2011 | `private-module` | names | modules.md §9 |
| E2012 | `duplicate-module` | names | modules.md §9 |
| E2013 | `duplicate-import` | names | modules.md §9 |
| E2014 | `private-item` | names | modules.md §9 |
| E2015 | `duplicate-definition` | names | modules.md §9 |
| E2016 | `private-type-in-public-interface` | names | modules.md §9 |
| E2017 | `initialization-cycle` | names | modules.md §9 |
| E2018 | `main-unit-missing` | names | modules.md §9 |
| E2019 | `main-unit-duplicate` | names | modules.md §9 |
| E2020 | `ambiguous-name` | names | modules.md §9 |
| W2010 | `module-path-mismatch` | names | modules.md §9 |
| W2011 | `orphan-module` | names | modules.md §9 |
| W2012 | `package-shadowed` | names | modules.md §9 |
| E6005 | `duplicate-symbol` | linker | mangling.md |
| E6006 | `invalid-symbol-name` | linker | mangling.md |
| E7001 | `entry-module-invalid` | build | modules.md §9 |
| E7002 | `query-cycle` | build | incremental.md §10 |
| E7003 | `untracked-read` | build | incremental.md §10 |
| E7004 | `work-product-mismatch` | build | incremental.md §10 |
| W7005 | `cache-entry-discarded` | build | incremental.md §10 |
| W7006 | `cache-write-failed` | build | incremental.md §10 |

### 13.4 New in this document

| ID | Name | Severity | Meaning | Status |
| --- | --- | --- | --- | --- |
| E7007 | `unsupported-schema-version` | error | a machine-readable document has a `schema` major the consumer does not implement | proposed |

No `N` ids are assigned. A child note MAY carry an `N` id from the same
catalog; the family scheme already reserves them, and none are registered
yet.

## 14. What stage0 does today

Facts, from [`../bootstrap/stage0/README.md`](../bootstrap/stage0/README.md),
[`../tests/spec/README.md`](../tests/spec/README.md) and
`bootstrap/stage0/seed.hex`:

- stage0 is `seed.exe`, the hand-encoded PE32+ interpreter for the Core
  subset, generated from `seed.hex`. It is the only SABRE implementation that
  runs.
- It emits **no machine-readable output**: no JSON, no NDJSON, no schema
  field, no diagnostic id, no span, no AST, SIR or symbol dump, no query
  graph, no context file, no artifact record.
- It has no option parser. The first argument is treated as a source file
  path; flags such as `--json` do not exist.
- On success it exits 0, or with the `give` value of the unit body. The
  built-in program exits 46.
- On a parse or semantic error it writes the fixed 19-byte text
  `SABRE: parse error\n` to stdout and exits 1 (`parse_error`, RVA 0x14DF,
  writes through the stdout handle). Some EOF paths exit 1 with no text.
- On a Win32 file I/O failure it writes `SABRE: io error\n` to stdout and
  exits 2 (`io_error`, RVA 0x3B80).
- It produces no object file, executable, library or metadata. The only
  files it writes are those the interpreted program asks for through
  `file.save`.
- `sabre` and `sabrec` do not exist as executables, and no source in the
  repository emits any document defined here.

The two fixed strings are not diagnostics in the sense of
[`diagnostics.md`](diagnostics.md): they have no id, severity, span,
explanation or structured detail.

## 15. Implemented versus specified

| Interface | Implemented |
| --- | --- |
| stage0 fixed error text (`SABRE: parse error`, `SABRE: io error`) | yes, as fixed text |
| diagnostic object (§4.2) | none |
| diagnostics document (§4.1) | none |
| NDJSON message stream (§8) | none |
| SIR JSON dump (§5) | none |
| query graph JSON (§6) | none |
| symbol graph JSON (§7) | none |
| context build record (§9) | none |
| LSP diagnostic mapping (§10) | none |
| JSON Schema files (§12) | none |
| determinism tests (§11.4) | none |

Everything in §2-§13 is specified only. Nothing in this document is
implemented.

## 16. Open questions

- **A1. One version field.** Whether [`diagnostics.md`](diagnostics.md)
  replaces `schemaVersion: "0.1"` with the integer `schema`, keeps both
  (§2.4), or maps the content version to a major.
- **A2. Path spelling.** [`diagnostics.md`](diagnostics.md) says paths are as
  given on the command line; [`incremental.md`](incremental.md) §8.1 requires
  output independent of absolute paths and working directory. Whether machine
  output is always package-relative.
- **A3. Diagnostic extensions.** Whether `name`, `labels`, `children`,
  `applicability` and `rendered` enter [`diagnostics.md`](diagnostics.md)
  schema 0.1 or a new content major, and how `related` and `labels` are
  unified.
- **A4. Deduplication merge.** Whether same-key diagnostics are merged as in
  §4.7 or both kept, and how auxiliary arrays are unioned.
- **A5. Rendered text.** Whether `rendered` belongs in documents at all,
  whether it is always ANSI-free, and whether it is stream-only.
- **A6. SIR JSON.** [`sir.md`](sir.md) O10: structured JSON versus a line
  mapping, spans in the JSON form, and whether positional node ids are
  useful. This document proposes a structured encoding.
- **A7. Symbol graph artifact.** Whether this JSON is the public projection
  of a future binary metadata artifact ([`modules.md`](modules.md) §7,
  [`incremental.md`](incremental.md) I14) or the artifact itself, and whether
  private items are included by default.
- **A8. Context build record.** Whether `sabre build` writes it
  automatically, only with a flag, or into a separate `sabre.build.json`;
  whether the context schema rejects unknown fields as the manifest does; and
  which warning covers a failed context write.
- **A9. Standalone JSON-RPC.** Whether `sabrec` exposes a JSON-RPC API beyond
  LSP (§10.4).
- **A10. JSON Schema dialect and embedding.** 2020-12 versus draft-07,
  whether schemas are embedded in the binary, and whether the URN `$id`
  convention is permanent.
- **A11. Streaming order.** Whether the canonical per-file order of §4.8 is
  required (this document says yes) or the stream is unordered and consumers
  sort.
- **A12. Compiler identity.** Whether `compiler.version`/`commit` belong in
  the SIR and symbol dumps, and whether the AST and test-runner JSON get
  schemas in the same `v1` directory.

## 17. Document integration

This document is not yet listed in the document table of
[`README.md`](README.md), has no `CHANGELOG.md` entry and no schema files on
disk. Adding the table row, the changelog note and the `compiler/schema/v1/`
files is the integration change required by the specification rules; it is
not part of writing this document.
