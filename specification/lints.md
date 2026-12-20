# Lints

Specification version 0.1.

Implementation state: not implemented. `STATUS.md` records the native
compiler, type checker, ownership checker, CLI and analyzer as NOT STARTED.
stage0, the only SABRE implementation that runs, emits fixed text for parse,
I/O and runtime failures and has no lint system (§12). This document is a
design contract for the compiler and its tools; nothing here is claimed as
implemented.

Related documents: [`diagnostics.md`](diagnostics.md) (identifier scheme and
diagnostic JSON), [`compiler-api.md`](compiler-api.md) (§4 diagnostics JSON,
§13 names and codes), [`tooling.md`](tooling.md) (CLI and analyzer),
[`lexical.md`](lexical.md) (naming conventions), [`patterns.md`](patterns.md)
(select reachability warnings), [`mangling.md`](mangling.md) (§2 terms, M7
attribute question), [`ffi.md`](ffi.md) §6.3, [`sir.md`](sir.md) (phases),
[`README.md`](README.md), [`../STATUS.md`](../STATUS.md).

## 1. Scope and conventions

### 1.1 Scope

This document specifies the lint system of SABRE:

- how a lint is declared and identified;
- levels, groups, scopes and precedence;
- when lints run and how occurrences are buffered;
- registration by the driver and by external tools;
- future-incompatible and migration lints;
- the output form, deduplication and ordering of lint diagnostics;
- the initial set of built-in lints.

It does not specify the base diagnostic object
([`diagnostics.md`](diagnostics.md), [`compiler-api.md`](compiler-api.md) §4),
the CLI as a whole ([`tooling.md`](tooling.md)), source attribute syntax (no
attribute syntax exists yet; [`mangling.md`](mangling.md) M7), or the meta
system ([`semantics.md`](semantics.md)).

### 1.2 Decided, proposed, open

Every normative point carries one marker, with the meaning used in
[`sir.md`](sir.md) §1.1:

- **[DECIDED]** - normative. An implementation MUST follow it. It means
  decided by this document, not implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not
  normative, may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The L-numbers refer to §14. An implementation
  MUST NOT assume an answer.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposal, not a normative
requirement.

### 1.3 Terms

| Term | Meaning |
| --- | --- |
| lint | A named, configurable check that reports a diagnostic. |
| lint declaration | The registry record of a lint: name, default level, groups, phases, diagnostic id, lifecycle. |
| level | `allow`, `warn`, `deny`, `forbid` or `expect`. |
| setting | A level assigned to a lint or group in one scope. |
| group | A named set of lints that can be configured together. |
| tool lint | A lint whose full name is namespaced `<tool>::<lint>`. |
| occurrence | One firing of a lint, before level resolution. |
| suppression | Dropping an occurrence because its effective level is `allow` or a fulfilled `expect`. |
| expectation | The record created by an `expect` setting. |
| package | A directory described by `sabre.json` ([`tooling.md`](tooling.md)). SABRE has no crate ([`mangling.md`](mangling.md) §2); "package-level" is what other toolchains call crate-level. |
| SIR | The mid-level IR of [`sir.md`](sir.md), called MIR in some other compilers. |

## 2. Lint identity and declaration

### 2.1 Names [DECIDED]

- A lint name is ASCII `snake_case`: `[a-z][a-z0-9_]*`, lowercase, words
  separated by `_`. Examples: `unused_import`, `non_camel_case_name`.
- A name has no empty segment: no leading, trailing or consecutive `_`.
- A tool lint's full name is `<tool>::<lint>`: both segments are
  `snake_case`, and `::` is written without spaces. Example:
  `analyzer::unused_import`.
- The full name is the lint's stable identity. Names are compared exactly,
  byte for byte; matching is case-sensitive. `Unused_Import` is not a name.
- A name is never reused for a different check, even after the lint is
  removed.
- Lint names are strings in settings, not SABRE identifiers in source. They
  do not enter the source identifier namespace and are not reserved words.
- A lint is not a diagnostic: the diagnostic has a `W` id and a kebab-case
  `name` ([`compiler-api.md`](compiler-api.md) §13.1). §11 fixes the mapping.

### 2.2 Declaration fields [DECIDED]

A lint declaration is the registry record with these fields:

| Field | Type | Required | Rules |
| --- | --- | --- | --- |
| `name` | string | yes | §2.1; unique in the registry |
| `defaultLevel` | level name | yes | `allow`, `warn` or `deny`; never `forbid` or `expect` |
| `description` | string | yes | one sentence |
| `groups` | array of group names | yes | sorted, unique, may be empty; `warnings` is derived and MUST NOT be stored (§4.1) |
| `phases` | array of phase names | yes | non-empty; §6.1 |
| `diagnostic` | `W` id | yes | §11; unique in the registry |
| `added` | language version | yes | e.g. `"0.1"` |
| `removed` | language version or null | no | §2.3 |
| `renamedTo` | lint name or null | no | §2.3 |
| `deprecatedSince` | language version or null | no | §2.3 |
| `feature` | feature name or null | no | §2.3 |
| `migration` | object or null | no | §8 |

