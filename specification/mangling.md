# Symbol mangling

Specification version 0.1.

This document specifies how SABRE items are named at the linker level. It
expands the Symbol names section of [`abi.md`](abi.md) and the symbol
requirements in [`generics.md`](generics.md) §7.5 and [`ffi.md`](ffi.md) §6.4.
It does not define an object file format, a metadata container or a linker
implementation; those are open ([`modules.md`](modules.md) §7 and §11).

Implementation state: no SABRE compiler, object writer or linker exists
([`../STATUS.md`](../STATUS.md)). Nothing in this document is implemented.
Section 11 records what the stage0 seed does today.

## 0. Markers

Every normative point carries one marker:

- **[DECIDED]** - normative. An implementation MUST follow it. It means
  decided by a normative document, not implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not
  normative, may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The M-numbers refer to §12. An implementation MUST
  NOT assume an answer.

Inside a [PROPOSED] item, `MUST` describes the proposal, not the language
today. `MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in
[`README.md`](README.md).

## 1. Terms

| Term | Meaning |
| --- | --- |
| package | A directory described by `sabre.json` ([`tooling.md`](tooling.md)). SABRE has no "crate"; this document uses package. |
| module path | A dotted sequence of identifiers, for example `core.prelude` ([`modules.md`](modules.md) §2.2). |
| item | A top-level declaration or a member of a type ([`modules.md`](modules.md) §1). |
| item path | The path that names an item from its module: a simple identifier for a top-level item, or `Owner.member` for a member. |
| instantiation | One generic declaration applied to one argument list ([`generics.md`](generics.md) §1.3). |
| symbol | The linker-level byte string that names an emitted item. |
| linkage name | The exact external name a foreign declaration refers to. It is not a SABRE symbol. |
| foreign routine | A routine declared inside a `foreign` block ([`ffi.md`](ffi.md) §1.1). |
| entry stub | The fixed runtime entry symbol (`__sabre_start` on PE, `_start` on ELF). |
| demangle | Decode a symbol back into package, module path, item path and optional hash. |

## 2. When mangling applies

### 2.1 SABRE-defined items

[DECIDED] SIR items are `const`, `extern fn` declarations and `fn`
declarations or definitions. SABRE-defined symbols are mangled as specified
here; foreign symbols are not ([`sir.md`](sir.md) §3.1). Every SIR function has
a symbol ([`sir.md`](sir.md) §3.3): a mangled one for SABRE code, the exact
linkage name for a foreign declaration.

[PROPOSED] The following source items produce a mangled symbol when they are
emitted:

- executable units and routines, including contract items and `extend` items
  that have code;
- module-level `value` constants (SIR `const`);
- every used instantiation of a generic declaration, including a generic
  record's methods and a contract implementation's routines and default
  routines.

[PROPOSED] The following produce no symbol of their own:

- module headers and `use` aliases (they have no runtime representation);
- `record`, `variant`, `contract` and `alias` declarations as types (a type is
  a compile-time identity, not a linker symbol);
- `check` blocks and `meta` blocks; a meta routine runs in the compiler and is
  not part of the linked image.

Generated code that is not an item - drop glue, vtables, default method
instances - needs a symbol form, but none is decided (M3;
[`generics.md`](generics.md) G9). A generic declaration that is never used
produces no code but is still checked ([`generics.md`](generics.md) §7.1).

### 2.2 Foreign names

[DECIDED] Foreign symbols are not mangled ([`abi.md`](abi.md);
[`ffi.md`](ffi.md) §6.4). The identifier in a foreign declaration is the exact
linkage name, byte for byte, and the linker resolves it case-sensitively. A
foreign routine named `ExitProcess` references `ExitProcess`.

[DECIDED] `expose` changes only SABRE-level visibility. It MUST NOT change a
foreign linkage name ([`ffi.md`](ffi.md) §6.4).

Foreign names are SABRE identifiers, so they contain only ASCII letters,
digits and `_` ([`lexical.md`](lexical.md)). A C symbol containing `$`, `.` or
`@` cannot be declared; there is no `link_name` mechanism
([`ffi.md`](ffi.md) §6.2).

[PROPOSED] A SABRE symbol always contains `$`, and a foreign name never does,
so the two spelling spaces cannot collide ([`ffi.md`](ffi.md) §6.4).

### 2.3 Visibility

[PROPOSED] `expose` and `private` are not encoded in a SABRE symbol. The
scheme has no visibility field, and visibility is enforced before code
generation ([`modules.md`](modules.md) §3). A private routine that is emitted
has the same symbol form as an exposed one. For foreign routines the rule is
[DECIDED] ([`ffi.md`](ffi.md) §6.4).

### 2.4 No `no_mangle` escape

[DECIDED] SABRE has no attribute syntax ([`ffi.md`](ffi.md) §6.3;
[`grammar.ebnf`](grammar.ebnf)). There is no `#[no_mangle]`, `#[export_name]`,
`#[link_name]` or equivalent. The only way to obtain an unmangled name is to
declare a routine in a `foreign` block, which refers to a name owned by
another toolchain.

