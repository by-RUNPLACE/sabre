# Modules and visibility

Specification version 0.1.

This document defines how a SABRE program is split into modules, how a module
is named and found, which declarations other modules may see, and how names
resolve across module boundaries. It expands the short Modules and Declarations
sections of [`semantics.md`](semantics.md). Implementation state is tracked in
[`../STATUS.md`](../STATUS.md); section 10 of this document records what the
stage0 seed does today.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.

## 1. Concepts

| Term | Meaning |
| --- | --- |
| package | A directory described by `sabre.json` ([`tooling.md`](tooling.md)). |
| module | One `.sabre` file. The unit of name scope and of compilation metadata. |
| module path | A dotted sequence of identifiers, for example `core.prelude`. |
| root module | The module contained in the file named by the manifest `entry`. Exactly one per package. |
| submodule | Every module of a package that is not the root module. |
| item | A top-level declaration: `routine`, `value`, `record`, `variant`, `contract`, `alias`, `unit`, `foreign`, `extend`, `check`, `meta`, or a `use` alias. |
| namespace | One of `type`, `value`, `meta`, `module` (section 5). |
| import | A `use` declaration. It binds a module alias; it does not import individual names. |
| re-export | An `expose use` declaration, or an exposed module header. |

A program is a set of modules compiled together. Module identity is
`(package, module path)`: two packages may both contain a module named `json`
without conflict. Symbol mangling already carries both components
([`abi.md`](abi.md), Symbol names).

## 2. Unit headers and module identity

### 2.1 Forms

`unit` introduces two different declarations. They are distinguished by what
follows the name:

```
unit core.prelude;                  // module header
unit main() -> I32 { give 0; }      // executable unit
```

- **Module header**: `unit <module path> ;`. It declares the identity of the
  file's module. It has no parameters, return type or body.
- **Executable unit**: `unit <identifier> ( [parameters] ) [-> type] block`.
  It declares a callable item named by a simple identifier, in the value
  namespace of the enclosing module. `main` is the entry unit of an executable
  (section 6.4).

A module header names a module path, so it may be dotted. An executable unit
name is a single identifier; a dotted name followed by `(` is ill-formed
(E1001). `unit main;` is a module header named `main`, not an executable unit.

The current grammar ([`grammar.ebnf`](grammar.ebnf)) has only

```
unit_decl = "unit", identifier, "(", [ parameters ], ")", [ "->", type ], block ;
```

so it does not yet contain the module-header form or dotted unit names. Until
the grammar is extended, the module-header examples in this document are
illustrative, and the executable-unit example is valid SABRE.

At most one module header is allowed per file. Two headers in one file, even
with the same path, are E2012. The header MAY appear anywhere at the top level;
it SHOULD be the first declaration. Resolution does not depend on its position.

### 2.2 Module paths

```
module_path = identifier, { ".", identifier } ;
```

At least one segment. Every segment follows the identifier rules of
[`lexical.md`](lexical.md): ASCII letters, digits and `_`, not starting with a
digit, not a reserved word. Module segments use lowercase snake_case
(`hash_map`, `core`). The last segment is the module's short name and the name
bound by a plain `use`.

`main` is not reserved and is a legal module segment.

### 2.3 Root module and submodules

Each package has exactly one root module: the module in the file named by
`sabre.json` `entry`. Every other module in the package is a submodule.

- The root module's declared name is the package root name. It is the name
  other modules use to reach the root.
- A submodule is not required to be reachable from the root at compile time,
  but unreachable modules are not compiled (section 6.2).
- Submodules do not have an implicit alias for the root or for their siblings.
  A module that needs another module writes `use`.

The root module is always importable by dependent packages. A non-root module
is importable from another package only if its header is exposed (section 3.1).

### 2.4 Mapping a module path to files and directories

The source root is the manifest `paths.source` directory (default `src`),
relative to the package root.

For module path `a.b.c`, the canonical locations are, in order:

1. `<source root>/a/b/c.sabre`
2. `<source root>/a/b/c/mod.sabre` - the directory form, used when `c` owns a
   directory of submodules.

