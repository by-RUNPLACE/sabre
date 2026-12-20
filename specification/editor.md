# Editor tooling

Specification version 0.1. LSP protocol version 3.17. Custom editor API
schema version 1.

Implementation state: not implemented. `STATUS.md` records the LSP, the
formatter, and the debugger, profiler and analyzer as NOT STARTED. The stage0
seed is the only SABRE implementation that runs; it emits no JSON, has no
option parser, and reports errors as fixed text. This document is a design
contract for the editor tools. It does not describe existing behavior, and no
part of it is claimed as implemented.

Related documents: [`tooling.md`](tooling.md) (CLI, LSP capability list,
formatter rules, analyzer), [`compiler-api.md`](compiler-api.md) (diagnostic
JSON, LSP diagnostic mapping), [`diagnostics.md`](diagnostics.md) (identifier
scheme), [`incremental.md`](incremental.md) (query database, stable keys),
[`modules.md`](modules.md) (module identity, package layout),
[`type-inference.md`](type-inference.md) (query boundaries, error recovery),
[`sir.md`](sir.md) (SIR dump format), [`abi.md`](abi.md) (debug information),
`../STATUS.md` (implementation state).

## 1. Scope and conventions

### 1.1 Decided, proposed, open

Every normative point carries one marker, with the meaning used in
[`sir.md`](sir.md) §1.1:

- **[DECIDED]** - normative. An implementation MUST follow it. It means
  decided by this document, not implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not
  normative, may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The S-numbers refer to §15. An implementation
  MUST NOT assume an answer, in the same sense as the open questions in
  `README.md`.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposed design, not a normative
requirement.

### 1.2 Scope [DECIDED]

This document specifies:

- the `sabre-lsp` language server: transport, capabilities, document
  lifecycle, analysis model, and the mapping from editor requests to compiler
  queries;
- the editor-facing behavior of the canonical formatter;
- an outline of the debug adapter (DAP), marked proposed;
- the JSON shapes of non-standard LSP requests, marked proposed;
- determinism, latency and testability requirements.

It does not specify:

- the Language Server Protocol itself, which is LSP 3.17;
- the formatter's layout rules, owned by [`tooling.md`](tooling.md);
- the compiler query system, owned by [`incremental.md`](incremental.md);
- the SIR text format, owned by [`sir.md`](sir.md);
- debug information layout, owned by [`abi.md`](abi.md);
- the `sabre-analyze` command line, owned by [`tooling.md`](tooling.md);
- machine IR, which has no specification ([`sir.md`](sir.md) O11).

The language server is also the interface for automated clients: `tooling.md`
states that an AI client can use it exactly like an editor. No separate agent
protocol is defined here; whether `sabrec` should expose a second JSON-RPC API
is [`compiler-api.md`](compiler-api.md) A9.

### 1.3 Terms

| Term | Meaning |
| --- | --- |
| server | The `sabre-lsp` executable. |
| client | The editor or automated agent that speaks LSP to the server. |
| document | One `.sabre` file, identified by URI, open in the client or read from disk. |
| overlay | The in-memory text of an open document, which may differ from disk. |
| snapshot | An immutable view of the overlays and the package index at one request dispatch. |
| package index | The module table, import graph and item table of a package. |
| editor query | A compiler query requested by the server on behalf of an editor request. |
| broken code | Source for which a compiler phase reports an error or cannot produce a complete value. |
| workspace root | A folder from the client's `workspaceFolders`, or `rootUri`. |
| reference machine | The machine class against which latency budgets are defined (§12.3). |

## 2. Language server

### 2.1 Name and invocation [DECIDED]

- The language server is `sabre-lsp`, the name used by
  [`tooling.md`](tooling.md).
- `sabre-analyze` is a separate lint executable. `sabre-lsp` may run the same
  rules in-process, but the two are not the same program and this document
  does not merge them.
- Invocation: `sabre-lsp [--stdio]`. No argument and `--stdio` both select
  stdio. `--help` and `--version` follow the attribution rule of
  [`tooling.md`](tooling.md). Any other argument is a usage error.
- The exit code of a usage error is `2` [PROPOSED]; the CLI exit codes of the
  `sabre` driver are not defined by [`tooling.md`](tooling.md).

### 2.2 Transport [DECIDED]

- JSON-RPC 2.0 over stdio with `Content-Length` framing, LSP 3.17
  ([`tooling.md`](tooling.md), Language server).
- stdin carries client messages; stdout carries server messages only. The
  server MUST NOT print logs, banners or diagnostics to stdout. Logging goes
  to stderr or to `window/logMessage`.
- No other transport is defined in 0.1: no TCP, named pipe, socket or
  WebSocket. The server MUST reject a transport option it does not implement.
- After `shutdown` followed by `exit`, the process exits 0. On `exit` without
  `shutdown`, it exits 1. End of file on stdin is treated as `exit` with the
  same rule [PROPOSED].
- One server instance serves one client and all of its workspace folders
  [PROPOSED]. Running two instances over the same workspace is allowed; they
  do not share in-memory state.

### 2.3 Position encoding [PROPOSED, compiler-api.md §10.2]

- The server prefers `positionEncoding: "utf-8"`: `line` is zero-based and
  `character` is the UTF-8 byte offset within the line.
- LSP requires every client to support UTF-16. If the client does not offer
  UTF-8, the server MUST declare `utf-16` and convert. `compiler-api.md` §10.2
  states the UTF-8 case only; it is read together with this rule.
- A line ends at LF, CRLF or CR, as in [`lexical.md`](lexical.md). The
  position of a character is measured within the line content; the line
  terminator is not part of it. A position at the end of the content equals
  the content length.
- Diagnostics are converted from the byte span, which is authoritative:
  `line = span.start.line - 1`, and `character` is the byte offset from the
  start of that line. `column` is not used because it counts Unicode scalar
  values, not bytes.
- For a query, a position beyond the line end is clamped to the line end and a
  position inside a multi-byte scalar is clamped to the scalar boundary. For
  an edit, either case makes the change invalid (§4.2). The server MUST NOT
  panic on either.
- Converting between UTF-8 and UTF-16 uses a per-document line index; the
  server MUST NOT rescan the whole document per position.

### 2.4 Workspace and configuration [PROPOSED]

- Workspace folders come from `initialize`. If the client sends none,
  `rootUri` is the single folder. If both are absent, the server runs in
  single-file mode.
- Configuration precedence: `initializationOptions.sabre`, then
  `sabre.context.json` at the workspace root, then `sabre.json` discovered
  from the document upward, then single-file mode.
- `sabre.context.json` is the machine-readable project description of
  [`tooling.md`](tooling.md). The server reads `project.manifest`,
  `project.root`, `dependencies` and `targets`; it does not write the file.
- `workspace/didChangeConfiguration` carries settings under the `"sabre"`
  object. Settings defined in 0.1: `diagnostics.debounceMs` (§4.4) and
  `diagnostics.mode` (`"auto"`, `"push"` or `"pull"`, §7.3). Other settings
  are [OPEN] S15.