Rules:

- `defaultLevel` MUST be `allow`, `warn` or `deny`. A `forbid` default would
  make the lint impossible to lower; an `expect` default has no expectation
  to fulfill.
- The registry MUST reject a declaration whose name or diagnostic id
  duplicates another, and a declaration whose groups or phases are not
  registered.
- `groups` is the lint's membership; a user setting never changes it.
- The JSON encoding below is [PROPOSED]; the field set is [DECIDED].

```json
{
  "name": "unused_import",
  "defaultLevel": "warn",
  "description": "an import binds no name that is used",
  "groups": ["unused"],
  "phases": ["early"],
  "diagnostic": "W2090",
  "added": "0.1",
  "removed": null,
  "renamedTo": null,
  "deprecatedSince": null,
  "feature": null,
  "migration": null
}
```

### 2.3 Lifecycle [DECIDED]

- `added` is the language version in which the lint first became
  configurable. It is required and never changes.
- A renamed lint keeps its old declaration as an alias: `renamedTo` names the
  new lint. The old name MUST remain an alias for at least one language minor
  version. A setting that uses it applies to the new lint and emits
  `renamed_and_removed_lints` (W7091) naming the replacement.
- A removed lint has `removed` set and no `renamedTo`. Its name stays
  reserved. A setting that uses it emits `renamed_and_removed_lints` and is
  ignored.
- `deprecatedSince` set means the lint still runs but emits `deprecated_lint`
  (W7094) once per compilation when it is configured. It is used when the
  lint will be removed or renamed later.
- `feature` set gates the lint: it is registered only when the named
  unstable feature is enabled. Without the feature the name behaves as
  unknown (§4.4). No built-in lint is gated in 0.1. The feature mechanism
  itself is not yet specified (L12).
- A change to `defaultLevel` is a minor change and MUST be recorded in
  `CHANGELOG.md`. Renaming or removing a lint is a minor change while the
  language is 0.x and a major change after 1.0.

### 2.4 Stability [DECIDED]

Lint names and meanings are stable across language minor versions. A `W` id
is never reused once assigned, even if the lint is removed. Message wording,
spans and suggestions may change without notice. Adding a lint is a minor
change; removing one requires the process of §2.3.

## 3. Levels

### 3.1 The five levels [DECIDED]

| Level | CLI | Setting word | Effect |
| --- | --- | --- | --- |
| `allow` | `-A` | `allow` | the occurrence is dropped |
| `warn` | `-W` | `warn` | a warning diagnostic |
| `deny` | `-D` | `deny` | an error diagnostic; the build fails |
| `forbid` | `-F` | `forbid` | as `deny`, and nested settings for the lint are rejected (§3.5) |
| `expect` | `-E` | `expect` | the occurrence is suppressed and fulfills an expectation (§3.4) |

- `warn`, `deny` and `forbid` share one severity ladder:
  `allow`(0) < `warn`(1) < `deny`(2) < `forbid`(3). `expect` is a mode, not a
  rung of the ladder.
- A denied or forbidden lint is an error for the build result and exit
  status, exactly like an `E` diagnostic. The diagnostic id remains the
  lint's `W` id; severity is carried separately (§11).
