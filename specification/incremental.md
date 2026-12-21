# Incremental compilation

Specification version 0.1.

Implementation state: not implemented. `STATUS.md` records the native compiler
as NOT STARTED, and the stage0 seed has no incremental support of any kind
(§11). This document is a design contract for the compiler; it does not
describe existing behavior.

Incremental compilation means that a build reuses results from an earlier
build when, and only when, the inputs of those results are unchanged. This
document specifies the query database that decides what to reuse, the stable
keys that identify work, the red-green algorithm that validates cached results,
the on-disk form of the cache, the determinism requirements that make reuse
observably safe, and the machine-readable interface for agents.

Related documents: [`tooling.md`](tooling.md) (CLI, manifest, profiles,
JSON), [`modules.md`](modules.md) (module identity, metadata artifact),
[`sir.md`](sir.md) (SIR phases; O17 asks whether SIR is a cache artifact),
[`const-eval.md`](const-eval.md) (C13 asks for the constant cache key),
[`abi.md`](abi.md) (symbol mangling, deterministic artifacts),
[`diagnostics.md`](diagnostics.md) (identifier scheme and JSON schema).

## 1. Scope and conventions

### 1.1 Decided, proposed, open

Every normative point carries one marker, with the meaning used in
[`sir.md`](sir.md) §1.1:

- **[DECIDED]** - normative. An implementation MUST follow it. It means
  decided by this document, not implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not
  normative, may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The I-numbers refer to §12. An implementation
  MUST NOT assume an answer.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposed design, not a normative
requirement.

### 1.2 Scope [DECIDED]

This document applies to the native compiler (`sabrec`) and to the build
driver (`sabre build`). It specifies:

- the query database that the compiler uses internally (§2);
- stable identities and hashing (§3);
- red-green evaluation (§4);
- persistence of the dependency graph, query results and work products (§5);
- what may be cached and how diagnostics are replayed (§6);
- which command-line and environment inputs are part of the keys (§7);
- determinism and reproducibility, including the self-hosting gate (§8);
- the structured interface for agents (§9, proposed);
- the diagnostic identifiers this document needs (§10).

It does not specify package resolution, the lockfile or the registry
([`tooling.md`](tooling.md)), object-file or executable layout
([`abi.md`](abi.md)), or the language server's incremental text
synchronization, which is an LSP protocol feature unrelated to this cache.

### 1.3 Terms

| Term | Meaning |
| --- | --- |
| session | One invocation of a compiler command. The lifetime of the in-memory database. |
| query | A computation identified by a query kind and a key, producing one value. |
| provider | The compiler code that computes one query kind. |
| input query | A leaf query whose value is an external input read once at the session boundary. |
| database | The in-memory map from query keys to memoized entries for one session. |
| dep graph | The persisted record of query nodes and their dependency edges. |
| fingerprint | A hash of a query value, used to compare results across runs. |
| green | The stored value is valid for the current inputs. |
| red | The node must be validated or recomputed. |
| projection query | A query that returns a small part of a larger query's value, so dependents are invalidated only when that part changes. |
| work product | A file the build emits: object file, library, executable, or a requested dump. |
| cache namespace | The cache partition selected by compiler version, language version, target and profile. |
| DefPath | The stable textual identity of an item (§3.2). |
| DefPathHash | A fixed-width hash of a DefPath. |

## 2. Query model

### 2.1 Queries, keys and values [DECIDED]

A query is a pair `(kind, key)`. `kind` is a query kind with a stable textual
name (`"parse_file"`, `"type_of"`, ...). `key` is an immutable value that
implements structural equality and hashing over a canonical encoding.

- The key of a persisted query MUST contain only stable identifiers (§3.5).
- A query kind has exactly one value type. The value is immutable once
  memoized; a provider MUST NOT return a value that can be mutated later by
  the caller or by another query.
- Values that cross a persistence boundary MUST have a canonical encoding
  (§3.4). A value that cannot be encoded is not persisted; its query is
  recomputed in every session.
- The database maps each `(kind, key)` to at most one entry per session.
- Query kind names are assigned by a registry that is versioned with the
  compiler. A persisted entry that names an unregistered kind is discarded
  (§5.6).

### 2.2 Purity [DECIDED]

A provider MUST be a pure function of its key and of the values of the
queries it invokes. In particular it MUST NOT:

- read the filesystem, environment variables, the clock, random numbers,
  the network, stdin, process or thread identifiers, or host properties
  (CPU features, locale, user, host name);
- write files, print to stdout or stderr, spawn processes, or mutate any
  state outside its own memoized entry;
- observe evaluation order, parallelism, pointer identity or hash-map
  iteration order;
- depend on mutable global state.

External values enter the system only through input queries. The driver reads
the external state once per session, hashes it, and constructs the input
query's key from that hash; the input query itself has no dependencies and is
never recomputed within the session. An input keyed by a path alone would be
impure and is forbidden.

A provider that violates purity is a compiler defect, not a user error. A
checked build MAY detect untracked reads and report E7003 (§10).

### 2.3 Providers [DECIDED]

- Exactly one provider exists per query kind. The provider set is fixed when
  the compiler is built; it cannot be extended at run time.
- A provider has the conceptual shape
  `provider(key, database) -> (value, diagnostics)`; it reads other queries
  only through the database.
- A provider MUST NOT choose behavior from untracked state. Branching is
  allowed only on the key and on query results.
- A provider MUST be deterministic and MUST terminate for every accepted
  input. Non-termination is a defect except for the bounded fixed-point
  iteration of §4.5.
