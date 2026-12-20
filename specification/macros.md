# Macros

Specification version 0.1.

Implementation state: not implemented. No SABRE compiler exists, and the
stage0 seed parses no meta form and expands nothing (§10; [`../STATUS.md`](../STATUS.md)).

SABRE's macro system is the meta system. There is no textual macro system, no
token-tree macro, no attribute macro, no derive macro and no procedural macro.
A macro in SABRE is a `meta routine` or a `meta { ... }` block, and "macro
expansion" means the compiler executing meta code and adding emitted
declarations to a module. [DECIDED, [`modules.md`](modules.md) §5;
[`debug-info.md`](debug-info.md) §5.4]

## 1. Scope and markers

### 1.1 Markers

Every normative point carries one marker, with the meaning used in
[`sir.md`](sir.md) §1.1:

- **[DECIDED]** - normative. An implementation MUST follow it. It means decided
  by the specification, not implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not normative,
  may change, and is not a compatibility promise.
- **[OPEN]** - unresolved. The M-numbers refer to §11. An implementation MUST
  NOT assume an answer.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposed design, not a normative
requirement.

### 1.2 The macro surface

[DECIDED] The complete macro syntax of SABRE 0.1 is the `meta_decl`
production of [`grammar.ebnf`](grammar.ebnf):

```
meta_decl = "meta", ( block | routine_decl ) ;
```

It is a top-level `declaration` and MAY be preceded by `visibility`
(`expose` or `private`). `meta` is a reserved word
([`lexical.md`](lexical.md)). No statement, expression, type or member form
contains a macro invocation.

[DECIDED] A `meta` declaration is valid only at the top level of a module. It
is not an `extend` item, a contract item, a foreign item or a statement, and
the grammar admits it in none of those positions.

`meta` names both the declaration keyword and the item namespace that
compile-time calls resolve in (§3).

### 1.3 Forms not in SABRE 0.1

The following forms are absent from the grammar. Their adoption is [OPEN]
(§11, M1-M6); none is specified here.

| Form | Status in SABRE 0.1 |
| --- | --- |
| Declarative token-tree macro definition (`macro_rules`-style) | Not in the grammar. No `$` token exists ([`lexical.md`](lexical.md)). |
| `macro` 2.0-style macro item | Not in the grammar. `macro` is not a reserved word, so it is an ordinary identifier. |
| Macro invocation `name! (...)` | Not in the grammar. `!` is the logical-not prefix operator only. |
| Token-tree matchers, fragment specifiers | Not in the grammar and no token interface exists. |
| Repetition in a matcher, separators | Not in the grammar. |
| Metavariables, metavariable expressions | `$` is not a token; there are no metavariables. |
| Transcription rules | Not specified. |
| `$crate` | No `$` token; no equivalent exists (§3.6). |
| Syntax contexts, marks, transparency levels | Not specified (§3.5). |
| Source attributes `#[...]` | No attribute syntax exists ([`mangling.md`](mangling.md) §2.4; [`ffi.md`](ffi.md) §6.3; [`lints.md`](lints.md) §5.4). `#` is not a token. |
| Derive macros, attribute macros, procedural macros | Not specified (§7). |
| Lazy token streams | Not specified; there is no token-stream interface (§6). |

[DECIDED] A source file containing `#`, `$` or `@` outside a comment, text
literal, char literal or bytes literal is ill-formed in 0.1: those characters
are not punctuation tokens in [`lexical.md`](lexical.md). Such a file MUST be
rejected by the lexer.

## 2. The meta system

Illustrative (syntactically valid SABRE; the meta API is open):

```
meta routine label() -> Text {
    give "point";
}

value POINT_NAME: Text = label();

meta {
}
```

The first declaration is a meta routine, the second evaluates a meta call in a
constant context, and the third is an anonymous meta block. What the API lets
the bodies do is specified by [`semantics.md`](semantics.md) and
[`const-eval.md`](const-eval.md) and is partly open (M7).

### 2.1 Meta routines [DECIDED]

A meta routine is declared as `meta routine name(...) -> T { ... }` at the top
level, with optional `expose` or `private`, optional generic parameters and
ordinary parameters (`routine_decl`). A `meta routine` is a `routine_decl`, so
it may be generic ([`generics.md`](generics.md) §3.2); a `meta { ... }` block
may not.