- Single-file mode: the server treats each open document as a root module of
  an implicit package named `untitled`. Imports resolve only among open
  documents. Cross-file features are limited to that set.
- A change to a manifest, lockfile or context file reconfigures and reindexes
  the workspace (§4.6).

### 2.5 Lifecycle [DECIDED]

- `initialize` is the first request. Before it, requests receive
  `ServerNotInitialized` (-32002) and notifications other than `exit` are
  dropped.
- The server MUST answer `initialize` without waiting for the package index.
  Indexing starts after `initialized` and reports progress (§12.4).
- The result carries `capabilities` (§3) and `serverInfo`
  `{ "name": "sabre-lsp", "version": "0.1.0" }`.
- After `shutdown`, the server accepts no new request except `exit`.
- Unknown requests receive `MethodNotFound` (-32601). Unknown notifications
  are ignored; an unknown `$/` request receives `MethodNotFound`.

## 3. Capabilities

### 3.1 Advertised set

The set is the capability list of [`tooling.md`](tooling.md) (Language
server); the protocol details below are this document's.

| Capability | Methods | 0.1 |
| --- | --- | --- |
| text synchronization | `didOpen`, `didChange`, `didSave`, `didClose` | [DECIDED] incremental sync, open/close, save |
| diagnostics, push | `textDocument/publishDiagnostics` | [DECIDED, tooling.md] |
| diagnostics, pull | `textDocument/diagnostic` | [DECIDED, tooling.md]; `interFileDependencies: true`, `workspaceDiagnostics: false` [PROPOSED] |
| completion | `textDocument/completion` | [DECIDED, tooling.md]; snippets, trigger characters `.` and `:` [PROPOSED]; `completionItem/resolve` not in 0.1 |
| hover | `textDocument/hover` | [DECIDED, tooling.md] |
| navigation | `textDocument/definition`, `declaration`, `implementation` | [DECIDED, tooling.md] |
| references | `textDocument/references`, `documentHighlight` | [DECIDED, tooling.md] |
| rename | `textDocument/rename`, `prepareRename` | [DECIDED, tooling.md] |
| symbols | `textDocument/documentSymbol`, `workspace/symbol` | [DECIDED, tooling.md]; `workspaceSymbol/resolve` not in 0.1 |
| signature help | `textDocument/signatureHelp` | [DECIDED, tooling.md] |
| code actions | `textDocument/codeAction` | [DECIDED, tooling.md]; quick fixes only, [`compiler-api.md`](compiler-api.md) §10.3 |
| formatting | `textDocument/formatting`, `textDocument/rangeFormatting` | [DECIDED, tooling.md]; behavior §9 |
| semantic tokens | `textDocument/semanticTokens/full` | [DECIDED, tooling.md]; legend §8.1 [PROPOSED] |
| inlay hints | `textDocument/inlayHint` | [DECIDED, tooling.md]; kinds §8.3 [PROPOSED] |
| folding | `textDocument/foldingRange` | [DECIDED, tooling.md] |
| configuration | `workspace/didChangeConfiguration` | [PROPOSED] |

### 3.2 Not supported in 0.1 [DECIDED]

The server MUST NOT advertise, and MUST reject with `MethodNotFound`: call
hierarchy, type hierarchy, selection range, linked editing range, document
link, document color, code lens, inline value, moniker, notebook
synchronization, workspace diagnostics, on-type formatting, and the resolve
methods for completion items, code actions and workspace symbols.

Adding one of them requires a schema addition to this document, not an
undocumented extension.

### 3.3 Client capability negotiation [PROPOSED]

- The server MUST honor the client's `general.positionEncodings`,
  `textDocument.completion.completionItem.snippetSupport`,
  `textDocument.hover.contentFormat`,
  `textDocument.documentSymbol.hierarchicalDocumentSymbolSupport`,
  `textDocument.definition.linkSupport`,
  `textDocument.rename.prepareSupport`,
  `textDocument.codeAction.codeActionLiteralSupport`,
  `workspace.workspaceEdit.documentChanges`, and
  `workspace.workspaceEdit.resourceOperations`.
- When a client lacks a capability, the server uses the fallback form (plain
  text hover, flat symbols, `Location` instead of `LocationLink`, `changes`
  instead of `documentChanges`) or does not offer the feature.
- Capabilities are registered statically in `initialize`. Dynamic
  registration is not used in 0.1 [DECIDED].

## 4. Document lifecycle

### 4.1 Open, change, save, close [DECIDED]

- `didOpen` creates an overlay from the notification's text. The server MUST
  NOT assume any earlier notification for that URI.
- `didChange` updates the overlay by §4.2.
- `didSave` triggers immediate diagnostics. The server uses the overlay when
  present; `includeText` is not requested.
- `didClose` removes the overlay. The disk content becomes authoritative, and
  the server clears any pushed diagnostics for that URI. The package index
  keeps the disk entry.
- A notification for an unknown URI is ignored and logged to stderr; it is
  never an error response, because notifications have no response.

### 4.2 Applying incremental changes [DECIDED]

- `textDocumentSync.change` is `2` (Incremental). Each `contentChanges` entry
  is applied in the order given.
- An entry with a `range` replaces the half-open range with its text. An
  entry without a range replaces the whole document; later entries in the
  same notification apply to the replaced text.
- `rangeLength`, when present, is ignored. The range is authoritative.
- Ranges are converted to byte offsets against the current text, validated
  (start not after end, both in bounds, both on scalar boundaries), and
  applied to a working copy.
- If any entry is invalid, the server MUST discard the whole notification,
  keep the previous text, and log to stderr. It MUST NOT commit a prefix of
  the changes.
- If the notification's version is not greater than the stored version, it
  is stale: the server discards it and logs to stderr.
- The overlay text is committed only after all entries are applied.

### 4.3 Versions and snapshots [DECIDED]

- Every open document has the client's version. The server never invents a
  version.
- A request is answered from an immutable snapshot taken at dispatch. A
  snapshot pairs overlay contents with a package index generation.
- In-flight requests MAY finish against an older snapshot. Results MUST NOT
  mix data from two snapshots. The server SHOULD cancel requests that read a
  document changed since their snapshot (§4.5).
- `publishDiagnostics` carries the document version it was computed for. A
  pull report carries a `resultId` derived from the version and content hash
  [PROPOSED].
- A custom request MAY carry an optional `version`; if it does not match the
  current document, the server responds `ContentModified` (-32801)
  [PROPOSED].

### 4.4 Debounce [PROPOSED]

- After a `didChange`, diagnostics are computed when the document has been
  idle for 150 ms, or immediately on save or close.
- A new change cancels both the pending timer and an in-flight diagnostic
  computation for the older version.
- `diagnostics.debounceMs` is configurable from 0 to 2000, default 150. It
  changes when diagnostics are published, never their content.
- No other request is debounced. Completion, hover and navigation run on
  demand against the current snapshot.