The mapping is a layout rule, not the definition of identity. The build tool
scans the source root, reads each file's module header, and indexes modules by
declared path. Consequences:

- A file at a non-canonical location is still the module it declares. The
  build emits W2010 `module-path-mismatch` for a non-root module whose declared
  path does not match its canonical location.
- The root module is located by the manifest `entry`, not by this mapping. Its
  path is whatever its header declares.
- A file with no module header takes the path-derived name of its location.
  Files outside the source root are not scanned; the manifest entry is the
  only file that may live elsewhere, and it must declare a header when it does
  (E7001 otherwise).
- Two files that declare the same module path are E2012, regardless of their
  locations.
- A module MUST NOT be provided by both `c.sabre` and `c/mod.sabre`; that is
  E2012 as well.

`use` resolution uses the declared-path index. The canonical path is not
probed when the index already answers, so a file at the canonical path that
declares a different name is simply that other module.

### 2.5 Module visibility

A module header takes the ordinary optional visibility modifier:

```
expose unit core.prelude;
private unit internal.helpers;
unit app.main;
```

- Default: private, meaning importable by any module of the same package and
  not by modules of other packages.
- `private`: states the default explicitly. No semantic difference.
- `expose`: the module is importable from dependent packages as well.
- The root module is importable by dependent packages by definition; an
  `expose` on it is redundant, not an error.

A `use` of a non-root module from another package when that module is not
exposed is E2011 `private-module`.

The current grammar applies `visibility` to `unit_decl`, which is the
executable form. For a module header the modifier applies to the module. A
modifier before an executable unit applies to that item (section 3.1).

## 3. Item visibility

### 3.1 Modifiers and defaults

`visibility = [ "expose" | "private" ]` may precede any top-level declaration.
Top-level items are private to their module by default; `expose` makes them
public to every module that can reach this module; `private` states the default
explicitly ([`semantics.md`](semantics.md), Declarations).

| Declaration | Private (default) | Exposed |
| --- | --- | --- |
| `routine`, `unit` (executable) | callable only inside its module | callable from importing modules as `module.name` |
| `value` | constant visible only inside its module | visible as `module.NAME` |
| `record`, `variant`, `contract`, `alias` | type visible only inside its module | visible as `module.Type` |
| `foreign` block | foreign routines private to the module | foreign routines visible as `module.name` |
| `extend` | extension items private to the module | extension items visible with the type |
| `use` | alias private to the module | alias re-exported (section 3.3) |
| module header | module importable within its package | module importable from other packages |
| `check`, `meta` block | not addressable; visibility has no effect | - |

Visibility is not allowed on fields, variant cases, locals, parameters or
generic parameters. Record and variant fields share the visibility of their
type: SABRE records are transparent aggregates, and opaque abstraction is
expressed with contracts ([`semantics.md`](semantics.md), Declarations).

A public item's signature MUST NOT name a private type. Violation is E2016. A
reference from another module to a private item is E2014 `private-item`.

### 3.2 What visibility does not do

- It does not hide the module path: a private module is still addressable from
  inside its package.
- It does not change name resolution inside the declaring module. An item is
  always visible to its own module.
- It does not restrict variant cases and fields separately; they follow the
  type (section 5.5).
- It does not affect entry-unit selection (section 6.4).

### 3.3 Re-exports

SABRE imports modules, not names, so the only item re-export is a module alias:

```
expose use text.utf8 as utf8;
```

This binds `utf8` publicly in the current module's module namespace. A module
that imports the current module can then address `current.utf8.parse` or write
`use current.utf8;`. Re-export chains are followed transitively; a cycle of
re-exports is legal because it binds aliases only, not values.

There is no syntax to re-export an individual routine, type or constant.
Exposing a declaration exposes the declaration itself, not an imported copy.

### 3.4 `use` aliases

```
use text.utf8;                 // binds utf8
use my_package.data.hash_map as maps;   // binds maps
```