- It is an item in the `meta` namespace (§3.1).
- It is executed by the compiler, not by the SABRE runtime
  ([`semantics.md`](semantics.md), Compile-time system).
- It may inspect types through `core.meta.reflect(Type) -> TypeInfo` and return
  types, `Text`, `Bool`, integers or `Declarations` ([`semantics.md`](semantics.md)).
- Its body is a normal block. Execution is const-evaluation
  ([`const-eval.md`](const-eval.md) §3.5, §11.3): no foreign calls, I/O,
  atomics, threads or `parallel`; `unsafe` does not add capabilities
  ([`const-eval.md`](const-eval.md) §3.3, §10.1).
- In HIR, `MetaRoutine` reuses the `Routine` fields and carries no visibility of
  its own; the top-level `meta` declaration carries the visibility
  ([`hir.md`](hir.md) §4.2).

`emit` and `core.meta.reflect` are ordinary identifiers supplied by the meta
API. They are not keywords. The exact API is [OPEN] (M7; [`const-eval.md`](const-eval.md)
§13, C12; [`README.md`](README.md), Open questions).

### 2.2 Meta blocks [DECIDED]

- A `meta { ... }` block is a top-level declaration.
- It is anonymous: it adds no name to any namespace
  ([`modules.md`](modules.md) §5).
- It runs at compile time. `emit(declaration)` adds a declaration to the
  enclosing module ([`semantics.md`](semantics.md)).
- Visibility has no effect on it; it is not addressable
  ([`modules.md`](modules.md) §3.1).
- In HIR, `MetaBlock = { body: BodyId }` ([`hir.md`](hir.md) §4.2).

`emit` is a declaration-producing effect. [PROPOSED] It is available only in a
`meta` block, not in a `value` initializer ([`const-eval.md`](const-eval.md)
§3.4). The type of its argument and the exact placement rules for emitted
declarations are part of the open meta API (M7).

### 2.3 Meta values [PROPOSED]

Meta-only values are `Type`, `TypeInfo`, `Declarations` and any other type the
meta API introduces. They may be constructed, passed, stored in locals and
inspected through meta API routines, and they must be dropped before the
evaluation returns ([`const-eval.md`](const-eval.md) §3.5). They have no SIR
constant form and cannot be the result of a `value` item ([`const-eval.md`](const-eval.md) §6.10).

[DECIDED] A `value` whose evaluation produces a meta-only value is rejected
with E8006 ([`const-eval.md`](const-eval.md) §8.1).

### 2.4 Capabilities [PROPOSED]

A meta routine has the capabilities of const-eval and no others: no foreign
calls, no I/O, no atomics, no threads ([`const-eval.md`](const-eval.md) §11.3).
It obtains reflection and `emit` from the compiler host interface
([`const-eval.md`](const-eval.md) §11.2). The host implements `meta_reflect`,
and `meta_emit` inside `meta` blocks, and nothing else in the const profile
([`const-eval.md`](const-eval.md) §11.2).

## 3. Names, scoping and namespaces

### 3.1 The meta namespace [DECIDED]

SABRE has three item namespaces plus the module namespace: `type`, `value`,
`meta` and `module` ([`modules.md`](modules.md) §5). A `meta routine` introduces
a name in the `meta` namespace. A `meta { ... }` block introduces no name.

- A meta routine is callable only from a compile-time context.
- If a value and a meta routine share a name in one module, a compile-time call
  is E2020 `ambiguous-name`; a runtime call resolves only the value
  ([`modules.md`](modules.md) §5.3).
- There is no syntax that selects the meta namespace explicitly
  ([`modules.md`](modules.md) §5.3).

### 3.2 Lookup order [DECIDED]

For a compile-time call, simple-name lookup is: lexical value, then module
value or meta, then prelude value or meta. If both a value and a meta routine
have the name at the first matching scope, the call is E2020
([`modules.md`](modules.md) §4.1).

The prelude supplies the exposed type, value and meta names of
`core.prelude` unqualified. Prelude module aliases are not imported
([`modules.md`](modules.md) §4.1).

### 3.3 Visibility and export [DECIDED]