- A kind without a provider can only be answered from persisted state, and
  only if its value was produced by the same compiler version. Otherwise a
  request for it is an internal error.
- Providers are ordinary compiler code. They are not plugins, and no
  user-supplied code runs as a provider.

### 2.4 Dependency recording [DECIDED]

The database records dependencies dynamically, during provider execution:

- Each session keeps a stack of active queries. Every database read from
  inside a provider appends an edge from the innermost active query to the
  read query.
- An edge records the target's key hash, its query kind, and its fingerprint
  as observed at the read.
- Repeated reads of the same target in one execution produce one stored edge.
  All reads in one execution observe the same value, so the recorded
  fingerprint is unambiguous.
- Edges are stored sorted by `(kind, key hash)`. Read order is not semantic
  and MUST NOT be preserved in persisted state.
- Reads of input queries are recorded like any other edge.
- If a provider reads a query conditionally, only the executed branch is
  recorded. A re-execution MUST therefore replace the recorded edge set
  completely; it MUST NOT merge the new edges into the old set.
- An edge that closes a cycle is recorded with the cycle flag (§4.5).
- A provider that obtains a value without going through the database
  (a global, a leaked reference, a thread-local) creates a missing edge. The
  database cannot guarantee correctness for it (§2.2).

### 2.5 Memoization per session [DECIDED]

- The in-memory table holds entries for the duration of one session. Entries
  are not reused across sessions except through the persisted cache of §5,
  and persisted entries are always revalidated before use (§4.2).
- A second request for the same key in one session returns the memoized value
  without running the provider again. The exception is a query participating
  in a fixed-point cycle, which is re-evaluated until convergence (§4.5).
- An entry is `in-progress` while its provider runs; a read of an in-progress
  query is a cycle and is handled by §4.5.
- Memoization MUST NOT be observable. A program MUST behave identically
  whether a value was computed now or replayed from the cache.
- Values are shared, not copied, but sharing is not observable: no query may
  mutate a memoized value.

### 2.6 Initial query set [PROPOSED]

The exact query granularity is open (I4). This is the proposed starting set;
names are stable only within the proposal.

| Kind | Key | Value |
| --- | --- | --- |
| `source_text` | `FileKey` | file contents (input query) |
| `parse_file` | `FileKey` | syntax tree and syntax diagnostics |
| `module_index` | `PackageKey` | module path to file table |
| `resolve_module` | `ModuleKey` | import table, item table with DefPaths |
| `signature` | `DefPathHash` | canonical signature |
| `type_of` | `DefPathHash` | canonical type (projection) |
| `check_body` | `DefPathHash` | checked HIR, ownership diagnostics |
| `monomorphize` | `DefPathHash` + argument hash | THIR instance |
| `sir_module` | `ModuleKey` + phase | SIR module |
| `sir_function` | `DefPathHash` + phase | SIR function (projection) |
| `codegen_unit` | `UnitKey` | object bytes (work product) |
| `link_image` | `LinkKey` | executable bytes (work product) |

`UnitKey` is the target, profile, ordered object fingerprints, runtime and
library fingerprints and backend flags. `LinkKey` is `UnitKey` plus the entry
symbol and linker flags.

Illustrative dependency shape:

```
source_text(main.sabre)
  -> parse_file(main.sabre)
    -> resolve_module(app.main)
      -> signature(app.main.main)
        -> type_of(app.main.main)
        -> check_body(app.main.main)
          -> codegen_unit(...)
```

## 3. Stable keys and hashing

### 3.1 Stability requirement [DECIDED]

Every key that is persisted, or that appears in a cache file name, MUST be
stable across sessions, machines, working directories and process runs.

- Stability is scoped to one cache namespace: the same compiler version,
  language version, target and profile. A compiler upgrade MAY change keys;
  §5.5 requires that it not silently reuse old entries.
- Keys are derived from semantic identity, never from allocation order,
  interning order, pointer values or file timestamps.
- A key MUST NOT contain any identifier listed in §3.5.
- Two runs over identical inputs MUST produce identical keys. This is checked
  by the determinism tests of §8.

### 3.2 DefPath and DefPathHash [PROPOSED]

`DefPath` is the stable textual identity of an item. It is not a symbol: it is
namespace-aware, it has no target-specific mangling, and it is the only item
identity allowed in persisted state.

```
DefPath     = "sbr:", package, "/", module_path, "::", namespace, ":", name,
              [ "[", instantiation, "]" ], [ "#", disambiguator ]
package     = package_name, "@", version
module_path = identifier, { ".", identifier }
namespace   = "type" | "value" | "meta" | "module" | "member:" type_path
name        = identifier
instantiation = 16 hex digits
disambiguator = decimal
```

Rules:

- `package_name` is the manifest name normalized like the extern-prelude
  alias: `-` becomes `_` ([`modules.md`](modules.md) §6.5). `version` is the
  full manifest version string. A different package version is a different
  package identity.
- `module_path` is the declared module path of [`modules.md`](modules.md),
  not the filesystem path.
- `namespace` distinguishes items that share a spelling.
- `instantiation` is the same structural generic-argument hash used by symbol
  mangling ([`abi.md`](abi.md), Symbol names), so a monomorphized instance is
  identified the same way in both places.
- Anonymous and synthesized items (closures, drop glue, generated entry
  stubs) get a `disambiguator` assigned by source order within their parent.
  They MUST NOT use an address, a counter tied to allocation, or a random
  value.
- DefPaths are unique in one compilation. A duplicate is a compiler defect
  and MUST be detected before any hashing.

