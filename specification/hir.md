# HIR: the resolved high-level IR

Specification version 0.1. HIR format version `hir 0.1`.

Implementation state: not implemented. `STATUS.md` records the native compiler,
the type checker and the IR as NOT STARTED; the stage0 seed parses and evaluates
a Core subset while parsing and produces no HIR (§11). This document is a design
contract for the compiler. It describes the language and the compiler
representation, not existing behavior.

HIR is the high-level intermediate representation produced by lowering the AST
and resolving names. It is a structured tree of nodes grouped by owner, with
explicit scopes, explicit parameter modes and a resolution for every path. Type
inference, ownership analysis and SIR lowering all consume it, in that order,
through the states defined in §2.2.

## 1. Scope

### 1.1 Decided, proposed, open

Every normative point carries one marker, with the meaning used in
[`sir.md`](sir.md) §1.1 and [`generics.md`](generics.md) §1.1:

- **[DECIDED]** - normative. An implementation MUST follow it. It means decided
  by this document, not implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not normative,
  may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The numbers refer to §12. An implementation MUST
  NOT assume an answer, in the same sense as the open questions in
  [`README.md`](README.md).

Inside a [PROPOSED] item, `MUST` describes the proposed design, not a
requirement of the language today. A marker on a section applies to every
point in it unless the point carries its own marker.

### 1.2 Terms

| Term | Meaning |
| --- | --- |
| AST | The parser's syntax tree. No AST node set is specified in this repository yet; `grammar.ebnf` is the normative description of surface syntax. |
| HIR | The representation defined by this document, produced by lowering the AST and resolving names. |
| owner | A module root or an item that owns one arena of HIR nodes and one `DefPath`. |
| local | A node inside one owner's arena, addressed by `LocalId`. |
| body | The statements and expressions of a function-like owner. |
| lowering | AST to HIR construction for one owner. |
| resolution | Binding every path and name to a `Res`, and every owner to a `DefPath`. |
| typed HIR | HIR plus the type checker's side tables; the nodes do not change (§9.1). |
| checked HIR | typed HIR plus the ownership side tables (§9.2). |
| THIR | The monomorphized, desugared form lowered to SIR (`sir.md` §2). |
| fingerprint | The SHA-256 of a canonical encoding of a query value (`incremental.md` §3.4, §4.1). |

### 1.3 Relationship to other documents

| Document | What it owns |
| --- | --- |
| [`grammar.ebnf`](grammar.ebnf) | surface syntax and precedence |
| [`modules.md`](modules.md) | module identity, `use`, visibility, namespaces, name resolution |
| [`generics.md`](generics.md) | generic parameters and arguments, contracts, `extend`, monomorphization |
| [`type-inference.md`](type-inference.md) | inference and checking of HIR bodies |
| [`patterns.md`](patterns.md) | pattern forms, typing, binding modes, exhaustiveness |
| [`ownership.md`](ownership.md) | parameter modes, regions, initialization, cleanup |
| [`sir.md`](sir.md) | SIR, the representation after THIR |
| [`incremental.md`](incremental.md) | query keys, `DefPath`, hashing, red-green evaluation |
| [`diagnostics.md`](diagnostics.md) | diagnostic identifiers and the JSON schema |

This document owns the shape of HIR, its node inventory, its invariants, its
visitors, its lifecycle and its textual dump. It does not restate resolution
rules from `modules.md`, typing rules from `type-inference.md` or SIR.

## 2. Purpose and boundary

### 2.1 What HIR is [DECIDED]

- HIR is the first compiler-owned representation of a SABRE program. The AST is
  syntax only; HIR fixes names, scopes, binding identities, parameter modes,
  visibility and the normalized statement forms.
- HIR is a structured tree, not a control-flow graph. Blocks, loops, `select`
  arms, `defer`/`within` scopes and `parallel` branches remain explicit
  structure. A control-flow graph with SSA values starts at THIR and SIR
  (`sir.md` §2).
- Every node carries a real source span. No node is anonymous or spanless.
- HIR is the input of type inference and the substrate on which typed HIR and
  checked HIR are built. The nodes do not change across those states; results
  are attached in side tables keyed by HIR identity (§9).
- HIR is per owner and immutable once published. This is what makes it usable
  as an incremental query value (§7).

### 2.2 Pipeline position [DECIDED]

```
source
  -> lexer, parser                                  AST
  -> lowering and name resolution                   HIR
  -> type inference and checking                    typed HIR
  -> ownership, region inference, borrow checking   checked HIR
  -> meta expansion, monomorphization, desugaring   THIR
  -> SIR construction                               SIR
  -> optimization, code generation                  machine IR
```

`HIR` in this document names the representation in all three front-end states
(HIR, typed HIR, checked HIR). `sir.md` §2 groups the resolver and type checker
as "HIR, typed" and the ownership phase as "HIR, checked"; this document
distinguishes the states but not the representation. THIR is a different
representation: monomorphic and fully desugared, with no generic parameters and
no inference variables.

### 2.3 What lowering desugars [DECIDED]

HIR normalizes syntax-level forms only. Type-directed desugaring happens after
type checking (§2.5, §9.3).

| Source form | HIR form | Notes |
| --- | --- | --- |
| `repeat { B }` | `loop(test=none)` | forever loop |
| `repeat C { B }` | `loop(test=before, condition=C)` | while-style |
| `repeat { B } until C;` | `loop(test=after, condition=C)` | do-until |
| `repeat x in E { B }` | `for_in(local=x, iterable=E, body=B)` | SABRE has no `for` keyword; this range form is its for loop |
| `select E { P => B, ... }` | `select(scrutinee=E, arms=[arm(pattern=P, body=B)])` | at least one arm |
| `attempt E` | `attempt(operand=E)` | SABRE has no `?` token; `attempt` is the propagation form |
| `defer { B }` | `defer(body=B)` plus `Cleanup::Defer` on the enclosing block | registration order recorded |
| `within x = E { B }` | `within(local=x, init=E, body=B)` plus `Cleanup::Within(x)` on `B`'s block | release at scope exit |
| `v.m(args)` | `method_call(receiver=v, name=m, args)` | callee resolved after types (§4.6) |
| `T.m(args)` | a path call, `assoc_call` or `variant_lit` | depends on whether `T` resolves to a module or a type |
| `v.f` | `field(base=v, name=f)` | field resolved after types |
| `v[i]` | `index(base=v, index=i)` | |
| `p += e` | `assign(place=p, op=add, value=e)` | the place is represented once; THIR introduces the temporary |
| `(e)` | the lowering of `e` | grouping is erased; no node |
| `unsafe { B }` | `unsafe(body=B)` | |
| `parallel { S1; S2; }` | `parallel(branches=[S1, S2])` | each top-level statement is one branch |
| `parallel x in E { B }` | `parallel_for(local=x, iterable=E, body=B)` | |
| `give e;` / `give;` | `give(value=e)` / `give(value=none)` | |
| `stop;` / `skip;` | `stop` / `skip` | |
| ordinary parameter without a mode | `mode=take` | explicit in HIR |
| `self` parameter without a mode | `mode=borrow` | explicit in HIR |
| declaration without a visibility modifier | `visibility=private` | explicit in HIR |