[OPEN] M7: whether a `no_mangle`, `export_name` or `link_name` attribute is
added ([`ffi.md`](ffi.md) §11).

### 2.5 Entry and runtime symbols

[DECIDED] The PE entry stub is `__sabre_start`, private to the runtime. The
ELF entry point is `_start` ([`abi.md`](abi.md), Executable images). Both are
runtime symbols, not SABRE items, and are exempt from mangling. The runtime
symbol list is versioned in `runtime/README.md` when the runtime is
implemented.

[PROPOSED] `unit main` is mangled like every other unit. The generated entry
stub carries the fixed entry name and references `main`'s mangled symbol. The
leading underscores of `__sabre_start` and `_start` are part of their
specified spelling, not target decoration.

[OPEN] M12: whether these runtime names are reserved against foreign
declarations. A foreign declaration named `_start` is currently a legal
identifier.

[DECIDED] The seven KERNEL32 imports of the stage0 seed are foreign names, not
SABRE symbols ([`ffi.md`](ffi.md) §10.1).

## 3. Scheme

### 3.1 Decided form

[DECIDED] [`abi.md`](abi.md), Symbol names:

```
sbr$<package>$<module path>$<name>[ $<instantiation hash> ]
```

`$` separates components. Within a component, `_` is escaped as `_u`, `$` as
`_d` and `.` as `_p`. The instantiation hash is the first 16 hex digits of the
structural type argument encoding.

The spaces inside `[ $<...> ]` are metasyntactic. A symbol contains no
whitespace.

### 3.2 Components

| Field | Content | Status |
| --- | --- | --- |
| `sbr$` | literal prefix tag | [DECIDED] |
| `<package>` | package name | field [DECIDED]; spelling and version [OPEN] M2 |
| `<module path>` | declared module path, escaped | field [DECIDED]; source rule [PROPOSED] |
| `<name>` | item name or member path, escaped | field [DECIDED]; member path [OPEN] M3 |
| `<instantiation hash>` | 16 hex digits | field [DECIDED]; encoding and hash [OPEN] M4 |

[PROPOSED] Package component:

- the manifest name in kebab-case (`sabre-json`), not the source alias
  (`sabre_json`). The alias exists only in the extern prelude
  ([`modules.md`](modules.md) §6.5).
- `-` is not escaped: the escape table has no entry for it, and the SIR symbol
  grammar allows it ([`sir.md`](sir.md) §10.2).
- [OPEN] M2: the scheme has no package version. Two versions of one package
  produce the same symbol.

[PROPOSED] Module path component:

- the full declared module path, joined with `.` and escaped as a whole:
  `core.prelude` -> `core_pprelude`, `sabre.compiler` -> `sabre_pcompiler`.
- the defining module, never an importing alias or a re-export.
- no stripping of a root prefix, even when the first segment repeats the
  package name. Whether headers and canonical paths must agree is
  [`modules.md`](modules.md) §11 question 2; the symbol follows the module's
  identity, which is the declared path under the current rule.
- for a file with no header, the path-derived module name
  ([`modules.md`](modules.md) §2.4).

[PROPOSED] Name component:

- a simple identifier for a top-level item, used verbatim and case-sensitively.
- for a member item, a dotted item path `Owner.member` escaped like any other
  component. The exact owner spelling is [OPEN] M3: two owner types can share
  a simple name in one module, so a simple owner name is not always unique.

[PROPOSED] Instantiation hash component:

- present only for an instantiation of a generic declaration;
- exactly 16 lowercase hexadecimal digits;
- opaque: it does not spell the argument list.

### 3.3 Escaping

[DECIDED] Three escapes apply inside every component:

| Input | Encoding |
| --- | --- |
| `_` | `_u` |
| `$` | `_d` |
| `.` | `_p` |

Examples:

| Input text | Encoded |
| --- | --- |
| `hash_map` | `hash_umap` |
| `core.prelude` | `core_pprelude` |
| `a.b` | `a_pb` |
| `_p` (literal) | `_up` |
| `a-b` | `a-b` |

[PROPOSED] The escapes are prefix-free: every `_` begins a two-character
escape and only `_u`, `_d`, `_p` are valid. A trailing `_` or `_x` is
malformed.

Consequences:

- a literal `_` never appears unescaped in a component;
- `.` never appears in an emitted symbol; it is always `_p`;
- `$` never appears inside a component; it is always `_d`, so `$` is always a
  field separator;
- `_d` is unreachable from current SABRE identifiers, which cannot contain
  `$`; it is defined for completeness and for future names.

### 3.4 Unambiguity

[PROPOSED] The encoding is unambiguous because:

1. `$` cannot occur inside a component, so splitting on `$` is exact.
2. Escapes are prefix-free, so decoding left to right is exact.
3. The optional hash is the last field: a symbol has three or four fields
   after the prefix.
4. No field may be empty.

No length prefix is required.

### 3.5 Versioning

[DECIDED] The prefix is `sbr$`. There is no version field in the scheme.

[OPEN] M1: whether the scheme is versioned in the name, by the ABI version, or
by a metadata format version. [PROPOSED] An incompatible revision MUST use a
new prefix tag (for example `sbr2$`) instead of reinterpreting `sbr$`; a
consumer that does not know the tag rejects the symbol. The metadata format
version ([`modules.md`](modules.md) §7) is separate and does not appear in the
name.

### 3.6 Disambiguators

[PROPOSED] Source-level uniqueness already separates ordinary items: one
module per declared path (E2012), and one item per name and namespace per
module (E2015) ([`modules.md`](modules.md) §4.4). The decided scheme has no
namespace tag. That is sufficient only while every code-bearing symbol comes
from the value namespace.

The following have no field and are [OPEN]:

- M2: package version;
- M3: owner type for member items and generated symbols (vtables, drop glue,
  default method instances) ([`generics.md`](generics.md) G9);
- M4: the argument list beyond the 64-bit hash ([`generics.md`](generics.md)
  G15);
- M5: the instantiating package ([`generics.md`](generics.md) G8).

## 4. Instantiations and generic arguments

### 4.1 Key

[DECIDED] SIR contains no generic parameters or type variables; every
instantiation is a separate function with its own symbol
([`sir.md`](sir.md) §3.3; [`generics.md`](generics.md) §7.1).

[PROPOSED] The instantiation key is the declaration identity (package, module
path, item path) plus the ordered list of fully normalized type arguments
([`generics.md`](generics.md) §7.3). The hash field encodes the argument list;
the declaration is already in the path.

[PROPOSED] A non-generic item has no hash suffix. For a method or contract
item, the argument list includes every type argument of the enclosing
declaration or implementation, so `Pair<I32>.map` and `Pair<Text>.map` differ.
A default contract routine used by two implementations is two instantiations
([`generics.md`](generics.md) §7.1).

### 4.2 Type arguments

[PROPOSED] The encoding is canonical and injective over normalized types. It
MUST distinguish, in argument order:

- primitive types by their SABRE names;
- nominal types by package, module path and name;
- instantiated nominal types with nested arguments in order;
- array types with the evaluated length;
- slices, raw pointers, and `borrow`/`mutate` modes;
- function types with parameter modes and return type;
- contract objects by contract identity and arguments;
- `Unit` and `Never`.

It MUST NOT include:

- source spelling or aliases (expanded; [`generics.md`](generics.md) §7.3);
- associated type projections (normalized);
- regions ([`sir.md`](sir.md) §3.2);
- contract bounds (checked, not identity; [`generics.md`](generics.md) §7.3);
- target layout, size or alignment.

[OPEN] M4: the exact encoding grammar and hash function
([`generics.md`](generics.md) G15). No encoding is normative today.

### 4.3 Const arguments

[DECIDED] 0.1 has no const generic parameters ([`generics.md`](generics.md)
§10; [`const-eval.md`](const-eval.md) §2.2).