`DefPathHash` is a fixed-width hash of the UTF-8 DefPath bytes (§3.4). The
proposed width is 128 bits; the exact width is open (I1).

### 3.3 File and module keys [PROPOSED]

```
PackageId  = { name: Text, version: Version }
FileKey    = { package: PackageId, path: RelativePath, content: Hash }
ModuleKey  = { package: PackageId, path: [Identifier] }
```

- `RelativePath` is UTF-8, uses `/`, is relative to the package root, and
  contains no `.` or `..` segment and no drive letter. The spelling is
  produced by the build system, not taken from user input, so a file has one
  spelling on every platform (Windows path case and separators do not leak
  into keys).
- `content` is the SHA-256 of the raw file bytes. Line endings are not
  normalized: the bytes are the input, and spans are byte offsets into them.
  A CRLF conversion therefore invalidates an entry but cannot change
  semantics.
- `ModuleKey` is the module identity of [`modules.md`](modules.md) §1: the
  package and the declared module path. It does not include the file path;
  the file is an attribute of the module.
- The module content hash used by the metadata artifact
  ([`modules.md`](modules.md) §7) is the SHA-256 of the canonical encoding of
  `(module path, sorted FileKey list)`. A module is one file in 0.1.

Whether `path` participates in a semantic key or only in diagnostic rendering
is open (I2).

### 3.4 Hash construction [DECIDED algorithm, PROPOSED encoding]

[DECIDED] Hashes are SHA-256. The lockfile already uses SHA-256 integrity
hashes ([`tooling.md`](tooling.md)), so one algorithm serves content, keys and
fingerprints.

[PROPOSED] The canonical encoding is versioned and has these rules: a type
tag, then
  fields in declaration order; integers little-endian; text as length-prefixed
  UTF-8; sequences length-prefixed; maps and sets sorted by the encoded key;
  enum variants encoded by declaration index; no padding; no pointer values.
- Every persisted type has an explicit encoding. Deriving an encoding is
  allowed only when field order is semantic and no unordered container is
  reachable.
- Query key hashes are domain-separated by the query kind name.
- Truncation keeps the most significant hex digits, matching the
  instantiation hash convention of [`abi.md`](abi.md). A truncated hash is
  only an index or a display name: a cache hit requires the full hash to
  match.
- The specification accepts the collision resistance of SHA-256. A detected
  collision MUST be handled by keeping both entries (full hash in the header),
  never by overwriting one with the other.
- Changing the encoding or the algorithm requires a cache format version
  bump (§5.5).

### 3.5 Identifiers forbidden in persisted state [DECIDED]

Persisted state is any cache file, work-product name or sidecar, and any JSON
document this document defines. The following MUST NOT appear in it:

| Forbidden | Reason | Use instead |
| --- | --- | --- |
| `FileId`, `SourceFile` handles or pointers | session-local index and allocation | `FileKey` with content hash |
| `ItemId`, `DefId`, `LocalDefId` | numeric index assigned by declaration order | `DefPathHash` |
| Numeric `ModuleId` | session index | `ModuleKey` |
| `Symbol`, `TypeId`, `LifetimeId`, generic-argument interner ids | interner order | canonical text or encoded value |
| Inference and region variables (`?T`, `'?0`) | per-session | only inside an in-memory value; erased before persisting |
| SIR value indices `%N`, block labels `bbN`, region ids `'N` | local numbering | SIR artifacts renumber canonically or store the textual dump ([`sir.md`](sir.md) §10) |
| Memory addresses, allocation ids, pointer values | ASLR and heap layout | content hashes |
| Hash-map or hash-set iteration order | insertion order and hash seeds | sorted canonical order |
| Timestamps, file mtimes, process or thread ids, durations, host and user names | not reproducible | omit |
| Absolute paths, drive letters, backslashes, working directory | machine-specific | package-relative `/` paths |
| Random seeds, UUIDs | not reproducible | deterministic counter derived from DefPath |
| Command-line spelling and argument order | presentation | resolved semantic values |

A value that contains a session-local identifier MUST convert it to the
stable form at the persistence boundary, or be marked non-persistable.

### 3.6 Compilation inputs that form a key [DECIDED]

The environment key (the cache namespace, §5.1) is the hash of:

- the cache format version defined by this document;
- the compiler name and version (`sabrec --version`);
- the language version;
- the target triple;
- the profile values that affect output: optimization level, debug
  information, overflow mode ([`tooling.md`](tooling.md), manifest);
- enabled optional compiler features and flags that change semantics;
- the standard library package identity and version.

The unit key (one dependency graph) additionally covers the manifest package
identity and the resolved dependency list with versions and integrity hashes.
Source file contents are not in either key: they appear as query keys inside
the graph, which is what allows one graph to survive edits.

### 3.7 Inputs that do not form a key [DECIDED]

- `--jobs`, parallelism, scheduling and thread count;
- `--color`, `--verbose`, `--quiet`, `--json`, `--diagnostics=json` and any
  other output-formatting option;
- the `-o` output path, the cache directory location and the temporary
  directory;
- the absolute working directory and the spelling of any path;
- `--offline` (network behavior only) and `--manifest-path` spelling (the
  resolved package root is not hashed);
- environment variables not declared as inputs (§7.3);
- wall-clock time, locale, user and host;
- the order in which source files are listed on the command line;
- program arguments passed to `sabre run` after `--`: they are runtime
  inputs, not compile inputs.

## 4. Red-green evaluation

### 4.1 Colors and fingerprints [DECIDED]

- Every query node has a color. At session start no node is green; a node
  becomes green only after validation (§4.2) or recomputation (§4.3).