### 4.5 Cancellation [DECIDED]

- `$/cancelRequest` has no response. The server MUST process it out of band
  while another request is computing.
- For a cancelled request the server MUST send exactly one response, an
  error with code `RequestCancelled` (-32800), unless the result is already
  computed, in which case it MAY send the result.
- Cancellation is advisory: a client MUST tolerate a result that arrives after
  it cancelled.
- A cancelled query MUST NOT be memoized with a partial value. The query
  database's in-progress entries are not values
  ([`incremental.md`](incremental.md) §2.5).
- A `didChange` for a document read by an in-flight request cancels that
  request with `ContentModified` (-32801) [PROPOSED].
- Notifications are never cancelled.

### 4.6 File watching [PROPOSED]

- When the client supports `workspace.didChangeWatchedFiles`, the server
  registers globs for `**/*.sabre`, `sabre.json`, `sabre.lock.json` and
  `sabre.context.json`.
- A manifest, lockfile or context change reconfigures the workspace and
  invalidates the package index.
- A source change for an unopened file updates the index at file granularity.
- Without file watching, unopened files are read when a snapshot is created;
  changes are noticed at the next request. The server MUST NOT poll.

## 5. Analysis model

### 5.1 One front end [PROPOSED]

`sabre-lsp` MUST use the compiler's lexer, parser, resolver, type checker and
ownership checker. It MUST NOT contain a second implementation of any of them.
The server is a protocol layer over the compiler's query system; an editor
answer and the corresponding `sabrec` answer for the same inputs MUST agree.

### 5.2 Query layers

The query kinds below are the subset of [`incremental.md`](incremental.md)
§2.6 used by the editor, plus two kinds proposed here. The query model,
purity, dependency recording and memoization are exactly
[`incremental.md`](incremental.md) §2. Every kind MUST be registered with the
compiler's query registry before use
([`incremental.md`](incremental.md) §2.1).

| Kind | Key | Value | Scope |
| --- | --- | --- | --- |
| `source_text` | `FileKey` | file bytes (input query) | file |
| `parse_file` | `FileKey` | syntax tree and syntax diagnostics | file |
| `module_index` | `PackageKey` | module path to file table | package |
| `resolve_module` | `ModuleKey` | import table, item table with DefPaths | module |
| `signature` | `DefPathHash` | canonical signature | item |
| `type_of` | `DefPathHash` | canonical type (projection) | item |
| `check_body` | `DefPathHash` | typed HIR and diagnostics | body |
| `check_ownership` | `DefPathHash` | ownership facts, region context and diagnostics | body |
| `sir_function` | `DefPathHash` + phase | SIR function (projection) | function |
| `format_file` | `FileKey` | formatted text or syntax-error diagnostic | file |

`check_ownership` is proposed here: [`type-inference.md`](type-inference.md)
§10.4 says the region context lives inside the ownership query, but
[`incremental.md`](incremental.md) §2.6 does not name that kind. `format_file`
is proposed here so the formatter has one pure, cacheable entry point. Both
names are [PROPOSED] and query granularity remains
[`incremental.md`](incremental.md) I4.

### 5.3 File, module, body and package scopes [DECIDED]

- **File queries** (`source_text`, `parse_file`, `format_file`) depend on one
  file's bytes. They serve synchronization, syntax diagnostics, document
  symbols, folding, semantic tokens and formatting.
- **Module queries** (`resolve_module`) depend on a module's file set and its
  imports. They serve definition, hover, completion of module items and
  signature help.
- **Body queries** (`signature`, `type_of`, `check_body`, `check_ownership`)
  depend on one item. They serve type hover, inlay hints, ownership
  explanations and SIR views.
- **Package queries** (`module_index`) depend on the package's file set. They
  serve workspace symbols, references and rename.
- A request MUST NOT force a wider scope than the mapping in §6 requires.

### 5.4 Fast partial analysis [DECIDED]

1. The server answers from the shallowest layer that can satisfy a request,
   per the mapping in §6.
2. A file-local syntactic request MUST NOT force a type check of any body.
3. The package index is built lazily per package and covers every `.sabre`
   file under the manifest's `paths.source`, plus dependency packages that are
   in the lockfile. Unreachable modules are indexed so that editing them
   works; [`modules.md`](modules.md) §2.3 does not compile them.
4. A request waits for the whole index only if it needs it: references,
   rename and workspace symbols.
5. Closed files are indexed to signatures, not checked to bodies, in 0.1
   [PROPOSED]. Body checking is on demand and keeps the query database's
   eviction policy [OPEN] S6.
6. A newly dispatched request MUST NOT use a stale index generation. An
   in-flight request may finish on the generation it started with (§4.3).

### 5.5 Error tolerance [DECIDED]

Every layer recovers from user errors:

- The lexer keeps the tokens before the error.
- The parser keeps a partial tree and error nodes, recovering at declaration,
  statement and arm boundaries.
- The resolver creates error items for names it cannot resolve.
- The type checker uses the error type and poisons dependent results
  ([`type-inference.md`](type-inference.md) §11).
- The ownership checker skips places whose type is the error type.

Consequences for the server:

- Every well-formed request MUST return the best-effort result defined in §6
  even when the document has lexical, syntax, name, type, ownership or module
  errors.
- An error response is reserved for invalid parameters, unknown methods,
  cancellation, content modified, an internal defect, or a request whose
  contract explicitly defines refusal (rename, §6.6).
- An empty result MUST NOT be used as a proxy for "analysis failed". Where a
  location is unknown, the method's contract says `null` or `[]`, and the
  diagnostics carry the reason.
- The server MUST NOT fabricate: no guessed type, no invented definition, no
  rename that may miss occurrences.
- An error type is never rendered as a concrete type. Hover shows the
  declared signature or a type-unavailable marker [PROPOSED].

### 5.6 Query reuse and cache policy [PROPOSED]

- The server uses an in-memory query database following
  [`incremental.md`](incremental.md) §2. Query keys and values contain no
  session-local identifiers ([`incremental.md`](incremental.md) §3.5).
- The server MUST NOT write `.sabre-cache/` in 0.1. Whether it may read an
  existing cache to warm the index is [OPEN] S5.
- Whether the server's database is the same instance as a concurrent
  `sabre build` is [OPEN] S1. [`incremental.md`](incremental.md) I15 asks
  whether `sabre-lsp` reuses the query database at all. This document proposes
  that it does; if that is accepted, I15 is resolved by recording it in
  `incremental.md`, which this document does not edit.
- An unregistered persisted query kind is discarded
  ([`incremental.md`](incremental.md) §5.6), never guessed at.

### 5.7 Overlays as input queries [PROPOSED]

- An unsaved buffer is not a filesystem read. `source_text` is keyed by
  `FileKey`, whose `content` is the SHA-256 of the text
  ([`incremental.md`](incremental.md) §3.3). The overlay is simply a different
  content hash, so query purity ([`incremental.md`](incremental.md) §2.2) is
  preserved.