[PROPOSED] Array lengths are part of an array type and are encoded as the
evaluated integer, so `[I32; 2]` and `[I32; 3]` are distinct arguments
([`const-eval.md`](const-eval.md) §2.1).

[OPEN] M6: if const parameters are added, how a value is encoded
([`generics.md`](generics.md) G7; [`const-eval.md`](const-eval.md) C2).

### 4.4 Lifetime arguments

[DECIDED] 0.1 has no lifetime parameter syntax; regions are inferred
([`generics.md`](generics.md) §3.1).

[PROPOSED] No region or lifetime is encoded. Arguments that differ only in
inferred regions are one instantiation ([`generics.md`](generics.md) §7.3;
[`sir.md`](sir.md) §3.2).

[OPEN] M6: if explicit lifetimes are added, how they are encoded.

### 4.5 Instantiating package

[OPEN] M5. The instantiating package is not part of the symbol.

[PROPOSED] The same declaration with the same arguments in two packages
produces the same symbol. That is required for separate compilation, but it
creates duplicate definitions at link time ([`generics.md`](generics.md)
§7.5). Options recorded there are COMDAT-like merging, weak symbols, one
designated owning package, or internal linkage per package. The last option
would require a package field and a revision of the scheme.

### 4.6 Hash field

[DECIDED] The field is the first 16 hex digits of the structural type argument
encoding ([`abi.md`](abi.md)).

[PROPOSED] The digits are lowercase ASCII, fixed width 16. The field is
opaque: a demangler cannot recover the arguments from it without external
metadata.

## 5. Stability

### 5.1 Required invariants

[PROPOSED] For a given item and argument list, the symbol MUST be:

- deterministic across processes, sessions, machines and rebuilds;
- independent of compilation order, parallel scheduling, source file path,
  source location, target, build profile, optimization level and inlining
  decisions;
- independent of numeric IDs (NodeId, ItemId index, SIR index), pointer
  values, hash-map iteration order, allocation order, timestamps and random
  seeds;
- unchanged when unrelated code, modules or packages are added, removed or
  reordered;
- unchanged when an alias spelling or an inferred region changes;
- changed only by a change to the package name, module path, item path or
  normalized argument list, or by a revision of the scheme.

The symbol is a function of semantic identity, not of compiler state.

### 5.2 Forbidden inputs

| Input | Status | Reason |
| --- | --- | --- |
| source file path | forbidden | the declared module path is identity ([`modules.md`](modules.md) §2.4) |
| item index, NodeId | forbidden | changes with declaration order |
| pointer or allocation address | forbidden | not reproducible |
| hash-map iteration order | forbidden | not reproducible |
| package version | not encoded | M2 |
| instantiating package | not encoded | M5 |
| target triple | not encoded | no layout is in the name |
| compiler version | not encoded | would break separate compilation |
| generic bounds | not encoded | not identity ([`generics.md`](generics.md) §7.3) |
| regions | not encoded | erased ([`sir.md`](sir.md) §3.2) |

### 5.3 Changes across versions

[PROPOSED] The scheme is part of ABI 0.1. A change to the escape table, field
order or hash input requires an ABI version change and a metadata format
change ([`generics.md`](generics.md) §7.6). Renaming an item or module changes
its symbol; that is intended. Upgrading a package without renaming it does not
change its symbols because the version is absent; whether that is intended is
M2.

### 5.4 Hash collisions

[PROPOSED] Distinct item paths cannot collide because the full path is in the
name. A collision requires the same item path and two argument lists whose
16-hex-digit hashes agree. Handling is M4; options are to ignore it (the
linker reports a duplicate), to compare full encodings when a duplicate is
seen, or to extend the hash. No option is adopted ([`generics.md`](generics.md)
G15).

## 6. Decoding

### 6.1 Grammar

[PROPOSED] This grammar formalizes the decided form and adds the lowercase-hex
and non-empty constraints of §3 and §4:

```
mangled   = "sbr$", package, "$", module, "$", item, [ "$", inst ] ;
package   = component ;
module    = component ;
item      = component ;
inst      = hex, hex, hex, hex, hex, hex, hex, hex,
            hex, hex, hex, hex, hex, hex, hex, hex ;
component = ( plain | escape ), { plain | escape } ;
plain     = letter | digit | "-" ;
escape    = "_u" | "_d" | "_p" ;
letter    = "A" .. "Z" | "a" .. "z" ;
digit     = "0" .. "9" ;
hex       = digit | "a" .. "f" ;
```

