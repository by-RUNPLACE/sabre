# Packages and the build system

Specification version 0.1.

This document specifies SABRE's package model and the build system that
resolves, locks and builds packages. It expands [`tooling.md`](tooling.md)
(manifest, lockfile, registry, CLI), [`modules.md`](modules.md) (module
identity and discovery), [`mangling.md`](mangling.md) (the package component of
symbols) and [`incremental.md`](incremental.md) (keys, cache, determinism).

Implementation state: not implemented. `STATUS.md` records the package
manager / build system and the CLI as NOT STARTED, and no manifest, lockfile,
registry or build driver exists in the repository (§13). This document is a
design contract; it does not describe existing behavior.

## 0. Markers

Every normative point carries one marker:

- **[DECIDED]** - normative. An implementation MUST follow it. It means
  decided by a normative document, not implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not normative,
  may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The P-numbers refer to §14. An implementation MUST
  NOT assume an answer.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposal, not the language today.

A statement marked [DECIDED] with an owner document in brackets is that
document's decision, cited here, not a new one. `tooling.md` states the
manifest, lockfile and registry surface without marker notation; this document
treats those statements as decided and marks every addition of its own.

## 1. Scope and terms

### 1.1 Scope

This document covers:

- package identity and the package-level fields of the manifest;
- unit discovery at package level (the module layout itself is
  [`modules.md`](modules.md) §2.4);
- the lockfile resolution algorithm and source pinning;
- the registry model behind the HTTP interface of `tooling.md`;
- workspaces and multi-package builds;
- the build graph, artifact naming, cache layout and incremental reuse;
- the driver's package commands, without restating `tooling.md`;
- library metadata artifacts;
- determinism requirements specific to packages;
- package and build diagnostics.

It does not define the CLI surface (`tooling.md`), the module system
(`modules.md`), the symbol scheme (`mangling.md`), the cache file formats
(`incremental.md`) or the object and executable formats (`abi.md`).

### 1.2 Terms

| Term | Meaning |
| --- | --- |
| package | A directory described by `sabre.json`. SABRE has no "crate" ([`mangling.md`](mangling.md) §1). |
| package id | `(name, version)`; the identity used by `PackageId` ([`modules.md`](modules.md) §8) and DefPath ([`incremental.md`](incremental.md) §3.2). |
| manifest | `sabre.json` at the package root. |
| lockfile | `sabre.lock.json`, generated and committed. |
| workspace | A manifest that lists member packages under `workspace`. |
| member | A package listed by a workspace manifest. |
| registry | The HTTP package index and archive service. |
| source | Where a package comes from: the registry or a filesystem path. |
| build target | What a package produces for one invocation: kind `bin` or `lib`, with a name ([`compiler-api.md`](compiler-api.md) §8.2). |
| build unit | One package compiled for one target triple and profile; the `codegen_unit` scope of [`incremental.md`](incremental.md). |
| build graph | The package dependency graph plus one build unit per package. |
| build root | The directory that contains the manifest or workspace the invocation selected. |
| work product | A file the build emits: object, library, executable or requested dump ([`incremental.md`](incremental.md) §1.3). |
| integrity hash | `sha256-<64 lowercase hex digits>` over package archive bytes ([`tooling.md`](tooling.md), [`compiler-api.md`](compiler-api.md) §3.3). |
| rlib | Not a SABRE concept. See §10. |

The language's `unit` declaration (`unit main() { ... }`, module headers) is
distinct from the build unit and the build target. This document spells the
build concepts out where the meaning could be confused.

## 2. Package identity

### 2.1 Name and version

[DECIDED] A package is identified by its manifest `name` and `version`
([`tooling.md`](tooling.md), Package manifest). [`modules.md`](modules.md) §8
uses `PackageId = { name, version }`, and [`incremental.md`](incremental.md)
§3.2 puts `package@version` in `DefPath`.

- `name` is kebab-case and unique in the registry.
- `version` is `MAJOR.MINOR.PATCH[-pre][+build]` (semantic versioning).
- Two packages with the same name and different versions are different
  package ids. Same name and same version is the same package.

[PROPOSED] The name MUST be kebab-case and its extern-prelude alias
(`-` replaced by `_`, [`modules.md`](modules.md) §6.5) MUST be a valid,
non-reserved SABRE identifier. `modules.md` states the alias is valid "by
construction"; a name such as `repeat` (a keyword) or `2d-graphics` (starts
with a digit) would show that the construction needs this restriction.

[PROPOSED] Build metadata (`+build`) is ignored for version precedence but is
part of the identity string, because `DefPath` uses the full manifest version.
Whether a published package may carry build metadata is [OPEN] P5.

[DECIDED, manifest and lockfile] JSON documents use the manifest name,
kebab-case; the underscore alias exists only in source paths and the extern
prelude. [PROPOSED] Registry index and metadata documents use the same
spelling.

### 2.2 Authors, license and edition

- Authors: schema 1 has no `authors` field. Unknown fields are an error, so an
  author list cannot be written today. [OPEN] P1.
- License: schema 1 has `license` as a string; the example value is
  `BRPL-1.0` ([`tooling.md`](tooling.md)). Whether the value is validated as an
  SPDX expression is [OPEN] P1.
- Edition: SABRE has no edition concept. The language version is `0.1`
  ([`README.md`](README.md)), the manifest schema is `1`, and they version
  independently. Whether an `edition` field (or an equivalent mechanism for
  language-version selection per package) is introduced is [OPEN] P2.

### 2.3 Target set

[DECIDED, schema 1] The manifest has no target list. A target is selected per
invocation with `--target <triple>` ([`tooling.md`](tooling.md)).