`&&` and `||` remain `binary` nodes with short-circuit operators; they are not
rewritten into branches in HIR. Parenthesized expressions do not survive
lowering.

Not desugared in HIR, because the desugaring needs types or ownership:

- operator overloading to contract calls (`a + b` to `Add.add(a, b)`);
- `attempt` to a `Result` match and an error cleanup chain;
- `repeat x in E` to the `Iterable` protocol;
- method and field resolution on value receivers;
- contract dispatch and dynamic calls;
- pattern decision trees and exhaustiveness checking;
- generic instantiation and monomorphization;
- `defer`/`within` cleanup entries into control-flow blocks;
- drop insertion and implicit call-site borrows.

These belong to typed HIR normalization, THIR lowering or SIR construction
(`sir.md` §11.1, [`generics.md`](generics.md) §7, [`type-inference.md`](type-inference.md) §10).

### 2.4 What resolution does [DECIDED]

Lowering resolves every name that can be resolved without types:

- **Paths.** Every `Path` node has a `Res` (§4.1). A dotted path is
  syntactically a type path; resolution decides whether it is a module path, a
  type, a variant case, an associated item or a field/method chain
  ([`modules.md`](modules.md) §4.2).
- **Namespaces.** Type, value, meta and module namespaces are kept distinct
  ([`modules.md`](modules.md) §5). A value named `Foo` does not hide a type
  named `Foo` in type position.
- **Scopes and shadowing.** Lexical scopes (block bindings, parameters,
  `self`, `repeat` item bindings, `select` pattern bindings, `within` bindings,
  generic parameters), module scope, prelude and extern prelude are applied in
  the order of [`modules.md`](modules.md) §4.1. Shadowing is allowed except for
  duplicate definitions in one scope, which are E2015.
- **Modules and imports.** `use` binds one module alias; the alias is recorded
  with its target `ModuleKey` and visibility. Re-exported aliases are followed.
- **Members.** `Type.Case` in patterns and constructors resolves to a case
  index; `Type.field` in constructors and patterns resolves to a field index.
  A member of a value receiver (`v.f`, `v.m()`) is kept as a name and resolved
  by type inference, because it depends on the receiver's type.
- **Generic parameters.** Parameters are bound in their declaration scope;
  generic arguments are attached to the path as type arguments; constraints
  are resolved paths.
- **Visibility.** Resolution records the declared visibility and rejects a
  reference to a private item from another module (E2014).
- **Modes.** Every parameter has an explicit mode. Defaults are applied as in
  §2.3.
- **Lifetimes.** HIR resolves no lifetimes: SABRE 0.1 has no lifetime syntax,
  and regions are inferred during ownership analysis ([`ownership.md`](ownership.md),
  Regions). `borrow T` and `mutate T` are recorded as types. The only elided
  form resolved here is the receiver default, `self` -> `borrow self`.
- **Owner identities.** Every owner receives a `DefPath` (§3.5) and every item
  a place in its module's tables.

Keywords and literal tokens are never names: `true`, `false`, `self` and `_`
cannot be shadowed or imported ([`modules.md`](modules.md) §4.1). `self` is a
receiver expression backed by the `self` parameter local, not a module name.

### 2.5 What HIR does not check [DECIDED]

HIR is untyped. The following are explicitly out of scope and MUST NOT be
assumed by a HIR consumer:

- type checking, unification, inference, literal typing and fallback
  ([`type-inference.md`](type-inference.md));
- `Copy`, `Sendable`, `Shareable`, contract conformance and object safety;
- whether a field or method exists on a value receiver;
- exhaustiveness and reachability of `select` arms ([`patterns.md`](patterns.md));
- definite initialization, moves, borrows, regions, drop obligations
  ([`ownership.md`](ownership.md));
- constant evaluation of array lengths and module-level `value` initializers;
- monomorphization and generic argument inference;
- layout, ABI and code generation.

A HIR node records syntax and resolution only. The one class of semantic error
that resolution itself reports is a name-resolution error (unknown, ambiguous,
private, duplicate) because it is decided by the name tables, not by types.

### 2.6 Terminology [DECIDED]

The repository uses "HIR" for the front-end representation in three places
with different emphasis:

- `sir.md` §2 uses "typed HIR" and "checked HIR" for the states after type
  checking and after ownership checking;
- `docs/compiler-internals.md` describes HIR as "the typed IR" and as a
  control-flow graph with SSA values;
- this document defines HIR as the structured, resolved tree that exists before
  type checking and is typed and checked in place.

This document is normative for the shape of HIR. The control-flow-graph and SSA
description is the shape of THIR and SIR, which come after monomorphization and
desugaring. Reconciling the older sketch is an open question (§12, item 1).

## 3. Owners, locals and identifiers

### 3.1 Owners [DECIDED]

An owner is the unit of HIR storage and of incremental invalidation. It is
either a module root or an item.

```
Owner       = { kind: OwnerKind, def_path: DefPath,
                parent: Option<OwnerId>, children: [OwnerId],
                root: LocalId, file: FileKey }

OwnerKind   = module
            | item(ItemKind)
            | synthetic(SyntheticKind)

ItemKind    = routine | unit | value | change | record | variant | contract
            | extend | foreign | foreign_routine | alias | check
            | meta_routine | meta_block

SyntheticKind = entry_stub | drop_glue | parallel_branch | ...
```

- The module owner is the root of the owner tree for one module. It holds the
  module header (when the grammar has one), the `use` declarations and the list
  of top-level item owners.
- Every top-level declaration other than `use` is a child owner of the module.
- Nested owners exist: a contract routine item, an `extend` method, an
  associated alias or binding, and a foreign routine are child owners of their
  enclosing item. A `meta` expansion MAY add child owners (§12, item 2).
- `record`, `variant` fields and cases are not owners. They are local nodes of
  their type owner, addressed by `FieldIndex` and `CaseIndex`.
- An owner has exactly one source file in 0.1: a module is one file
  ([`modules.md`](modules.md) §1, [`incremental.md`](incremental.md) §3.3).
  Meta-emitted owners use the file of their expansion site.

### 3.2 Local IDs [DECIDED]

```
OwnerId = index into the owner arena (session-local)
LocalId = index into one owner's node arena (session-local)
HirId   = { owner: OwnerId, local: LocalId }
```

- `LocalId` is dense from 0 within its owner. `LocalId 0` is the owner root
  node.
- Every node belongs to exactly one owner. Every child `HirId` stored inside an
  owner has that same owner. References that cross owners use `OwnerId`, never
  a foreign `HirId`.
- `OwnerId` and `LocalId` are in-memory identities. They are assigned by
  deterministic lowering order, but they are still arena indices and are not
  persisted (§3.4).

### 3.3 Node header [DECIDED]

Every node starts with:

```
NodeHeader  = { span: Span, parent: Option<HirId> }
```

The owner root has `parent = none`. Every other node has exactly one owning
parent (§5.1). Non-owning references (a cleanup entry naming a `defer`
statement, a `Res` naming an item) do not set `parent`.