- The bound name is the last path segment, or the identifier after `as`.
- One `use` binds exactly one module alias.
- The alias lives in the importing module's module namespace (section 5.4).
- Two `use` declarations in one module that bind the same alias are E2013,
  even if they name the same module.
- Importing the same module under two different aliases is allowed.
- A `use` of the current module itself is allowed; it binds an alias to the
  same module and creates no initialization edge.
- The alias is a module name only. It is not a value, type or meta name.

### 3.5 Globs and nested use trees

Version 0.1 has no glob import (`use a.b.*;`) and no nested use tree
(`use a.{b, c};`). Both forms are rejected by the grammar. The only implicit
glob is the prelude (section 4.1), which imports names, not module aliases.

Adopting either form requires a grammar change and a resolution rule for
conflicts; both are open questions (section 11).

## 4. Name resolution

### 4.1 Scopes and order

The scopes of a module, from innermost to outermost:

1. **Lexical scopes**: block bindings, routine and unit parameters, `self`,
   `repeat` item bindings, `select` pattern bindings, `within` bindings, and
   generic parameters. Inner blocks shadow outer ones.
2. **Module scope**: every item declared at the top level of this module, plus
   every module alias bound by `use`, plus declarations emitted by `meta`
   (which are resolved after expansion like hand-written declarations).
3. **Prelude**: the exposed type, value and meta names of `core.prelude` in
   the standard library package. Every module implicitly imports them
   unqualified. Prelude module aliases are not imported.
4. **Extern prelude**: package aliases usable as the first segment of a `use`
   path (section 6.5). It is not a source of unqualified names.

Simple-name lookup stops at the first scope that has the name in the requested
namespace:

- value position: lexical value -> module value -> prelude value;
- type position: generic parameter -> module type -> prelude type;
- compile-time call: lexical value -> module value or meta -> prelude value or
  meta. If both a value and a meta routine have the name, the call is E2020.

If no scope has the name, the diagnostic is E2001 `unknown-name`.

`true`, `false`, `self` and `_` are keywords or literal tokens, not names. They
cannot be shadowed or imported.

### 4.2 Dotted paths

A dotted path is syntactically a type path (`grammar.ebnf`). Resolution decides
whether it is a module path, a variant case, an associated item or a
field/method chain. Resolution of `a.b.c`:

1. Resolve `a` in the context of use. The innermost scope that defines `a`
   wins; within that scope every namespace is a candidate:
   - expression position: lexical value, module alias, module value item, type
     name, prelude value;
   - type position: generic parameter, module alias, type item, prelude type;
   - `use` path: module alias in the current module, top-level module in the
     current package's source tree, extern prelude package alias.
2. If exactly one candidate remains, its kind decides the path:
   - module: each following segment is looked up in that module's module
     namespace while more segments remain, and in the requested item namespace
     for the final segment. Re-exported aliases are followed;
   - type: the following segment is looked up in the type's member namespace
     (section 5.5);
   - value: the path is a field access or method call chain.
3. If more than one candidate remains and each can resolve the path, the
   reference is ambiguous: E2020 `ambiguous-name`. A compiler MUST NOT
   silently prefer one. [`patterns.md`](patterns.md) keeps its own
   pattern-specific E2003 for the same situation inside a pattern.

A local binding shadows outer module and type names because it is in an inner
scope. A module alias and a type declared in the same module scope do not
shadow each other; using `Name.member` when both could apply is E2020.

Module paths are absolute from the package source root or the extern prelude;
SABRE has no relative module paths (`self`, `super` or `./`).

### 4.3 Shadowing

Shadowing is allowed and is not a diagnostic in 0.1:

- an inner lexical binding shadows an outer binding of the same namespace;
- a local binding shadows a module item and a module alias in expression
  position;
- a module item shadows a prelude name;
- a generic parameter shadows a type name from module or prelude scope;
- a `use` alias may coexist with an item of another namespace; the alias is
  consulted only in path-prefix position.

Shadowing never merges namespaces: a value named `Foo` does not hide a type
named `Foo` in type position.