- Every memoized value has a fingerprint: the SHA-256 of its canonical
  encoding (§3.4). A value whose encoding embeds a stable identifier is
  fingerprinted over that identifier, never over a session-local index.
- Values that cannot be canonically encoded have no fingerprint and are not
  persisted.
- Fingerprint equality is the cache criterion. On load, the deserialized
  value is re-encoded and re-hashed and MUST match the stored fingerprint
  before use; a mismatch is corruption (§5.6).
- The fingerprint of an error value covers the diagnostic identifiers and
  their structured fields, so a replayed error is identical to a computed
  one.

### 4.2 Try-mark-green [DECIDED]

Validation never runs a provider. When a red node is requested, the database
first attempts to mark it green:

```
try_mark_green(node):
    if node is green: return true
    if node is in progress: handle cycle (§4.5)
    entry = persisted_entry(node)
    if entry is absent or invalid: return false
    mark node in progress
    for (dep, recorded_fingerprint) in entry.dependencies:   # stored order, sorted
        if not try_mark_green(dep):
            unmark node
            return false
        if fingerprint(dep) != recorded_fingerprint:
            unmark node
            return false
    load value, verify fingerprint
    mark node green, adopt entry dependencies
    return true
```

- Input queries are green by construction: their key contains the complete
  external value, so the value is a function of the key.
- A node with no persisted entry is red and is recomputed when requested.
- Validation is deterministic: the recorded dependency order is used, and
  the outcome does not depend on it.
- `try_mark_green` is idempotent. A node marked green stays green for the
  session.
- If a dependency is red and cannot be promoted, the parent stays red. The
  parent's recomputation will then request the dependency normally.
- Validation recursion may be deep. The strategy and depth limit are open
  (I3).

### 4.3 Recomputation and promotion [DECIDED]

When a red node is requested and validation fails, the provider runs:

- The provider records a fresh dependency set (§2.4) and produces a value
  and its diagnostics.
- The database computes the new fingerprint and compares it with the old one.
  - Equal: the node is marked green with the new dependency set. This is
    **promotion**: dependents that recorded the old fingerprint can also
    validate without being recomputed.
  - Different: the node is marked green with the new fingerprint. Any
    dependent that recorded the old fingerprint becomes red when it is
    validated.
- Promotion propagates bottom-up in dependency order. Because validation visits
  dependencies before dependents, a dependent is never green while one of its
  dependencies is red.
- A recomputed node's dependency list replaces the old list entirely; edges
  from a branch that is no longer executed disappear.
- A promoted value MUST be equal to the old value in its canonical encoding.
  Equality of fingerprints, not of object identity, is the criterion.

### 4.4 Projection queries [DECIDED]

A projection query returns a small, canonical part of a larger query's value
so that dependents are invalidated only when that part changes.

- A projection provider MUST call the source query (directly or through other
  projections) and MUST extract the value without duplicating or reimplementing
  the source computation.
- The projection's fingerprint covers only the projected value.
- Dependents SHOULD depend on the projection, not on the full value, whenever
  they consume only that part. A projection never changes the result of a
  compilation; it only narrows invalidation.
- Examples from the proposed query set: `type_of` projects from `signature`;
  `sir_function` projects from `sir_module`.
- The projection set is [PROPOSED] (§2.6) and the exact set is open (I4).
- A projection MUST be cheap relative to its source; a projection that
  recomputes the source is a defect.

### 4.5 Cycle handling [DECIDED rules, PROPOSED limits]

A query kind declares one of two cycle classes: `forbidden` (the default) or
`fixed-point`.

Detection uses the active-query stack: reading a query that is already in
progress is a cycle.

Forbidden cycle:

- The database reports E7002 `query-cycle` once, listing every participant by
  query kind and DefPath (or key hash when no DefPath applies).
- The re-entrant read returns an error value. The outer provider may propagate
  it or add its own diagnostic.
- The error result is an ordinary deterministic value and MAY be cached. A
  later build on unchanged input replays the same error.

Fixed-point cycle:

- The kind defines a deterministic provisional value (for example, the empty
  constraint set or the unknown type).
- Every participant of the strongly connected component is evaluated with the
  provisional values; when a participant's value changes, its dependents in
  the component are evaluated again, until no participant changes or a bound
  is exceeded.
- The convergence bound is implementation-defined and open (I12). Exceeding
  it is E7002 with `structured.reason = "iteration-limit"`.
- The final values MUST be independent of evaluation order. A kind that
  cannot guarantee this MUST NOT be declared `fixed-point`.
- Only converged values are memoized and persisted. Iteration counts,
  provisional values and traversal order are never persisted.
- A cycle edge is recorded with the cycle flag. The persisted graph stores the
  component as a unit.
- Green validation of a cycle requires every member of the component to
  validate; a component is never reused partially.
- A component MUST NOT contain a side-effecting or non-deterministic query.

## 5. Persistence

### 5.1 Cache location and layout [PROPOSED]

The default cache root is `.sabre-cache/` at the package root; the repository
already ignores it ([`.gitignore`](../.gitignore)). `--cache-dir` overrides it.
`sabre clean` ([`tooling.md`](tooling.md)) removes it.

```
.sabre-cache/
  lock
  v1/
    env-<env-hash>/
      graph-<unit-hash>.dg
      query/
        <kind>/
          <key-hash>/
            <fingerprint>.qres
      work/
        <work-hash>/
          meta.json
          <artifact>
```

- `v1` is the cache format version of this document.
- `env-hash` is the environment key of §3.6. A different compiler, language
  version, target or profile gets a different directory; nothing is migrated.