### 3.4 Stable identity and persistence [DECIDED]

- The stable identity of an owner is its `DefPathHash`
  ([`incremental.md`](incremental.md) §3.2).
- `OwnerId`, `LocalId` and `HirId` MUST NOT appear in persisted state: no
  cache file, work-product name, fingerprint, JSON document or diagnostic
  `structured` field ([`incremental.md`](incremental.md) §3.5).
- When a fingerprint or a persisted value must name a local, it uses a
  `LocalPath`: the sequence of child-slot indices from the owner root, in the
  canonical child order of the node table. A `LocalPath` is content-derived,
  not allocation-derived. [PROPOSED]
- `Res` values encode as follows in persisted state: `item` and member targets
  by `DefPathHash`; `module` by `ModuleKey`; `local` and `generic` by
  `LocalPath`; `case` and `field` by `DefPathHash` plus index; `err` as a
  distinguished error tag. [PROPOSED]
- Diagnostic renderings use spans, never IDs. A span is stable enough for a
  human, and the diagnostic JSON already carries it
  ([`diagnostics.md`](diagnostics.md)).

### 3.5 DefPath assignment [PROPOSED]

- Every owner gets exactly one `DefPath` following
  [`incremental.md`](incremental.md) §3.2. The package name is normalized
  (`-` to `_`), the module path is declared, and the namespace is `type`,
  `value`, `meta`, `module` or `member:<type path>`.
- Child owners derive their `DefPath` from the parent and their namespace and
  name. The exact spelling of nested member paths is not decided here; it is a
  metadata-format question owned by `modules.md` §7 and `incremental.md` §3.2.
- Synthetic owners (entry stub, drop glue, parallel branch) get a
  disambiguator assigned by source order within their parent. They MUST NOT use
  an address, an allocation counter or a random value.
- DefPaths are unique in one compilation. A duplicate is a compiler defect and
  MUST be detected before hashing.

### 3.6 Out-of-band storage [DECIDED]

Nodes store their children as IDs, not inline values and not pointers:

```
statement(select) -> arms: [ArmId]
arm               -> block: BlockId
block             -> stmts: [StmtId], cleanups: [CleanupId]
```

Reasons, all of which the representation depends on:

1. Recursive node types (a block contains statements, a statement contains a
   block) need an indirection; an ID is that indirection.
2. Side tables from type checking and ownership are keyed by `HirId`. The ID is
   the only handle that survives every phase; a moved node would invalidate
   them.
3. Nodes can be visited, filtered and skipped without copying subtrees.
4. Owner arenas are independent: adding or invalidating one owner does not move
   nodes in another, so IDs in other owners stay valid.
5. Serialization and canonical encoding are deterministic: IDs are resolved to
   `LocalPath` at the boundary, and no pointer value or allocation order leaks.

The arena stores nodes by value; edges are `HirId` or `OwnerId`. Nodes contain no
references to other arenas and no pointers.

## 4. Node inventory

### 4.1 Shorthand [PROPOSED]

All IDs are owner-local unless stated. `Option<T>` is written `_` when absent.
`[T]` is an ordered list. Every node carries a `NodeHeader`, omitted below.
`Ident` is interned text plus a span. `Path` is shared by type and expression
positions.

```
Visibility  = private | public
Mode        = take | borrow | mutate
Ident       = { text: Text, span: Span }

Path        = { segments: [Ident], args: [TypeId], res: Res }
ModulePath  = { segments: [Ident], res: ModuleKey }

Res         = local(LocalId)
            | generic(LocalId)
            | item(OwnerId)
            | module(ModuleKey)
            | case(OwnerId, CaseIndex)
            | field(OwnerId, FieldIndex)
            | err
```

`Res::err` is produced only after a diagnostic was emitted for the path, or
when an enclosing node is already poisoned. It is never silent.

### 4.2 Owners and items [PROPOSED]

The item and body inventory mirrors `grammar.ebnf`; the field sets are
proposed.

```
Module          = { header: Option<ModuleHeader>, uses: [UseId], items: [OwnerId] }
ModuleHeader    = { path: ModulePath, visibility: Visibility }

Use             = { visibility: Visibility, path: ModulePath, alias: Option<Ident> }

Routine         = { visibility: Visibility, name: Ident, generics: [LocalId],
                    params: [LocalId], ret: Option<TypeId>, body: BodyId }
Unit            = { visibility: Visibility, name: Ident,
                    params: [LocalId], ret: Option<TypeId>, body: BodyId }
Value           = { visibility: Visibility, name: Ident,
                    ty: Option<TypeId>, init: ExprId }
Change          = { visibility: Visibility, name: Ident,
                    ty: Option<TypeId>, init: Option<ExprId> }

Record          = { visibility: Visibility, name: Ident, generics: [LocalId],
                    fields: [FieldId] }
Field           = { name: Ident, ty: TypeId }
Variant         = { visibility: Visibility, name: Ident, generics: [LocalId],
                    cases: [CaseId] }
Case            = { name: Ident, fields: [FieldId] }

Contract        = { visibility: Visibility, name: Ident, generics: [LocalId],
                    items: [OwnerId] }
ContractRoutine = { name: Ident, generics: [LocalId], params: [LocalId],
                    ret: Option<TypeId>, body: Option<BodyId> }
ContractAlias   = { name: Ident, ty: Option<TypeId> }

Extend          = { visibility: Visibility, target: TypeId,
                    conforms: [PathId], items: [OwnerId] }
Foreign         = { visibility: Visibility, abi: Text, items: [OwnerId] }
ForeignRoutine  = { name: Ident, params: [LocalId], ret: Option<TypeId> }
Alias           = { visibility: Visibility, name: Ident, generics: [LocalId],
                    ty: TypeId }

Check           = { name: Text, body: BodyId }
MetaRoutine     = Routine
MetaBlock       = { body: BodyId }
```

Notes:

- `ModuleHeader` is [PROPOSED] because `grammar.ebnf` has no `unit path;`
  production yet ([`modules.md`](modules.md) §2.1, §11).
- A module-level `Change` is representable in HIR even though
  [`semantics.md`](semantics.md) makes it an error; the error is reported by a
  later declaration check, not by lowering.
- `MetaRoutine` reuses the `Routine` fields without a visibility modifier of its
  own; the `meta` declaration carries the top-level visibility.
- `FieldId` and `CaseId` are local node IDs of the owning type. A field or case
  is not an owner.
- Contract items, `extend` items and foreign routines have no visibility
  modifier in the grammar. HIR stores their effective visibility, inherited
  from the enclosing declaration ([`modules.md`](modules.md) §3.1).

### 4.3 Types [PROPOSED]

```
Type = path(PathId)
     | unit
     | array(elem: TypeId, len: ExprId)
     | slice(elem: TypeId)
     | routine(params: [TypeId], ret: Option<TypeId>)
     | borrow(TypeId)
     | mutate(TypeId)
     | error
```

`array.len` is an expression of the same owner; it is not evaluated in HIR
([`const-eval.md`](const-eval.md)). `unit` is `()`. `slice` is `[T]`. `error` is
the recovery node.

### 4.4 Generics [PROPOSED]