### 4.4 Duplicate definitions

A name defined twice in the same scope and namespace is E2015, not shadowing.
This covers:

- two items of the same namespace in one module;
- two generic parameters of one declaration;
- two members of one type (two variant cases, two fields, a field and a method,
  two `extend` items adding the same name);
- two local bindings in the same block.

Module duplicates are separate: two module headers in one file and two module
files with the same path are E2012.

Different namespaces may share a spelling: `record Point` and `value Point`
can coexist. Resolution is by context.

## 5. Namespaces

SABRE has three item namespaces plus the module namespace:

| Namespace | SABRE spelling | Introduced by |
| --- | --- | --- |
| `type` | type positions, `Type` in paths | `record`, `variant`, `contract`, `alias`, generic parameters |
| `value` | expression positions, calls | `routine`, `value`, executable `unit`, `foreign routine`, local bindings (lexical) |
| `meta` | compile-time calls | `meta routine` |
| `module` | first segment of a dotted path, `use` | `use` aliases, exposed re-exports |

SABRE has no textual macro system. `meta` is the macro namespace: meta routines
run in the compiler ([`semantics.md`](semantics.md), Compile-time system).
`meta { ... }` blocks are anonymous and add no name.

### 5.1 Type namespace

`record`, `variant`, `contract`, `alias` declarations and generic parameters.
Type aliases are transparent but still occupy the namespace. A generic
parameter is in scope only inside its declaration.

### 5.2 Value namespace

`routine`, module-level `value`, executable `unit` and `foreign` routines. Local
bindings are lexical, not module-level, but share the value lookup order.
Overloading is not allowed: one routine per name per module
([`semantics.md`](semantics.md), Declarations).

### 5.3 Meta namespace

`meta routine` names. A meta routine is callable only from a compile-time
context. If a value and a meta routine share a name in one module, a
compile-time call is E2020 `ambiguous-name`; a runtime call resolves only the
value. There is no syntax that selects the meta namespace explicitly.

### 5.4 Module namespace

Aliases bound by `use`, including exposed re-exports. A module alias is not a
type and not a value. It exists only as a path prefix.

### 5.5 Member namespaces

Members are addressed after their type, never as module-level names:

- variant cases: `Type.Case`;
- record and variant payload fields: `Type.field` in constructors and patterns,
  `value.field` on a value;
- `extend` items: `Type.name`, or method syntax `value.name(...)` with the
  receiver as `self`.

Each type has one member namespace, so a case, a field and a method of the same
type cannot share a spelling (E2015). Members of a private type are usable only
where the type is usable ([`patterns.md`](patterns.md), Variant patterns).

## 6. Module graph

### 6.1 Nodes and edges

The module graph has one node per module identity `(package, module path)` and
one directed edge for each `use` import, from the importing module to the
imported module. The prelude edge from every module to `core.prelude` of the
standard library package is implicit and is not drawn in tool output.

### 6.2 Roots and reachability

The build starts from the root module of the package being built and follows
`use` edges. Dependencies of that package are loaded the same way, starting
from their own root modules when a package alias is used.

- Every module reachable from a root is compiled.
- A module in the source root that is not reachable is not compiled and gets
  W2011 `orphan-module` when the build scans the whole source root.
- A `use` whose target is not in the index is E2010 `module-not-found`.

### 6.3 Cycles

`use` cycles between modules are legal. `use` binds aliases only; it does not
imply initialization order. For example, `a` may use `b` while `b` uses `a` for
mutually recursive types or routines.

The resolver MUST still detect:

- **Constant initialization cycles**: a module-level `value` constant may
  reference another module's constant through an alias. The dependency graph
  of constants must be acyclic; a cycle is E2017. SIR 0.1 has no module
  initializer ([`sir.md`](sir.md), 3.1), so this is a compile-time evaluation
  cycle, not a runtime ordering problem.
- **Package dependency cycles**: `sabre.json` dependencies must form a DAG;
  a package cannot depend on itself directly or transitively. This is a
  package error (family 7), not a module error.