- The driver, not a provider, supplies the overlay table when constructing
  input queries. No provider reads the editor's buffers or the clock.
- Disk reads for unopened files happen in the driver, once per snapshot, and
  enter the database as input queries with content hashes.

## 6. Request mapping

### 6.1 General rules [DECIDED]

- Every well-formed request returns the result defined in §6.2, including
  `null` or `[]` where the table says so. It MUST NOT fail because of errors
  in the user's code.
- Ranges in this document are half-open byte intervals; they are converted to
  LSP ranges at the protocol boundary. A zero-width span is a valid range.
- The server returns `LocationLink` when the client supports links and
  `Location` otherwise. Locations are ordered by §12.2.
- `position` is resolved against the snapshot's syntax tree. A position in
  trivia resolves to the nearest enclosing item or to `null`, per the method.

### 6.2 Mapping table

| LSP method | Editor queries | Result on broken code |
| --- | --- | --- |
| `textDocument/diagnostic`, `publishDiagnostics` | `parse_file`, `module_index`, `resolve_module`, `check_body`, `check_ownership`; manifest diagnostics | The diagnostics of the deepest layer that completed. Syntax diagnostics are never dropped. The set for a file equals the CLI document's entries for that file ([`compiler-api.md`](compiler-api.md) §10.2). |
| `textDocument/hover` | `resolve_module`, then `signature` or `type_of` | Declared signature when the type check failed, or the type-unavailable marker for a local with no declared type. `null` when no item resolves. No error type rendered as a concrete type. |
| `textDocument/completion` | `parse_file`, `resolve_module`, `signature` | Syntactic and resolved candidates. It never forces `check_body` (§6.5). Empty only when no candidate exists. |
| `textDocument/definition` | `resolve_module`; `module_index` for cross-module targets | Works from the partial tree. `null` when the symbol does not resolve. |
| `textDocument/declaration` | `resolve_module`, `module_index` | The declaration site, or `null`. |
| `textDocument/implementation` | `module_index`, `resolve_module` | Conforming declarations for a contract; `[]` when none are indexed. |
| `textDocument/references` | `module_index`, `resolve_module` | References found in successfully resolved files. An incomplete index is logged, never returned as an error. |
| `textDocument/documentHighlight` | `resolve_module`, current file only | Highlights in the current file, or `[]`. |
| `textDocument/prepareRename` | `resolve_module` | Range and placeholder, or `null`. Error nodes are not renameable. |
| `textDocument/rename` | `module_index`, `resolve_module` | Refusal (§6.6), never a partial rename. |
| `textDocument/formatting` | `format_file` | `[]` if the file has a syntax error ([`tooling.md`](tooling.md)). |
| `textDocument/rangeFormatting` | `format_file` | `[]` if the range is not self-contained or the file has a syntax error (§9.3). |
| `textDocument/codeAction` | diagnostics of the range, `parse_file`, `resolve_module` | Quick fixes whose spans still match the text; `[]` otherwise. |
| `textDocument/signatureHelp` | `resolve_module`, `signature` or `type_of` | `null` if the callee does not resolve. Active parameter is best effort from the tree. |
| `textDocument/semanticTokens/full` | `parse_file`, `resolve_module`, `type_of` when available | Tokens of the partial tree. No type is invented for an error node. |
| `textDocument/inlayHint` | `check_body`/`type_of` for the requested range, `signature` | Error-typed hints are omitted; parameter hints remain when the signature resolves. |
| `textDocument/documentSymbol` | `parse_file` | Symbols of the partial tree. |
| `workspace/symbol` | `module_index`, `resolve_module` | Matching indexed items, at most 100, ordered (§12.2). |
| `textDocument/foldingRange` | `parse_file` | Folds of the partial tree; lexical brace folding when the tree has none. |
| `sabre/sirView` (§11.2) | `sir_function` | `functions: []` with diagnostics when SIR cannot be built. Never an error for broken source. |
| `sabre/ownershipExplanation` (§11.3) | `check_ownership`, SIR ownership facts | Available facts and diagnostics. Never an error for broken source. |

### 6.3 Diagnostics [DECIDED]

- Push and pull return the same set for a file
  ([`compiler-api.md`](compiler-api.md) §10.2).
- The server computes diagnostics for open files and for files named by a
  pull request. It does not push diagnostics for files it has never seen.
- On a syntax error, the parse diagnostics are published together with any
  module diagnostics that do not depend on the failed tree.
- A body whose dependency failed is not checked; the server does not invent
  diagnostics for it, and it does not suppress the dependency's diagnostic.

### 6.4 Navigation [DECIDED]

- Definition of a local binding returns its declaration in the same file.
- Definition of an imported item goes through `resolve_module` of the
  importing file, never through a spelling match.
- Declaration returns the item's declaration site. For a module alias it is
  the module header, or the manifest entry for the root module.
- Implementation of a contract returns every conforming declaration in the
  indexed packages. A `conforms` declaration is the fact used.
- All locations carry a selection range (the identifier) and a target range
  (the declaration) [PROPOSED].

### 6.5 Completion [PROPOSED]

- Trigger characters are `.` and `:`. Completion is also valid on explicit
  invocation.
- Candidate sources, in order: local bindings and parameters in scope, items
  of the current module, imported modules' exposed items, the core prelude.
- `sortText` groups candidates: `0` locals and parameters, `1` current module
  items, `2` imported and prelude items, `3` keywords. Within a group, order
  by label.
- With snippet support, a routine candidate inserts its name and parameter
  placeholders. Without it, the plain name.
- Completion MUST NOT force `check_body`. Expected-type-directed filtering
  is [OPEN] S3 because it would either force a body check or make the result
  depend on what happened to be cached.

### 6.6 Rename [DECIDED]

- `prepareRename` returns the identifier range and its current text when the
  position resolves to a renameable item or local, and `null` otherwise.
  Error nodes, keywords and literals are not renameable.
- Rename is keyed by resolved identity, not by spelling: a `DefPathHash` for
  items, a local identity within its body for locals. Only occurrences that
  resolve to the same entity are edited; shadowed locals are separate.
- The new name MUST be a valid identifier ([`lexical.md`](lexical.md)) and
  MUST NOT be a reserved word. Otherwise the request fails with
  `InvalidParams` (-32602) and a message.
- Rename refuses with an error when the index is incomplete. An index is
  incomplete when any `.sabre` file under the package root failed to parse or
  resolve. A refusal is the defined behavior on broken code; a partial rename
  is not.
- Renaming an item declared outside the workspace root is refused: the server
  does not edit dependencies.
- The workspace edit uses `documentChanges` with document versions for open
  documents when the client supports it, and `changes` otherwise.

### 6.7 Formatting, code actions, tokens and hints

These methods follow §8, §9 and [`compiler-api.md`](compiler-api.md) §10.3:

- Only `machine-applicable` diagnostic suggestions become quick fixes.
  `maybe-incorrect` and `has-placeholder` suggestions may be offered with
  their applicability in the title and MUST NOT be applied automatically.
  `display-only` suggestions are not code actions.