`visibility = [ "expose" | "private" ]` may precede a `meta` declaration
([`grammar.ebnf`](grammar.ebnf)). Top-level items are private to their module by
default; `expose` makes them public to every module that can reach this module
([`modules.md`](modules.md) §3.1).

- An exposed meta routine is addressable from importing modules as
  `module.name`, like an exposed routine.
- A `meta` block is not addressable; visibility on it has no effect
  ([`modules.md`](modules.md) §3.1).
- A reference to a private meta routine from another module is E2014
  `private-item`, and an exposed meta routine whose signature names a private
  type is E2016 ([`modules.md`](modules.md) §3.1, §9).

`use` imports modules, not individual items (`use_decl` in
[`grammar.ebnf`](grammar.ebnf)). A meta routine in another module is therefore
called through a module path prefix, not through an imported item name.

### 3.4 Definition site and expansion site [DECIDED]

- Names written in a meta routine body resolve at the meta routine's
  definition site, under the ordinary scoping rules of
  [`modules.md`](modules.md) §4. There is no parameter substitution of source
  text.
- Declarations produced by `emit` are resolved in the enclosing module after
  expansion, like hand-written declarations ([`modules.md`](modules.md) §4.1).
  Every meta result is name-resolved and type-checked after expansion
  ([`semantics.md`](semantics.md), Compile-time system).

[PROPOSED] Because `emit` is available only in a top-level `meta` block, an
emitted declaration is always a module-level declaration. It cannot capture a
block-local binding.

### 3.5 Hygiene

[DECIDED] SABRE 0.1 specifies no syntax contexts, no marks and no transparency
levels. An identifier in HIR is a name plus a span; there is no second
component recording which expansion produced it
([`hir.md`](hir.md) §4.1, §5.2).

- Identifiers introduced by expansion are not distinguished from hand-written
  identifiers. They share the same namespaces, follow the same shadowing rules
  and collide as E2015 `duplicate-definition` ([`modules.md`](modules.md) §4.3, §4.4).
- Spans distinguish expanded code only for diagnostics (§8).
- Whether a future token-macro system requires hygiene, and whether meta
  expansion needs a hygiene notion at all, is [OPEN] (M3).

### 3.6 `$crate` equivalent

[DECIDED] There is no `$crate` token and no macro-specific way to name the
defining package. A meta routine refers to items of its own package with
ordinary module paths, `use` aliases and the extern prelude
([`modules.md`](modules.md) §6.5). Whether a future token-macro system needs a
`$crate` equivalent is [OPEN] (M4).

## 4. Expansion

### 4.1 Position in the pipeline

[DECIDED] The documented pipeline places meta expansion after ownership and
borrow checking and before monomorphization and THIR desugaring
([`sir.md`](sir.md) §2; [`hir.md`](hir.md) §2.2; [`generics.md`](generics.md) §7.2):

```
source
  -> lexer, parser                       AST
  -> lowering and name resolution        HIR
  -> type inference and checking         typed HIR
  -> ownership, regions, borrow checking checked HIR
  -> meta expansion, monomorphization, desugaring THIR
  -> SIR construction
```

Meta calls in constant expressions are evaluated when the constant is
evaluated: array lengths during type checking, module-level `value`
initializers in dependency order ([`const-eval.md`](const-eval.md) §2, §4).

[OPEN] M8: the pipeline places declaration expansion after ownership checking,
while [`modules.md`](modules.md) §4.1 and [`semantics.md`](semantics.md) require
emitted declarations to be resolved and type-checked like hand-written code.
When emitted items become HIR owners, and whether expansion may run more than
once, is unresolved ([`hir.md`](hir.md) §12, item 2).

### 4.2 What expansion produces

[DECIDED] Expansion produces declarations, not token streams. `emit` adds a
declaration to the enclosing module, and the result is checked by the ordinary
front end: name resolution, type checking, contract conformance and ownership
apply to it exactly as to hand-written code ([`semantics.md`](semantics.md);
[`modules.md`](modules.md) §4.1).

[DECIDED] A SIR module is one source module after meta expansion and
monomorphization ([`sir.md`](sir.md) §3.1). SIR contains no unevaluated macro
form.

### 4.3 Order

- [DECIDED] Constant evaluation runs in a topological order of the constant
  dependency graph; independent constants cannot observe each other
  ([`const-eval.md`](const-eval.md) §4.2).