If runtime module initialization is introduced later (SIR open item O18), the
resolver MUST compute a topological initialization order over modules and
reject cycles. No such order exists today.

### 6.4 Unit declarations in the graph

- A module header establishes the module node. It is not an item and has no
  runtime effect.
- An executable unit is an item inside a node. Its body does not create an
  initialization edge; it runs only when called.
- `main` is the entry unit. Exactly one executable `unit main` MUST exist in
  the root module of a package built as an executable (E2018 if missing,
  E2019 if duplicated). A unit named `main` in a submodule is an ordinary
  callable unit, not the entry.
- Entry selection is by module and name, not by visibility. A private
  `unit main` is a valid entry; the generated entry stub lives in the same
  module.
- Other executable units are callable as `module.name` when exposed.

### 6.5 Packages and the extern prelude

Every direct dependency package is bound in the extern prelude under an alias:
the manifest name with `-` replaced by `_` (`sabre-json` -> `sabre_json`). The
alias is a valid identifier by construction; a manifest name that is not
kebab-case is a manifest error.

A `use` path's first segment resolves in this order:

1. a module alias already bound in the current module (re-export chains);
2. a top-level module of the current package (source-root tree);
3. an extern prelude package alias.

A single-segment `use package_alias;` denotes that package's root module. A
multi-segment path continues inside that package's module tree. When a local
module path shadows a dependency alias, the build emits W2012
`package-shadowed`.

Package dependencies are resolved by the build system and recorded in the
lockfile ([`tooling.md`](tooling.md)). Module paths in different packages never
collide because module identity includes the package.

## 7. Metadata for downstream packages

No compiled-library container format is defined today. `rlib` is not a SABRE
concept in this repository, and `.rmeta` is not specified anywhere
([`../docs/compiler-internals.md`](../docs/compiler-internals.md), Metadata).
The following is the minimum content of any future library metadata artifact
(proposed). It does not claim that such an artifact exists.

A metadata artifact MUST record, versioned by a format version:

- **Producer identity**: compiler name and version, language version, target
  triple (for target-specific layout data), and the metadata format version.
- **Package identity**: manifest name, version, source hash, and the resolved
  dependency list with versions and integrity hashes.
- **Module table**: for every module, its module path, package id, root flag,
  header visibility, source file path (for diagnostics), and a content hash.
- **Item records**: for every exported item, its name, namespace, kind,
  canonical signature, generic parameter count, contract conformances,
  defining module, visibility, documentation reference, and source span.
- **Export map**: per module, the exposed item names per namespace and the
  exposed module aliases (re-exports), with the target module id of each alias.
  Consumers compute the transitive closure; the map stores direct edges.
- **Import table**: per module, each `use` alias, its target module id, its
  visibility and its span. Private imports are not needed for downstream
  resolution but SHOULD be recorded for incremental builds and diagnostics.
- **Privacy**: private items MAY be recorded for debug information or
  inlining, but MUST be marked private. A downstream resolver MUST reject a
  reference to them (E2014) and MUST NOT expose them through its own export
  map.
- **Determinism**: entries sorted by module path then name; no timestamps,
  absolute paths or hash-map order. The artifact hash covers every recorded
  field.

Downstream rules:

- A dependent package may import the root module by package alias and any
  non-root module whose header is exposed. Importing a private module is
  E2011.
- Only exposed items and exposed module aliases appear in the export map.
- An unknown or incompatible metadata version is not guessed at: the build
  recompiles the package from source.
- Integrity hashes are verified before metadata is read
  ([`tooling.md`](tooling.md), Lockfile).

## 8. Compiler internal representation (proposed)

No compiler implementation exists, so the following structure is proposed, not
normative for any current code. It is compiler-internal and not a public
interface.