- A quick fix is returned only if its span still matches the current text of
  the document; stale edits are dropped.
- Code actions are ordered by diagnostic span, then title.

## 7. Diagnostics

### 7.1 Origin [DECIDED]

The editor surfaces three kinds of messages:

- compiler diagnostics, structured values defined by
  [`diagnostics.md`](diagnostics.md);
- analyzer lints from `sabre-analyze` rules ([`tooling.md`](tooling.md),
  Static analysis), with `L` identifiers;
- server messages (`window/logMessage`, `window/showMessage`), which are not
  diagnostics and never carry a SABRE identifier.

### 7.2 Mapping to LSP [PROPOSED, compiler-api.md §10.2]

The mapping is defined by [`compiler-api.md`](compiler-api.md) §10.2 and is
not repeated in full. Key points:

- `severity` maps error to 1, warning to 2, note to 3.
- `code` is the SABRE `id` string.
- `source` is `"sabre"` for compiler diagnostics. For analyzer lints it is
  `"sabre-analyze"` [PROPOSED].
- `message` is the SABRE message.
- `range` is derived from `file` and `span` with the position encoding of
  §2.3.
- `relatedInformation` carries `related` and `labels`.
- `data` carries the whole SABRE diagnostic object, so a client can render
  the explanation, structured fields and suggestions.
- No LSP tag (`Unnecessary`, `Deprecated`) is emitted in 0.1.

### 7.3 Push and pull [PROPOSED]

- The server supports both transports because [`tooling.md`](tooling.md)
  requires both.
- `diagnostics.mode` selects behavior: `"auto"` uses pull when the client
  registers a diagnostic provider and push otherwise; `"push"` and `"pull"`
  force one. The server MUST NOT send unsolicited push diagnostics when pull
  is forced.
- Pull responses are `kind: "full"` with `items`, or `kind: "unchanged"`
  when the client sends the previous `resultId` and the document version has
  not changed.
- `resultId` is a hash of the document version and the ordered diagnostic
  set [PROPOSED].
- `interFileDependencies` is true: a change to one file can change another
  file's diagnostics. `workspaceDiagnostics` is false in 0.1.

### 7.4 Identifier inventory

| Class | Identifiers | Status |
| --- | --- | --- |
| Existing in the specification | `E1001` unexpected-token, `E2001` unknown-name, `E3001` type-mismatch, `E4001` use-after-move, `E4002` cannot-mutably-borrow, `E4003` borrow-does-not-live-long-enough, `E4004` cannot-assign-to-immutable-binding, `E5001` unsupported-instruction, `E6001` unresolved-symbol | Named, not implemented ([`compiler-api.md`](compiler-api.md) §13.2) |
| Proposed by other documents | `E2010`-`E2020`, `W2010`-`W2012`, `E7002`-`E7004`, `W7005`, `W7006`, `E7007` (not exhaustive) | Proposed, not implemented ([`compiler-api.md`](compiler-api.md) §13.3) |
| Analyzer lints | `L001` unused-import, ... | Named by [`tooling.md`](tooling.md); no registry or severity mapping yet |
| New in this document | none | - |
| Implemented | none | The stage0 seed prints fixed text only |

This document defines no diagnostic identifier [DECIDED]. The editor must
surface the compiler catalog, but adding an identifier is a change to
[`diagnostics.md`](diagnostics.md), not to this document.

The relation between `L` lint identifiers and the `E`/`W`/`N` scheme is
[OPEN] S8.

### 7.5 Server-level failures [DECIDED]

Server failures are JSON-RPC errors and log messages, not SABRE diagnostics:
`InvalidParams` (-32602), `MethodNotFound` (-32601), `RequestCancelled`
(-32800), `ContentModified` (-32801), `InternalError` (-32603). An internal
error carries a short message and MUST NOT terminate the session.

Family 9 does not exist in [`diagnostics.md`](diagnostics.md). If a
server-level SABRE diagnostic is ever needed, it requires a change there
[OPEN] S8.

## 8. Semantic tokens and inlay hints

### 8.1 Token legend [PROPOSED]

The legend is fixed for editor API schema 1. Indices are the array order.

| Index | LSP token type | SABRE construct |
| --- | --- | --- |
| 0 | `namespace` | module path segment, module alias |
| 1 | `type` | type alias name |
| 2 | `class` | not used |
| 3 | `enum` | variant type |
| 4 | `interface` | contract type |
| 5 | `struct` | record type |
| 6 | `typeParameter` | generic parameter |
| 7 | `parameter` | routine parameter |
| 8 | `variable` | local `value`/`change` binding |
| 9 | `property` | record field |
| 10 | `enumMember` | variant case |
| 11 | `function` | routine, unit, foreign routine |
| 12 | `method` | routine in an `extend` block |
| 13 | `macro` | `meta` item |
| 14 | `keyword` | reserved word |
| 15 | `modifier` | `borrow`, `mutate`, `take`, `parallel`, `unsafe` |
| 16 | `comment` | line and block comment |
| 17 | `string` | text and bytes literal |
| 18 | `number` | integer and float literal |
| 19 | `operator` | operator token |
| 20 | `decorator` | not used |

Modifiers, in order: `declaration` (index 0), `definition` (1),
`readonly` (2), `defaultLibrary` (3), `documentation` (4). A token carries the
modifiers that apply, as a bitset.

A client that does not support a token type still receives it; LSP allows
clients to ignore unknown types.

### 8.2 Encoding rules [DECIDED]

- Tokens are sorted by position, non-overlapping and relative-encoded as LSP
  requires.
- A token cannot span lines. A comment or text literal that spans lines is
  split into one token per line, with the same type and modifiers.
- `length` is measured in the negotiated position encoding's units.
- Tokenization is lexical and does not depend on whether the file parses.
  Types come from `type_of` only when a canonical type exists.
- Two runs on the same text produce identical tokens.

### 8.3 Inlay hints [PROPOSED]

The server supports two hint kinds:

- `type` (LSP kind 1): for a binding with no explicit annotation, text is
  `": "` followed by the canonical type. It is omitted when the type is the
  error type. The hint is placed after the binding name; padding left is
  false, padding right is true. The tooltip is the type's documentation when
  available.
- `parameter` (LSP kind 2): for an argument of a resolved call, text is the
  parameter name followed by `":"`. It is placed before the argument;
  padding left is true, padding right is false. It is omitted when the callee
  does not resolve.

Hints are returned only inside the requested range and are ordered by
position. Whether the client displays them is client policy.

## 9. Formatting

### 9.1 Canonical formatter [DECIDED, tooling.md]

- `sabre fmt` is the only formatter. `sabre-lsp` MUST call the same
  implementation and produce byte-identical output. There is no
  editor-specific style.
- The layout rules are [`tooling.md`](tooling.md) (Formatter): 4 spaces, no
  tabs, semicolons kept, max width 100, comments preserved.