- A warning does not fail the build unless the build profile denies
  warnings ([`patterns.md`](patterns.md): "a build profile MAY deny
  warnings"), which is equivalent to `-D warnings`.
- The exact CLI argument spelling (separate value, `-Awarnings`, long
  options) belongs to [`tooling.md`](tooling.md) (L12).

### 3.2 Command line [DECIDED]

- `-A <name>`, `-W <name>`, `-D <name>`, `-F <name>`, `-E <name>` set one
  lint or group. They are repeatable.
- Settings on one command line are processed left to right in one scope; the
  last setting for the same lint or group wins (§5.3).
- Command-line settings are the outermost scope: they apply before any
  source attribute (§5.1).
- `allow`, `warn`, `deny` and `forbid` apply to every package compiled in the
  invocation. `expect` applies to the root package only (L4).
- An unknown name emits `unknown_lints` (W7090) and the setting is ignored.
- A name in an unregistered tool namespace emits `unknown_lints` and is
  ignored.
- The option to pass these through the project CLI (`sabre build`) is not
  specified in [`tooling.md`](tooling.md) (L12).

### 3.3 `--cap-lints` [DECIDED]

- `--cap-lints <level>` takes `allow`, `warn`, `deny` or `forbid`.
- It is applied after every scope and after `expect` is resolved. For an
  effective level in `warn`, `deny` or `forbid`, the emitted level is
  `min(level, cap)` on the ladder of §3.1.
- `allow` is unchanged. `expect` keeps its suppression and fulfillment
  logic; the `unfulfilled_lint_expectation` diagnostic it may produce is
  itself a lint and is capped.
- `--cap-lints allow` therefore silences every `warn`, `deny` and `forbid`
  lint, including `forbidden_lint` and `unfulfilled_lint_expectation`.
- It is the intended mechanism for suppressing diagnostics from dependencies
  and generated code. It does not change settings, expectations or the
  registry.
- Because it filters diagnostics, the diagnostics document MUST record it
  ([`compiler-api.md`](compiler-api.md) §4.7). The proposed field is
  `"filters": { "lintCap": "allow" }` [PROPOSED].

### 3.4 `expect` [DECIDED, matching details PROPOSED]

An `expect` setting creates an expectation record: the target (lint or
group), the scope node, the span of the setting, and its source (`attribute`
or `command-line`).

- Every occurrence of a matching lint inside the scope is suppressed while
  the expectation is active. At least one such occurrence fulfills it.
- An expectation for a group matches every member of the group. It is
  fulfilled when at least one member fires, and it suppresses all members
  inside the scope.
- An occurrence is claimed by the innermost matching expectation. Outer
  expectations need their own occurrences (L3).
- Duplicate expectations for the same target in the same scope are merged
  into one record.
- `expect` forces the check to run. A lint whose inherited level would be
  `allow` MUST still be evaluated inside an `expect` scope; otherwise
  fulfillment would depend on an optimization.
- At the end of compilation (§6.1, `post_codegen`) each unfulfilled record
  emits `unfulfilled_lint_expectation` (W7093) at the setting's span, with
  structured detail naming the target and the source. Its own level is
  resolved like any other lint's.
- A target that is unknown, renamed or removed creates no expectation; the
  corresponding `unknown_lints` or `renamed_and_removed_lints` diagnostic is
  emitted instead.
- An `expect` under a forbidden lint is rejected (§3.5).
- An `expect` from the command line applies to the root package. An
  expectation in a dependency's source applies within that dependency.

### 3.5 `forbid` [DECIDED]

- `forbid` emits like `deny`, with one addition: once a lint is forbidden in
  an enclosing scope, a setting for it in a nested scope that is not
  `forbid` is rejected.
- The rejection is `forbidden_lint` (W7092), an error by default, reported at
  the rejected setting. The setting is ignored and the lint stays
  forbidden.
- A group setting that would lower a forbidden member is rejected for that
  member; the diagnostic names both the group and the lint.
- A redundant `forbid` in a nested scope is accepted.
- The check is eager: a nested setting that would lower a forbidden lint is
  reported even when no occurrence of that lint exists, at most once per
  (setting, lint). When an occurrence is resolved, §5.2 performs the same
  check and deduplicates against it.
- Settings in the same scope are ordered textually and the last one wins, so
  `-F name -A name` on one command line ends at `allow`. The lock applies
  only to nested scopes.
- `--cap-lints` may still lower the emitted level (§3.3), but it does not
  undo the lock or the bookkeeping.

## 4. Groups

### 4.1 Compiler groups [DECIDED]

| Group | Members | Priority | Meaning |
| --- | --- | --- | --- |
| `warnings` | every compiler lint whose default level is `warn`, computed after registration | 0 | the default warning set |
| `future_incompatible` | lints for code a future version rejects | 10 | §8 |
| `deprecated` | lints about deprecated items and APIs | 20 | |
| `unused` | lints about unused names, values and code | 30 | |
| `nonstandard_style` | naming and style lints | 40 | [`lexical.md`](lexical.md) conventions |

- Group membership is declared per lint; a lint may belong to several
  groups.
- `warnings` is the only derived group: it contains every compiler lint whose
  default level is `warn`, evaluated against the registered set. It never
  contains tool lints [PROPOSED] (L8). A lint with default `allow` or `deny`
  is not a member.
- Gated lints are members only when registered.
- Group names are `snake_case` and share the naming rules of §2.1.
- A group name and a lint name in the same namespace MUST NOT be equal; the
  registry rejects the collision. A setting name therefore resolves to
  exactly one declaration.

### 4.2 Tool namespaces [DECIDED]

- Tool lints are named `<tool>::<lint>`. The tool segment is registered for
  an invocation; the lint segment is declared by that tool.
- `sabre` is reserved for the compiler and driver (`sabre::`). It MUST NOT be
  used by other tools. No `sabre::` lint is defined in 0.1.
- `analyzer` is the namespace of `sabre-analyze` ([`tooling.md`](tooling.md)).
- A third-party tool registers its own `snake_case` name (for example
  `lint_extra`). Names are first come, first served; `sabre` cannot be
  registered.
- Tool lints are not members of compiler groups. A tool MAY declare groups in
  its own namespace, written `<tool>::<group>` (for example
  `analyzer::all`). The compiler's `warnings` does not include them (L8).

### 4.3 Priority rules [DECIDED]

Within one scope:

1. A lint-specific setting beats any group setting.
2. Between groups, the group with the higher priority wins.
3. On equal priority, the last textual setting wins.
4. Groups are flat sets: setting a group does not implicitly set a group
   that happens to contain the same lints.
5. Across scopes, an inner setting beats an outer one regardless of group
   priority or level, except for `forbid` (§3.5).

Example: in one scope, `-A nonstandard_style -D warnings` leaves style lints
allowed, because `nonstandard_style` has priority 40 and `warnings` has 0.
`-D warnings -A unused_import` leaves `unused_import` allowed, because the
lint-specific setting beats the group.

### 4.4 Unknown names [DECIDED]

`unknown_lints` (W7090) is emitted for a setting naming an unregistered lint,
group or tool namespace. The diagnostic names the unknown string and SHOULD
offer the nearest registered name when the edit distance is at most 2
[PROPOSED]. The setting is ignored. One diagnostic per distinct unknown name
per compilation [PROPOSED].

## 5. Scopes and precedence

### 5.1 Sources, outermost first [DECIDED]

1. The lint's declaration default.
2. Command-line settings, left to right (§3.2).
3. Package-level attributes.
4. Module attributes.
5. Item attributes.
6. Block attributes.

Attributes override the command line: a source-level setting is the most
local statement of intent. `--cap-lints` is applied after all of them
(§3.3).

### 5.2 Effective level [DECIDED]

For one occurrence of lint `L` at node `N`:

1. `level := L.defaultLevel`.
2. For each scope `S` containing `N`, outermost first:
   1. `setting := the setting for L in S` (§5.3). If there is none,
      continue.
   2. If `level` is `forbid` and `setting` is not `forbid`, report
      `forbidden_lint` (W7092) at the setting and continue with the next
      scope; `level` stays `forbid`.
   3. `level := setting`.
3. If `level` is `expect`, suppress the occurrence, record it against the
   matching expectation and stop (§3.4).
4. If `level` is `warn`, `deny` or `forbid`, `level := min(level, cap)`.
5. `allow` drops the occurrence; `warn` emits a warning; `deny` and `forbid`
   emit an error.

### 5.3 Setting in one scope [DECIDED]

A scope may carry several settings. For lint `L`:

1. If any setting names `L` directly, or through a renamed alias, the last
   such setting in textual order wins.
2. Otherwise, among settings naming groups that contain `L`, the setting of
   the highest-priority group wins; on a tie, the last textual one.
3. Otherwise the scope has no setting for `L`.

### 5.4 Attributes [semantics DECIDED, syntax OPEN]

- A lint setting may be attached to a package root, a module, a declaration
  (item) or a block.
- It applies to the annotated node and every descendant. Inner nodes
  override outer ones (§5.2).
- A package-level setting applies to the root module and every module of
  the package.
- Settings in code produced by meta expansion are honored. Their spans are
  mapped to the expansion site (§6.2).
- A malformed setting (unknown level word, missing name) is a syntax error,
  not a lint.
- No attribute syntax exists in SABRE 0.1 ([`mangling.md`](mangling.md) M7;
  [`ffi.md`](ffi.md) §6.3). The surface form is [OPEN] (L1). Implementations
  MUST NOT assume a form.

An illustrative form, not in `grammar.ebnf`, is a declaration

```
lint allow unused_import;
```

that applies to its enclosing module or block, with
`lint expect deprecated;` for expectations. An attribute list before a
declaration is the alternative.

### 5.5 Package and dependency scope [DECIDED]

- Each package is compiled with its own attribute tree. A package-level
  attribute in a dependency applies inside that dependency only.
- Command-line `allow`/`warn`/`deny`/`forbid` settings apply to every package
  in the invocation; `--cap-lints` can bound them for dependencies.
- Command-line `expect` applies to the root package only.
- Whether a manifest profile may carry lint levels is not specified
  ([`tooling.md`](tooling.md); L2). A proposed shape is
  `"profiles": { "release": { "lints": { "deny": ["warnings"] } } }`.

## 6. When lints run

### 6.1 Phases [DECIDED]

| Phase | Input | Typical lints |
| --- | --- | --- |
| `pre_expansion` | tokens and AST before meta expansion; also lint-setting parsing | `unknown_lints`, `renamed_and_removed_lints`, `forbidden_lint`, `deprecated_lint` |
| `early` | AST after expansion and name resolution | style lints, `unused_import`, `unused_parens` |
| `late` | HIR after type and ownership checking | `unused_binding`, `unused_change`, `dead_code`, `deprecated_item`, unreachable select arms |
| `sir` | SIR after construction and optimization | `unused_assignment`, `unreachable_code` |
| `post_codegen` | machine IR, object file, linker, final artifact; final expectation check | `unfulfilled_lint_expectation`; any link-level lint |

- A declaration lists the phases in which its lint may fire; an occurrence
  outside them is a compiler defect.
- A lint SHOULD declare one phase. Several are allowed only when the check
  genuinely runs at more than one point, and deduplication (§9.3) must
  prevent a double report.
- Earlier phases see raw syntax and less context; later phases see typed and
  lowered forms. A new lint chooses the earliest phase with the information
  it needs.

### 6.2 Buffering [DECIDED]

An occurrence is buffered when the settings for its scope are not final.

Concrete cases:

- A `pre_expansion` occurrence may be affected by an attribute that meta
  expansion will produce or duplicate; its level is unknown until expansion
  finishes.
- An `early` occurrence found by a parallel name-resolution query may run
  before the enclosing item's attribute map is complete.
- A `late` or `sir` occurrence in an inlined or monomorphized body maps to
  several source scopes; it is resolved against the item that owns the
  mapped span.
- An occurrence with no source span (generated code) uses the expansion
  site; if there is none, the package root file with a zero-width span at
  byte 0 [PROPOSED].

Rules:

1. A buffered occurrence stores the lint name, span, structured payload,
   phase and scope node. It does not store a level.
2. At a flush point the driver resolves the effective level (§5.2), drops
   `allow`, records `expect`, converts `warn`/`deny`/`forbid` to
   diagnostics, then deduplicates (§9.3).
3. Flush points are the end of each phase, the point before a file's
   diagnostics are emitted, and the end of compilation for expectations.
4. Buffering MUST be deterministic and independent of query scheduling or
   thread count.
5. An occurrence whose scope is later allowed MUST NOT be emitted.
6. A lint MUST NOT rely on buffering to change its meaning; buffering only
   defers level resolution.
7. Lint settings are part of the query key of any cached lint result.
   Cached diagnostics replayed from an incremental build are re-filtered
   against the current settings before emission, and cached occurrences
   count toward expectation fulfillment.

### 6.3 Determinism [DECIDED]

Lints may run in parallel queries and in any completion order. The emitted
set and order are fully determined by §5.2, §6.2 and §9.3, never by
scheduling ([`compiler-api.md`](compiler-api.md) §4.8,
[`incremental.md`](incremental.md) §8.1).

## 7. Registration

### 7.1 Driver registration [DECIDED]

- The compiler carries a built-in registry of lint declarations. The driver
  registers all of them at startup, assigns namespaces and builds the group
  index.
- The driver is the only component that resolves levels, suppresses, or
  formats lint diagnostics. A lint implementation reports occurrences to the
  lint sink and never emits text itself.
- Registration validates declarations (§2.2). A duplicate name or id, an
  unknown group or an unknown phase is an internal compiler error, not a
  user error.
- The driver also registers the tool namespaces of the invocation (§7.2).

### 7.2 Tool registration [PROPOSED]

- `sabre::` is always registered. A tool registers its namespace for an
  invocation, for example with `--tool <name>` or a manifest entry. Until
  [`tooling.md`](tooling.md) defines one of these, the transport is [OPEN]
  (L6).
- Registering a namespace makes settings for that prefix known. Each lint
  under it must still be declared: a registered namespace with an
  undeclared lint still emits `unknown_lints`.
- A tool declares its lints with the fields of §2.2, in a machine-readable
  list. The manifest location (`sabre.json` `lints`, a separate
  `lints.json`, or tool output) is part of L6.
- A tool's lint levels default from its declarations and can be set on the
  command line or in attributes exactly like compiler lints.

### 7.3 Linking against the compiler [DECIDED]

- In 0.1 the compiler does not load foreign code and exposes no native
  plugin ABI. A third-party linter is a separate process.
- External linters consume the machine-readable interfaces of
  [`compiler-api.md`](compiler-api.md) - diagnostics, SIR JSON, symbol graph
  - or invoke `sabrec` subcommands, and report their own diagnostics in the
  [`diagnostics.md`](diagnostics.md) JSON shape.
- An in-tree tool such as `sabre-analyze` is a SABRE executable built from
  SABRE packages against the standard library. It is not linked into
  `sabrec` as a dynamic plugin. Whether it links against compiler libraries
  as SABRE packages depends on a compiler library API that is not specified
  [OPEN] (L6).
- Whether a SABRE-native plugin interface (statically linked or loaded at
  runtime) is introduced later is [OPEN] (L6).

## 8. Future-incompatible and migration lints

### 8.1 `future_incompatible` [DECIDED concept, fields PROPOSED]

- A lint in this group reports code that a future language version will
  reject or give a different meaning.
- Its default level MUST be `warn`.
- Its declaration carries:

```json
{
  "futureIncompatible": {
    "reason": "one sentence",
    "becomesErrorIn": "0.4",
    "migration": "migration_0_4"
  }
}
```

- `becomesErrorIn` is the language version where the check stops being a
  lint: from that version the compiler reports an `E` diagnostic and the
  lint is retired, so `-A` no longer applies [PROPOSED]. Before it, a user
  may allow the lint at their own risk.
- `migration` names the group of machine-applicable migration lints for the
  same version (§8.2).
- Whether future-incompatible diagnostics are reported for dependencies is
  [OPEN] (L5). `--cap-lints` bounds them.

### 8.2 Migration lints [PROPOSED]

- A migration lint is a member of `future_incompatible` that carries a
  `machine-applicable` suggestion ([`compiler-api.md`](compiler-api.md)
  §4.5) and is additionally grouped under `migration_<version>` (for
  example `migration_0_4`).
- It is the same lint, not a second name: enabling the group enables the
  future-incompatible lint with its fix.
- Migration groups exist only for versions with migration lints.
- SABRE has language versions and no edition model. If editions are
  introduced, `becomesErrorIn` and the migration group name may use an
  edition instead of a version (L5). Until then, versions are the only key.

## 9. Output

### 9.1 Human format [PROPOSED]

It is the human output of [`diagnostics.md`](diagnostics.md), with the
lint's level as severity and one added note:

```
warning[W2090]: unused import `core.memory`
 --> src/main.sabre:3:1
  |
3 | use core.memory;
  | ^^^^^^^^^^^^^^^^
  |
  = note: `unused_import` warns by default
```

- The header id is the lint's `W` id. The severity word is the effective
  level: `warning` for `warn`, `error` for `deny` and `forbid`.
- The note names the full lint and, when known, why the level is what it is
  (`warn by default`, `allowed by attribute`, `denied by -D unused`).
  Whether this note is part of the stable rendering is [PROPOSED].
- An unfulfilled expectation renders as a `warning[W7093]` naming the
  expected lint and the scope.

### 9.2 JSON [PROPOSED]

Lint diagnostics are ordinary diagnostic objects
([`compiler-api.md`](compiler-api.md) §4.2) with:

- `id`: the lint's `W` id;
- `name`: the kebab-case diagnostic name (§11);
- `severity`: `warning` for `warn`, `error` for `deny` and `forbid`;
- `lint`: the full snake_case lint name, a new optional top-level field
  (L11; it would extend [`compiler-api.md`](compiler-api.md) §4.2 under its
  A3);
- `structured`: the lint's per-occurrence payload; it MUST NOT repeat the
  lint name.

Example:

```json
{
  "id": "W2090",
  "name": "unused-import",
  "severity": "warning",
  "category": "names",
  "lint": "unused_import",
  "message": "unused import `core.memory`",
  "file": "src/main.sabre",
  "span": {
    "start": { "byte": 40, "line": 3, "column": 1 },
    "end": { "byte": 56, "line": 3, "column": 17 }
  },
  "snippet": "use core.memory;\n^^^^^^^^^^^^^^^^",
  "explanation": "The import binds no name that the module uses.",
  "structured": { "module": "core.memory" },
  "suggestions": [],
  "related": []
}
```

- Suppressed occurrences produce no object. An unfulfilled expectation produces W7093.
- Lint diagnostics appear in the ordinary diagnostics document and in the
  NDJSON `compiler-message` stream; there is no separate lint document.
- `summary` counts emitted lint diagnostics after suppression and cap.

### 9.3 Deduplication and ordering [DECIDED by compiler-api.md §4.7]

- The deduplication key is the one of [`compiler-api.md`](compiler-api.md)
  §4.7: `(id, file, span.start.byte, span.end.byte, message,
  canonical(structured))`.
- Suppression happens before deduplication: an allowed or expected
  occurrence never enters the key space.
- Two occurrences with the same key are one diagnostic.
- Ordering is canonical: file, then start byte, then id, then end byte, then
  message. Phase order and query completion order never affect it.
- `unfulfilled_lint_expectation` sorts at its own span like any other
  diagnostic.
- Lint diagnostics are not grouped or sorted by level; a warning and an
  error at the same span are ordered by id.

## 10. Built-in lints

### 10.1 List [PROPOSED]

Every row is [PROPOSED]. None is implemented. All lints whose default is
`warn` are implicitly in `warnings` (§4.1); the group column lists explicit
memberships only.

| Lint | Default | Groups | Phase | Diagnostic | Meaning |
| --- | --- | --- | --- | --- | --- |
| `non_pascal_case_type` | warn | `nonstandard_style` | early | W0090 | a record, variant, contract or generic parameter name is not PascalCase |
| `non_camel_case_name` | warn | `nonstandard_style` | early | W0091 | a routine, method, field or local binding name is not camelCase |
| `non_upper_case_constant` | warn | `nonstandard_style` | early | W0092 | a module-level `value` constant is not SCREAMING_SNAKE_CASE |
| `non_snake_case_module` | warn | `nonstandard_style` | early | W0093 | a module name is not snake_case |
| `unused_parens` | warn | `unused` | early | W1090 | parentheses do not change grouping |
| `unused_import` | warn | `unused` | early | W2090 | an import binds no name that is used |
| `unused_binding` | warn | `unused` | late | W2091 | a local binding is never read; a leading `_` exempts it |
| `unused_change` | warn | `unused` | late | W2092 | a `change` binding is never assigned after initialization |
| `dead_code` | warn | `unused` | late | W2093 | a private item is never used and is not an entry point |
| `deprecated_item` | warn | `deprecated` | late | W2094 | an item marked deprecated is used |
| `unused_assignment` | warn | `unused` | sir | W5090 | a stored value is overwritten or never read |
| `unreachable_code` | warn | `unused` | sir | W5091 | a statement has no path from the entry |
| `unknown_lints` | warn | - | pre_expansion | W7090 | a name in a setting is not registered |
| `renamed_and_removed_lints` | warn | - | pre_expansion | W7091 | a setting uses a renamed or removed lint |
| `forbidden_lint` | deny | - | pre_expansion | W7092 | a setting tries to override a forbidden lint |
| `unfulfilled_lint_expectation` | warn | - | post_codegen | W7093 | an `expect` setting saw no occurrence |
| `deprecated_lint` | warn | - | pre_expansion | W7094 | a setting uses a deprecated lint |

Notes:

- `deprecated_item` needs a deprecation attribute, which does not exist yet
  (L1). It cannot fire until the attribute facility is specified.
- The naming lints implement the conventions of
  [`lexical.md`](lexical.md) §Naming conventions, which states that the
  compiler warns on violations. `non_snake_case_module` checks the module
  name; file and directory names are a package-layout concern (W2010 covers
  a module at a non-canonical path).
- A leading `_` on a binding exempts it from `unused_binding` and from
  `non_camel_case_name` [PROPOSED].
- `dead_code` and `unused_binding` split by kind: `dead_code` covers items,
  `unused_binding` covers locals and parameters.
- The unreachable select-arm warnings W3001 and W3002 proposed by
  [`patterns.md`](patterns.md) are lints in this system, owned by that
  document (§11).
- No future-incompatible lint is registered in 0.1; the version is unstable
  and no language change has been pinned to a version yet (§8).

### 10.2 Boundary between lints and errors [DECIDED]

A check that must reject the program is an `E` diagnostic, not a lint, and
cannot be allowed. A lint is an advisory check with a configurable level;
its default may be `warn`, `allow` or `deny`. For example a literal that
does not fit its type is an error ([`lexical.md`](lexical.md)), while an
unreachable select arm is a warning ([`patterns.md`](patterns.md)) and is
therefore a lint.

## 11. Diagnostic names and codes

### 11.1 Rule [PROPOSED]

- The lint's base name is the diagnostic name with `-` replaced by `_`:
  `unused-import` ↔ `unused_import`.
- A tool lint's diagnostic name is `<tool>-<kebab-name>`:
  `analyzer-unused-import` for `analyzer::unused_import`, so that names stay
  unique across namespaces ([`compiler-api.md`](compiler-api.md) §13.1
  requires one name per code).
- The `W` id belongs to the lint, not to the level: a denied lint keeps its
  `W` id and has `severity: "error"`.

### 11.2 Existing W ids

These ids are named by other specification documents. None is registered in
a catalog and none is implemented. Registering them as lints is [PROPOSED]
here; their names convert to lint names by §11.1.

| ID | Diagnostic name | Proposed lint name | Owner |
| --- | --- | --- | --- |
| W2010 | `module-path-mismatch` | `module_path_mismatch` | [`modules.md`](modules.md) |
| W2011 | `orphan-module` | `orphan_module` | [`modules.md`](modules.md) |
| W2012 | `package-shadowed` | `package_shadowed` | [`modules.md`](modules.md) |
| W3001 | `select-arm-unreachable` | `select_arm_unreachable` | [`patterns.md`](patterns.md) |
| W3002 | `or-pattern-alternative-unreachable` | `or_pattern_alternative_unreachable` | [`patterns.md`](patterns.md) |
| W3011 | `contract-method-shadowed` | `contract_method_shadowed` | [`generics.md`](generics.md) |
| W7005 | `cache-entry-discarded` | `cache_entry_discarded` | [`incremental.md`](incremental.md) |
| W7006 | `cache-write-failed` | `cache_write_failed` | [`incremental.md`](incremental.md) |
| W7020 | `lockfile-unused-package` | `lockfile_unused_package` | [`packages.md`](packages.md) |
| W7021 | `manifest-field-deprecated` | `manifest_field_deprecated` | [`packages.md`](packages.md) |

### 11.3 Proposed by this document

| ID | Diagnostic name | Lint name |
| --- | --- | --- |
| W0090 | `non-pascal-case-type` | `non_pascal_case_type` |
| W0091 | `non-camel-case-name` | `non_camel_case_name` |
| W0092 | `non-upper-case-constant` | `non_upper_case_constant` |
| W0093 | `non-snake-case-module` | `non_snake_case_module` |
| W1090 | `unused-parens` | `unused_parens` |
| W2090 | `unused-import` | `unused_import` |
| W2091 | `unused-binding` | `unused_binding` |
| W2092 | `unused-change` | `unused_change` |
| W2093 | `dead-code` | `dead_code` |
| W2094 | `deprecated-item` | `deprecated_item` |
| W5090 | `unused-assignment` | `unused_assignment` |
| W5091 | `unreachable-code` | `unreachable_code` |
| W7090 | `unknown-lints` | `unknown_lints` |
| W7091 | `renamed-and-removed-lints` | `renamed_and_removed_lints` |
| W7092 | `forbidden-lint` | `forbidden_lint` |
| W7093 | `unfulfilled-lint-expectation` | `unfulfilled_lint_expectation` |
| W7094 | `deprecated-lint` | `deprecated_lint` |

- Allocation convention [PROPOSED]: new lint diagnostics use the 90-99
  block of the family they belong to, because other documents allocate from
  the low end. The catalog remains authoritative; a number is final only
  when registered (L9).
- Families follow the subject: lexical for naming, syntax for grouping,
  names for name resolution, IR for SIR analysis, build for the lint
  framework.

### 11.4 Analyzer `L` ids [OPEN]

[`tooling.md`](tooling.md) §Static analysis assigns analyzer rules stable
`L001`-style identifiers. This document assigns `W` ids to lints. Whether a
lint-backed analyzer rule reports the `W` id, keeps an `L` alias, or both is
unresolved (L7).

## 12. What exists today

Facts from [`../STATUS.md`](../STATUS.md), [`compiler-api.md`](compiler-api.md)
§14 and `bootstrap/stage0/README.md`:

- stage0 is the only SABRE implementation that runs. It emits fixed text
  only: `SABRE: parse error` (exit 1), `SABRE: io error` (exit 2), and the
  runtime traps `SABRE: index out of bounds` (exit 3), `SABRE: division by
  zero` (exit 4) and `SABRE: integer overflow` (exit 5). Some EOF paths exit
  1 with no text.
- None of those messages is a lint or a diagnostic in the sense of
  [`diagnostics.md`](diagnostics.md): no id, severity, span, explanation,
  structured detail or lint name.
- stage0 has no option parser. `-A`, `-W`, `-D`, `-F`, `-E` and
  `--cap-lints` are not accepted anywhere.
- No SABRE compiler exists, so no lint runs and no warning is emitted by any
  SABRE implementation in this repository.
- `sabre` and `sabrec` do not exist as executables.
- `sabre-analyze` is an interface in [`tooling.md`](tooling.md) only.
- [`lexical.md`](lexical.md) says the compiler warns on naming violations;
  that is a specification statement with no implementation behind it.
- There is no attribute syntax, no lint registry, no lint metadata, no
  diagnostic catalog and no JSON diagnostics.

## 13. Implemented versus specified

| Interface | Implemented |
| --- | --- |
| stage0 fixed error text | yes, as fixed text (not a diagnostic) |
| lint declaration and registry (§2) | none |
| levels, CLI flags, cap (§3) | none |
| groups and namespaces (§4) | none |
| scopes, attributes, precedence (§5) | none |
| phases and buffering (§6) | none |
| registration and plugins (§7) | none |
| future-incompatible and migration lints (§8) | none |
| lint output, human and JSON (§9) | none |
| built-in lint list (§10) | none |
| `W` lint ids (§11) | none |

Everything in §2-§11 is specified only. Nothing in this document is
implemented.

## 14. Open questions

- **L1. Attribute syntax.** SABRE has no attribute syntax
  ([`mangling.md`](mangling.md) M7; [`ffi.md`](ffi.md) §6.3). The semantics
  of §5.4 are independent of the surface form, but the form (attribute
  list, `lint` declaration, meta-driven) and its grammar are unresolved.
  Lint attributes also need the general attribute facility.
- **L2. Manifest and profile configuration.** Whether `sabre.json` gains
  `lints` or `profiles.<name>.lints`, and whether package-level
  configuration is source-only. [`tooling.md`](tooling.md) defines neither.
- **L3. Expectation matching.** Whether one occurrence fulfills every
  enclosing expectation or only the innermost, and how group expectations
  count members.
- **L4. Dependency settings.** Whether root command-line settings apply to
  dependencies (this document says yes for allow/warn/deny/forbid and no
  for expect) and how `--cap-lints` is scoped per package.
- **L5. Editions and future-incompatible versioning.** SABRE has language
  versions and no editions. Whether future-incompatible lints key on
  version, a future edition model, or both; whether dependency diagnostics
  are reported.
- **L6. External lint registration and plugin ABI.** The transport for tool
  lint declarations, the flag or manifest field that registers a tool
  namespace, and whether a SABRE-native plugin interface is added. The
  answer decides what a third-party linter links against.
- **L7. Analyzer `L` ids.** Whether `L001`-style ids remain as aliases of
  lint names, become the only id of analyzer-only rules, or are retired.
- **L8. Tool lints in `warnings`.** Whether `-D warnings` promotes tool lints
  (this document says it does not) or each tool supplies its own group.
- **L9. `W` id allocation.** Whether the 90-99 per-family convention is
  adopted and how the catalog is kept unique across parallel specification
  documents.
- **L10. Discovery.** No command lists lints. Whether `sabrec lints
  [--json]`, `sabrec explain <lint>` or LSP code actions expose the
  registry.
- **L11. JSON field.** Whether lint diagnostics get a top-level `lint`
  field or carry the lint name in `structured`; this touches
  [`compiler-api.md`](compiler-api.md) A3.
- **L12. CLI and feature gating.** The exact spelling of the lint flags in
  `sabrec` and their forwarding by `sabre`, and the unstable-feature
  mechanism that gates lints. Neither is specified.

## 15. Document integration

This document is not listed in the document table of
[`README.md`](README.md), has no `CHANGELOG.md` entry and has no schema files
on disk. Adding the table row and the changelog note is the integration
change required by the specification rules; it is outside this document's
write scope.