Generic parameters are `Local` nodes of kind `generic_param`:

```
Local       = { kind: LocalKind, name: Option<Ident>,
                mode: Option<Mode>, ty: Option<TypeId>,
                mutable: Bool, constraints: [PathId] }

LocalKind   = param | self_param | let | pattern | for_item
            | within_resource | generic_param
```

`constraints` is populated only for `generic_param` and is the `conforms` list.
Generic arguments are `Path.args`, a list of types.

### 4.5 Patterns [PROPOSED]

```
Pattern = wildcard
        | lit(LiteralId)
        | binding(local: LocalId)
        | variant(path: PathId, fields: [PatternFieldId])
        | error

PatternField = { name: Option<Ident>, pattern: PatternId }
```

`binding` creates a `Local` of kind `pattern`. The binding is immutable in 0.1;
mutation of a binding is not expressible without a `mutate` binding mode, which
is not in the 0.1 grammar. `variant` covers `Type.Case` and
`Type.Case(field, name: p)`; the path resolves to a case and the field list is
checked against the declaration later. Or-patterns, rest patterns, ranges,
guards and record patterns are not in grammar 0.1 ([`patterns.md`](patterns.md)).

### 4.6 Expressions [PROPOSED]

```
Expr = path(PathId)
     | self_expr
     | lit(LiteralId)
     | unit_lit
     | array_lit(elems: [ExprId])
     | call(callee: ExprId, args: [ArgId])
     | method_call(receiver: ExprId, name: Ident, args: [ArgId])
     | assoc_call(path: PathId, name: Ident, args: [ArgId])
     | field(base: ExprId, name: Ident)
     | index(base: ExprId, index: ExprId)
     | record_lit(path: PathId, fields: [FieldInitId])
     | variant_lit(path: PathId, fields: [FieldInitId])
     | unary(op: UnaryOp, operand: ExprId)
     | binary(op: BinaryOp, lhs: ExprId, rhs: ExprId)
     | cast(operand: ExprId, ty: TypeId)
     | attempt(operand: ExprId)
     | error_expr

Arg        = { name: Option<Ident>, value: ExprId }
FieldInit  = { name: Option<Ident>, value: ExprId }
Literal    = { kind: int | float | bool | char | text | bytes, value: ... }
UnaryOp    = not | bit_not | neg | pos
BinaryOp   = or | and | eq | ne | lt | le | gt | ge
           | bit_or | bit_xor | bit_and
           | shl | shr | add | sub | mul | div | rem
```

Rules:

- `&&` and `||` are `and` and `or`; their short-circuit meaning is recorded by
  the operator, not by a rewritten tree.
- `call` covers `f(args)` where `f` is any expression. `method_call` is
  `receiver.name(args)`. `assoc_call` is `Type.name(args)` when the member is
  not a variant case. When `Type.Case(args)` resolves to a case, lowering
  produces `variant_lit`.
- `record_lit` is `Type { field: e, ... }`. `variant_lit` covers `Type.Case(...)`
  with positional and named payload fields; `name` is `_` for a positional
  field.
- `field` and `method_call` on a value receiver keep the member name; the
  resolution happens in type inference (§2.4).
- `cast` keeps the target type. `attempt` keeps its operand; the `Result`
  match is THIR work.
- Parenthesized expressions have no node. `()` is `unit_lit`; there is no
  tuple type and no tuple literal.
- `error_expr` is recovery only.

### 4.7 Statements [PROPOSED]

```
Stmt = let(local: LocalId, init: Option<ExprId>)
     | assign(place: ExprId, op: Option<AssignOp>, value: ExprId)
     | give(value: Option<ExprId>)
     | select(scrutinee: ExprId, arms: [ArmId])
     | loop(test: LoopTest, condition: Option<ExprId>, body: BlockId)
     | for_in(local: LocalId, iterable: ExprId, body: BlockId)
     | defer(body: BlockId)
     | within(local: LocalId, init: ExprId, body: BlockId)
     | unsafe(body: BlockId)
     | parallel(branches: [StmtId])
     | parallel_for(local: LocalId, iterable: ExprId, body: BlockId)
     | stop
     | skip
     | expr_stmt(ExprId)

Arm         = { pattern: PatternId, body: BlockId }
LoopTest    = none | before | after
AssignOp    = add | sub | mul | div | rem
            | bit_and | bit_or | bit_xor | shl | shr
```

- `let` covers `value x [: T] = e;`, `change x [: T] = e;` and
  `change x: T;` (`init` absent). The Local node carries the type and the
  mutability.
- `assign.place` is a `path`, `field` or `index` chain rooted at a local or
  `self_expr`, matching the grammar's `assignable`. `op` absent is plain `=`.
- `select` has at least one arm. Arms keep source order.
- `parallel.branches` are the top-level statements of the `parallel` block, in
  source order. Each branch is a child statement, not a member of an enclosing
  block.
- `stop` and `skip` have no payload.

### 4.8 Bodies and blocks [PROPOSED]

```
Body    = { owner: OwnerId, params: [LocalId], block: BlockId }
Block   = { stmts: [StmtId], cleanups: [CleanupId] }
Cleanup = defer(stmt: StmtId) | within(local: LocalId)
```

- `Body.params` are the parameter locals, `self` included when present.
- Every block is a scope. `Block.cleanups` is in registration order; execution
  is the reverse order. A `defer` statement owns its body block and is also
  named by one cleanup entry (a non-owning reference). A `within` owns its body
  block and its resource local is named by one cleanup entry.
- Nested blocks (loop bodies, arm bodies, `defer` bodies, `within` bodies,
  `unsafe` bodies, `parallel` branch bodies) are children of the statement that
  introduces them.
- `check`, `meta` block, contract default routine and `extend` method bodies are
  `Body` nodes of their owner, like routine and unit bodies.

### 4.9 Resolution kinds [PROPOSED]

| Position | Allowed `Res` |
| --- | --- |
| value expression | `local`, `item` (routine, unit, value, foreign routine, extend method, contract item), `err` |
| type position | `generic`, `item` (record, variant, contract, alias), `module` prefix, `err` |
| meta call | `item` (meta routine), `err` |
| `use` prefix | `module`, `err` |
| pattern path | `case`, `err` |
| constructor path | `case` or `item`, `err` |
| field in constructor/pattern | `field`, `err` |

`module` as a final `Res` for a value or type position is an error (E2001),
except in a path prefix, where it is consumed by the next segment.

## 5. Invariants [DECIDED]

The validator checks the following. Each has a stable identifier used in
`E5002` details and in tests.

### 5.1 Structural

- **P1 Parent consistency.** Every node has exactly one owning parent. Its
  `parent` field equals that parent. The owner root has `parent = none`.
- **P2 Owner consistency.** Every child `HirId` has the same `owner` as its
  parent. Cross-owner references use `OwnerId` and are not owning edges.
- **P3 Kind consistency.** Every child slot holds the node kind declared by the
  node table (for example, `select.arms` holds `arm` nodes only).
- **P4 Acyclicity.** The owning edges inside one owner form a tree rooted at
  `LocalId 0`; across owners they form a forest. Non-owning references may
  cross owners or form cycles; a visitor never follows them implicitly.