- [DECIDED] Expression evaluation is left to right, and `&&`/`||` short-circuit
  ([`const-eval.md`](const-eval.md) §3.2).
- [DECIDED] Statements in a `meta` block execute in source order, so `emit`
  effects are ordered by the block's execution.
- [OPEN] M8: the order of declaration expansion across modules, and whether
  one expansion's output can trigger another, is not specified.

### 4.4 Eager and lazy evaluation

[DECIDED] There is no lazy token stream and no deferred macro expansion,
because there is no macro invocation to defer. A top-level `meta` block runs
at compile time; a meta routine call in a constant expression is evaluated when
that constant context is evaluated. Nothing specifies demand-driven execution
of a `meta` block based on the use of its output.

[DECIDED] Recursion and mutual recursion in meta code are allowed. Every call
consumes a frame and counts against the depth limit; there is no tail-call
guarantee ([`const-eval.md`](const-eval.md) §6.7).

### 4.5 Depth, recursion and limits

[DECIDED] Expansion is bounded and deterministic. A documented evaluation
limit applies, and exceeding it is a compile error, never a hang. Infinite
expansion is rejected by the compiler's expansion-depth check
([`semantics.md`](semantics.md), Compile-time system).

[DECIDED] Const-eval limits are part of the machine configuration: steps, call
depth, stack bytes, heap bytes and allocation count. Exceeding one is E8002
([`const-eval.md`](const-eval.md) §6.8).

[PROPOSED] Starting const-eval defaults are 1,000,000 steps, call depth 256,
16 MiB stack, 64 MiB const heap and 65,536 allocations; they are configurable
([`const-eval.md`](const-eval.md) §6.8, C10).

[OPEN] M9: whether the expansion-depth limit is the const-eval call-depth limit
or a separate limit, and what its value is. No number is specified today.

### 4.6 Determinism [DECIDED]

For a fixed program, target and machine configuration, two evaluations of the
same constant context MUST produce the same value or the same diagnostic. No
constant may depend on allocation addresses, hash-map iteration order, file
paths, timestamps, locale, environment variables, random seeds, host pointer
width, host endianness or module compilation order
([`const-eval.md`](const-eval.md) §7.1).

## 5. Declarative token-tree macros and `macro` items

### 5.1 Declarative macros [OPEN]

SABRE 0.1 specifies no declarative token-tree macro system. The grammar has no
definition or invocation production, `$` is not a token, and no matcher,
fragment-specifier, repetition, separator, transcription or metavariable
grammar exists (§1.3). Whether to adopt one is [OPEN] (M1). If adopted, it would
need at least:

- a definition production and an invocation production in
  [`grammar.ebnf`](grammar.ebnf);
- a token-tree grammar with delimiters and fragment specifiers;
- a repetition and separator form;
- a transcription rule and a metavariable expression form;
- a hygiene model (§3.5) and an expansion order (§4.3);
- a decision on token capture (§6).

None of these is decided. An implementation MUST NOT assume a design.

### 5.2 `macro` items

[DECIDED] The grammar has no `macro` item production. `macro` is not in the
reserved-word table ([`lexical.md`](lexical.md)), so it is an ordinary
identifier and may be used as a name. A "macro 2.0-style" item does not exist
in SABRE 0.1; whether one is added is [OPEN] (M2).

### 5.3 Delimiters

[DECIDED] `(`, `)`, `{`, `}` and `[`, `]` are ordinary grammar delimiters
([`lexical.md`](lexical.md)). There is no macro-delimiter matching rule because
there is no macro invocation. `meta` uses braces for its block and for a meta
routine body.

## 6. Token capture and lazy token streams

### 6.1 No token interface [DECIDED]

A token-tree macro receives unparsed tokens, so its host parser must retain the
original token sequence for the macro argument, including delimiters and token
spellings; the macro then transcribes tokens that the host grammar may later
parse differently. A lazy token stream model defers that parsing until the
expansion is consumed.

SABRE does not do this. `meta` routines receive typed SABRE values and
declarations, not token streams (§2.1). The parser is never asked to reparse an
arbitrary token sequence produced by a macro, so it is not required to preserve
original tokens for macro arguments. No token-stream type is exposed to meta
code.