```
ModuleId      = { package: PackageId, path: [Identifier] }
PackageId     = { name: Text, version: Version }

ModuleData    = {
    id: ModuleId,
    file: SourceFile,
    isRoot: Bool,
    headerVisibility: Visibility,      // private | public
    declaredHeader: Bool,             // false: name derived from the path
    items: NamespaceMaps,             // type, value, meta
    imports: [ImportData],
    exports: ExportMap,
    dependencies: [ModuleId],         // use edges, deduplicated
    units: [UnitData],               // executable units
    sourceHash: Hash
}

NamespaceMaps = {
    type: Map<Identifier, ItemId>,
    value: Map<Identifier, ItemId>,
    meta: Map<Identifier, ItemId>
}

ImportData    = {
    alias: Identifier,
    target: ModuleId,
    visibility: Visibility,
    span: Span
}

ExportMap     = {
    names: Map<(Namespace, Identifier), ExportEntry>,
    modules: Map<Identifier, ModuleId>  // exposed use aliases
}

ExportEntry   = {
    namespace: Namespace,
    kind: ItemKind,
    item: ItemId,
    visibility: Visibility,
    definingModule: ModuleId
}

ItemId        = { module: ModuleId, namespace: Namespace, index: U32 }
ModuleGraph   = { nodes: [ModuleId], edges: [(ModuleId, ModuleId)], roots: [ModuleId],
                  cycles: [[ModuleId]], initOrder: [ModuleId] }
```

Invariants:

- `ModuleId` is unique; `dependencies` are a subset of graph nodes.
- `exports.names` contains exactly the items with `expose` visibility that are
  addressable from other modules, keyed once per `(namespace, name)`.
- Private items never appear in `ExportMap`, even when they appear in
  `items`.
- `imports` aliases are unique per module; `exports.modules` aliases are unique
  per module.
- `ModuleGraph.cycles` lists strongly connected components for diagnostics;
  `initOrder` is a topological order of constant initialization and is defined
  only when no E2017 cycle exists.

## 9. Diagnostics

Identifiers follow [`diagnostics.md`](diagnostics.md). "Existing" means the
identifier is already named there; "proposed" means it must be added to that
document and its catalog before use. Family 2 is names, modules and imports;
family 7 is package and build.

| ID | Proposed name | Severity | Meaning | Status |
| --- | --- | --- | --- | --- |
| E2001 | `unknown-name` | error | no scope defines the name | existing |
| E2010 | `module-not-found` | error | a `use` path segment does not resolve to a module | proposed |
| E2011 | `private-module` | error | importing a module that is not exposed from another package | proposed |
| E2012 | `duplicate-module` | error | two files or two headers declare one module path | proposed |
| E2013 | `duplicate-import` | error | two `use` declarations bind the same alias in one module | proposed |
| E2014 | `private-item` | error | referencing an item that is not exposed from another module | proposed |
| E2015 | `duplicate-definition` | error | one name twice in the same scope and namespace | proposed |
| E2016 | `private-type-in-public-interface` | error | an exposed item's signature names a private type | proposed |
| E2017 | `initialization-cycle` | error | a cycle in constant initialization | proposed |
| E2018 | `main-unit-missing` | error | an executable package has no `unit main` in its root module | proposed |
| E2019 | `main-unit-duplicate` | error | more than one `unit main` in the root module | proposed |
| E2020 | `ambiguous-name` | error | a path prefix has more than one viable interpretation | proposed |
| W2010 | `module-path-mismatch` | warning | a submodule is not at its canonical path | proposed |
| W2011 | `orphan-module` | warning | a source file is not reachable from a root | proposed |
| W2012 | `package-shadowed` | warning | a local module path shadows a dependency package alias | proposed |
| E7001 | `entry-module-invalid` | error | the manifest entry is missing, not `.sabre`, or unnameable | proposed |

E2002 and E2003 are already claimed by [`patterns.md`](patterns.md) for pattern
path diagnostics and are not reused here. Pattern path ambiguity stays E2003;
general path ambiguity is E2020.

The stage0 seed emits no identifiers. It prints `SABRE: parse error` and exits
1 on most error paths, and some EOF paths exit 1 silently
([`../tests/spec/README.md`](../tests/spec/README.md)).

## 10. Implementation status