- **P5 Reference validity.** Every referenced `HirId` exists in its owner's
  arena; every referenced `OwnerId` exists in the owner arena. No dangling IDs.
- **P6 Block ownership.** Every statement is in exactly one block, except the
  branch statements of a `parallel`, which are owned directly by the
  `parallel` statement. Every block has exactly one owning parent. A cleanup
  entry names a `defer` statement or a `within` local of the same block's
  scope.
- **P7 Place shape.** An `assign.place` is rooted at a local or `self_expr` and
  contains only `field` and `index` projections, as the grammar restricts.
- **P8 Body ownership.** Every `Body` belongs to exactly one function-like
  owner, and `Body.owner` equals that owner.

### 5.2 Spans

- **S1 Real span.** Every node has a span with `start <= end`, a half-open byte
  range inside the owner's source file.
- **S2 No DUMMY span.** A span is never a placeholder with no source relation.
  Nodes synthesized by lowering (implicit `self` parameter, normalized loop,
  inserted cleanup) carry the span of the source construct that produced them.
- **S3 Zero width.** A zero-width span is allowed only for an empty construct
  (empty block, empty argument list, absent return type) or a point position.
  It is a real position, not a DUMMY span.
- **S4 Expansion.** A node produced by a `meta` expansion carries the span of
  the emitted syntax if it has one, otherwise the span of the expansion site.
  No span points outside the owner's file.
- **S5 Fingerprints.** Spans are excluded from fingerprints. Two owners that
  differ only in spans encode identically (§7.4).

### 5.3 Arenas

- **A1 One arena per owner.** Nodes of one owner are stored contiguously and
  indexed by `LocalId`, dense from 0.
- **A2 No moves.** A node never moves between owners. Reallocation of an arena
  never changes an ID.
- **A3 Frozen after publish.** After the owner query returns, the arena is
  immutable. Later phases attach results in side tables (§7.3).
- **A4 No deletion.** Nodes are not removed. Recovery uses `error` nodes, so
  IDs and child slots stay stable.
- **A5 Deterministic allocation.** Allocation order is source order and then
  the fixed child order of the node table. It never depends on hash-map
  iteration, pointer values or parallel scheduling.
- **A6 No foreign pointers.** Arena nodes contain IDs, spans, interned symbols
  and scalars only. They contain no pointers or references into other arenas.

### 5.4 Resolution

- **R1 Total resolution.** Every `Path` has a `Res`. `err` appears only after a
  diagnostic was emitted, or under a parent that is already `err`.
- **R2 Namespace.** A `Res` is legal for the position (§4.9).
- **R3 Module aliases.** Aliases in one module are unique (E2013,
  [`modules.md`](modules.md) §3.4).
- **R4 Item names.** One name per scope and namespace (E2015).
- **R5 Privacy.** No `Res` names a private item from another module (E2014).
- **R6 Local scope.** `local` resolves to a `Local` of the same owner that is
  in scope at the reference.
- **R7 Generic scope.** `generic` resolves to a `generic_param` local that is in
  scope at the reference.
- **R8 Member index.** `case` and `field` indices are in range of the named
  declaration.
- **R9 Target kind.** `item` and `module` never name a body, block or other
  non-item owner.
- **R10 DefPath uniqueness.** No two owners share a `DefPath`.

### 5.5 Validator policy [DECIDED]

- The validator runs after lowering, before an owner is published, and again
  after loading any persisted HIR.
- A failure is a compiler defect. It is reported as E5002 (§10) with the
  invariant identifier, the owner `DefPath` and the `LocalPath`. The compiler
  MUST NOT continue to type checking or code generation with invalid HIR.
- The validator is not a substitute for resolution's own diagnostics: a
  well-formed HIR may still contain `err` resolutions that already produced
  user-facing errors.

## 6. Visitors [DECIDED]

### 6.1 Immutable visitor [DECIDED]

- An immutable visitor takes `&HirOwner` plus read-only context (the owner map)
  and returns nothing but its accumulated state.
- Each `visit_<kind>` has a `walk_<kind>` default that visits the children of
  that node in the order of the node table. A visitor overrides only the kinds
  it needs.
- Returning `Skip` from `visit_<kind>` stops descent into that node; the node
  itself has been visited.
- A visitor MUST visit each node at most once per walk and MUST NOT retain
  references into an owner across owners.
- Immutable visitors are used by the dump printer, lints, type inference,
  ownership analysis and tools.

### 6.2 Mutable visitor [DECIDED]

- A mutable visitor takes `&mut HirOwner` and may rewrite node fields.
- It is allowed only during lowering and finalization, before the owner is
  published. After publish there is no mutable HIR visitor: later phases write
  side tables keyed by `HirId` (§7.3).
- A mutable pass MUST preserve every invariant of §5 or re-run the validator
  before publish.
- A mutable pass MUST NOT change `OwnerId`, `LocalId` or the owning parent of a
  node. Replacing a child means replacing the content at the same slot, not
  re-parenting.

### 6.3 Traversal order [DECIDED]

- Owners are visited in source order: module owner first, then its child owners
  in declaration order, recursively.
- Within an owner, the default order is source order (the order of the child
  lists).
- A visitor that reasons about execution MUST traverse a body in execution
  order, and execution order MUST be an RPO-consistent order of the body's
  structured control-flow graph:

  **CFG construction.** Blocks and statements induce these edges:
  - a block enters at its first statement; a falling-through statement
    continues with the next one; the last statement exits the block;
  - `select` enters the scrutinee, then each arm block in source order; each
    arm's normal exit joins after the select. A non-exhaustive select has an
    extra failure edge to a virtual `select_fail` node; in well-typed HIR that
    edge is unreachable, because exhaustiveness is checked by type checking;
  - `loop` has a header; `before` tests the condition before the body, `after`
    tests it after the body, `none` omits it; the body exit returns to the
    header; `stop` targets the loop exit and `skip` the continue point;
  - `for_in` and `parallel_for` enter the iterable, then the body, then the
    protocol exit; `stop` and `skip` target the loop exit and continue point;
  - `parallel` forks into each branch in source order and joins after all of
    them;
  - `attempt` has a success edge to the continuation and an error edge into
    the enclosing cleanup chain;
  - `give`, `stop` and `skip` leave the normal flow and enter their cleanup
    chains;
  - `defer` and `within` bodies are reached only from the cleanup edges of
    their scope, in reverse registration order;
  - a block's normal exit and every early exit reach the cleanup chain of
    every scope they leave.

  **RPO.** Reverse post-order of a depth-first search from the body entry,
  with successors taken in the order above, reversed. It is deterministic.
  Nodes not reachable from the entry are appended in source order, so every
  body node is visited exactly once. A node is visited before its reachable
  successors except across a back edge.

- A visitor that only needs syntax or diagnostics MAY use source order. A
  visitor that claims execution order, including definite-initialization and
  borrow checking, MUST use the RPO. The RPO is also the required order for
  any pass whose result would otherwise depend on traversal order.

### 6.4 Nested items [DECIDED]