- `unit-hash` is the unit key of §3.6: package identity, build kind, root
  module and resolved dependency set. It does not include source contents.
- Query entries are immutable and content-addressed by kind, key hash and
  fingerprint. Two graphs in one environment share them.
- Work products are immutable and addressed by the producing query's
  fingerprint.
- No file name contains a timestamp, a counter, a user name or a path outside
  the cache root. All paths inside cache files are package-relative.

### 5.2 Dependency graph format [PROPOSED]

The dep graph is the mutable index of one build unit. It is rewritten
atomically at the end of a session. Binary, versioned, little-endian,
deterministically encoded:

```
DepGraph = Header, NodeTable, EdgeTable, Checksum

Header   = {
    magic: "SBRDG001",          # 8 bytes
    format: U16,                # 1
    byteOrder: U8,              # 1 = little endian
    envHash: Hash,              # 32 bytes
    compiler: Text,             # name and version
    language: Text,             # "0.1"
    target: Text,
    nodes: U64,
    edges: U64
}

NodeRecord = {
    key: Hash,                  # 32 bytes, query key hash
    kind: Text,                 # stable kind name
    fingerprint: Hash,          # 32 bytes
    value: ValueRef,            # inline small value | query cache reference | error
    diagnostics: Hash,          # digest of the structured diagnostic list
    firstEdge: U64,
    edgeCount: U32,
    flags: U8                   # 0x01 input, 0x02 cycle member, 0x04 error
}

EdgeRecord = {
    key: Hash,                  # dependency key hash
    kind: Text,
    fingerprintAtRead: Hash,
    flags: U8                   # 0x01 cycle edge
}

Checksum = Hash                 # SHA-256 of all preceding bytes
```

Rules:

- Nodes are sorted by `(kind, key)`; edges are grouped by node and sorted by
  `(kind, key)`. Encoding is canonical; no padding.
- A node record is usable only if every edge's target record exists and every
  referenced query entry exists and validates. Otherwise the node is treated
  as absent.
- The graph is an index, not a source of truth. A missing or invalid graph
  means a full rebuild, never an error.
- An unknown `format` is ignored, not guessed at.
- The header `envHash` MUST match the enclosing directory; a mismatch
  discards the graph.

### 5.3 Query result cache [PROPOSED]

One file per `(kind, key hash, fingerprint)`:

```
QueryResult = Header, Payload, Checksum

Header = {
    magic: "SBRQR001",
    format: U16,
    kind: Text,
    keyHash: Hash,
    fingerprint: Hash,
    encoding: U16,              # per-kind value encoding version
    payloadLength: U64
}
Payload  = canonical encoding of the value and its structured diagnostics
Checksum = Hash
```

- The payload is self-contained: it can be decoded without running any
  provider.
- The header's `fingerprint` MUST equal the hash of the decoded payload; a
  mismatch is corruption.
- Diagnostics are stored in structured form, never as rendered text (§6.2).
- An entry is used only when the graph references it with the same
  fingerprint.
- Entries are immutable. A new value writes a new file; it never overwrites.
- Eviction is open (I8).

### 5.4 Work products [PROPOSED]

Work products are object files, libraries, executables and requested dumps.

- A work product is named by the fingerprint of the producing query (the
  `work-hash`) plus the artifact name. Target and profile are already in the
  environment directory.
- `meta.json` records, with fixed key order and no timestamps: schema
  version, work hash, artifact name, byte length, content hash (SHA-256),
  compiler version, target, profile, producing query kind and key hash, and
  the list of input fingerprints.
- A work product is reused only if the sidecar validates and the content
  hash matches. Otherwise it is rebuilt.
- The driver copies or hardlinks the artifact to the requested `-o` path.
  The path is not part of the key, and the bytes are identical either way.
- A work product MUST be bit-identical for an identical work hash. It MUST
  NOT contain timestamps, absolute paths, user names or other fields
  forbidden by §3.5. Debug information that would embed absolute paths is
  remapped to package-relative paths ([`abi.md`](abi.md)).
- Deleting the work-product directory forces a rebuild but MUST NOT change
  the output bytes.
- The executable is the work product of the link query when linking is inside
  the query system (I9).

### 5.5 Versioning and invalidation [DECIDED]

Independent version components:

- cache format version (this document, currently `v1`);
- compiler version;
- language version;
- target triple;
- profile hash (optimization, debug info, overflow mode);
- per-kind value encoding versions;
- work-product sidecar schema.

Rules:

- Any change to an environment component selects a different
  `env-<env-hash>` directory. Old directories are ignored and MAY be evicted
  (I8).
- Every entry header repeats the environment identity; an entry copied into
  another environment is rejected.
- The compiler MUST NOT read an entry written by a different compiler
  version, even if the format version matches. A compiler MAY declare
  compatibility explicitly, in which case the versions share a namespace by
  decision, not by accident.
- Source edits invalidate per query key, through file content hashes.
- A manifest or lockfile change changes the unit key; query entries keyed by
  content may still hit.
- There is no migration between cache format versions. A new version starts
  empty.
- The cache is never authoritative: deleting it MUST NOT change any build
  output, only the time the build takes. This invariant is the acceptance
  criterion for every caching decision in this document.

### 5.6 Corruption and recovery [DECIDED]

- Every persisted file is validated before use: magic, format version,
  environment identity, length bounds, checksum, key and fingerprint re-hash.
- A file that fails validation is discarded. The affected query is
  recomputed. A corrupt dep graph is discarded as a whole; its referenced
  entries become unreachable and are evicted later.