Implemented today by stage0 (`bootstrap/stage0/seed.hex`; see also
[`../STATUS.md`](../STATUS.md)):

- `parse_top` (0x1900) recognizes a top-level word that is not `routine` or
  `unit` and hands it to `module_skip_top` (0x3800).
- `module_skip_top` accepts `use` (length 3) by scanning to the next `;` and
  discarding the line. It does not validate the module path, record an import
  or bind an alias.
- `module_skip_top` accepts `expose` (length 6) and returns to the top-level
  loop; the modifier is discarded. `private` (length 7) is parsed and
  discarded too (`private_check_ext` at 0x86C0).
- `parse_program` (0x102A) accepts `unit` followed by a name and jumps to
  `handle_unit_ext` (0x3860), which accepts a dotted name followed by `;` or
  `(`. Both `unit main;` and `unit a.b;` are accepted as bodyless units and run
  nothing; `unit a.b() { ... }` is accepted as an executable unit.
- Executable unit bodies run while parsing. The unit name is not checked
  against `main` or against the file path.
- Dotted calls such as `console.write` are dispatched by method name only; the
  module name is not checked (`bootstrap/stage0/README.md`). This is not module
  resolution.
- `tests/spec/cases/42_parse_use_declaration.sabre` and
  `43_parse_expose_visibility.sabre` are marked PARSE-ONLY: stage0 parses and
  runs them, but no module or visibility semantics are asserted.

The stage0 subset has no module graph, import binding, visibility enforcement,
name resolution across modules or module linking. `stdlib/core/*.sabre` and
`compiler/src/*.sabre` contain dotted unit headers but nothing builds or links
them.

`bootstrap/stage0/README.md` lists "modules, `use`, `expose`" under "Not
supported yet", while its supported-subset section records that `use`
declarations and `expose`/`private` visibility prefixes are parsed and
ignored; there is no module resolution or visibility enforcement. The current
`seed.hex` contains the routines above.

Specified in 0.1 but not implemented:

- module identity, the declared-path index, root and submodule rules;
- module and item visibility, re-exports, `private`;
- `use` alias binding, transitive re-exports, extern prelude;
- namespaces and shadowing rules;
- the module graph, cycle classes and `main` selection;
- library metadata and the export map;
- every proposed diagnostic in section 9.

## 11. Open questions

1. **Grammar for module headers.** `grammar.ebnf` has no `unit path;` production
   and no dotted `unit` name. The module-header form used by `stdlib/` and
   `compiler/` needs a grammar production; until then the examples in section
   2.1 are illustrative.
2. **Declared name versus path.** This document makes the declared name
   authoritative and treats a non-canonical path as W2010. The alternative is
   to require header and path to match exactly (E2011). The tracked compiler
   sources use root-prefixed names (`sabre.compiler`, `sabre.compiler.token`)
   while the stdlib uses path-derived names (`core.prelude`, `core.array`); the
   two conventions have not been reconciled.
3. **Cross-package spelling.** Package aliases replace `-` with `_`. Whether
   the current package is also in the extern prelude, and whether a package
   alias may appear after the first segment, is not settled.
4. **Re-export transitive imports.** Whether `use current.utf8;` may import a
   module that `current` re-exports, or only direct package module paths, is
   decided here as allowed but not implemented.
5. **Module initialization.** SIR 0.1 has no module initializer. If runtime
   initialization is added (O18), the cycle rule and the `initOrder` field must
   become normative.
6. **Library artifact.** `.rmeta`/rlib has no defined format. Whether metadata
   is embedded in object files, a separate archive, or both, is open.
7. **Glob and nested use trees.** Not in 0.1. Whether to adopt them, and how
   they resolve conflicts, is open.
8. **Visibility of module headers versus executable units.** The grammar uses
   one `visibility` production for both, while their meanings differ. Whether
   `private`/`expose` should be restricted per form is open.
9. **Members in the module namespace.** Variant cases and fields are currently
   reachable only through their type. Injecting unit variant cases into the
   value namespace (as some languages do) is not adopted.