### 6.2 Procedure

1. Check the `sbr$` prefix.
2. Split the remainder at every `$`.
3. Three fields means no hash; four fields means a hash; anything else is
   malformed.
4. If a hash is present, check that it is exactly 16 lowercase hex digits.
5. Decode each component left to right: `_u` -> `_`, `_d` -> `$`, `_p` -> `.`;
   any other `_` sequence is malformed.
6. Split the decoded module component and item component at `.`; reject empty
   segments. The package component has no dot.
7. Decoding is syntactic. It cannot check that the item exists, that the
   package exists, or that the hash matches the argument list.

### 6.3 Examples

Package names are illustrative; module and item names are from
`stdlib/core`.

| Input | Mangled | Demangled |
| --- | --- | --- |
| routine `identity` in module `core.prelude`, package `sabre` | `sbr$sabre$core_pprelude$identity` | package `sabre`; module `core.prelude`; item `identity`; no hash |
| routine `sum_array` in module `core.array`, package `sabre` | `sbr$sabre$core_parray$sum_uarray` | package `sabre`; module `core.array`; item `sum_array`; no hash |
| routine `binary_search` in module `core.sort`, package `sabre` | `sbr$sabre$core_psort$binary_usearch` | package `sabre`; module `core.sort`; item `binary_search`; no hash |
| value `MAX_BUFFER` in module `collections.hash_map`, package `sabre-collections` | `sbr$sabre-collections$collections_phash_umap$MAX_uBUFFER` | package `sabre-collections`; module `collections.hash_map`; item `MAX_BUFFER`; no hash |
| generic routine `map` in module `core.array`, package `sabre`, arguments `I32` and `[Text; 4]` | `sbr$sabre$core_parray$map$0123456789abcdef` | package `sabre`; module `core.array`; item `map`; hash `0123456789abcdef` (the hash value is illustrative; no hash function is specified, M4) |
| foreign routine `ExitProcess` | `ExitProcess` | foreign linkage name, not a SABRE symbol |

The last row is not a mangled SABRE name and is not accepted by the decoder.

## 7. Interoperability

### 7.1 What a C or FFI consumer sees

- SABRE to C: a `foreign` declaration refers to the exact C name; this is the
  supported direction ([`ffi.md`](ffi.md) §6.4).
- C to SABRE: there is no supported route. A SABRE routine uses the SABRE
  calling convention, not the C ABI, and a SABRE routine MUST NOT be handed to
  foreign code as a C callback ([`ffi.md`](ffi.md) §3.3 and §4.7). `expose` is
  not a C export.
- The mangled name contains `$` and may contain `-`; neither is a portable C
  identifier character. A C consumer that needs the symbol requires an
  assembler label or a linker alias, and still requires the SABRE calling
  convention.
- [OPEN] M7: an export or `no_mangle` mechanism.

### 7.2 Leading underscore

[DECIDED] On x86-64 Windows, C names are undecorated: no leading underscore
and no `@n` suffix. On x86-64 ELF there is no leading underscore either
([`ffi.md`](ffi.md) §6.2).

[PROPOSED] A SABRE symbol is emitted exactly as specified on both targets: no
leading underscore is added and none is removed. The name is
target-independent. `__sabre_start` and `_start` are spelled as specified;
their underscores are part of the names, not decoration. Mach-O (macOS is a
future target, not a supported one in 0.1) would require a leading underscore;
it is out of scope for the current ABI ([`abi.md`](abi.md)).

### 7.3 Length

- No limit is specified by the language.
- PE/COFF stores names longer than 8 bytes in the string table; ELF64 stores
  them in `.strtab`. Long names are representable in both.
- [OPEN] M8: implementation limits of a linker, debugger or archive tool.
  [PROPOSED] No tool truncates a symbol; a limit is an error. Truncation could
  merge distinct items.

### 7.4 Characters

[PROPOSED] The emitted alphabet is `A-Z`, `a-z`, `0-9`, `_`, `$` and `-` (the
last only from a package name), where `$` occurs only as a separator and `_`
only inside `_u`, `_d` or `_p`. The hash adds `a-f` and digits.