- Formatting is idempotent and never changes token order.
- `textDocument/formatting` options (`tabSize`, `insertSpaces`,
  `trimTrailingWhitespace`, `insertFinalNewline`) are ignored: the canonical
  output fixes all of them.

### 9.2 Whole-document formatting [DECIDED]

- The result is exactly one `TextEdit` replacing the whole document with the
  canonical text, or `[]` when the text is already canonical.
- If the file has any syntax error, the result is `[]`. The formatter refuses
  such a file ([`tooling.md`](tooling.md)); the server MUST NOT format a
  prefix or best-effort tree.

### 9.3 Range formatting [PROPOSED]

- The requested range is expanded to whole lines.
- The server formats the whole document and keeps only edits fully inside
  the expanded range. If any edit crosses the range boundary, the result is
  `[]` rather than a partially formatted region.
- If the file has a syntax error, the result is `[]`.
- A `[]` result therefore means "no self-contained change in this range", not
  "nothing to do".

### 9.4 Naming conventions [OPEN]

[`lexical.md`](lexical.md) says the formatter enforces naming conventions and
the compiler warns on violations. The formatter never changes an identifier:
[`tooling.md`](tooling.md) requires that it never change token order, and a
rename is a semantic edit. This document reads "enforces" as "checks and
reports"; whether `sabre fmt --check` fails on a naming violation is
[OPEN] S9. Fixes are offered through rename (§6.6), never through
formatting.

## 10. Debugger adapter (DAP) [PROPOSED]

Everything in this section is proposed. No debugger exists
(`STATUS.md`). [`tooling.md`](tooling.md) names `sabre-debug`, consuming
DWARF line tables and type information, using the Windows Debug API or
`ptrace`.

### 10.1 Adapter and transport

- `sabre-debug --dap` speaks the Debug Adapter Protocol over stdio with
  `Content-Length` framing. Keeping one executable matches
  [`tooling.md`](tooling.md); a separate `sabre-dap` is [OPEN] S10.
- The adapter follows the published Debug Adapter Protocol specification.
  Capabilities are reported in the `initialize` response, including
  `supportsConfigurationDoneRequest`, `supportsConditionalBreakpoints` and
  `supportsFunctionBreakpoints` as implemented.

### 10.2 Launch and attach

`launch` arguments:

| Field | Meaning |
| --- | --- |
| `program` | path to the SABRE executable |
| `args` | program arguments |
| `cwd` | working directory |
| `env` | environment overrides |
| `stopOnEntry` | stop before the first instruction |
| `console` | `"internalConsole"` only in 0.1 |

- The adapter starts the program under the platform debug API named by
  [`tooling.md`](tooling.md).
- `attach` by process id is [OPEN] S11 (permissions, Windows and Linux
  differences).
- `terminate` and `disconnect` are supported. `restart` depends on
  `supportsRestartRequest` and is [OPEN] S11; the exact semantics on a
  killed process are standard DAP, not restated.

### 10.3 Breakpoints

- `setBreakpoints` takes a source path and lines. A breakpoint is `verified`
  only when the DWARF line table maps the line to at least one code address.
  Otherwise it is unverified with a message.
- Conditions and hit conditions are [OPEN] S12.
- Function breakpoints are [PROPOSED]; they use the mangled symbol.
- `setExceptionBreakpoints` has no language exception to filter. A SABRE
  panic aborts the process ([`runtime.md`](runtime.md)); whether a panic
  filter is offered is [OPEN] S12.
- Data breakpoints are not supported in 0.1.
- Breakpoints are re-verified after launch and after each module load.

### 10.4 Stepping over SIR and MIR

- Baseline: `next`, `stepIn`, `stepOut` honor function boundaries using
  unwind information and DWARF.
- SIR-level stepping: the debug information maps code address ranges to a SIR
  function, block and instruction index. `next` then stops at the next SIR
  instruction whose source span differs from the current one; `stepIn`
  enters a called SIR function; `stepOut` runs to the caller. When the
  mapping is absent, the adapter falls back to line-level stepping.
- MIR-level stepping is [OPEN] S14: machine IR has no specification
  ([`sir.md`](sir.md) O11), so there is nothing normative to step over. The
  SIR view is the deepest specified level.
- `stopped` events use reasons `entry`, `breakpoint`, `step`, `pause` and
  `exception`.

### 10.5 Variable inspection

- `scopes` for a frame: Parameters, Locals. A Registers scope is [OPEN] S12.
- `variables` returns name, canonical SABRE type text, value and a
  `variablesReference` for aggregates. Types come from DWARF type information
  ([`abi.md`](abi.md)).
- Variables removed by optimization are reported as optimized out, not
  hidden.
- `evaluate` is [OPEN] S12. In 0.1 it accepts only a path expression such as
  `name.field[index]`; arbitrary calls are not evaluated because they can run
  code and change program state.
- Release builds may carry no debug information ([`abi.md`](abi.md)); the
  adapter then reports unavailability instead of guessing.

### 10.6 Source mapping: DWARF and PDB

- DWARF v5 line tables and type information are the specified debug
  information ([`abi.md`](abi.md)). The adapter maps code address to source
  through the line table, and a breakpoint source position back through the
  same table.
- Paths in debug information are package-relative, because absolute paths are
  forbidden in persisted and reproducible state and are a known source of
  non-determinism ([`incremental.md`](incremental.md) §3.5, §8.3). The adapter
  resolves them against the source root supplied at launch.
- Inline frames are read from DWARF inline information. `stackTrace` includes
  them as separate frames.
- PDB is not specified by any SABRE document. Whether the Windows toolchain
  emits PDB, converts DWARF, or the adapter reads DWARF directly is
  [OPEN] S13. The adapter MUST NOT require a PDB to debug a DWARF build.
- Source mapping is deterministic: the same program and inputs give the same
  frame and line mapping. ASLR changes addresses, not mappings.

### 10.7 Custom DAP requests

| Request | Arguments | Result |
| --- | --- | --- |
| `sabre/sirBacktrace` | `threadId`, optional `startFrame`, `levels` | SIR frames: function DefPath, block label, instruction index, source range |
| `sabre/ownershipAtFrame` | `frameId`, `variablesReference` or variable name | The ownership explanation of §11.3 for that variable |

Both are versioned by a `schema` field in the result, like §11. Unknown
custom requests receive a DAP error response.

## 11. Non-standard LSP requests [PROPOSED]

### 11.1 Common rules

- Method names are `sabre/<name>`.
- The server advertises them under `capabilities.experimental.sabre` with an
  integer major version (§11.4). A client MUST NOT call one that was not
  advertised; the server answers `MethodNotFound` for an unknown custom
  method.
- Parameters and results are JSON objects. Required fields are listed;
  optional fields are omitted when absent, never sent as `null` unless the
  field's type allows `null` as a meaningful value.
- Every result carries `"schema": 1`, the major version of that shape.
  Within a major, fields may be added and consumers ignore unknown fields;
  removing or retyping a field requires a new major.
- Broken source is not a protocol error. These requests return the
  diagnostic-bearing result described below.