- Cache corruption MUST NOT fail a build. It is reported at most once per
  session and reason as W7005 `cache-entry-discarded` (§10).
- Writes are atomic: a temporary file in the same directory, flushed, then
  renamed. A reader sees the old file or the new one, never a partial file.
  Leftover temporary files are removed on the next run.
- A cache directory that cannot be written does not fail the build; it
  reports W7006 once.
- Concurrent sessions: writers take an exclusive lock on the cache root;
  readers do not lock and see a consistent graph because of the atomic
  rename. If the lock cannot be acquired within a bounded time, the session
  runs without persisting. The lock policy is proposed; the timeout is open
  (I7).
- If the filesystem returns an error while reading, the entry is treated as
  absent.

## 6. Caching boundaries and diagnostics

### 6.1 What is cached and what is recomputed [DECIDED]

Cached, when pure and canonically encodable:

- parsing, module resolution, name resolution, type checking, ownership
  checking, monomorphization, SIR construction and optimization, code
  generation to bytes, and constant evaluation results (the key is open,
  I6).

Not cached:

- any observable side effect: writes to user paths, printing, process
  spawning, network access, clock reads, environment mutation;
- the final rendering of diagnostics;
- test execution (`sabre test`), because a test can have side effects
  (I10);
- link steps unless the linker invocation is fully captured by a query key
  (I9).

A query with a side effect is a defect: on a cache hit it runs zero times.
Effects that must happen belong to the driver, outside the query system. The
only files the query system may cause to be written are work products, and the
driver writes them from cached values.

### 6.2 Diagnostics replay [DECIDED]

Diagnostics are part of a query's value, not a side channel.

- A cached result replays exactly the structured diagnostics that were
  produced when it was computed: same id, severity, category, message, file,
  span, structured details, suggestions and related locations
  ([`diagnostics.md`](diagnostics.md)).
- Rendering is a pure function of the structured diagnostic and the source
  text. It is not cached.
- A query result contains only the diagnostics emitted by that query, never
  those of its dependencies. The driver visits each node once, so a cached
  dependency does not duplicate its diagnostics in a dependent.
- The driver sorts the final list by file, byte offset and id, as
  `diagnostics.md` requires, and removes exact duplicates (same id, file,
  span, message and structured details). No other reordering or filtering is
  allowed.
- A cache hit MUST NOT change the number, order or content of diagnostics. A
  build with a cold cache and a build with a warm cache MUST print the same
  diagnostics. This is tested as part of §8.
- `--quiet` and `--color` affect rendering only, never the cached set.
- Cache-layer warnings (§10) are not cached and are not part of a query
  result.

### 6.3 Never cache side effects blindly [DECIDED]

A cache skips computation, not obligations. In particular:

- The build MUST still write requested outputs, update generated files that
  are not query results, and print every diagnostic.
- A provider MUST NOT increment a counter, log, write a file or open a
  network connection, even if the effect looks idempotent.
- If an external step is expensive and deterministic, it is wrapped as a
  query only when its complete input is in the key and its complete output is
  hashed into the value. Otherwise it stays outside the database.
- The cache MUST NOT be used to skip validating a lockfile integrity hash, a
  manifest, or any input the build contract requires it to read.

## 7. Inputs and the command line

### 7.1 Inputs that participate [DECIDED]

| Input | Where it participates |
| --- | --- |
| source file bytes | `FileKey.content` |
| package-relative source path | `FileKey.path` (whether it belongs in a semantic key is I2) |
| declared module path | `ModuleKey` |
| manifest name, version, entry, source path | package identity and module index |
| dependency versions and integrity hashes | unit key |
| target triple | environment key and code generation |
| profile: optimization, debug info, overflow mode | environment key and affected queries |
| compiler name and version | environment key |
| language version | environment key |
| standard library identity and version | environment key |
| semantic feature flags | environment key |
| command-line overrides of the above (`--target`, `--release`) | same as the manifest value they override |

### 7.2 Inputs that do not participate [DECIDED]

- `--jobs`, thread count, scheduling;
- `--color`, `--verbose`, `--quiet`, `--json`, `--diagnostics=json`,
  `--emit` (it selects which work products are written, not their content);
- `-o`, `--cache-dir`, temporary directory;
- absolute paths, path spelling, working directory;
- `--offline`, `--manifest-path` spelling;
- environment variables not listed in §7.3;
- time, locale, user, host, terminal width;
- source file argument order;
- program arguments after `--` for `sabre run`;
- the `sabre test` filter.

### 7.3 Environment [PROPOSED]

- No environment variable affects compiled output by default. Variables that
  select tools or paths (`PATH`, `TMPDIR`, `SABRE_CACHE_DIR`) do not
  participate.
- If a future feature reads an environment value at compile time, it MUST be
  an explicit input query and MUST appear in the environment key. Reading it
  anywhere else violates §2.2.
- `SOURCE_DATE_EPOCH` and any other reproducibility variable are open (I11).
- If any timestamp is embedded in an output (PE header, DWARF, archive
  member), it MUST come from a declared input or a fixed constant. Reading
  the current time is forbidden.

## 8. Determinism and reproducibility

### 8.1 Requirements [DECIDED]

For the same inputs (§7.1), every query value, every diagnostic and every
work product byte MUST be identical regardless of:

- cache hit or miss;
- parallelism and `--jobs`;
- machine, CPU, core count;
- working directory and absolute paths;
- file mtimes and creation order;
- environment and locale;
- hash seeds and process identity;
- the order in which independent queries happen to run.

Consequences:

- A cache hit and a cache miss MUST produce identical output. This is the
  fundamental correctness rule of the cache; a violation is a compiler bug,
  not a performance issue.