### 6.2 What the front end preserves

[DECIDED] Spans are preserved. Every HIR node has a span with a half-open byte
range in its owner's source file ([`hir.md`](hir.md) §5.2). A node produced by
meta expansion carries the span of the emitted syntax if it has one, otherwise
the span of the expansion site ([`hir.md`](hir.md) §5.2, S4).

[DECIDED] Comments and whitespace are trivia and are not preserved in HIR
([`lexical.md`](lexical.md); [`hir.md`](hir.md) §3).

### 6.3 If a token-macro system is adopted [OPEN]

Whether the parser would then have to preserve a full token stream, and whether
expansion would be lazy, is [OPEN] (M6). No such requirement exists in 0.1.

## 7. Attributes, derivation and procedural macros

### 7.1 Source attributes

[DECIDED] SABRE 0.1 has no attribute syntax. `grammar.ebnf` has no attribute
production and `#` is not a token. This is the same statement as in
[`mangling.md`](mangling.md) §2.4, [`ffi.md`](ffi.md) §6.3 and
[`lints.md`](lints.md) §5.4. SIR attributes (`attr name(constant)`) are a
compiler-internal SIR form, not source syntax, and the attribute set is open
([`sir.md`](sir.md) §10.2, §11.1; [`const-eval.md`](const-eval.md) §13, C5).

### 7.2 `cfg` and `cfg_attr`

No conditional-compilation mechanism is specified. There is no `cfg`,
`cfg_attr`, `cfg!` or target-conditional item. Whether one is added is [OPEN]
(M5).

### 7.3 Derivation

`Copy`, `Sendable` and `Shareable` are compiler-understood marker contracts
derived from structure: primitives conform, and records and variants derive
them from their fields ([`types.md`](types.md), [`generics.md`](generics.md)
§5.7). `InteriorMutable` is a proposed marker derived the same way
([`const-eval.md`](const-eval.md) §9.3, C11). This derivation is a compiler
rule, not a macro, and there is no user-extensible derive mechanism. A
user-defined derive does not exist.

### 7.4 Attribute macros and procedural macros

Attribute macros and procedural macros do not exist. There is no stable token
interface for macros: the meta API is a typed SABRE API executed by the
compiler, not a token interface (§6.1). If procedural macros are added, the
token interface, ABI, sandbox and capability model are [OPEN] (M5).

### 7.5 Lint settings

Lint settings are the only attribute-like mechanism in the design. They may be
attached to a package root, module, declaration or block, but no surface syntax
exists in 0.1; the form is [OPEN] (L1 in [`lints.md`](lints.md) §5.4; M5).
Settings in code produced by meta expansion are honored, and their spans are
mapped to the expansion site ([`lints.md`](lints.md) §5.4, §6.2).

## 8. Errors and diagnostics

### 8.1 Spans

[DECIDED] Every diagnostic carries a span as defined in
[`diagnostics.md`](diagnostics.md). For code produced by expansion:

- A node produced by a `meta` expansion carries the span of the emitted syntax
  if it has one, otherwise the span of the expansion site
  ([`hir.md`](hir.md) §5.2, S4).
- [PROPOSED] A declaration produced by meta expansion is attributed to the
  expansion site: the span of the `meta` call or `meta` block in user source,
  not the `emit` call inside the meta routine. An optional origin record points
  at the meta routine and the `emit` call; its encoding is [OPEN] (D4 in
  [`debug-info.md`](debug-info.md) §5.4, §16).
- [DECIDED] Lint settings and lint occurrences in meta-produced code use the
  mapped expansion span ([`lints.md`](lints.md) §6.2).

### 8.2 Backtraces

[PROPOSED] A const-eval error reports the call chain as related locations,
innermost first, each with a message such as "in call to `f` here". A meta
routine's frames appear in the chain. For a limit error the primary span is the
instruction that exceeded the limit and the related locations are the call
stack ([`const-eval.md`](const-eval.md) §8.2).

There is no separate macro-expansion backtrace format. Whether an expansion
origin chain (meta routine, `emit` call, emitted declaration) is recorded is
[OPEN] (M10; D4).

### 8.3 Opaque macros