- The `textDocument` object is the standard LSP `TextDocumentIdentifier`, and
  `position` is the standard LSP `Position` in the negotiated encoding
  (§2.3).

### 11.2 `sabre/sirView`

Returns the canonical SIR text ([`sir.md`](sir.md) §10) for the function at a
position, or for a whole module.

Parameters:

```json
{
  "textDocument": { "uri": "file:///C:/work/sabre/src/main.sabre" },
  "position": { "line": 12, "character": 4 },
  "phase": "built",
  "includeSpans": false
}
```

- `position` is optional. When present, the innermost function containing it
  is returned. When absent, every function of the module is returned.
- `phase` is optional, default `"built"`; it is one of `built`, `analyzed`,
  `optimized`, `lowered` ([`sir.md`](sir.md) §10.2).
- `includeSpans` is optional, default `false`. When true, the dump includes
  the `; span` comments of [`sir.md`](sir.md) §10.4, with package-relative
  paths.

Result:

```json
{
  "schema": 1,
  "sirVersion": "0.1",
  "uri": "file:///C:/work/sabre/src/main.sabre",
  "module": "app.main",
  "target": "x86_64-windows",
  "phase": "built",
  "functions": [
    {
      "defPath": "sbr:sabre@0.1.0/app.main::value:main",
      "symbol": "@sbr$sabre$app_pmain$main",
      "dump": "fn @sbr$sabre$app_pmain$main() -> I32 {\n...\n}\n",
      "truncated": false
    }
  ],
  "diagnostics": []
}
```

- `module` is the declared module path and `target` is the target triple.
  `defPath` follows [`incremental.md`](incremental.md) §3.2; `symbol` follows
  [`abi.md`](abi.md).
- `dump` is the `fn_def` item exactly as [`sir.md`](sir.md) §10.2 prints it,
  starting at `fn` and ending with the closing brace and a newline. The dump
  header fields (`sir 0.1`, target, phase, module) appear in the result as
  `sirVersion`, `target`, `phase` and `module`. It is not a second SIR format.
- `truncated` is true when a server limit cut the dump. The limit is [OPEN]
  S7.
- If the position is not inside a function, `functions` is `[]`.
- If SIR cannot be built because the code has errors, `functions` is `[]`
  and `diagnostics` carries the full diagnostic objects that prevent it.
  The response is not an error.
- `diagnostics` always carries the full diagnostic objects for the file,
  using the shape of [`diagnostics.md`](diagnostics.md).

### 11.3 `sabre/ownershipExplanation`

Explains the ownership state of a place at a position.

Parameters:

```json
{
  "textDocument": { "uri": "file:///C:/work/sabre/src/main.sabre" },
  "position": { "line": 7, "character": 9 },
  "diagnosticId": "E4001"
}
```

- `position` selects the innermost place or expression.
- `diagnosticId` is optional; when present, the explanation is filtered to
  facts related to that diagnostic.

Result:

```json
{
  "schema": 1,
  "place": {
    "name": "buffer",
    "range": { "start": { "line": 6, "character": 9 }, "end": { "line": 6, "character": 15 } }
  },
  "kind": "move",
  "summary": "`buffer` was moved into `consume` and used after the move.",
  "region": {
    "id": "'2",
    "origin": "local",
    "live": [ { "label": "bb1", "index": 0 }, { "label": "bb4", "index": 3 } ]
  },
  "borrows": [
    { "kind": "shared", "place": "buffer", "region": "'2",
      "range": { "start": { "line": 5, "character": 13 }, "end": { "line": 5, "character": 19 } } }
  ],
  "moves": [
    { "place": "buffer", "into": "consume",
      "range": { "start": { "line": 4, "character": 13 }, "end": { "line": 4, "character": 19 } } }
  ],
  "related": [
    { "uri": "file:///C:/work/sabre/src/main.sabre",
      "range": { "start": { "line": 4, "character": 13 }, "end": { "line": 4, "character": 19 } },
      "message": "value moved here" }
  ],
  "diagnostics": []
}
```

- `place` is `null` when the position is not a place. It carries a
  `defPath` only when the place is an item; a local is identified by its name
  and range.
- `kind` is one of `borrow`, `move`, `region`, `initialization`, `none`.
- `region.id` uses the SIR region spelling (`'N`, [`sir.md`](sir.md) §10.3);
  `origin` is `caller` or `local`; `live` lists SIR positions in dump order.
- `borrows` and `moves` list only facts for the selected place, ordered by
  source position.
- `related` mirrors the diagnostic's related locations. `diagnostics` carries
  the full objects for the file, as in §11.2.
- When ownership checking did not run because an earlier phase failed, the
  result has `place` as far as the resolver knows, `kind: "none"`, `summary`
  naming the failing phase, and the diagnostics.

### 11.4 Capability advertisement

```json
{
  "capabilities": {
    "experimental": {
      "sabre": {
        "sirView": 1,
        "ownershipExplanation": 1
      }
    }
  }
}
```

The integers are the major versions of §11.2 and §11.3. A client uses a
request only when the key is present with a major it understands.

## 12. Determinism and latency

### 12.1 Determinism [DECIDED]

For the same sequence of client messages and the same file contents, every
result MUST be identical regardless of:

- debounce interval and timing;
- thread count, scheduling and request order where requests are independent;
- cache hit or miss, warm or cold index;
- machine, CPU, working directory, locale and file mtimes.

Cancellation may change which requests receive a response, never the content
of a response that is sent. Results contain no timestamps, durations, host
names or absolute paths; document URIs are the client's own.

### 12.2 Ordering [DECIDED]

- Diagnostics: file, byte offset, id ([`diagnostics.md`](diagnostics.md)).
- Completion items: `sortText`, then label, then detail.
- Locations and references: normalized URI, then start byte.
- Workspace symbols: name, then kind, then file, then byte.
- Code actions: diagnostic span, then title.
- Semantic tokens: position, non-overlapping.
- Inlay hints: position.
- Folding ranges: start line, then end line.
- Document symbols: source order.

Unordered sets are sorted by these rules before output. Hash-map iteration
order MUST NOT be observable.

### 12.3 Latency budgets [PROPOSED]

The reference machine is an 8-core x86-64 desktop with 32 GiB of memory and
an SSD, running Windows 11 or an equivalent Linux distribution. The exact
model is [OPEN] S4. Budgets are p95, measured on a release build of the
server, warm index, single client, no other load.

| Operation | Budget |
| --- | --- |
| `initialize` response | 100 ms; indexing runs in the background |
| Cold index, 100k lines | 5 s, with progress |
| `didChange` to published diagnostics, 1k-line file | 250 ms after the last change (including the 150 ms debounce) |
| Completion | 100 ms |
| Hover, definition, declaration | 100 ms |
| Signature help | 100 ms |
| References, rename preparation | 500 ms on a 100k-line workspace |
| Rename edit | 1 s on a 100k-line workspace |
| Formatting | 100 ms per 1k lines |
| Semantic tokens, full | 100 ms per 1k lines |
| Inlay hints, visible range | 100 ms |
| SIR view | 500 ms for one function, cold |
| DAP stop and step | 100 ms |