| Forbidden | Reason |
| --- | --- |
| NUL | terminates names in C and in object symbol tables |
| whitespace | not produced by any identifier |
| non-ASCII bytes | SABRE identifiers are ASCII ([`lexical.md`](lexical.md)) |
| `@` | SIR's symbol sigil; ELF version syntax |
| `:` `/` `\` quotes | not produced; no defined meaning |

Object formats would accept more bytes, but the language does not emit them.

### 7.5 Target independence

[PROPOSED] The name has no target component. A SABRE item has the same symbol
on Windows x64 and Linux x86-64. Layout differences do not enter the name.

## 8. Hashing and collisions

[DECIDED] When present, the hash field is 16 hex digits and is the
instantiation hash of the structural type argument encoding
([`abi.md`](abi.md)). [PROPOSED] Only an instantiation carries it; a
non-generic item has no hash suffix ([`generics.md`](generics.md) §7.5).

[PROPOSED] The full path plus a hash has these properties:

- The path alone makes different items distinct. A hash collision between two
  different items cannot happen because their paths differ.
- The hash is needed only where two symbols would otherwise be identical:
  instantiations of one item with different arguments.
- Long names are not hashed. No length limit requires shortening, and a hash
  of a long name would discard the identity a reader and the linker can
  verify. If a target limit ever forces shortening, the full name must remain
  in metadata and the shortened form must not collide; no such scheme is
  defined (M8).

[OPEN] M4: the hash function. No hash function is specified
([`generics.md`](generics.md) G15). The SHA-256 integrity hashes of
[`tooling.md`](tooling.md) are for package archives and are unrelated.

A 64-bit hash prefix can collide: the birthday bound is about 2^32 names for
a 50 percent chance, far beyond current program sizes but not zero. Whether a
compiler must detect a collision is G15. If two unmerged definitions with one
symbol are linked, the linker reports E6005 (§10).

## 9. Metadata and linker

- [DECIDED] SIR textual symbols are written `@` followed by the mangled name
  ([`sir.md`](sir.md) §10.3).
- [DECIDED] `sabrec symbols <file.sabre> [--json]` and `sabrec inspect <file>
  symbols` exist as CLI interfaces ([`tooling.md`](tooling.md)). They are NOT
  STARTED. The JSON schema is [OPEN].
- [OPEN] M9: there is no compiled-library container format. `rlib` is not a
  SABRE concept and `.rmeta` is not specified ([`modules.md`](modules.md) §7
  and §11; [`../docs/compiler-internals.md`](../docs/compiler-internals.md)).
- [PROPOSED] Any metadata artifact records, per item, the mangled symbol and
  the instantiation key, in addition to the item record fields of
  [`modules.md`](modules.md) §7. Records are deterministic and sorted.
- [OPEN] M10: no SABRE object file format is defined. [PROPOSED] An object
  records each symbol as a definition or an undefined reference; the linker
  resolves exact byte strings, case-sensitively, and never demangles.
- [PROPOSED] Link errors: unresolved is E6001; two unmerged definitions is
  E6005.
- PE: foreign names go through the import directory and IAT; no export
  directory for SABRE symbols is specified. ELF64: static by default;
  `.symtab` for internal names and `.dynsym` only when dynamic linking is
  requested.
- [OPEN] DWARF naming: whether the source name is `DW_AT_name` and the mangled
  name `DW_AT_linkage_name`, or the reverse.

## 10. Diagnostics

Identifiers follow [`diagnostics.md`](diagnostics.md). Family 6 is object file
and linker; family 2 is names and modules.

| ID | Proposed name | Severity | Meaning | Status |
| --- | --- | --- | --- | --- |
| E2015 | `duplicate-definition` | error | one name twice in one scope and namespace | existing |
| E6001 | `unresolved-symbol` | error | the linker cannot resolve a symbol | existing |
| E6005 | `duplicate-symbol` | error | two unmerged definitions of one symbol in the linked program | proposed |
| E6006 | `invalid-symbol-name` | error | a linkage or export name cannot be represented on the target | proposed |

Rules:

- E2015 catches duplicates at source level, before mangling
  ([`modules.md`](modules.md) §4.4).
- [PROPOSED] E6005 is reported by the linker. Its `structured` details carry
  the symbol and the two object locations; a note at the first definition gives
  the other location.
- [PROPOSED] E6006 applies to a future `no_mangle` or `link_name` name that is
  empty, contains NUL or whitespace, or is not representable by the target.
  Today it is unreachable from mangling: identifiers are ASCII and the scheme
  produces only representable characters.
- Non-ASCII with `no_mangle`: SABRE has no `no_mangle`, and identifiers are
  ASCII, so a non-ASCII linkage name cannot be written today. If M7 adopts a
  Text-valued attribute, that feature must define its byte encoding;
  [PROPOSED] a non-ASCII name is E6006 unless the target mapping is defined.
- [OPEN] M11: the identifier for two foreign declarations of one linkage name
  with different signatures ([`ffi.md`](ffi.md) §11).

## 11. Implementation status

No mangling is implemented in this repository. `STATUS.md` records the native
compiler, type checker, IR, object writer/linker, runtime and package manager
as NOT STARTED. There is no SIR and no `sabrec`.

| Capability | State |
| --- | --- |
| SABRE item mangling | NOT IMPLEMENTED |
| Foreign exact linkage names | NOT IMPLEMENTED; stage0 rejects `foreign` |
| Entry stub generation | NOT IMPLEMENTED; the seed has a hand-built entry RVA |
| Object symbol table | NOT IMPLEMENTED |
| Linker symbol resolution | NOT IMPLEMENTED |
| Metadata symbol records | NOT IMPLEMENTED |
| `sabrec symbols` | NOT STARTED |

The stage0 seed (`bootstrap/stage0/seed.hex`) is a hand-encoded PE32+ for
Windows x64: 45568 bytes (0xB200), fixed image base, no relocations, two
sections (`.text`, `.idata`) and seven KERNEL32 imports through a hand-built
IAT ([`../bootstrap/stage0/README.md`](../bootstrap/stage0/README.md)). It is an
interpreter for a SABRE subset, not a compiler, and it does not mangle
anything:

- It has no module system, no `foreign` blocks and no generics. `use` lines
  are skipped, `expose` is discarded, and unit names are not checked
  ([`modules.md`](modules.md) §10).
- The "symbol table" at 0x210C in `.idata` is the interpreter's runtime
  binding table for variables, not a linker symbol table
  ([`../STATUS.md`](../STATUS.md), technical debt).
- Its own routines are known by hardcoded addresses, not by symbols.
- The image ends with `.idata` at file offset 0xB200; there is no COFF symbol
  table or string table after it, and no export directory for SABRE symbols.
  The only external names are the seven imports. The PE entry point is a
  numeric RVA, not a named `__sabre_start` symbol.

Everything in §2 to §10 is specified only.

## 12. Open questions

- **M1. Versioning of the scheme.** No version field exists. Options: a new
  prefix tag on an incompatible change, an ABI version outside the name, or a
  metadata version.
- **M2. Package component.** Manifest name or source alias; is the package
  version included; do root-prefixed module paths stay as declared?
  ([`modules.md`](modules.md) §11 question 2.)
- **M3. Member and generated items.** How the owner type is encoded, and how
  vtables, drop glue and default method instances are named
  ([`generics.md`](generics.md) G9).
- **M4. Hash function and argument encoding.** The exact structural encoding,
  the hash, and whether collisions are detected
  ([`generics.md`](generics.md) G15).
- **M5. Instantiating package.** Not encoded; duplicate instances are handled
  by an undecided mechanism ([`generics.md`](generics.md) G8).
- **M6. Const and lifetime arguments.** Not expressible in 0.1; their encoding
  if added ([`generics.md`](generics.md) G7; [`const-eval.md`](const-eval.md)
  C2).
- **M7. `no_mangle` / `link_name` / export.** No attribute syntax exists;
  whether to add one, and how non-ASCII names map to target bytes
  ([`ffi.md`](ffi.md) §11 questions 4 and 10).
- **M8. Long names and toolchain limits.** No limit is specified; whether to
  shorten, and how, is open.
- **M9. Metadata container.** `rlib`/`.rmeta` has no format; where symbol and
  instantiation records live is open ([`modules.md`](modules.md) §11
  question 6).
- **M10. Object format and export table.** No SABRE object format is defined;
  whether SABRE symbols are ever exported to C is open.
- **M11. Duplicate foreign declarations.** Two declarations of one linkage
  name with different signatures have no diagnostic yet
  ([`ffi.md`](ffi.md) §11 question 14).
- **M12. Reserved runtime names.** Whether `__sabre_start` and `_start` are
  reserved against foreign declarations.
- **M13. Demangling instantiations.** The hash is opaque; whether metadata
  provides a hash-to-arguments table for diagnostics and debuggers is open.