- Iteration over an unordered container MUST be sorted before it can
  influence a value, a fingerprint or output.
- Hash seeds are fixed constants, never randomized per process.
- Text is UTF-8 with LF; no byte-order mark.
- Persisted integers are little-endian independent of host endianness.
- Floating-point values in persisted state use exact bit patterns
  ([`sir.md`](sir.md) §8.1); no NaN payload may depend on evaluation order.
- Parallel execution may change which query runs first, never what it
  returns.

### 8.2 Self-hosting gate [DECIDED]

The reproducibility acceptance test is the self-hosting gate:

1. Build the SABRE compiler with itself: stage2.
2. Build the compiler again with stage2: stage3.
3. stage2 and stage3 MUST be byte-identical, together with every object file
   and intermediate artifact they produce.
4. Repeat the pair with a cold cache and with a warm cache. All four outputs
   MUST be identical: a warm build MUST NOT differ from a cold one.

A difference is a determinism failure and MUST be explained and fixed; it is
not an acceptable build variation. Passing the gate with a warm cache is the
proof that incremental reuse is sound for the compiler's own build.
Self-hosting is claimed only when this gate passes
([`../bootstrap/README.md`](../bootstrap/README.md),
[`../selfhost/README.md`](../selfhost/README.md), `STATUS.md` milestone Q).

### 8.3 Sources of non-determinism to eliminate [DECIDED]

- Hash-map iteration in any value that is hashed or printed.
- Pointer addresses in keys or sort orders.
- Identifiers allocated from a global counter whose value depends on
  scheduling.
- Timestamps in PE headers, DWARF, archives or generated files.
- Temporary file names embedded in outputs.
- Absolute paths in debug information.
- Host CPU feature detection that changes generated code; target features
  come from the target triple and flags.
- Random seeds for anonymous item names; use the DefPath disambiguator of
  §3.2.
- Locale-dependent formatting of numbers or text.

## 9. Machine-readable interface [PROPOSED]

Nothing in this section is implemented or normative. It extends the CLI
surface of [`tooling.md`](tooling.md) and uses the diagnostic JSON schema of
[`diagnostics.md`](diagnostics.md).

### 9.1 CLI surface

```
sabrec build <file.sabre> --incremental [--cache-dir <dir>] [--query-json <file>]
sabrec build <file.sabre> --no-incremental
sabre build [--release] [--query-json <file>]
sabrec query <kind> <key> [--json]
```

- `--incremental` enables the cache; `--no-incremental` runs every query in
  memory without reading or writing the cache. The output MUST be identical
  (that is the §8 rule).
- `--query-json <file>` writes the query graph after the build.
- `sabrec query` prints one query's value and its direct dependencies for
  debugging; it never modifies the cache.

### 9.2 Query graph JSON

```json
{
  "schema": 1,
  "compiler": { "name": "sabrec", "version": "0.1.0", "commit": "" },
  "language": "0.1",
  "target": "x86_64-windows",
  "profile": "debug",
  "mode": "incremental",
  "nodes": [
    {
      "kind": "type_of",
      "key": "sha256-...",
      "defPath": "sbr:sabre@0.1.0/compiler.token::value:TokenKind",
      "color": "green",
      "origin": "cache",
      "fingerprint": "sha256-...",
      "dependencies": ["sha256-..."],
      "diagnostics": ["E4001"]
    }
  ],
  "edges": [
    { "from": "sha256-...", "to": "sha256-...", "kind": "dependency" },
    { "from": "sha256-...", "to": "sha256-...", "kind": "cycle" }
  ],
  "summary": {
    "nodes": 1, "green": 1, "red": 0,
    "reused": 1, "recomputed": 0,
    "cacheHits": 1, "cacheMisses": 0
  }
}
```

Rules:

- `origin` is `"memory"`, `"cache"` or `"recomputed"`.
- `diagnostics` is a list of ids by default. With `--diagnostics=json` each
  element is the full diagnostic object of `diagnostics.md`.
- `dependencies` is present only with `--query-deps`; otherwise edges are
  the only representation.
- Nodes are sorted by `(kind, key)`; edges by `(from, to, kind)`. Field order
  is fixed as shown.
- No durations, timestamps, absolute paths, host names or thread ids. A
  separate `--timings` output may add measurements, but it is not part of
  this schema and is not stable.
- The schema is versioned by `schema`; consumers MUST ignore unknown fields.
- The query graph is a debugging and agent interface. The compiler MUST NOT
  read it as an input.

### 9.3 Diagnostics JSON

- Incremental diagnostics use the existing `sabrec check --diagnostics=json`
  schema of [`diagnostics.md`](diagnostics.md); no new top-level format is
  defined.
- The `category` of family 7 is `build`.
- The `structured` object of an incremental diagnostic carries:
  `{ "cacheKey": "sha256-...", "reason": "...", "action": "..." }`.
  `reason` is one of `format-version`, `compiler-version`, `target`,
  `profile`, `checksum`, `missing-dependency`, `cycle`, `iteration-limit`,
  `work-product`. `action` is one of `discarded`, `recomputed`, `rebuilt`.
- Cache-layer warnings are emitted at most once per session and reason, so
  the diagnostic list does not depend on how many entries were affected.

## 10. Diagnostics

Identifiers follow [`diagnostics.md`](diagnostics.md). Family 7 is package,
manifest and build. Existing incremental-compilation identifiers: none. The
only family 7 identifier named anywhere is E7001 `entry-module-invalid`, and
it is itself proposed, in [`modules.md`](modules.md); it is not reused here.
Every identifier below is proposed and MUST be registered in the catalog
before use.