A budget miss is a performance defect tracked by benchmarks. It is not a
protocol error: the server returns the correct result late rather than a
wrong result early. Diagnostic publication is the only operation that may be
coalesced or dropped for an older version, and only because a newer version
supersedes it.

### 12.4 Progress and resource limits [PROPOSED]

- Indexing reports `$/progress` with a work-done token created through
  `window/workDoneProgress/create`. Progress is cancellable through
  `window/workDoneProgress/cancel` when the client supports it.
- The server MUST accept documents of at least 1 MiB. A larger document MAY
  be rejected with a `window/showMessage` and empty analysis; the exact limit
  is [OPEN] S7.
- Memory limits and index eviction are [OPEN] S6.

## 13. Testability

### 13.1 Test levels [DECIDED]

- Unit tests of request handlers against snapshots, without a client.
- Recorded LSP sessions replayed against the server (integration).
- Recorded DAP sessions replayed against the debug adapter, once it exists
  [PROPOSED].
- Determinism replay of each session.
- Robustness tests with malformed messages, invalid ranges and broken source.
- Latency benchmarks, separate from functional tests.

### 13.2 Recorded sessions [DECIDED]

Every capability in §3.1 and every row of §6.2 MUST have at least one
recorded session. Sessions are committed to the repository and replay
hermetically. Recording is a manual, reviewed act: a session is recorded only
against a server whose responses were checked.

### 13.3 Session file format [PROPOSED]

A session is a JSON Lines file, one message per line, with a header record
first:

```json
{"schema":1,"name":"hover-broken","fixture":"broken-type-error","description":"hover on a binding whose body fails"}
{"direction":"client","message":{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}}
{"direction":"server","message":{"jsonrpc":"2.0","id":1,"result":{}}}
```

- No `Content-Length` headers are stored; the harness adds them on replay.
- `fixture` names a directory under the test corpus.
- A line is one complete JSON-RPC message. For a DAP session, `direction` is
  `client` or `adapter` and the messages are DAP requests, responses and
  events.
- Bytes on the wire are UTF-8; the file uses LF.

### 13.4 Normalization [PROPOSED]

Before comparison, the harness:

- pairs responses with requests by id and renumbers ids;
- ignores `$/progress`, `window/logMessage` and `window/showMessage` unless
  the session is replayed with `--strict`;
- ignores timing fields and any field this document marks volatile;
- resolves relative paths against the fixture root and normalizes URIs;
- compares parsed JSON values, not raw bytes, after LF normalization.

Everything else is compared exactly, including diagnostic order and
`resultId`.

### 13.5 Fixtures and acceptance [DECIDED]

The corpus includes at least: a clean package, a syntax error, a type error,
an ownership error, a multi-module package, a package with a dependency,
CRLF and non-ASCII text, and a large file. Each session names its fixture.

A session passes only when:

- replaying it twice with different thread settings gives identical
  normalized output;
- every server response is either expected or explicitly ignored by the
  session;
- the server exits cleanly after `shutdown` and `exit`.

The release checklist item "LSP smoke test with an automated client"
(`STATUS.md`) is satisfied by replaying at least one session against a built
server.

### 13.6 Latency tests [PROPOSED]

Benchmarks use the fixtures above and record machine, commit, compiler
version and percentiles. They are not part of functional CI until a
reference machine exists ([OPEN] S4); numbers are compared only on the same
machine.

## 14. Implemented versus specified

| Interface | Implemented |
| --- | --- |
| `sabre-lsp` executable and stdio transport | none |
| LSP capabilities (§3) | none |
| document lifecycle (§4) | none |
| editor analysis over queries (§5, §6) | none |
| diagnostic mapping (§7) | none |
| semantic tokens and inlay hints (§8) | none |
| formatter and LSP formatting (§9) | none |
| debug adapter (§10) | none |
| custom LSP requests (§11) | none |
| determinism and latency tests (§12) | none |
| recorded LSP sessions (§13) | none |

There is no LSP, no formatter and no debugger. `sabre-lsp`, `sabre-analyze`,
`sabre fmt` and `sabre-debug` do not exist as executables. The stage0 seed is
the only running SABRE implementation; it has no option parser and emits only
the fixed strings `SABRE: parse error` and `SABRE: io error`. `STATUS.md`
records all of these as NOT STARTED.

Everything in §2-§13 is specified only. Nothing in this document is
implemented.

## 15. Open questions

- **S1. Query database sharing.** Whether `sabre-lsp` reuses the compiler
  query database, and whether it shares one instance with a concurrent
  `sabre build`. This restates [`incremental.md`](incremental.md) I15 and does
  not answer it.
- **S2. Workspace scope.** One server per workspace root, or one per client
  with several roots; how overlapping roots are handled.
- **S3. Expected-type completion.** Whether completion may force a body check
  to filter by the expected type, given the latency and determinism rules.
- **S4. Reference machine.** The exact hardware and OS build for §12.3.
- **S5. Cache reads.** Whether the server may read `.sabre-cache/`, and
  whether that would make answers depend on cache state.
- **S6. Memory and eviction.** Index size limits and query-database eviction
  for a long editor session.
- **S7. Document and dump limits.** The maximum document size and the SIR
  dump truncation limit.
- **S8. Lint identifiers.** How `L###` rules relate to the `E`/`W`/`N`
  scheme, whether a family 9 exists, and which registry owns lint ids.
- **S9. Naming enforcement.** Whether `sabre fmt --check` fails on naming
  violations, and whether the formatter reports them at all
  ([`lexical.md`](lexical.md)).
- **S10. DAP adapter name.** `sabre-debug --dap` versus a separate
  `sabre-dap` executable.
- **S11. Attach and restart.** Whether DAP `attach` is supported by process
  id and on which platforms, and whether `restart` is supported.
- **S12. Debugger evaluation.** Conditional breakpoints, panic filters,
  register scope, and the limits of `evaluate`.
- **S13. PDB.** Whether the Windows toolchain emits PDB, converts DWARF, or
  the adapter always reads DWARF.
- **S14. MIR stepping.** What a machine-IR-level step means before machine IR
  is specified ([`sir.md`](sir.md) O11), and how the SIR instruction mapping
  needed for SIR-level stepping is encoded in debug information
  ([`abi.md`](abi.md) defines line tables and type information only).
- **S15. Configuration settings.** The full set of `sabre.*` settings and
  whether they come from `sabre.context.json`, initialization options or
  `didChangeConfiguration`.
- **S16. Semantic token stability.** Whether the legend of §8.1 is a
  compatibility promise across compiler versions.

## 16. Document integration

This document is not yet listed in the document table of
[`README.md`](README.md) and has no `CHANGELOG.md` entry. Adding the table row
and the changelog note is the integration change required by the
specification rules; it is not part of writing this document.