[PROPOSED] The default target is the host target of the compiler, the triple
printed by `sabrec --version` (`x86_64-windows` on this repository's machine).
The triple form is `<arch>-<os>[-<environment>]`; the defined names are in
[`../targets/README.md`](../targets/README.md) (`x86_64-windows`,
`x86_64-linux`, `aarch64-windows`, `aarch64-linux`, `aarch64-macos`, `wasm32`,
`x86_64-none`).

[OPEN] P3: whether a manifest (or workspace) may declare a target set.
[`tooling.md`](tooling.md) shows `targets` in `sabre.context.json`, but no
document defines where that list comes from. A declaration would not restrict
what the compiler can be asked to build unless a rule says so.

### 2.4 Identity in artifacts

The package appears in three artifact identities, with three spellings:

| Artifact | Identity | Status |
| --- | --- | --- |
| module identity | `(package name, module path)` | [DECIDED], [`modules.md`](modules.md) §1 |
| `DefPath` | `package_name@version/module::namespace:name` | [PROPOSED], [`incremental.md`](incremental.md) §3.2 |
| linker symbol | `sbr$<package>$<module>$<name>[ $<hash>]` | [DECIDED] form, [`mangling.md`](mangling.md) §3.1 |

[mangling.md](mangling.md) M2 records that the symbol carries no version, so
two versions of one package produce the same symbol. That is [OPEN] there and
is not resolved here.

## 3. The manifest

### 3.1 Location and discovery

[DECIDED] The manifest is `sabre.json` at the package root
([`tooling.md`](tooling.md)).

[PROPOSED] The driver searches the current directory and then its ancestors
for `sabre.json`, stopping at the first found, unless `--manifest-path <file>`
is given. A directory above the build root is never searched. The package root
is the directory containing the selected manifest. The manifest path spelling
does not enter any build key ([`incremental.md`](incremental.md) §3.7).

### 3.2 Schema-1 fields

[DECIDED] The manifest is JSON with `"schema": 1`
([`tooling.md`](tooling.md); [`README.md`](README.md) fixes the manifest schema
at 1). [`compiler-api.md`](compiler-api.md) §12.1 names
`manifest.schema.json` with `urn:sabre:schema:manifest:1`.

The fields shown by `tooling.md`:

| Field | Type | Meaning |
| --- | --- | --- |
| `schema` | integer | manifest schema major; `1` |
| `name` | string | package name, kebab-case |
| `version` | string | semantic version |
| `description` | string | one-line description |
| `license` | string | license identifier |
| `entry` | string | file containing the root module |
| `paths` | object | `source`, `tests`, `docs` directories |
| `dependencies` | object | name to requirement |
| `devDependencies` | object | name to requirement |
| `profiles` | object | profile name to profile settings |
| `workspace` | array of strings | member package paths |

[PROPOSED] Required: `schema`, `name`, `version`, `entry`. Optional:
`description`, `license`, `paths`, `dependencies`, `devDependencies`,
`profiles`, `workspace`. Defaults: `paths.source` is `src` ([DECIDED,
`modules.md`](modules.md) §2.4), `paths.tests` is `tests`, `paths.docs` is
`docs`, `dependencies` and `devDependencies` are empty, `profiles` defaults to
`debug` and `release` as in §3.7. The requiredness of fields is [PROPOSED]:
`tooling.md` shows an example, not a required/optional table. [OPEN] P1.

[PROPOSED] `entry` is relative to the package root, uses `/`, ends in
`.sabre`, and names a file inside or outside the source root. A missing,
non-`.sabre` or unnameable entry is E7001 `entry-module-invalid`
([`modules.md`](modules.md) §9).

### 3.3 Unknown fields and duplicates

[DECIDED] Unknown fields are an error in schema 1 ([`tooling.md`](tooling.md)).
A manifest with an unknown field is rejected, not ignored.

[PROPOSED] Duplicate JSON object keys are an error, matching the canonical
serialization rule for machine output
([`compiler-api.md`](compiler-api.md) §3.3). Both cases are E7008
`manifest-invalid`.

[PROPOSED] Adding `authors`, `edition`, `targets`, `features`,
`nativeLibraries` or any other field requires a manifest schema major change,
because schema 1 rejects unknown fields. A driver MUST NOT accept them under
schema 1.

### 3.4 Units and targets

[DECIDED, schema 1] The manifest describes one root module (`entry`) and
therefore one build target per package. There is no array of targets and no
per-target manifest object.

[PROPOSED, [`compiler-api.md`](compiler-api.md) §8.2] A target has a `name`
and a `kind`; `kind` is `bin` or `lib`.

[DECIDED, [`modules.md`](modules.md) §6.4] A package built as an executable
MUST have exactly one executable `unit main` in its root module; E2018 if
missing, E2019 if duplicated. A `unit main` in a submodule is an ordinary
callable unit.

[PROPOSED] The build kind is chosen by the invocation, not stored in the
manifest: `sabre run` and an executable build require `bin`; a library build
uses `lib` and does not require `unit main`. `sabre new --library`
([`tooling.md`](tooling.md)) creates a package without an executable entry.
The `bin` target produces object files and one executable; the `lib` target
produces object files and one library metadata artifact (§10).

[OPEN] P4: the target name is not specified anywhere. The message-stream
example uses `"name": "main"` ([`compiler-api.md`](compiler-api.md) §8.2); it
could be the package name or the root module's short name. Multiple targets
for one package (a library and an executable, several executables) are not
expressible in schema 1; whether to add them is [OPEN] P4.

### 3.5 Dependencies

[DECIDED] `dependencies` maps a package name to a requirement
([`tooling.md`](tooling.md)). A requirement is a string range (`^1.2.3`,
`~1.2.3`, `>=1.2.3 <2.0.0`, `1.2.3`) or a local path object
(`{ "path": "../other" }`).

[PROPOSED] Range semantics, since `tooling.md` gives the spellings but not
their meaning:

- `1.2.3` is exactly `1.2.3`.
- `^1.2.3` is `>=1.2.3 <2.0.0`; for zero majors, `^0.2.3` is
  `>=0.2.3 <0.3.0` and `^0.0.3` is `>=0.0.3 <0.0.4`.
- `~1.2.3` is `>=1.2.3 <1.3.0`.
- Several comparators separated by spaces are combined with AND. There is no
  OR operator in schema 1.
- A prerelease version matches only a requirement that itself names a
  prerelease with the same `MAJOR.MINOR.PATCH`.
- Build metadata is ignored for matching.

These rules are [PROPOSED] and are [OPEN] P5.

[DECIDED, [`modules.md`](modules.md) §6.3] Package dependencies MUST form a
DAG. A direct or transitive dependency on the package itself is an error.

[PROPOSED] A dependency on a workspace member is written like any other
dependency, by version or by path; resolution prefers the member when its
version satisfies the requirement (see §7.5, [OPEN] P6). Optional dependencies
do not exist in schema 1 ([OPEN] P9). There is no git source in schema 1;
only registry and path are expressible.

[PROPOSED] Path dependencies resolve relative to the directory of the
manifest that declares them. The path MUST contain a `sabre.json` and SHOULD
stay inside the workspace root; a path that escapes it is [OPEN] P6
(E7019 when rejected).

### 3.6 Dev-dependencies

[DECIDED] `devDependencies` exists in schema 1 with the same value forms as
`dependencies` ([`tooling.md`](tooling.md)).

[PROPOSED] Dev-dependencies are available to test, check, doc and example
builds and not to the library build of a package. They are not propagated to
dependents: a package that depends on `A` does not see `A`'s dev-dependencies.
They are resolved and locked like normal dependencies, so `sabre test` does
not need the network when the lockfile is complete. This mirrors the
`dev` edge rule of §8.1.

### 3.7 Profiles

[DECIDED] `profiles` maps a name to settings with `optimize`, `debugInfo` and
`overflow` ([`tooling.md`](tooling.md)):

```json
"profiles": {
  "debug":   { "optimize": "none", "debugInfo": true,  "overflow": "trap" },
  "release": { "optimize": "full", "debugInfo": false, "overflow": "trap" }
}
```

[DECIDED] Profile values that affect output are part of the environment key
([`incremental.md`](incremental.md) §3.6). [`types.md`](types.md) records that
a profile may select wrapping overflow (`overflow = "wrap"`).

[PROPOSED] `sabre build` uses `debug` and `--release` uses `release`
([`tooling.md`](tooling.md) defines the flag). Unknown profile names in the
manifest are E7008. `optimize` values accepted beyond the example's `none`
and `full`, and a `--profile` flag, are [OPEN] P7.

### 3.8 Native libraries

[DECIDED, schema 1] There is no manifest field for native libraries. Foreign
functions are declared in source `foreign` blocks ([`ffi.md`](ffi.md)), and
import libraries are linker inputs.

[OPEN] P8: whether a field such as `nativeLibraries` is added, whether it
names libraries or files, and how it interacts with the target (a Windows
import library is not an ELF `.so`). Nothing is specified today.

### 3.9 Build options

[DECIDED] The build options that exist are the profile settings of §3.7 and
the global/CLI options of [`tooling.md`](tooling.md): `--release`,
`--target <triple>`, `--jobs <n>`, `--offline`, `--manifest-path <file>`,
`--json`, `--verbose`, `--color`. `--jobs`, output formatting, `--offline` and
path spelling do not affect output ([`incremental.md`](incremental.md) §3.7).

[PROPOSED] Output directory, linker flags, compiler flags and feature lists
are not accepted in the manifest in schema 1. Whether any of them become
manifest fields is [OPEN] P9.

### 3.10 Features

[DECIDED] Schema 1 has no feature mechanism: no `features` table, no default
features, no optional dependencies. [`runtime.md`](runtime.md) §7.5 states
there is no `no_std` attribute or package feature.

`features` appears only as a resolved setting in the build record
([`compiler-api.md`](compiler-api.md) §9.2) and as an environment-key input
("enabled optional compiler features", [`incremental.md`](incremental.md)
§3.6). No document defines where they are declared. [OPEN] P9: whether the
manifest gains features and how they select code.

## 4. Package layout and unit discovery

### 4.1 Source root and module files

[DECIDED, [`modules.md`](modules.md) §2.4] The source root is the manifest
`paths.source` directory, default `src`, relative to the package root. For
module path `a.b.c` the canonical locations are, in order:

1. `<source root>/a/b/c.sabre`
2. `<source root>/a/b/c/mod.sabre`

The mapping is a layout rule, not identity: the build scans the source root,
reads each file's module header, and indexes by declared path. Consequences,
all decided by `modules.md`:

- a non-canonical location is W2010 `module-path-mismatch`;
- two files declaring one path, or both forms of one path, are E2012
  `duplicate-module`;
- a file with no header takes its path-derived name;
- files outside the source root are not scanned, except the entry;
- the root module is the file named by `entry` and may live outside the
  source root, but then it MUST declare a header (E7001 otherwise).

### 4.2 Package-level discovery

[DECIDED, [`modules.md`](modules.md) §1 and §6.5] Module identity is
`(package, module path)`, so every package is scanned separately and two
packages may own modules with the same path. A dependency is reachable in
source through its extern-prelude alias: the manifest name with `-` replaced
by `_`. A single-segment `use alias;` denotes that package's root module.

[PROPOSED] The build computes the module index of a package before resolving
its `use` paths, and computes the index of every package in the build graph,
not only direct dependencies, because a re-export can reach a transitive
package.

### 4.3 Tests and documentation

[DECIDED] `paths.tests` and `paths.docs` exist in schema 1 with example values
`tests` and `docs` ([`tooling.md`](tooling.md)); no document gives their
semantics.

[PROPOSED] `paths.docs` is the output directory of `sabre doc`; it is not
compiled. `paths.tests` is scanned for test modules, which are compiled in the
test configuration with dev-dependencies available. The test cases are the
`check "name" { ... }` blocks discovered by `sabre-test`
([`tooling.md`](tooling.md), Test runner).

[OPEN] P16: whether test files are ordinary modules with headers, how they are
named, and whether `sabre test` compiles every `.sabre` file under
`paths.tests` or only files reachable from a test root. Nothing is decided.

### 4.4 New-package layout

[PROPOSED] `sabre new <name>` creates:

```
<name>/
  sabre.json
  src/main.sabre     # executable; src/lib.sabre with --library
  tests/
```

The template's exact contents are not specified; only the command exists in
[`tooling.md`](tooling.md).

## 5. Lockfile

### 5.1 File and policy

[DECIDED] `sabre.lock.json` is generated and committed
([`tooling.md`](tooling.md)). A lockfile never resolves to a different
version silently: `sabre update` changes it explicitly. Integrity hashes are
verified on every build.

[PROPOSED] The root package itself is not an entry: its identity comes from
its manifest. The lockfile records the resolved dependency closure, including
dev-dependencies (so tests are offline-reproducible).

### 5.2 Schema

[DECIDED] The top level is `{ "schema": 1, "packages": [ ... ] }`; each entry
carries `name`, `version`, `source`, `integrity` and `dependencies`
([`tooling.md`](tooling.md)). [PROPOSED] Every one of those fields is
required.

```json
{
  "schema": 1,
  "packages": [
    {
      "name": "sabre-text",
      "version": "0.1.2",
      "source": "registry",
      "integrity": "sha256-<hex>",
      "dependencies": []
    }
  ]
}
```

[PROPOSED] `source` is `"registry"` or `"path:<relative path>"`. `dependencies`
lists the resolved direct dependencies as `"<name>@<version>"` strings, sorted.
The element type of `dependencies` is not stated by `tooling.md` ([OPEN] P5).

[PROPOSED] Additional per-entry fields may be added only under a schema major
change, subject to the compatibility rules of
[`compiler-api.md`](compiler-api.md) §2.3.

### 5.3 Resolution algorithm

[DECIDED] Resolution is a deterministic topological order
([`tooling.md`](tooling.md)).

[PROPOSED] The algorithm, given the workspace manifests, an optional existing
lockfile and the registry index (or its cache):

1. Collect requirements per package name from `dependencies` and
   `devDependencies` of every member in scope, and transitively from resolved
   packages.
2. If an existing lockfile pins a version that satisfies every requirement on
   that name, keep it. Resolution does not upgrade silently.
3. Otherwise select the highest non-yanked version that satisfies every
   requirement, using the range rules of §3.5.
4. Repeat until no new package is reachable.
5. Reject a cycle (E7012), a missing package or version (E7010, E7016) and an
   unsatisfiable requirement set (E7011).
6. Emit packages in topological order, dependencies before dependents; ties
   are ordered by name and then by semantic version. Each entry's
   `dependencies` array is sorted.

[DECIDED] `sabre update [package]` rewrites the lockfile; `sabre add` and
`sabre remove` also change the manifest and the lockfile
([`tooling.md`](tooling.md)).

[PROPOSED] `sabre install` materializes exactly the lockfile without
re-resolving; `sabre update` without an argument re-resolves everything to the
newest allowed versions. `--offline` restricts all of the above to cached
index and archive data and fails with E7015 when data is missing
([`tooling.md`](tooling.md): clear error, never a silent fallback).

[OPEN] P5: whether one package name may appear at several versions in one
graph (the symbol scheme and `DefPath` can represent it, the lockfile example
shows one entry), and whether selection prefers highest or minimal versions.
Until decided, a resolver MUST NOT silently discard a requirement.

### 5.4 Source pinning

[PROPOSED] A lockfile entry's `source` is part of its identity. Changing a
dependency from registry to path, or the reverse, makes the lockfile entry
stale (E7013) and requires `sabre update`. A build never switches source
silently.

[PROPOSED] Path dependencies are pinned by path. Whether their content is
hashed in the lockfile is [OPEN] P6: hashing makes local edits fail the
integrity check, not hashing means a path dependency is rebuilt from whatever
is on disk. In both cases a path dependency is rebuilt from source when its
content changes.

There is no git source in schema 1 ([`tooling.md`](tooling.md) lists registry
ranges and path objects only).

### 5.5 Integrity

[PROPOSED] `integrity` is `sha256-` followed by 64 lowercase hex digits, the
SHA-256 of the package archive bytes exactly as the registry stores them. The
same form is used by `compiler-api.md` §3.3 for hash strings.

[DECIDED] Hashes are verified on every build and before metadata is read
([`tooling.md`](tooling.md); [`modules.md`](modules.md) §7). A mismatch is an
error, never a warning, and the build stops. The proposed identifier is E7014
`integrity-mismatch`.

[PROPOSED] The lockfile is an ordinary project file and is not signed. A
tampered lockfile that names a different valid package and hash is not
detected by integrity checking; reviewing the committed lockfile is the
control. A hash that does not match the archive or index is E7014.

### 5.6 Reproducibility

[PROPOSED] The lockfile is serialized canonically: UTF-8 without BOM, LF line
endings, two-space indentation, fixed field order, arrays in the order of §5.3,
no timestamps or host data. The rules of [`compiler-api.md`](compiler-api.md)
§3.3 apply by analogy. For one manifest set and one registry index state,
`sabre update` MUST produce byte-identical output.

[DECIDED] The lockfile is committed, so CI and developers build the same
versions ([`tooling.md`](tooling.md)).

## 6. Registry model

### 6.1 Interface

[DECIDED] The registry is an HTTP service ([`tooling.md`](tooling.md)):

```
GET /index/<name>              -> version list with checksums
GET /packages/<name>/<ver>.tar  -> package archive
PUT /packages/<name>/<ver>      -> publish (authenticated)
DELETE /packages/<name>/<ver>   -> yank (authenticated)
```

No registry service exists in this repository (§13).

### 6.2 Index

[PROPOSED] `GET /index/<name>` returns JSON:

```json
{
  "schema": 1,
  "name": "sabre-text",
  "versions": [
    { "version": "0.1.2", "integrity": "sha256-...", "yanked": false }
  ]
}
```

[OPEN] P10: the exact schema, and whether dependency requirements are carried
in the index. [`tooling.md`](tooling.md) says only "version list with
checksums"; a resolver that needs a dependency list would otherwise download
every candidate archive to read its manifest.

[PROPOSED] The archive's `sabre.json` is authoritative. An index entry whose
name, version or checksum disagrees with the archive is rejected
(E7009 `manifest-identity-mismatch` or E7014).

### 6.3 Archives

[DECIDED] A package archive is a tar file containing `sabre.json`, an
optional `sabre.lock.json`, the sources and an `integrity` file
([`tooling.md`](tooling.md)). Published packages are content-addressed by
SHA-256 and may carry a detached signature; the client rejects a package whose
hash or signature does not match the index.

[PROPOSED] Archive layout: entries sorted by path bytes; regular files and
directories only (no symlinks, hard links or device entries); paths are UTF-8,
relative, with `/` separators and no `.`/`..` segments; mtime 0; uid/gid 0;
empty user and group names; fixed modes (0644 files, 0755 directories). The
`integrity` file lists one `sha256-<hex>  <path>` line per file, sorted by
path. The archive's SHA-256 is the value pinned in the lockfile. Extraction
verifies every file hash and rejects path traversal.

These rules make a published archive a reproducible build product. They are
[PROPOSED]; `tooling.md` decides only the contents and the hashing.

### 6.4 Publishing

[DECIDED] Publishing is `PUT /packages/<name>/<ver>`, authenticated
([`tooling.md`](tooling.md)); the driver command is `sabre publish`.

[PROPOSED] The manifest name and version MUST equal the URL components
(E7009). A version is immutable: republishing is rejected, and a mistake is
corrected with a new version or a yank (E7018 `publish-rejected`). The client
builds the deterministic archive of §6.3 from the package directory.

[OPEN] P11: whether publishing requires a clean build, passing tests, a fresh
lockfile or a detached signature. Namespace ownership (who may publish a
name, and whether names are first-come) is [OPEN] P11.

### 6.5 Yanking

[DECIDED] Yanking is `DELETE /packages/<name>/<ver>`, authenticated
([`tooling.md`](tooling.md)).

[PROPOSED] A yank hides a version from new resolution but does not delete the
archive: existing lockfiles that pin it keep building. A resolver that has no non-yanked
candidate reports E7016 `package-yanked` and names the yanked versions.

[OPEN] P12: whether a yanked version stays downloadable, whether it may be
re-locked by `sabre update`, and whether yanking is reversible. `tooling.md`
says only "yank".

### 6.6 Authentication

[DECIDED] Publish and yank are authenticated; reads are not
([`tooling.md`](tooling.md)).

[OPEN] P11: the scheme. [PROPOSED outline] A bearer token sent over TLS,
scoped to publish/yank for a registry or namespace, read from a user
configuration file or an environment variable, never stored in `sabre.json`,
`sabre.lock.json` or build output. Detached signatures, if used, are verified
against keys distributed out of band. No token format, no storage path and no
trust model is specified.

### 6.7 Offline and mirrors

[DECIDED] Every network command has an offline behavior with a clear error,
never a silent fallback ([`tooling.md`](tooling.md)).

[OPEN] P10: source replacement, mirrors and vendoring are not specified.

## 7. Workspaces and multi-package builds

### 7.1 Workspace manifest

[DECIDED] A manifest lists member paths under
`"workspace": ["packages/a", ...]` ([`tooling.md`](tooling.md)).

[PROPOSED] A workspace root manifest is an ordinary schema-1 manifest; it MAY
also be a package (with its own `entry`). `workspace` lists directories
relative to the root manifest, each containing a `sabre.json`.

### 7.2 Members

[PROPOSED]

- every member path MUST be inside the workspace root;
- member paths MUST be unique and MUST NOT nest another workspace;
- a member that does not exist or has no manifest is E7017
  `workspace-invalid`;
- a member may depend on another member by path or by a version requirement
  the member satisfies.

[OPEN] P13: whether a member may be built alone with its own lockfile, and
whether a member path may appear in two workspaces.

### 7.3 Shared lockfile

[PROPOSED] One `sabre.lock.json` at the workspace root covers all members, so
one resolution and one set of integrity hashes govern the whole build. A
member directory does not have its own lockfile while it is built from the
workspace. If it is built alone, §7.2's open question applies.

### 7.4 Selection and target

[PROPOSED] `sabre build` at the workspace root builds every member in
dependency order; `--manifest-path packages/a/sabre.json` builds one. There is
no `-p`/`--package` flag in [`tooling.md`](tooling.md). `--target` and
`--release` apply to every selected member.

[OPEN] P13: whether building all members is the default (a workspace may
contain a library that only makes sense as a dependency), and how `sabre run`
or `sabre test` select one.

### 7.5 Member dependencies

[PROPOSED] When a requirement names a workspace member and the member's
version satisfies it, resolution uses the member (path source) instead of a
registry package of the same name. A member version that does not satisfy the
requirement is a normal registry lookup, or an error if none exists. Whether
this substitution is allowed at all is [OPEN] P6; it changes the meaning of a
version requirement.

### 7.6 Publishing

[OPEN] P13: `sabre publish` at a workspace root has no specified meaning
(publish every member, one member, or fail). Publishing a member MUST NOT
publish a path dependency that is not itself published.

## 8. Build graph

### 8.1 Nodes and edges

[PROPOSED] A node is one package id in the resolved graph. A dependency edge
goes from a package to each package its manifest requires, as resolved by the
lockfile. Dev-dependency edges are added only for test, check, doc and
example builds. Edges are deduplicated; a node is built once per
`(package id, target triple, profile)`.

[DECIDED] The graph is a DAG ([`modules.md`](modules.md) §6.3). A cycle is
E7012.

### 8.2 Topological order and parallelism

[DECIDED] Resolution is a deterministic topological order
([`tooling.md`](tooling.md)). The build consumes packages in that order.

[PROPOSED] Independent nodes build in parallel; `--jobs <n>` bounds the
number of concurrently running compilation processes. Parallelism, scheduling
and `--jobs` do not change any output
([`incremental.md`](incremental.md) §3.7 and §8.1). Diagnostics are buffered
and emitted in canonical order, never in completion order
([`compiler-api.md`](compiler-api.md) §8.4).

### 8.3 Build units

[PROPOSED] One build unit is one package id, one target triple and one
profile. Its key is the unit key of [`incremental.md`](incremental.md) §3.6:
package identity plus the resolved dependency list with versions and
integrity hashes, under an environment key that covers compiler, language,
target, profile and standard library. A unit produces object files, optionally
an executable, and optionally a library metadata artifact.

### 8.4 Artifact naming and output directory

[PROPOSED]

```
<build-root>/<triple>/<profile>/<package-name>/
    <target>.o
    <target>.exe          # PE target
    <target>              # ELF executable, no suffix
    <target>.meta.json    # library metadata; container OPEN (§10)
```

`<build-root>` is the workspace root for a workspace build and the package
root otherwise. The artifact records in the message stream report the paths
that were written ([`compiler-api.md`](compiler-api.md) §8.3). If several
versions of one package may coexist ([OPEN] P5), `<package-name>` becomes
`<package-name>-<version>`.

[OPEN] P14: the build directory name. `.gitignore` reserves `/target/` and
`*.o`; [`compiler-api.md`](compiler-api.md) §8.2's example uses `build/`.
No document decides. The extension of an ELF executable and the metadata file
name are likewise proposed, not decided.

[DECIDED] Artifact bytes are deterministic
([`incremental.md`](incremental.md) §8; [`compiler-api.md`](compiler-api.md)
§11).

### 8.5 Cache layout

[PROPOSED, [`incremental.md`](incremental.md) §5.1] The incremental
cache is `.sabre-cache/` at the package root, overridden by `--cache-dir`:

```
.sabre-cache/
  lock
  v1/
    env-<env-hash>/
      graph-<unit-hash>.dg
      query/<kind>/<key-hash>/<fingerprint>.qres
      work/<work-hash>/
        meta.json
        <artifact>
```

`.sabre-cache/` is already ignored in `.gitignore`, but nothing writes it
today.

[PROPOSED] Downloaded package archives are cached content-addressed:

```
<cache-root>/pkg/archive/<hex>.tar
<cache-root>/pkg/src/<hex>/...
```

Every read verifies the archive hash and the extracted file hashes; a corrupt
entry is discarded and refetched (W7005 class). The cache root is
`.sabre-cache/` or a user-level cache; [OPEN] P15, because `incremental.md` I7
asks whether the cache is per-package, shared or remote. The cache location is
not part of any build key.

### 8.6 Fingerprinting

[DECIDED, [`incremental.md`](incremental.md) §3.6] The environment key covers
the cache format version, compiler name and version, language version, target
triple, profile values that affect output, enabled semantic features and the
standard library identity. The unit key additionally covers the manifest
package identity and the resolved dependency list with versions and integrity
hashes.

[PROPOSED] The package layer adds no other key inputs. In particular the
lockfile enters the key through the resolved list, not through its file bytes:
a formatting-only lockfile change does not invalidate, while any version or
hash change does. Manifest path spelling, workspace member order, download
order and cache location do not enter the key
([`incremental.md`](incremental.md) §3.7).

### 8.7 Incremental reuse

[DECIDED, [`incremental.md`](incremental.md) §4.2, §5.4, §5.5] A node is
reused only when its persisted entry validates: every recorded dependency
validates and has the recorded fingerprint, and the work-product sidecar
matches the content hash. A manifest or lockfile change changes the unit key;
source edits invalidate per query key through file content hashes. The cache is
never authoritative: deleting it MUST NOT change any output, only build time.

[PROPOSED] A dependency's metadata artifact is a query result like any other,
so a dependent is rebuilt when an exposed signature of a dependency changes,
not when only a private body changes (the projection rules of
[`incremental.md`](incremental.md) §4.4).

### 8.8 Failure handling

[PROPOSED] A failed package unit fails the build (exit 1) and its dependents
are not started. Diagnostics from every started unit are still reported.
Independent units MAY finish. Exit code 2 is reserved for internal errors
(§9.3).

## 9. Driver commands

### 9.1 Command set

[DECIDED] [`tooling.md`](tooling.md) defines the commands and their flags.
This document does not restate them.

| Command | Owning document | Package-specific behavior |
| --- | --- | --- |
| `sabre new <name> [--library]` | tooling.md | creates a package (§4.4) |
| `sabre build [--release] [--target] [--jobs]` | tooling.md | resolves, locks, builds the graph |
| `sabre run [--] [args]` | tooling.md | builds an executable target and runs it |
| `sabre test [filter]` | tooling.md | builds test configuration with dev-dependencies |
| `sabre check` | tooling.md | no code generation |
| `sabre clean` | tooling.md | removes build outputs; `.sabre-cache/` removal is [PROPOSED] ([`incremental.md`](incremental.md) §5.1) |
| `sabre add <package>[@<version>]` | tooling.md | edits manifest, re-locks |
| `sabre remove <package>` | tooling.md | edits manifest, re-locks |
| `sabre update [package]` | tooling.md | re-resolves, rewrites lockfile |
| `sabre install` | tooling.md | meaning [OPEN] P17 |
| `sabre publish` | tooling.md | uploads to the registry (§6.4) |
| `sabre doc [--json]` | tooling.md | writes `api.json` and human pages |
| `sabre fmt [--check]` | tooling.md | formatter |
| `sabre audit` | tooling.md | purpose not specified; [OPEN] P17 |
| `sabre tree` | tooling.md | prints the build graph; output schema [OPEN] P17 |
| `sabre context` | tooling.md | writes `sabre.context.json` |

There is no `sabre lint` subcommand in `tooling.md`; the static analyzer is
`sabre-analyze`. There is no `sabre pkg` subcommand either; package operations
are `new`, `add`, `remove`, `update`, `install` and `publish`. The purpose of
`sabre audit` is not specified ([OPEN] P17).

### 9.2 Global options

[DECIDED] `--manifest-path <file>`, `--offline`, `--json`, `--verbose`,
`--color <auto|always|never>`, `--help`, `--version`
([`tooling.md`](tooling.md)). Every command supports `--json` with a stable
schema except `run` ([`tooling.md`](tooling.md)).

### 9.3 Exit codes

[DECIDED] `0` success, `1` user error or failing tests, `2` internal error
([`tooling.md`](tooling.md) via `tools/AGENTS.md`;
[`compiler-api.md`](compiler-api.md) §3.1). `sabre fmt --check` exits 1 when
any file would change, and the test runner uses 0/1/2
([`tooling.md`](tooling.md)).

[PROPOSED] A manifest, lockfile, resolution or integrity error is a user
error (1). `sabre run` exits with the program's exit code after a successful
build, and 1 when the build fails ([OPEN] P17: propagation is not specified).

### 9.4 Machine output

[DECIDED] Machine output goes to stdout and is deterministic; human text and
progress go to stderr when a machine format is selected
([`compiler-api.md`](compiler-api.md) §3.1). A partial document is never valid
output.

[PROPOSED] `sabre build --message-format=json` emits the NDJSON stream of
[`compiler-api.md`](compiler-api.md) §8 (`build-started`, `compiler-message`,
`compiler-artifact`, `build-finished`).

## 10. Library artifacts and metadata

### 10.1 Packages, not crates

[DECIDED] SABRE has packages, not crates ([`mangling.md`](mangling.md) §1).

### 10.2 No rlib

No compiled-library container format is defined
([`modules.md`](modules.md) §7 and §11 question 6; [`mangling.md`](mangling.md)
M9). `.rmeta` is not specified anywhere. [`compiler-api.md`](compiler-api.md)
§8.3 lists `library` as an artifact kind, but its bytes have no format
([OPEN] P18).

### 10.3 Metadata content

[PROPOSED, [`modules.md`](modules.md) §7] Any library metadata artifact MUST
record, under a versioned format version:

- producer identity: compiler name and version, language version, target
  triple and metadata format version;
- package identity: manifest name, version, source hash and the resolved
  dependency list with versions and integrity hashes;
- a module table: module path, package id, root flag, header visibility,
  source path and content hash per module;
- item records: name, namespace, kind, canonical signature, generic parameter
  count, contract conformances, defining module, visibility, documentation
  reference and span;
- an export map of exposed names and exposed module aliases, direct edges
  only;
- an import table per module;
- private items if included, marked private and never exported.

Entries are sorted by module path and name; no timestamps, absolute paths or
hash-map order. The artifact hash covers every recorded field.

[DECIDED, [`modules.md`](modules.md) §7] A dependent package may import the
root module by package alias and any exposed non-root module; importing a
private module is E2011. An unknown or incompatible metadata version is not
guessed at: the build recompiles the package from source. Integrity hashes are
verified before metadata is read.

### 10.4 Symbol graph

[PROPOSED, [`compiler-api.md`](compiler-api.md) §7] `sabrec symbols --json`
emits a JSON symbol graph and export map. Whether that JSON is a projection of
the binary metadata or the artifact itself is [OPEN] P18
([`compiler-api.md`](compiler-api.md) A7; [`incremental.md`](incremental.md)
I14).

## 11. Determinism and reproducible builds

### 11.1 Requirement

[DECIDED] For the same inputs, every query value, diagnostic and work-product
byte is identical regardless of cache hit or miss, parallelism, machine,
working directory, mtimes, environment, hash seeds and evaluation order
([`incremental.md`](incremental.md) §8.1; [`compiler-api.md`](compiler-api.md)
§11).

### 11.2 Package-level inputs

[PROPOSED] The package inputs are: manifest identity, entry, source root and
package-relative file paths; source bytes; resolved dependency versions and
integrity hashes; target triple; profile; semantic feature flags; compiler,
language and standard library versions. The order of workspace members, the
spelling of paths, the lockfile bytes, the cache location and the order of
downloads are not inputs.

### 11.3 Lockfiles and archives

[PROPOSED] The lockfile is canonical (§5.6) and registry archives are
deterministic (§6.3). A published archive is a function of the package
contents, not of the machine or time that built it.

### 11.4 Verification

[DECIDED, [`incremental.md`](incremental.md) §8.2] The self-hosting gate is
the reproducibility acceptance test: stage2 and stage3 byte-identical, cold
and warm cache identical.

`STATUS.md` milestone L records the package manager's acceptance test:
create, resolve, lock, build and test a two-package workspace offline. It is
the verification target for this document.

## 12. Diagnostics

### 12.1 Scheme

[DECIDED] Identifiers are `E`/`W`/`N`, family digit, three digits
([`diagnostics.md`](diagnostics.md)). Family 7 is package, manifest and build;
its category is `build` ([`incremental.md`](incremental.md) §9.3;
[`compiler-api.md`](compiler-api.md) §9.3). Every diagnostic carries the
required fields of `diagnostics.md`; package diagnostics put the package name,
version, requirement, source and path in `structured` where they apply.

### 12.2 Named by other documents

None is implemented; the catalog does not exist.

| ID | Name | Source |
| --- | --- | --- |
| E7001 | `entry-module-invalid` | [`modules.md`](modules.md) §9 (proposed there) |
| E7002 | `query-cycle` | [`incremental.md`](incremental.md) §10 (proposed) |
| E7003 | `untracked-read` | [`incremental.md`](incremental.md) §10 (proposed) |
| E7004 | `work-product-mismatch` | [`incremental.md`](incremental.md) §10 (proposed) |
| W7005 | `cache-entry-discarded` | [`incremental.md`](incremental.md) §10 (proposed) |
| W7006 | `cache-write-failed` | [`incremental.md`](incremental.md) §10 (proposed) |
| E7007 | `unsupported-schema-version` | [`compiler-api.md`](compiler-api.md) §13.4 (proposed) |

E7001 is specific to the entry file; E7008 covers the rest of the manifest.

### 12.3 Proposed by this document

Every id below is [PROPOSED] and MUST be registered in the catalog before
use.

| ID | Name | Severity | Meaning |
| --- | --- | --- | --- |
| E7008 | `manifest-invalid` | error | malformed JSON, wrong type, missing required field, unknown field in schema 1, duplicate key |
| E7009 | `manifest-identity-mismatch` | error | name or version disagrees between manifest, registry path or lockfile |
| E7010 | `dependency-not-found` | error | no package or version in the index or cache |
| E7011 | `version-conflict` | error | no version satisfies all requirements |
| E7012 | `dependency-cycle` | error | the package graph is not a DAG |
| E7013 | `lockfile-stale` | error | the lockfile does not satisfy the manifest; run `sabre update` |
| E7014 | `integrity-mismatch` | error | archive or extracted file hash differs from the pinned value |
| E7015 | `registry-unavailable` | error | network failure, or offline mode with missing package data |
| E7016 | `package-yanked` | error | only yanked versions satisfy the requirement |
| E7017 | `workspace-invalid` | error | member missing, outside the root, duplicate or nested |
| E7018 | `publish-rejected` | error | the registry refused a publish |
| E7019 | `path-dependency-invalid` | error | path missing, not a package, or outside the allowed root |
| W7020 | `lockfile-unused-package` | warning | a locked package is not reachable from any root |
| W7021 | `manifest-field-deprecated` | warning | a deprecated manifest field is used |

### 12.4 Stage0

Implementation fact: the stage0 seed emits no diagnostic identifiers. It
prints the fixed text `SABRE: parse error` and exits 1, or `SABRE: io error`
and exits 2 ([`compiler-api.md`](compiler-api.md) §14; `STATUS.md`).

## 13. Implementation status

### 13.1 What exists today

Exactly:

- No package manager, no build system, no manifest reader or writer, no
  lockfile reader or writer, no registry client and no registry service.
  `STATUS.md`: "Package manager / build system | NOT STARTED | interfaces
  specified".
- No `sabre.json` or `sabre.lock.json` exists anywhere in the repository (a
  repository-wide search finds only references in documentation).
- No `sabre` or `sabrec` executable exists. The CLI is NOT STARTED
  (`STATUS.md`); `tools/` contains documentation only.
- The only running SABRE implementation is `bootstrap/stage0/seed.exe`, the
  hand-encoded PE32+ interpreter. It has no option parser, treats the first
  argument as a source path, emits no JSON and knows nothing about packages.
- `.sabre-cache/` appears only in `.gitignore`; nothing writes it.
- The formatter, test runner and doc generator are NOT STARTED
  (`STATUS.md`).

### 13.2 Specified only

| Area | Specified in | State |
| --- | --- | --- |
| CLI command surface, manifest fields, lockfile shape, registry HTTP interface | [`tooling.md`](tooling.md) | specified; not implemented |
| module identity, source-root layout, extern prelude, metadata content | [`modules.md`](modules.md) | specified; not implemented |
| package component of symbols | [`mangling.md`](mangling.md) | specified; not implemented |
| keys, cache, red-green reuse, determinism | [`incremental.md`](incremental.md) | specified; not implemented |
| machine-readable build records, artifact records | [`compiler-api.md`](compiler-api.md) | specified; not implemented |
| package identity, resolution, registry model, workspaces, build graph | this document | specified; not implemented |

### 13.3 Document integration

This document is not yet listed in the document table of
[`README.md`](README.md) and has no `CHANGELOG.md` entry. Adding both is the
integration change required by the specification rules; it is outside this
document's own file.

## 14. Open questions

- **P1. Manifest identity fields.** Whether `authors` and other identity
  fields are added (a schema major change), and whether `license` is validated
  as an SPDX expression.
- **P2. Editions.** Whether SABRE ever gets an edition or per-package
  language-version selector. None exists today.
- **P3. Target set.** Whether a manifest or workspace declares supported
  targets, and whether such a declaration restricts builds or is only
  recorded in the context file.
- **P4. Targets.** The target name, and whether a package may have several
  targets (library plus executables).
- **P5. Version semantics.** The exact meaning of `^` and `~` (proposed in
  §3.5), highest-versus-minimal version selection, whether several versions of
  one package may coexist, and whether build metadata is allowed in a
  published version.
- **P6. Path and workspace dependencies.** Whether path dependencies are
  content-pinned in the lockfile, whether they may escape the workspace root,
  and whether a workspace member substitutes for a registry package.
- **P7. Profiles.** Whether a `--profile` flag exists and which `optimize`
  values are legal beyond `none` and `full`.
- **P8. Native libraries.** Whether the manifest gains a native-library field
  and how it is made target-specific.
- **P9. Features.** Whether a feature mechanism exists at all, given that
  `features` appears in resolved settings but nowhere in the manifest.
- **P10. Registry index.** The index schema, whether it carries dependency
  metadata, and whether mirrors or vendoring are supported.
- **P11. Namespaces and authentication.** The token scheme, token storage,
  namespace ownership and the checks required before a publish is accepted.
- **P12. Yanking.** Whether a yanked version remains downloadable and
  re-lockable, and whether a yank is reversible.
- **P13. Workspaces.** Default build selection, `sabre run`/`sabre test`
  selection, whether a member may have its own lockfile, and what
  `sabre publish` does at a workspace root.
- **P14. Build layout.** The build directory name (`build/` versus the
  `.gitignore`'s `target/`), artifact extensions and the metadata file name.
- **P15. Package cache.** Whether downloaded packages live in the project
  `.sabre-cache/` or a shared user cache, and its eviction policy
  ([`incremental.md`](incremental.md) I7, I8).
- **P16. Test discovery.** Whether test files are modules with headers and how
  `sabre test` finds them under `paths.tests`.
- **P17. Driver details not in tooling.md.** The meaning of `sabre install`,
  the output of `sabre tree` and `sabre audit`, and whether `sabre run`
  propagates the program's exit code.
- **P18. Library metadata container.** Whether metadata is embedded in object
  files, a separate archive or a JSON artifact, and how it relates to the
  query cache ([`incremental.md`](incremental.md) I14;
  [`compiler-api.md`](compiler-api.md) A7).