`#[diagnostic::opaque]` is attribute syntax, and SABRE 0.1 has no attribute
syntax (§7.1). It does not exist and cannot be written.

[PROPOSED] Expansion-site attribution already hides the `emit` call by
default, which is the inverse of an opaque-macro mechanism: opaque macros hide
the internals of an expansion, while expansion-site attribution attributes the
result to the caller. Whether SABRE needs any suppression or attribution
control beyond spans is [OPEN] (M11).

### 8.4 Identifiers

[`diagnostics.md`](diagnostics.md) assigns diagnostic family 8 to the meta
system but registers no E8xxx identifier. The identifiers below exist in
specification documents only as proposals unless marked existing.

| ID | Name | Severity | Meaning | Status |
| --- | --- | --- | --- | --- |
| E1001 | `unexpected-token` | error | token not allowed by the grammar; every absent macro form in §1.3 | existing ([`hir.md`](hir.md) §10) |
| E2001 | `unknown-name` | error | no scope defines the name | existing ([`modules.md`](modules.md) §9) |
| E2014 | `private-item` | error | reference to a meta routine or other item not exposed | proposed ([`modules.md`](modules.md) §9) |
| E2015 | `duplicate-definition` | error | one name twice in one scope and namespace, including an emitted declaration colliding with a hand-written one | proposed ([`modules.md`](modules.md) §9) |
| E2016 | `private-type-in-public-interface` | error | an exposed meta routine's signature names a private type | proposed ([`modules.md`](modules.md) §9) |
| E2020 | `ambiguous-name` | error | value and meta routine share a name at a compile-time call | proposed ([`modules.md`](modules.md) §9) |
| E8001 | `const-eval-failed` | error | meta routine execution trapped, panicked or had undefined behavior | proposed ([`const-eval.md`](const-eval.md) §8.1) |
| E8002 | `const-eval-limit` | error | step, depth, stack, heap or allocation limit exceeded | proposed ([`const-eval.md`](const-eval.md) §8.1) |
| E8003 | `const-eval-unsupported` | error | operation unavailable in the const profile | proposed ([`const-eval.md`](const-eval.md) §8.1) |
| E8004 | `const-eval-target-dependent` | error | result depends on an unknown target property | proposed ([`const-eval.md`](const-eval.md) §8.1) |
| E8005 | `const-eval-not-constant` | error | non-meta call or read of mutable state in a constant context | proposed ([`const-eval.md`](const-eval.md) §8.1) |
| E8006 | `const-eval-invalid-result` | error | value has no constant form or the wrong type | proposed ([`const-eval.md`](const-eval.md) §8.1) |
| E8007 | `meta-expansion-limit` | error | expansion depth or expansion count exceeded | proposed by this document; not registered |
| E8008 | `meta-invalid-emit` | error | `emit` operand is not a declaration or cannot be added to the enclosing module | proposed by this document; not registered |

[PROPOSED] E8007 is used only if expansion is not already charged to the
const-eval machine, in which case E8002 covers it. E8008 covers a malformed
`emit` that is not a duplicate name (E2015) and not a type error in the emitted
declaration. Both must be added to the catalog of
[`diagnostics.md`](diagnostics.md) before use.

[PROPOSED] `structured` carries machine-readable detail, for example
`{ "limit": "expansion_depth", "used": 256, "max": 256 }` for E8007 and
`{ "reason": "not a declaration" }` for E8008.

## 9. Definition, export and metadata

### 9.1 Definitions and export [DECIDED]

- A `meta routine` is a top-level item with optional visibility; a `meta`
  block is anonymous and not addressable (§2).
- There is no separate macro definition or export mechanism: no
  `#[macro_export]`, no macro namespace outside the item namespaces, and no
  textual macro table.
- An exposed meta routine in an exposed module is addressable from a
  dependent package by the ordinary visibility rules
  ([`modules.md`](modules.md) §3.1, §6.5).
- [OPEN] M12: whether a dependent package may execute a meta routine from a
  dependency at all. Visibility and executability are separate questions; no
  document restricts execution today, and no document guarantees it either.

### 9.2 Metadata recording [PROPOSED]

No compiled-library container format is defined ([`modules.md`](modules.md)
§7). Any future metadata artifact records items in the `meta` namespace like
other items:

- item record: `namespace` `meta`, kind `meta-routine`, canonical signature,
  generic parameter count, contract conformances, defining module, visibility,
  documentation reference and source span ([`modules.md`](modules.md) §7;
  [`compiler-api.md`](compiler-api.md) §7.3);
- export map: exposed meta names per module, with the target module id;
- `DefPath` namespace `"meta"` for stable identity
  ([`incremental.md`](incremental.md) §3.2).

There is no macro-specific metadata: no token text, no matcher table, no
hygiene context, because there are no token macros. [OPEN] M12: metadata
records a signature, not a meta routine body; how a downstream package would
execute an imported meta routine is not specified.

## 10. Implementation status

Nothing in this document is implemented. No SABRE compiler exists, and no
macro form is parsed or expanded anywhere.

stage0 (`bootstrap/stage0/seed.exe`, the only runnable implementation):

- `STATUS.md` lists `meta` among the constructs stage0 does not support, and
  milestone I ("generics, contracts, meta") is NOT STARTED.
- `bootstrap/stage0/README.md` lists `meta` under "Not supported yet".
- `tests/spec/README.md` lists `meta` declarations as rejected by stage0.
- `const-eval.md` §12.2 records: "There is no `check`, no `meta`, no
  module-level constant item, no compile-time array length, and no constant
  evaluation of any expression."
- `tests/spec/README.md` records no spec case for a `meta` form.

Probes against the checked-in `seed.exe` (run from the repository root on
2026-12-20):

| Source | Result |
| --- | --- |
| `unit main() { }` | exit 0 (baseline) |
| `unit main() { meta; }` | `SABRE: parse error`, exit 1 |
| `unit main() { meta { } }` | `SABRE: parse error`, exit 1 |
| `meta { }` | `SABRE: parse error`, exit 1 |
| `meta routine f() { }` | `SABRE: parse error`, exit 1 |
| `unit main() { value meta = 1; }` | exit 0 |

The last row is a stage0 limitation, not a language rule: `meta` is a reserved
word ([`lexical.md`](lexical.md)), but stage0 does not enforce reserved words.
Every `meta` declaration and block is rejected, so no macro is parsed and none
is expanded.

## 11. Open questions

- **M1. Declarative macros.** Whether SABRE adopts a token-tree macro system,
  and if so its matcher grammar, fragment specifiers, repetition and
  separators, transcription rules, metavariable expressions and delimiters.
  Not adopted in 0.1.
- **M2. `macro` items.** Whether a `macro` 2.0-style item form is added.
  `macro` is not a reserved word today.
- **M3. Hygiene.** Whether a future token-macro system needs syntax contexts,
  marks or transparency levels, and whether meta expansion itself needs a
  hygiene notion for emitted identifiers.
- **M4. `$crate` equivalent.** Whether a token-macro system needs a way to
  refer to the defining package, and how it is spelled without `$`.
- **M5. Attributes.** Whether source attribute syntax is added, and with it
  `cfg`, `cfg_attr`, derive attributes, attribute macros and procedural
  macros. The lint-setting surface form is part of this (L1).
- **M6. Token capture.** Whether a token-macro system requires the parser to
  preserve original tokens and a lazy token stream.
- **M7. Meta API.** The exact API: `TypeInfo` fields, `Declarations`
  representation, what `emit` accepts, what a meta routine may observe and do,
  whether it may call ordinary routines, and how the API is versioned
  ([`README.md`](README.md); [`const-eval.md`](const-eval.md) §13, C12).
- **M8. Expansion point and order.** When emitted items become HIR owners,
  whether expansion runs more than once, whether output can trigger further
  expansion, and the order across modules ([`hir.md`](hir.md) §12, item 2).
- **M9. Expansion limits.** The expansion-depth limit and whether it is the
  const-eval call-depth limit; the configured defaults.
- **M10. Expansion origin.** Whether an origin chain from an emitted
  declaration to the meta routine and `emit` call is recorded, and its
  encoding (D4).
- **M11. Opaque expansions.** Whether any mechanism controls which parts of an
  expansion appear in diagnostics, given that attribute syntax does not exist.
- **M12. Cross-package meta.** Whether a dependent package may execute meta
  routines from a dependency, and how metadata would carry executable meta code
  rather than a signature.