- A visitor walking one owner does not descend into child owners by default. A
  nested item is filtered by `should_visit_nested_owner(kind)`; when it returns
  true, the visitor enters the child owner with a fresh traversal state.
- `Res::item` targets are never followed by a body visitor; resolution edges
  are not owning edges.
- Module-wide tools (lints, documentation, dump of a whole module) start at the
  module owner and explicitly request nested owners.

### 6.5 Determinism [DECIDED]

The same HIR produces the same visit order. No visitor iterates a hash map, and
no parallel visitation may change the observable order. Visitors that
accumulate diagnostics emit them in visit order; the diagnostic renderer sorts
by file, byte offset and ID at the boundary ([`diagnostics.md`](diagnostics.md)).

## 7. Lifecycle

### 7.1 AST to HIR per owner [DECIDED]

Lowering is per owner and has no global mutable state:

1. The build scans the package, indexes modules by declared path and resolves
   imports ([`modules.md`](modules.md) §2.4, §6).
2. For a module owner: lower the module header (when present) and every `use`
   declaration; create one child owner per top-level item in source order.
3. For an item owner: lower the item header and signature, then its contents.
   Type declarations lower their fields and cases; contract and `extend`
   declarations create child owners for their items.
4. For a function-like owner: lower the parameter list (apply mode defaults),
   then the body. Lower blocks, statements and expressions in source order.
   Create a `Local` node for every binding as it enters scope. Resolve paths as
   they are created: module and item scopes are complete before the body is
   lowered, and a local scope contains the bindings declared before the
   reference.
5. Apply normalization and desugaring of §2.3. Register cleanup entries in
   the scope where the `defer`/`within` appears.
6. Apply defaults: visibility `private`, ordinary parameter mode `take`, `self`
   mode `borrow`.
7. Validate §5. Publish the owner.

Lowering reads other owners only through the module index, name tables and their
`DefPath`s, never through their HIR bodies. Resolution errors are emitted once,
at the path that caused them; lowering then inserts `Res::err` or an `error`
node and continues.

### 7.2 Query API [PROPOSED]

In-memory (`HirMap`):

```
owner(OwnerId) -> &HirOwner
owner_def_path(OwnerId) -> &DefPath
owner_parent(OwnerId) -> Option<OwnerId>
owner_children(OwnerId) -> &[OwnerId]
body(OwnerId) -> Option<&Body>
find_by_def_path(DefPathHash) -> Option<OwnerId>
module_items(ModuleKey) -> &[OwnerId]
```

In the incremental database, following the query model of
[`incremental.md`](incremental.md) §2:

| Kind | Key | Value |
| --- | --- | --- |
| `hir_module` | `ModuleKey` | module owner and item table |
| `hir_owner` | `DefPathHash` | one owner's HIR |
| `hir_body` | `DefPathHash` | one body |
| `hir_fingerprint` | `DefPathHash` | fingerprint of one owner (projection) |

The query names are proposed; the exact query granularity is open
([`incremental.md`](incremental.md) I4). `hir_owner` depends on `parse_file`,
`module_index` and `resolve_module`. It MUST NOT depend on `check_body`,
`type_of` or any ownership query. The dependency direction is one way:
type checking reads HIR, never the reverse.

### 7.3 Freezing and side tables [DECIDED]

- After `hir_owner` returns, the owner is frozen.
- Type inference writes `TypeckResults` keyed by `HirId`: expression and
  pattern types, resolved member targets, adjustments, literal types, node
  types.
- Ownership writes `OwnershipResults` keyed by `HirId`: borrow regions, loans,
  move and initialization facts, drop flags.
- Side tables are immutable once their query returns. They never contain
  inference variables outside their producing query
  ([`type-inference.md`](type-inference.md) §10.4).

### 7.4 Hashing and fingerprints [DECIDED algorithm, PROPOSED encoding]

A HIR fingerprint is the SHA-256 of the canonical encoding of one owner
([`incremental.md`](incremental.md) §3.4, §4.1). The encoding rules:

- **Covered:** owner kind; the owner's `DefPath`; every node reachable from the
  owner root in canonical child order; node kind tags; scalar fields (names,
  modes, visibility, mutability, literal kind and value, generic parameter
  constraints, statement kinds, cleanup kinds and order, loop test kind);
  resolutions; child owner references.
- **Excluded:** spans; file keys; `OwnerId` and `LocalId` values; `parent`
  fields; arena order; interning order; hash-map iteration order; source text.
- **References:** `Res::item`, `Res::case` and `Res::field` encode the target's
  `DefPathHash` (plus the case/field index); `Res::module` encodes its
  `ModuleKey`; `Res::local` and `Res::generic` encode a `LocalPath`; `Res::err`
  encodes a distinguished error tag.
- **Child owners:** encoded as their `DefPathHash`, never inlined. A change
  inside a nested item does not change its parent's encoding, but adding,
  removing or renaming a child does, because the parent's HIR lists it.
- **Errors:** an `error` node or `err` resolution encodes the diagnostic
  identifiers and their structured fields it already produced, so a replayed
  error is identical to a computed one ([`incremental.md`](incremental.md)
  §4.1).
- **Values:** integers little-endian; text length-prefixed UTF-8; sequences
  length-prefixed; options tag 0/1; node tags assigned once by the node table
  and never reused.

Consequences:

- A span-only edit does not invalidate a dependent: the fingerprint is equal
  and the node is promoted green ([`incremental.md`](incremental.md) §4.3).
- A rename of a referenced item changes its `DefPathHash` and therefore the
  fingerprints of every owner whose HIR references it. This is conservative
  and correct.
- Fingerprints are compared in full. A truncated hash is only an index or a
  display name ([`incremental.md`](incremental.md) §3.4).
- A HIR value that cannot be canonically encoded has no fingerprint and is not
  persisted.

The HIR format version is independent of the language version and of the
diagnostic schema. A change to the dump grammar or to the canonical encoding
bumps `hir 0.1`. Readers MUST reject a major version they do not know.

### 7.5 Invalidation [DECIDED]

- A change to a source file invalidates every owner lowered from it. The
  per-file parse query is the input; owner fingerprints then decide which
  results actually changed.
- A change to an imported module's name tables invalidates the module owner's
  `use` resolutions and every owner whose `Res` encoded an affected
  `DefPathHash`.
- A change in a nested item never invalidates its parent through the nested
  item's body; the parent is invalidated only if the child list, name or
  signature changes.
- Type-checking results never invalidate HIR (no reverse dependency).

## 8. Textual dump

### 8.1 Encoding and canonical layout [DECIDED]

- ASCII only, UTF-8 encoding. Non-ASCII text and char content is escaped as in
  [`sir.md`](sir.md) §10.1.
- LF line endings, one trailing newline at end of file.
- 4 spaces per nesting level. No tabs, no trailing whitespace.
- No timestamps, absolute paths, memory addresses or hash-map iteration order.
- The first line is `hir 0.1`. The second is `module <module key>`.
- Owners are printed in source order, one blank line before each owner.

### 8.2 Node syntax [PROPOSED]

The dump is an S-expression tree, one owner per top-level form:

```
dump        = header, { owner } ;
header      = "hir 0.1", NL, "module ", module_key, NL ;
owner       = NL, "owner ", def_path, NL, node ;
node        = "(", kind, { " ", scalar }, { NL, indent, node }, ")" ;
scalar      = name, "=", value ;
```

Printer rules:

- A node with no children prints on one line: `(kind name=value ...)`.
- A node with children prints `(kind name=value ...`, then each child on its
  own line indented one level, and closes with `)` immediately after the last
  child.
- Scalar fields print in the order of the node table. An absent optional
  scalar prints `_`. An empty list-valued field, scalar or child, produces no
  output.
- Child nodes print in node-table order with no field wrappers. A child list
  is flattened; the node table defines the order and the kind of each child, so
  no field name is needed to parse the dump.
- `value` rendering: identifiers bare when they match the identifier grammar,
  text always quoted with SABRE escapes, integers decimal, booleans
  `true`/`false`, lists `[a,b,c]` without spaces. A `module key` renders as
  `<package>@<version>:<dotted module path>`.
- `res` rendering: `local:<name>#<ordinal>`, `generic:<name>#<ordinal>`,
  `item:"<DefPath>"`, `module:"<ModuleKey>"`, `case:"<DefPath>#<index>"`,
  `field:"<DefPath>#<index>"`, `err`. The ordinal is the source-order position
  among same-name locals of the owner; it is a display form, not the persisted
  identity.
- Spans are omitted by default. `--spans` appends `span=<relative path>:<line>:<column>-<line>:<column>`
  as the last scalar of the node. Paths are relative to the package root.
- Local IDs are omitted by default. `--ids` appends `@<local>` after the node
  kind. A dump with `--ids` is a debugging aid, not a golden file.

### 8.3 Canonical rules [DECIDED]

- Child order is the owning child order of the node table, never arena order in
  a hash map.
- One node starts per line; a list with no children is absent, not `()`.
- Text is escaped identically on every platform.
- The dump is a pure function of the HIR: same owner, same bytes.

### 8.4 Example [PROPOSED, illustrative]

Source, a complete valid SABRE program:

```
unit main() {
    change n = 0;
    repeat n < 3 {
        n += 1;
    }
    defer {
        n = 0;
    }
    select n {
        0 => { }
        _ => { }
    }
    give;
}
```

Dump (the package name and version are illustrative; `local:n#0` is the only
local):

```
hir 0.1
module app@0.1.0:app.main

owner sbr:app@0.1.0/app.main::value:main
(unit name=main
    (body
        (block
            (let
                (local kind=let name=n mutable=true)
                (lit kind=int value=0))
            (loop test=before
                (binary op=lt
                    (path segments=[n] res=local:n#0)
                    (lit kind=int value=3))
                (block
                    (assign op=add
                        (path segments=[n] res=local:n#0)
                        (lit kind=int value=1))))
            (defer
                (block
                    (assign op=_
                        (path segments=[n] res=local:n#0)
                        (lit kind=int value=0))))
            (select
                (path segments=[n] res=local:n#0)
                (arm
                    (lit kind=int value=0)
                    (block))
                (arm
                    (wildcard)
                    (block)))
            (give value=_)
            (defer stmt=2))))
```

`defer stmt=2` names the third statement of the enclosing block (the `defer`),
not an arena ID.

### 8.5 Golden files [PROPOSED]

- Golden files live next to HIR test cases, one dump per case:
  `tests/hir/<case>/<name>.hir`.
- Comparison is byte-exact after normalizing CRLF to LF. Nothing else is
  normalized: no whitespace trimming and no ID renumbering.
- The `hir 0.1` line is part of every golden file. A format change bumps the
  version and updates all golden files in one reviewed change.
- A golden file is regenerated by the canonical printer and reviewed as a
  diff. Hand-editing is not allowed.
- A JSON form is not specified. `sabrec ir --json` exists as a CLI promise
  ([`tooling.md`](tooling.md)) but has no schema ([`sir.md`](sir.md) §10.6, O10).

## 9. Consumers

### 9.1 Type inference [DECIDED boundary]

[`type-inference.md`](type-inference.md) owns the rules. The HIR contract:

- `check_body(DefPathHash)` reads one body from one `HirOwner`, creates exactly
  one inference context, checks the body, and returns typed HIR plus the
  diagnostics of that body ([`incremental.md`](incremental.md) §2.6).
- Type inference fills `TypeckResults` keyed by `HirId`: expression and
  pattern types, resolved field and method targets, literal types,
  adjustments, and the type of every node it checked.
- It resolves the member names HIR deliberately left unresolved: fields and
  methods on value receivers (§2.4).
- It checks patterns against the scrutinee type, evaluates array lengths with
  the const-eval machine, applies literal typing and per-statement fallback,
  discharges contract obligations, and reports exhaustiveness.
- It MUST NOT mutate HIR structure. It MUST NOT leave an inference variable in
  any HIR node or in any query result: unresolved variables become the error
  type in the side table ([`type-inference.md`](type-inference.md) §8.3,
  §10.4).
- No inference state crosses a query boundary. Keys are canonical and contain
  no inference variables, snapshots or region indices.

### 9.2 Ownership [DECIDED boundary]

[`ownership.md`](ownership.md) and [`memory-model.md`](memory-model.md) own the
rules. The HIR contract:

- The ownership phase reads typed HIR and `TypeckResults`. It runs region
  inference and borrow checking per body over the RPO traversal (§6.3), and
  writes `OwnershipResults` keyed by `HirId`: one region per borrow value,
  loans, move and initialization facts, and drop obligations.
- HIR supplies the scopes: every block, the cleanup entries in registration
  order, loop and arm structure, and the explicit parameter modes.
- The result is checked HIR: same nodes, more side tables.

### 9.3 THIR and monomorphization [DECIDED boundary]

- After meta expansion and monomorphization
  ([`generics.md`](generics.md) §7.2), type-directed desugaring produces THIR:
  `attempt` becomes a `Result` match and an error cleanup chain; `repeat x in E`
  becomes the `Iterable` protocol; operators become contract calls or primitive
  operations; method calls become resolved calls; patterns become decision
  trees ([`patterns.md`](patterns.md), Lowering notes); `defer`/`within`
  entries become cleanup blocks.
- THIR is keyed by `DefPathHash` plus the instantiation argument hash
  ([`incremental.md`](incremental.md) §2.6). It has no generic parameters and no
  inference variables.

### 9.4 SIR lowering [DECIDED boundary]

[`sir.md`](sir.md) §11.1 owns the lowering. HIR facts that SIR construction
consumes:

- named fields and named pattern fields are already resolved to declaration
  indices;
- parameter modes are explicit;
- scopes and cleanup registration order are explicit;
- borrow regions were recorded by the ownership phase;
- `self` is an ordinary first parameter.

HIR does not survive into SIR. After THIR lowering, no HIR node is referenced;
spans are carried as debug metadata only.

## 10. Diagnostics

Identifiers follow [`diagnostics.md`](diagnostics.md). "Existing" means the
identifier is already named there; "proposed" means it must be added to that
document and its catalog before use.