| ID | Name | Severity | Meaning | Status |
| --- | --- | --- | --- | --- |
| E7002 | `query-cycle` | error | a query cycle is forbidden, or a fixed-point cycle exceeded its iteration bound | proposed |
| E7003 | `untracked-read` | error | a provider read state outside the query system (checked builds only) | proposed |
| E7004 | `work-product-mismatch` | error | a cached work product does not match its recorded content hash | proposed |
| W7005 | `cache-entry-discarded` | warning | a persisted entry failed validation and is recomputed | proposed |
| W7006 | `cache-write-failed` | warning | the cache could not be written; the build continued | proposed |

Notes:

- E7002's `structured` carries the participant list (`kind`, `defPath` or
  `key`), and `reason` is `forbidden` or `iteration-limit`.
- E7003 is only emitted by a checked compiler build; a release build treats a
  violation as a defect with no user-facing recovery.
- E7004 aborts the build only when the mismatched artifact would be consumed
  as valid output; otherwise the artifact is discarded and rebuilt.
- W7005 and W7006 never fail a build, by §5.6.
- Existing diagnostics from every other document (for example E4001
  `use-after-move`) are replayed through the cache unchanged; this document
  adds no identifiers for them.

## 11. Implementation status

### 11.1 Stage0 today

Does stage0 have any incremental support? **No.** The stage0 seed
(`bootstrap/stage0/seed.hex`) has no query database, no dependency tracking,
no fingerprinting, no cache directory and no persisted compiler state of any
kind. Concretely:

- Stage0 is a single-pass interpreter: it parses and evaluates the program
  while parsing, and it re-parses a loop body on every iteration
  ([`../bootstrap/stage0/README.md`](../bootstrap/stage0/README.md)). That is
  repeated work, the opposite of memoization.
- It reads one `.sabre` source file from argv into a fixed 4096-byte buffer,
  or uses a built-in source. There is no input hash and no session key.
- Its only file output is the program-visible `file.save` builtin. It writes
  no build cache, dep graph or work product.
- It never reads `.sabre-cache/`. The directory is listed in `.gitignore` as a
  convention, not because anything writes it.
- `sabre`, `sabrec` and `sabre clean` do not exist; `STATUS.md` records the
  CLI as NOT STARTED.
- The language server's "incremental text synchronization" in
  [`tooling.md`](tooling.md) is an LSP protocol feature and has nothing to do
  with this document.

### 11.2 Native compiler

`STATUS.md` records the native compiler, type checker, ownership checker and
IR and optimizer as NOT STARTED, and the object writer/linker as IN
DEVELOPMENT (the minimal PE emitter in `linker/src/emit.sabre`). `compiler/src`
contains SABRE source but no query system, no cache and no build path
([`../docs/compiler-internals.md`](../docs/compiler-internals.md)).

### 11.3 Implemented versus specified

| Area | Implemented |
| --- | --- |
| query database (§2) | none |
| stable keys (§3) | none |
| red-green evaluation (§4) | none |
| persistence (§5) | none |
| diagnostics replay (§6.2) | none |
| determinism gate (§8) | none |
| query graph JSON (§9) | none |
| incremental diagnostics (§10) | none |

Everything in §2-§10 is specified only. Nothing is implemented.

This document is not yet listed in the document table of
[`README.md`](README.md) and has no `CHANGELOG.md` entry; adding both is part
of the integration change required by the specification rules.

## 12. Open questions

- **I1. Hash width and algorithms.** SHA-256 is fixed for content hashes by
  §3.4, but the width of `DefPathHash` and of query key hashes, and whether a
  faster hash is used for in-memory-only keys, are undecided.
- **I2. Paths in keys.** Whether the package-relative source path belongs to a
  semantic query key or only to diagnostic rendering. Today a file move
  invalidates.
- **I3. Validation recursion.** Recursive versus explicit-stack
  `try_mark_green`, the depth limit, and whether validation can be
  parallelized without changing the result.
- **I4. Query granularity.** Per item, per module, per function or finer, and
  the final query and projection set of §2.6.
- **I5. SIR as a cache artifact.** Whether an SIR phase is persisted and which
  one; overlaps [`sir.md`](sir.md) O17.
- **I6. Constant cache key.** What identifies a cached constant; overlaps
  [`const-eval.md`](const-eval.md) C13.
- **I7. Cache sharing and locking.** Per-package cache only, shared global
  cache, remote cache, eviction, and the lock timeout policy.
- **I8. Eviction.** Size limits and replacement policy for `.sabre-cache/`,
  which is otherwise unbounded.
- **I9. Linking in the query system.** Whether the linker is a query, how
  linker version and flags enter the key, and how the executable work
  product is named.
- **I10. Test result caching.** Whether `sabre test` caches anything given
  that tests can have side effects.
- **I11. Environment inputs.** `SOURCE_DATE_EPOCH`, locale, and any future
  compile-time environment variable.
- **I12. Fixed-point iteration.** The convergence bound, the provisional
  values per kind, and the guarantee that the final value is independent of
  evaluation order.
- **I13. Multi-target caches.** Whether work products for several targets
  share one dep graph or one environment directory each.
- **I14. Metadata artifacts.** How the compiled-library metadata of
  [`modules.md`](modules.md) §7 relates to the query cache and work-product
  store.
- **I15. Language server reuse.** Whether `sabre-lsp` reuses this query
  database for its project index, beyond the text synchronization that
  [`tooling.md`](tooling.md) already specifies.