| ID | Name | Severity | Emitted at | Status |
| --- | --- | --- | --- | --- |
| E1001 | `unexpected-token` | error | parser, before HIR | existing |
| E2001 | `unknown-name` | error | resolution | existing |
| E2002 | `pattern-path-not-variant-case` | error | pattern resolution | proposed in `patterns.md` |
| E2003 | `pattern-path-ambiguous` | error | pattern resolution | proposed in `patterns.md` |
| E2010 | `module-not-found` | error | module resolution | proposed in `modules.md` |
| E2011 | `private-module` | error | module resolution | proposed in `modules.md` |
| E2012 | `duplicate-module` | error | module resolution | proposed in `modules.md` |
| E2013 | `duplicate-import` | error | module resolution | proposed in `modules.md` |
| E2014 | `private-item` | error | resolution | proposed in `modules.md` |
| E2015 | `duplicate-definition` | error | resolution | proposed in `modules.md` |
| E2016 | `private-type-in-public-interface` | error | module/visibility check | proposed in `modules.md` |
| E2017 | `initialization-cycle` | error | constant resolution | proposed in `modules.md` |
| E2018 | `main-unit-missing` | error | entry selection | proposed in `modules.md` |
| E2019 | `main-unit-duplicate` | error | entry selection | proposed in `modules.md` |
| E2020 | `ambiguous-name` | error | resolution | proposed in `modules.md` |
| W2010 | `module-path-mismatch` | warning | module scan | proposed in `modules.md` |
| W2011 | `orphan-module` | warning | module scan | proposed in `modules.md` |
| W2012 | `package-shadowed` | warning | module resolution | proposed in `modules.md` |
| E5002 | `hir-invariant` | error | HIR validator | proposed here |

Notes:

- HIR lowering introduces no new user-facing name error of its own. Family 2
  already covers unknown, ambiguous, private and duplicate names; family 3
  covers types, which HIR does not check.
- E5002 is an internal compiler defect: a HIR invariant of §5 is violated. Its
  `structured` field SHOULD carry the invariant identifier, the owner
  `DefPath` and the `LocalPath`. It is never a user error, and the compiler
  MUST NOT emit code after it.
- The stage0 seed emits no identifiers at all; it prints `SABRE: parse error`
  and exits 1 on most error paths, and `SABRE: io error` with exit 2 for I/O
  failures ([`modules.md`](modules.md) §9).

## 11. Implementation status

What exists today:

- **stage0 seed** (`bootstrap/stage0/seed.hex`): no HIR. The seed is a
  hand-encoded PE32+ interpreter for Windows x64 that parses and evaluates a
  SABRE Core subset while parsing. Its parser is a recursive-descent, AST-like
  parser (`parse_program`, `parse_block`, `parse_statement`, `parse_expr`,
  `parse_top`), but it materializes no AST: there is no AST node type, no HIR,
  no IR and no object file. Name handling is a flat 32-entry binding table
  scanned newest-first; there is no resolver. Type annotations are parsed and
  ignored; every value is a 64-bit integer. The subset has basic records and
  variants and `defer`/`unsafe` blocks, but no contracts, generics, module
  resolution, `within`, `parallel` or meta (`STATUS.md`,
  `bootstrap/stage0/README.md`).
- **Native compiler** (`compiler/`): IN DEVELOPMENT for the front end
  (`STATUS.md`). `compiler/src/hir.sabre` lowers AST nodes to HIR kind arrays
  (`hir_lower`, `hir_kind_of`, `hir_jump_kind`); it does no name resolution and
  no type checking. `selfhost/ir/` is planned and empty.
- **Type checker and IR**: the type checker is NOT STARTED (`STATUS.md`); the
  HIR stage has only the lowering helpers above, with no full IR data model,
  builder, verifier or printer.
- **`sabrec ast` and `sabrec ir`**: specified CLI surfaces
  ([`tooling.md`](tooling.md)); the CLI is NOT STARTED.
- The stage0 test suites recorded in `STATUS.md` cover the Core subset the seed
  interprets. They do not test HIR: the lowering helpers in `compiler/src/hir.sabre`
  have no test of their output.

Specified in 0.1 but not implemented: everything in this document. No HIR
owner, node, visitor, dump or fingerprint exists anywhere in the repository.

## 12. Open questions

1. **HIR shape.** This document defines HIR as a structured tree and puts the
   CFG/SSA form at THIR/SIR. `docs/compiler-internals.md` calls HIR "the typed
   IR" and a control-flow graph with SSA values. Which description is kept, and
   whether HIR ever becomes a CFG before THIR, is open.
2. **Meta expansion point.** `sir.md` §2 puts meta expansion after ownership
   checking; `modules.md` §4.1 and `semantics.md` say meta-emitted declarations
   are resolved and type-checked like hand-written code. When emitted items
   become HIR owners, and whether expansion can run more than once, is open.
3. **HIR persistence.** Whether HIR owners are persisted query values or always
   recomputed from the AST, and what stability the canonical encoding needs,
   is open ([`incremental.md`](incremental.md) I4).
4. **Local identity.** `LocalPath` is proposed for persisted references to
   locals. Whether any artifact outside a fingerprint needs a local identity,
   and whether a structural path or a name-and-ordinal form is preferred, is
   open.
5. **Dump format.** The S-expression syntax is proposed. Whether a JSON form is
   required for `sabrec ir --json`, and what schema it would use, is open
   ([`sir.md`](sir.md) O10).
6. **Span provenance.** Whether a span needs a kind (source, expansion,
   synthesized) in addition to its byte range, and how expansion spans compose,
   is open.
7. **Normalization split.** Which forms are normalized in HIR rather than in
   typed HIR or THIR. This document keeps `for_in`, `attempt`, operators and
   method names for later phases; a more aggressive HIR is possible.
8. **Cleanup representation.** This document records `defer`/`within` entries in
   HIR block scopes. Whether they should appear only in THIR, or be lowered to
   explicit blocks earlier, is open.
9. **`check` and `meta` owners.** This document treats a `check` block and a
   `meta` block as function-like owners with bodies. Whether they should be
   owners or children of the module owner is open.
10. **Error nodes.** Whether `error` nodes appear in golden dumps, and how much
    of a diagnostic they carry.
11. **Module headers and imports.** `grammar.ebnf` has no `unit path;` form;
    whether the module header and `use` items are HIR nodes or are consumed by
    resolution before HIR is open ([`modules.md`](modules.md) §11).
12. **Owner granularity.** One owner per item is proposed. Whether a group of
    declarations or a whole module should be one owner affects incremental
    invalidation and the query key set.
13. **RPO details.** The structured CFG, the handling of cleanup blocks,
    unreachable code and `give` inside `defer` (open as [`sir.md`](sir.md) O5)
    need a final rule before the RPO can be called normative.
14. **Hash width.** `DefPathHash` is proposed at 128 bits; the exact width and
    truncation rules are open ([`incremental.md`](incremental.md) I1).
15. **Typed HIR as an artifact.** Whether typed or checked HIR is the
    incremental cache artifact, or only its fingerprint is, parallels
    [`sir.md`](sir.md) O17.
