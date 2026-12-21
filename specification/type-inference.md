# Type inference and checking

Specification version 0.1.

Implementation state: not implemented. `STATUS.md` records the type checker as
NOT STARTED; the stage0 seed has no type checker at all and parses type
annotations only to ignore them (§13). This document is a design contract for
the compiler. It describes the language, not existing behavior.

This document owns inference variables and unification, bidirectional
expression checking, literal typing, fallback, obligation discharge, the
boundary between type inference and region inference, and the error-recovery
rules of the type checker. It does not restate the type system
([`types.md`](types.md)), generics and contracts ([`generics.md`](generics.md)),
ownership and regions ([`ownership.md`](ownership.md)), pattern typing
([`patterns.md`](patterns.md)) or the IR ([`sir.md`](sir.md)).

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.

## 1. Scope

### 1.1 Decided, proposed, open

Every normative point carries one marker, with the meaning used in
[`generics.md`](generics.md) §1.1 and [`sir.md`](sir.md) §1.1:

- **[DECIDED]** - normative. An implementation MUST follow it. It means decided
  by this document, not implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not normative,
  may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The T-numbers refer to §14. An implementation MUST
  NOT assume an answer, in the same sense as the open questions in
  [`README.md`](README.md).

Inside a [PROPOSED] item, `MUST` describes the proposed design, not a
requirement of the language today.

### 1.2 Relationship to other documents

| Document | Owns |
| --- | --- |
| [`types.md`](types.md) | the type system, the subtype relation, conversions, numeric semantics; it states the decided limits of inference |
| [`generics.md`](generics.md) | generic parameters, arguments, contracts, monomorphization, method resolution, coherence |
| [`ownership.md`](ownership.md) | ownership, borrows, parameter modes, regions, initialization, cleanup |
| [`memory-model.md`](memory-model.md) | what a borrow is, validity, lifetimes, the data-race guarantee |
| [`patterns.md`](patterns.md) | pattern forms, pattern typing, binding modes, exhaustiveness |
| [`semantics.md`](semantics.md) | declarations, statements, expression meanings, evaluation order |
| [`const-eval.md`](const-eval.md) | array lengths, constant evaluation, error types in constant positions |
| [`sir.md`](sir.md) | the pipeline, region-erased types, and where borrow checking runs |
| [`incremental.md`](incremental.md) | the query model whose boundary §10.4 defines |
| [`diagnostics.md`](diagnostics.md) | identifier scheme and the shape of a diagnostic |

This document decides no type-system rule that belongs to those documents. A
marker of the form [DECIDED, `types.md`] cites a decision made there.

### 1.3 Terms

| Term | Meaning |
| --- | --- |
| inference context | the mutable table and worklists used while checking one body |
| inference variable | a placeholder for an unknown type, region or constant |
| rigid parameter | a generic parameter inside its own declaration; it is a distinct type, not a variable |
| substitution | a map from generic parameters to types |
| unification | equating two types by binding inference variables |
| expectation | the type an expression is checked against |
| obligation | a deferred conformance or normalization goal |
| snapshot | a saved state of the inference context, used for rollback |
| probe | a question about the current state that does not commit a binding |
| fallback | the default assigned to an unresolved numeric variable |
| error type | the compiler-internal type that absorbs errors |
| query boundary | the edge between a memoized query and its caller (`incremental.md` §2.1) |

## 2. Inference contexts and variables

### 2.1 One context per body

[PROPOSED] Exactly one inference context exists per checked body: a `routine`,
`unit`, `meta routine`, `check` block, contract default routine or `extend`
method. No context is shared between bodies.

- [DECIDED, `types.md`] Inference never looks at later statements or other
  functions. There is no whole-program inference.
- [PROPOSED] Each statement is checked to completion, including fallback
  (§8.1), before the next statement begins. A later statement never constrains
  an earlier binding.
- [PROPOSED] Declaration signatures are checked without an inference context.
  [DECIDED, `types.md`] Routine parameter and return types are always written
  explicitly.

Consequence: in

```
value x = 1;
value y: U8 = x;
```

`x` is `I32` before the second statement is checked, so the second statement is
E3001. The correct program annotates `x`: `value x: U8 = 1;`.

### 2.2 Variable kinds

| Kind | Notation | Created by | Solved by |
| --- | --- | --- | --- |
| type variable | `?T` | generic instantiation, array literal element, unit variant, numeric literal | unification; numeric fallback |
| region variable | `'?r` | borrow creation, borrow-typed value storage, borrowed fields | region constraint solving (§6) |
| const variable | `?N` | `[PROPOSED]` none in 0.1; a future const parameter | `[PROPOSED]` const equality |

- [DECIDED, `generics.md` §3.1] In 0.1 a generic parameter is a type parameter.
  There is no lifetime parameter and no const parameter.
- [DECIDED, `const-eval.md` §2.1] An array length is a constant expression
  evaluated during type checking. It is either an integer or an error type.
  Because no const parameter exists and constant expressions cannot mention
  inference variables, [PROPOSED] the type checker creates no const variables
  in 0.1. The kind exists in the engine for the future const-parameter design
  ([`generics.md`](generics.md) G7) and MUST NOT be assumed usable.
- [PROPOSED] Region variables belong to the ownership phase, not to the type
  checker. They are listed here because unification is shared machinery; §6
  fixes the boundary.

### 2.3 Identity, origin and lifetime

- [PROPOSED] Every variable has a unique index, an origin (the span and cause
  that created it) and a fallback class (`none`, `integer`, `float`).
- [PROPOSED] A variable is local to one inference context. It MUST NOT appear in
  a type that leaves the context: not in a diagnostic's `structured` type
  fields, not in a query result, not in the typed HIR handed to the ownership
  phase (§10.4, §11).
- [PROPOSED] Variables are represented in a union-find table: each entry is
  either unbound or bound to a resolved value, and resolution follows the
  chain with path compression.

### 2.4 Rigid parameters versus inference variables

- [PROPOSED] Inside the declaration of a generic item, each generic parameter
  is a rigid type constant. Unification treats it nominally: `T ~ T` succeeds,
  `T ~ U` succeeds only when `T` and `U` are the same parameter, and `T ~ I32`
  fails.
- [PROPOSED] At a use site the same parameter is instantiated with a fresh
  inference variable. The two roles never mix in one body: a body is either
  checked abstractly (rigid) or instantiated (variables), and monomorphization
  uses concrete arguments only.
- [DECIDED, `generics.md` §7.1] Generic declarations are checked once,
  abstractly, against their constraints. Each use is monomorphized.

## 3. Unification

### 3.1 Rules

[PROPOSED] `unify(A, B)` succeeds or reports E3001. Both types are normalized
first: aliases expanded, associated type projections reduced when their input is
concrete (§9.3).

| Form | Rule |
| --- | --- |
| `?v ~ T` | if `?v` is unbound: occurs check, then bind `?v := T` |
| `?v ~ ?w` | bind one to the other (union in the table) |
| `T ~ T` | succeed for the same rigid parameter or primitive |
| `Name<A1..An> ~ Name<B1..Bn>` | same declaration and arity: unify pairwise |
| `Name<..> ~ Other<..>` | fail: nominal types are distinct |
| `[T; N] ~ [U; M]` | unify `T` with `U`; require `N == M` as evaluated integers; an `error` length makes the array an error type, which unifies with anything |
| `[T] ~ [U]` | unify `T` with `U` |
| `borrow T ~ borrow U` | unify `T` with `U` |
| `mutate T ~ mutate U` | unify `T` with `U` |
| `borrow T ~ mutate U` | fail |
| `routine(P..) -> R ~ routine(Q..) -> S` | unify parameters pairwise and results; modes are not part of the surface type (`sir.md` O3) |
| `Never ~ T` | nominally: succeeds only if `T` is `Never`, a variable, or the error type |
| error type `~ T` | succeed, bind nothing |

- [PROPOSED] Binding one variable to another merges their fallback classes.
  Merging `integer` with `float` is E3001; merging a class with `none` keeps the
  non-`none` class.
- [PROPOSED] Unifying two borrow types unifies only their referents. A
  borrow's region is not part of its type ([DECIDED, `sir.md` §3.2]), so region
  equality is never a unification constraint. Region constraints are collected
  separately (§6.2).
- [PROPOSED] Contract types unify nominally: same contract declaration and
  equal argument lists. A contract object type is not unified with its concrete
  implementing type; any coercion between them is [OPEN] G9
  ([`generics.md`](generics.md) §8).
- [PROPOSED] Integer widths are distinct types: `I32 ~ U8` fails. Literals,
  not conversions, adapt to the expected width ([DECIDED, `types.md`]).

### 3.2 Subtyping is not unification

[DECIDED, `types.md`] The only subtype relation is `Never <: T`. There is no
variance: [PROPOSED, `generics.md` §9.1] generic arguments are invariant and
matched by equality after normalization.

[PROPOSED] The checker uses subtyping only at an expectation site:

- `subtype(S, T)` is `unify(S, T)`, except:
  - if `S` is `Never`, succeed without constraining `T`;
  - if `T` is `Never`, succeed only if `S` is `Never` or a variable, the latter
    binding `S := Never`;
  - if either side is the error type, succeed without constraining the other.

No other subtyping exists. In particular `mutate T` is not a subtype of
`borrow T`; the shared reborrow is an adjustment (§4.8), not a subtype
relation.

### 3.3 Occurs check

[PROPOSED] Before binding `?v := T`, the engine MUST check that `?v` does not
occur in `T` after resolution and alias expansion. A variable that occurs in its
own bound would denote an infinite type; the program is ill-formed.

- Failure is E3001 `type-mismatch` with `structured` details identifying the
  variable and its origin, for example
  `{ "kind": "infinite-type", "variable": "?12" }`.
- It is not E3020 `monomorphization-limit`. The monomorphization limit concerns
  instantiation depth and count ([`generics.md`](generics.md) §7.4); the occurs
  check concerns one unification step.

### 3.4 Snapshots, probes and rollback

[PROPOSED]

- `snapshot()` records the current table length and the tail of the obligation
  worklist, and returns a token. `rollback(token)` unbinds every variable bound
  after it and discards every obligation created after it. Snapshots nest as a
  stack and are rolled back in reverse order.
- `probe(T)` answers a question about the current state without binding
  anything: whether `T` is a record, a variant, a contract, a borrow, a numeric
  type, an unbound variable, and so on. A probe MUST NOT mutate the table.
- A probe that needs to try a binding (method or variant selection, speculative
  normalization) runs inside a snapshot, performs the attempt, records the
  answer and rolls back. The caller commits by re-running the chosen operation
  for real.
- Commit points are explicit: a successful method resolution, a committed
  literal type, a successfully checked pattern, and the final obligation
  discharge. A failed attempt leaves no binding behind.
- Obligations created inside a rolled-back snapshot are discarded with it.
  Obligations created before the snapshot survive.

### 3.5 Failure reporting

[PROPOSED] `unify` reports at most one E3001 per failed expectation site, with
the expected type, the found type and the origin of the expectation
(`N3014`). After a failure the expression gets the error type and checking
continues (§11).

## 4. Expression checking

### 4.1 Bidirectional modes

[DECIDED, `types.md`] Type inference is local and bidirectional. The checker
has two modes:

- `infer(e) -> S`: compute a type, possibly containing inference variables.
- `check(e, T)`: check `e` against an expectation `T`.

[PROPOSED] `check(e, T)` is:

1. If `e` has a literal rule against `T` (§4.3), apply it.
2. Otherwise compute `S = infer(e)` and require `subtype(S, T)` (§3.2).
3. On failure report E3001 at `e` and give `e` the error type.

`infer` is defined per expression form; every rule may create variables and
obligations. An expression is never inferred from a use that appears later in
the program ([DECIDED, `types.md`]).

### 4.2 Expectations

[PROPOSED] An expectation comes from the syntactic position:

| Position | Expectation |
| --- | --- |
| `value x: T = e;`, `change x: T = e;` | `T` |
| `change x: T;` | no initializer; `T` is the slot type |
| assignment `place = e;` | type of `place` |
| compound assignment `place op= e;` | right operand of `op` against the place type |
| call argument | the substituted parameter type with `borrow`/`mutate` stripped: a place is checked as its referent type, and the mode adjustment forms the borrow |
| constructor field `f: e` | substituted field type |
| variant payload argument | substituted payload type |
| `give e;` | declared return type; `Unit` when absent |
| `give;` | `Unit` |
| `repeat condition` / `until condition` | `Bool` |
| array literal element | the array's element variable |
| `attempt e` | `Result<?T, E>` where `E` is the enclosing return error type |
| `as` operand | no expectation from the target type |
| `select` scrutinee | no expectation from the arms |
| expression statement | none |

- [DECIDED, `patterns.md`] A `select` scrutinee is type-checked on its own;
  patterns never constrain it.
- [PROPOSED] A `select` arm block is checked in the enclosing context with the
  pattern bindings in scope. It has no value type, so no expectation flows
  between arms.
- [PROPOSED] The enclosing `give` expectation is a property of the routine
  body, not of a statement: `give` inside any nested block, including `defer`
  and `unsafe`, is checked against the same return type. The control-flow
  question for `give` inside `defer` is [OPEN] O5 in [`sir.md`](sir.md); the
  typing is not.

### 4.3 Literals

[PROPOSED] Numeric literals are the only expressions whose own type is chosen
by the expectation, without a conversion ([DECIDED, `types.md`]: an integer
literal takes its type from context, and `1` is `U8` where `U8` is expected). A
`Never` expression is accepted by subtyping but keeps the type `Never`.

Integer literal:

1. With expectation `T`:
   - `T` an integer type (`I8`..`I128`, `U8`..`U128`): the literal has type
     `T`; its value MUST fit `T`, otherwise E3009.
   - `T` an unbound variable: unify `T` with a fresh integer-literal variable
     `?i` (fallback class `integer`). If `T` is already such a variable, reuse
     it.
   - `T` a float type: E3001. There is no implicit integer-to-float
     conversion.
   - `T` any other type, including `Bool`, `Char`, `Text`, `Unit`, `Never`, a
     rigid generic parameter, a contract or an aggregate: E3001.
2. Without expectation: a fresh `?i`; fallback makes it `I32` (§8.1).

Float literal: the same rule with float types and fallback `F64`; an expected
integer type is E3001.

- [PROPOSED] A numeric-literal variable carries a kind (`integer` or `float`)
  and MUST NOT be bound to a type of the other kind or to a non-numeric type,
  even through another variable. Such a binding is E3001 at the constraint that
  caused it. This keeps `Never`, `Text` and aggregate types out of a literal's
  solution.
- `true`/`false` have type `Bool`, char literals `Char`, text literals `Text`,
  byte literals `Bytes`. They are checked by unification, with no special
  adaptation.
- [DECIDED, `patterns.md`] A literal in a pattern is checked against the
  scrutinee type and never defaults.
- [OPEN] Whether a negative literal such as `-128` is range-checked as the
  negated value (so it fits `I8`) or as a positive literal followed by
  negation. The grammar makes `-` a unary operator.

### 4.4 Array literals

[PROPOSED] For `[e1, ..., en]`:

1. Create a fresh element variable `?T`.
2. Check each `ei` against `?T`, in source order.
3. The result is `[?T; n]`.

With an expectation:

- `[U; N]`: unify `?T` with `U`; if `n != N`, report E3001 at the literal and
  use `[U; N]` as the result type.
- `[U]`: E3001. An array literal has an array type, not a slice type.
- an unbound variable: unify it with `[?T; n]`.
- any other type: E3001.

[PROPOSED] Elements are joined by exact unification, not by a least upper
bound. There is no heterogeneous array literal and no element coercion.

[DECIDED, `types.md`] An empty array literal with no context is an error:
`cannot infer type`. [PROPOSED] It is E3014 at fallback (§8.3); with expectation
`[U; 0]` it is `[U; 0]`, and `[T; 0]` is a valid type for every `T`
([`const-eval.md`](const-eval.md) §2.1).

### 4.5 Calls, constructors and variants

[PROPOSED] For a call `f(a, b)` or `f(name: a)`:

1. Resolve `f` (`modules.md` §4.2) and infer the receiver if the call is a
   method.
2. If `f` is generic, instantiate every parameter with a fresh variable in
   declaration order and substitute into the signature
   ([`generics.md`](generics.md) §4.2-§4.3).
3. Match named arguments to parameter names, then reorder positionally.
   Unknown name E2001; duplicate name E2015; missing argument E3001.
4. Check each argument against its substituted parameter type with
   `borrow`/`mutate` stripped, and apply the mode adjustment (§4.8). Passing an
   existing borrow value is part of T1.
5. The expression type is the substituted return type. In check mode, require
   it to be a subtype of the expectation (§3.2).

- [DECIDED, `generics.md` §4.3] Inference uses argument types and the expected
  return type; constraints do not drive the search; an ambiguous parameter is
  an error, not a choice.
- Record construction `Name { field: e }` follows the same scheme with field
  types instead of parameters. A missing field is E3001, an unknown field is
  E2001, a duplicate field is E2015 [PROPOSED].
- Variant construction `Type.Case(e, name: e)` is a call to the case
  constructor. A unit variant `Type.Case` with no context leaves its parameters
  unconstrained and is E3014 ([DECIDED, `types.md`] `cannot infer type`).
- [DECIDED, `generics.md` §2] In expression position the only spellings with
  explicit generic arguments are `Name<A> { ... }` and `Name<A>.member(...)`.
  A bare `Name<A>` is not an expression.

### 4.6 Operators, casts and `attempt`

[PROPOSED]

- Primitive operators: infer the operands, unify them as the operator signature
  requires, and produce the result type. [DECIDED, `semantics.md`] conditions
  and `&&`/`||` require `Bool`; there is no truthiness.
- User-defined operators: `a + b` desugars to `Add.add(a, b)`
  ([DECIDED, `semantics.md`]) and creates the conformance obligation
  `T conforms Add` (§9). `==`/`!=` require `Equal`; ordering requires `Order`
  ([DECIDED, `types.md`]).
- `a[i]`: for arrays and slices the index type is [OPEN] (`sir.md` O14); for
  user types it desugars to `Index.at(a, i)` and the index type is the
  associated type of the implementation.
- `as`: infer the operand on its own, then check that the written target type
  and the operand type appear in the conversion table of
  [`types.md`](types.md). The result is the target type. The target is not an
  expectation for the operand [PROPOSED].
- `attempt e`: let `R` be the enclosing routine's return type. If `R` is not
  `Result<U, E>`, E3001. Check `e` against `Result<?T, E>`; the expression has
  type `?T`.

### 4.7 Statements

[PROPOSED]

- `value x = e;` / `change x = e;`: infer `e`, finish the statement (§2.1),
  bind `x` to the final type.
- `value x: T = e;` / `change x: T = e;`: check `e` against `T`, bind `x: T`.
- `change x: T;`: no initializer; `x` is uninitialized (`ownership.md`).
- Assignment `place = e;`: check `e` against the type of `place`; the
  assignability of `place` is an ownership check (E4004 for a `value`).
- Compound assignment: the place is evaluated once ([DECIDED,
  `semantics.md`]); the operator rules of §4.6 apply to the place type and the
  right operand.
- `give e;`: check `e` against the return type. `give;`: the return type MUST
  be `Unit`.
- Expression statement: infer the expression, apply fallback, discard the
  type. Whether a non-`Unit` expression is allowed or warned about is [OPEN]
  T8.
- `select`: infer the scrutinee, then check every pattern against it
  ([`patterns.md`](patterns.md)); arm blocks are checked with their bindings.
- `repeat`, `until`, `within`, `parallel`, `unsafe`, `defer`, `stop`, `skip`:
  as in [`semantics.md`](semantics.md) and [`ownership.md`](ownership.md).
  `repeat item in items` binds the iterable's element type; the
  `Iterable` conformance is an obligation (§9).
- A block is a statement sequence, not an expression. It has no value and
  therefore no join type.

### 4.8 Coercion sites, subtyping and adjustments

[DECIDED, `types.md`] There are no implicit conversions between types. The
word "coercion" therefore does not name a SABRE relation. Three distinct
mechanisms are involved:

1. **Subtyping.** Only `Never <: T` (§3.2).
2. **Literal typing.** A literal has no type of its own and acquires the
   expected numeric type (§4.3). This is not a conversion of a typed value.
3. **Adjustments.** A rewrite of the expression or of its access mode that
   converts no value from one type to another:

| Adjustment | Rule | Status |
| --- | --- | --- |
| call-site borrow | a `borrow`/`mutate` parameter borrows the argument place; the call site writes no borrow | [DECIDED, `ownership.md`] |
| shared reborrow | a `mutate T` argument satisfies a `borrow T` parameter | [PROPOSED, `sir.md` §5.2] |
| receiver borrow | `self` defaults to `borrow self`; `mutate self`/`take self` are explicit | [DECIDED, `ownership.md`] |
| pattern root mode | `borrow U`/`mutate U` scrutinee checked against `U` in that mode | [DECIDED, `patterns.md`] |
| operator desugaring | `a + b` becomes `Add.add(a, b)` | [DECIDED, `semantics.md`] |
| `attempt` desugaring | `attempt e` matches `Result` and propagates `Err` | [DECIDED, `semantics.md`] |

No adjustment converts an array to a slice, a concrete type to a contract
object ([OPEN] G9), an integer to a float, or one integer width to another.
Those require explicit syntax (`as`) or do not exist.

### 4.9 Joins and least upper bounds

[DECIDED by `grammar.ebnf`] SABRE 0.1 has no `if` expression and no match
expression; `select` is a statement whose arms are blocks. There is therefore no
expression that joins the results of two branches in 0.1, and no LUB coercion
rule is needed.

[PROPOSED] If a value-producing match is ever added ([`patterns.md`](patterns.md)
open question 16), its arms would need a join rule. No rule is specified now;
the two candidates are exact unification of all arm types and a LUB with
`Never` absorbing a diverging arm. This is [OPEN] T5.

[PROPOSED] The only join-like rule in 0.1 is the array literal element variable
(§4.4), which is exact unification, not a LUB.

### 4.10 Autoderef and adjustments

[OPEN] SABRE 0.1 specifies no autoderef. The source grammar has no dereference
operator, and no document defines field access or method lookup through a
`borrow`/`mutate` receiver by inserting `.deref`. `sir.md` §4.2 has a `.deref`
projection, but that is an IR operation.

Consequences that a compiler MUST NOT decide on its own:

- whether `b.field` where `b: borrow Record` reads through the borrow;
- whether a `mutate T` receiver can call a `borrow self` method without an
  explicit form;
- whether `assignable` permits assignment through a `mutate` projection.

The adjustment table of §4.8 is exhaustive for what is decided. Anything else
is T1.

## 5. Generic instantiation and obligation discharge

This section fixes where inference touches the generic rules;
[`generics.md`](generics.md) is normative for the rest.

- [PROPOSED] Each use of a generic declaration creates one instantiation: a
  fresh variable per type parameter, in declaration order, substituted into the
  signature. The argument count MUST match (E3011,
  [`generics.md`](generics.md) §4.2).
- [PROPOSED] Explicit arguments written in a type position are checked
  directly, not inferred: well-formedness (E3012) and conformance (E3013) are
  checked after substitution.
- [DECIDED, `generics.md` §4.3] Inference uses argument expressions and the
  expected return type. When a parameter remains unsubstituted, the call is
  E3014 `cannot infer type`.
- [PROPOSED] Conflicting solutions are E3001, not E3014: the variables were
  determined, but two constraints disagree.
- [PROPOSED] Each constrained parameter records an obligation
  `Actual conforms Contract<Args>` at the use site. Obligations are not used to
  search for a substitution ([`generics.md`](generics.md) §3.4); they are
  discharged after the substitution is solved (§9).
- [PROPOSED] Associated type projections in a signature are normalized during
  unification when their input is concrete. A projection on an unresolved
  variable is stuck and becomes an obligation (§9.3).
- [DECIDED, `generics.md` §7.1] Monomorphization happens after inference and
  meta expansion, with concrete arguments only. It runs no inference.

## 6. Regions

Regions are inferred; SABRE source has no region annotations
([DECIDED, `ownership.md`]). [DECIDED, `sir.md` §6.4] Full borrow and region
inference runs on typed HIR, before SIR, and SIR records the accepted
assignment. [PROPOSED] It is a separate phase after type checking, with its own
context; it is not interleaved with type inference. This
section fixes the inference side and the handoff; [`ownership.md`](ownership.md)
and [`memory-model.md`](memory-model.md) §4.2 and §10.5 are normative for the
borrow rules.

### 6.1 Region variables and constants

[PROPOSED] A region is a set of program points. The region context contains:

- region variables `'?r` created for borrow values, borrowed temporaries,
  borrowed fields and returned borrows;
- constants: `'static` (module-level storage), the caller region of each
  borrowed parameter (`sir.md` §6.3), and one region per local scope;
- a live-range map from each borrow to the program points where it is used.

### 6.2 Constraint collection

[PROPOSED] Every borrow-producing or borrow-consuming construct adds subset
constraints `R1 : R2` ("R1 is contained in R2"):

| Construct | Constraints |
| --- | --- |
| creating `borrow p` / `mutate p` | borrow region is contained in the region of `p` |
| storing a borrow in a local or field | the borrow region contains every later use of the place, and is contained in the place's owner region |
| passing a borrow to a `borrow`/`mutate` parameter | argument region outlives the call region |
| returning a borrow | return region is contained in `borrow self`/`mutate self`, or in the single borrowed parameter |
| record with borrowed fields | the instance's anonymous region is contained in each field's region ([DECIDED, `ownership.md`]; limits [OPEN] T3) |
| `parallel` capture | a captured borrow needs a static region or a `Shareable` path ([DECIDED, `ownership.md`], Concurrency) |
| pattern borrow binding | the binding's region is contained in the scrutinee's region |

[DECIDED, `ownership.md`] A routine returning a borrow with no borrowed input
is an error. [DECIDED, `patterns.md`] A borrow of an owned temporary cannot
escape (E4003).

### 6.3 Lexical versus non-lexical resolution boundary

[DECIDED, `ownership.md`] Borrows are checked with non-lexical regions: a
borrow ends at its last use, not at the end of its block.

[PROPOSED] The boundary is:

- Lexical facts are upper bounds: a borrow cannot outlive its referent's owner
  scope, the local that stores it, or the caller region of a parameter.
- Non-lexical facts are lower bounds: every use of the borrow must be inside
  its region, and the region ends after the last use.
- The solution is the least region assignment satisfying the lower bounds and
  contained in the upper bounds. A cycle of subset constraints is allowed; it
  forces the regions in the cycle to contain the union of their uses.

An unsatisfiable upper bound (a use after the referent's region ends) is E4003
`borrow-does-not-live-long-enough`.

### 6.4 How borrow checking consumes the result

[PROPOSED] Region inference produces one region per borrow value. Borrow
checking then walks the control-flow graph with that assignment and the loan
set, and checks the ownership rules of [`ownership.md`](ownership.md):

- any number of shared loans may overlap; an exclusive loan excludes every
  other loan on an overlapping place (E4002 on conflict);
- a live loan forbids moving, dropping or reassigning its place (E4001);
- a borrow's region is contained in its referent's region (O3 in `sir.md`
  §9.2);
- reborrow regions are nested (O4).

Region inference answers "how long must this borrow live"; borrow checking
answers "is any conflicting access inside that live range". A failure of the
second is not re-solved by widening a region: the program is rejected.

The borrow model that this check enforces - owners, moves, shared versus
exclusive access, and the guarantee that safe code cannot race - is
[`memory-model.md`](memory-model.md) §4 and §10. A recorded assignment appears
in the SIR ownership block ([PROPOSED, `sir.md` §6.3]).

## 7. Closures and coroutines

[DECIDED by `grammar.ebnf`] 0.1 has no closure expression and no coroutine
expression. [`async.md`](async.md) §2.5 records that the grammar has no
closures; `async`, `await`, `gen` and `yield` are [PROPOSED] additions.

- No closure inference exists. Function values have explicit
  `routine(...) -> R` types. Whether function types carry parameter modes is
  [OPEN] (`sir.md` O3).
- `parallel` branch captures are not closures: [PROPOSED, `concurrency.md`]
  each branch's uses are classified as move or borrow, and [PROPOSED,
  `sir.md` §7.9] the environment is a record of the captured values. Its field
  types are the captured expressions' types; no new inference variables are
  created beyond those of the captured expressions.
- [PROPOSED, `async.md`] A coroutine's type is determined by its declared
  return type (`Poll<T>` for an async routine, `Poll<Maybe<T>>` for an async
  generator), so no return-type inference is needed. If the async grammar is
  adopted, `await e` checks `e` against `Poll<?T>` and yields `?T`, and
  `yield e` checks `e` against the generator's element type. No
  coroutine-literal inference is specified.
- There is no `async` block or async closure ([PROPOSED, `async.md`] §2.5).

## 8. Fallback and defaults

### 8.1 Numeric defaults

[DECIDED, `types.md`] An integer literal with no constraint defaults to `I32`;
a float literal defaults to `F64`.

[PROPOSED] Fallback runs at the end of each statement (§2.1):

1. For every unbound variable with fallback class `integer`, bind `I32`.
2. For every unbound variable with fallback class `float`, bind `F64`.
3. Variables with class `none` are left for §8.3.

A variable that was unified with a literal variable shares its class and
defaults with it: a call `identity(1)` of
`routine identity<T>(x: T) -> T` infers `T = I32`. A variable that never met a
literal does not default. Pattern literals never default
([DECIDED, `patterns.md`]).

### 8.2 The never type

[DECIDED, `types.md`] `Never` is uninhabited and a subtype of every type.

[PROPOSED]

- No variable ever falls back to `Never`. `Never` is not a default.
- `Never <: ?T` succeeds without binding `?T`.
- `?T <: Never` binds `?T := Never`.
- Unification `Never ~ ?T` binds `?T := Never`; `Never ~ I32` fails.
- There is no "never type fallback" as in languages with diverging `if`
  arms: SABRE 0.1 has no expression join (§4.9). A call returning `Never` has
  type `Never` and is accepted wherever any type is expected; statements after
  it are still checked.

### 8.3 Unresolved variables

[PROPOSED] After fallback and obligation discharge, every remaining type
variable is an error:

- a generic parameter left undetermined by a call: E3014 at the call;
- an array element variable from `[]`: E3014 (`cannot infer type`);
- a unit variant with no context: E3014;
- any other unconstrained variable: E3014 with `cannot infer type`;
- a variable already bound to the error type: no second diagnostic.

One diagnostic is reported per root variable, not per occurrence. Region
variables are not part of this policy: [PROPOSED] region inference always has
a least solution (possibly empty), so there is no "ambiguous region" error; an
inconsistent constraint is E4003 (§6.3). Const variables would follow the
generic argument rule, but none exist in 0.1 (§2.2).

### 8.4 The error type

[PROPOSED] The error type is a compiler-internal type, never written by a
user. It unifies with every type and binds nothing. It is produced by parser
recovery and by every failed check. Its rules are in §11.

## 9. Contract obligations and ambiguity

### 9.1 Obligations

[PROPOSED] An obligation is
`{ predicate, span, cause, snapshot }` where `predicate` is either
`T conforms C<Args>` or `normalize(T.Item) = U`.

Obligations are created by:

- a generic bound at an instantiation ([`generics.md`](generics.md) §3.4);
- an operator, comparison or index use (`Add`, `Equal`, `Order`, `Index`, ...)
  ([`semantics.md`](semantics.md));
- `repeat item in items` (`Iterable`) ([`semantics.md`](semantics.md));
- `within` (`Releasable`) ([`semantics.md`](semantics.md));
- `parallel` captures (`Sendable`, `Shareable`)
  ([`ownership.md`](ownership.md));
- an associated type projection in a signature.

### 9.2 Discharge

[PROPOSED] Obligations are discharged after the substitution of their
predicate is solved:

- Primitive types have the built-in implementations listed by
  [`types.md`](types.md).
- Records and variants derive `Copy`, `Sendable` and `Shareable` from their
  fields, per instantiation; explicit implementations come from `extend ...
  conforms` blocks.
- A contract object conforms to its own contract ([PROPOSED,
  `generics.md`](generics.md) §8).
- A rigid generic parameter has only the bounds written on it. There are no
  implied bounds: `Order` does not imply `Equal`
  ([PROPOSED, `generics.md`](generics.md) §3.4).
- A variable that is still unbound makes the obligation stuck. It is retried
  when the variable is bound and reported as E3014 if it never resolves.
- An obligation whose type is the error type is considered discharged without
  a diagnostic.

An unsatisfied obligation is E3013 `contract-bound-not-satisfied`, with the
type, the contract and the argument list in `structured`. A missing
implementation of a required item is E3016; a mismatched item is E3017
([`generics.md`](generics.md) §11).

### 9.3 Normalization and ambiguity

[PROPOSED]

- `Concrete.Item` normalizes through the unique implementation. Two competing
  implementations are E3018 (coherence), not an inference choice.
- `T.Item` with rigid `T` stays opaque during abstract checking and is reduced
  at instantiation.
- A projection that does not reduce, or whose reduction cycles, is E3021.
- Method name resolution with two equally good candidates is E3022; no member
  is E3023. Inherent methods shadow contract methods.
- Contract-object formation from a concrete value is [OPEN] G9. Until it is
  decided, the checker MUST NOT insert an implicit coercion.

### 9.4 What inference does not do

[PROPOSED] There is no implementation search that solves a type variable:
the checker never tries candidate implementations to make an obligation hold.
This is the SABRE rule that keeps inference local and ambiguity explicit
([`generics.md`](generics.md) §3.4). As a consequence:

- overlapping implementations can never make an inference ambiguous;
- an undetermined variable is always an error, never an arbitrary choice;
- specialization is not used by inference ([`generics.md`](generics.md) G13).

## 10. Order of inference and checking

### 10.1 Pipeline

[PROPOSED] Per compilation unit:

1. **Collect and resolve.** Declarations and names (`modules.md`). No inference.
2. **Check signatures.** Every annotation is complete; generic parameters are
   rigid; array lengths are const-evaluated. No inference variables.
3. **Check bodies.** One context per body, bodies in any order. Within a body,
   statements in source order; each statement finishes before the next
   (§2.1).
4. **Discharge.** After a body is walked, normalize projections and discharge
   obligations; normalization may add unifications, so repeat to a fixpoint
   with an iteration bound.
5. **Finalize.** Report unresolved variables (§8.3), replace them with the
   error type, and freeze the typed HIR.
6. **Ownership phase.** Region inference and borrow checking on the frozen
   typed HIR (§6), producing the ownership facts.

[DECIDED, `sir.md` §2] Meta expansion and monomorphization run after checking,
before SIR. They do not run inference.

### 10.2 Fixpoint

[PROPOSED]

- Unification is destructive and monotone: a variable is bound at most once,
  and no binding is undone except by an explicit snapshot rollback (§3.4).
- Obligations form a worklist. Binding a variable retries the obligations that
  mention it. Each retry either makes progress or defers; the number of
  bindings is finite, so the loop terminates.
- Normalization can create new obligations. The iteration is bounded by a
  documented limit; exceeding it or cycling is E3021, never a hang.
- There is no fixpoint across bodies: bodies are independent
  ([DECIDED, `types.md`]).
- There is no joint fixpoint of type inference and region inference. The
  sequencing is [DECIDED, `sir.md` §6.4] (region inference runs on typed HIR);
  the separate-context formulation is [PROPOSED].
- Monomorphization limits (E3020) are enforced after inference, not by it.

### 10.3 Checked once versus per instantiation

[DECIDED, `generics.md` §7.1] A generic declaration is checked once,
abstractly, with rigid parameters. A use is an instantiation with variables
that are solved at the use site. The body is not re-checked per instantiation;
monomorphization copies the checked body with concrete arguments and cannot
change its typing.

### 10.4 Query boundaries

A query is a pair `(kind, key)` with one memoized value
([DECIDED, `incremental.md` §2.1]). A **query boundary** is the edge between a
caller and that memoized computation.

[PROPOSED] Inference state MUST NOT cross a query boundary:

- **Keys are canonical.** A key contains stable identifiers and canonical
  types only: aliases expanded, generic arguments normalized, regions erased
  ([`sir.md`](sir.md) §3.2, [`incremental.md`](incremental.md) §3.5). An
  inference variable, a snapshot token, a region index or an obligation list
  has no stable identity and MUST NOT appear in a key.
- **Values are frozen.** A query result contains no reference into the
  caller's inference table. A type containing an unbound variable is not a
  valid query result.
- **Providers are pure.** The answer depends only on the key and on other
  query values ([DECIDED, `incremental.md` §2.2]), never on the caller's
  mutable table.

[PROPOSED] Consequences:

- `check_body(DefPathHash)` owns one inference context and returns typed HIR
  with every variable resolved or replaced by the error type, plus the
  diagnostics of that body ([`incremental.md`](incremental.md) §2.6).
- `type_of(DefPathHash)` and `signature(DefPathHash)` return canonical,
  variable-free types.
- A normalization, conformance or member-lookup query invoked while a type is
  still unresolved MUST either resolve the type first by a non-committal probe
  or return a stuck answer that the inference engine records as an obligation.
  It MUST NOT guess and commit a binding.
- Query cycles involving normalization are E3021, or E7002 `query-cycle` when
  they are cycles of the query system itself ([`incremental.md`](incremental.md)).
- The region context lives inside the ownership query, not inside
  `check_body`.

## 11. Error recovery

[PROPOSED]

- **Error type.** A failed expression, pattern or declaration gets the error
  type. It unifies with every type, so one error does not cascade into every
  later use.
- **Pattern error type.** The parser's error pattern unifies with any expected
  type, binds nothing, and suppresses exhaustiveness and reachability
  diagnostics for that `select` ([DECIDED, `patterns.md`]).
- **Array length error.** A failed array length is `[T; error]`
  ([DECIDED, `const-eval.md` §2.1]).
- **Poisoned results.** Once an expression is in error, dependent checks that
  would only fail because of it are skipped: no E3014 for a variable already
  bound to the error type, no E3001 for a mismatch whose one side is the error
  type, no exhaustiveness check for an error pattern, no borrow diagnostics for
  an error-typed place.
- **At least one diagnostic.** The error type is never silent: every root cause
  is reported once at its origin, before the error type is propagated.
- **Granularity.** Recovery is per statement and per arm: after an error the
  checker continues with the next independent statement or arm, so one
  diagnostic does not hide unrelated errors.
- **Ambiguity is not an error type at first.** An ambiguous variable is
  reported at finalization (E3014) and only then replaced by the error type.
- **Related locations.** The origin of an expectation or a conflicting
  constraint is attached as a note (`N3014`), not as a second error.

## 12. Diagnostics

Identifiers follow [`diagnostics.md`](diagnostics.md). "Existing" means the
identifier is already named there; "proposed" means it must be added to the
catalog before use. Family 3 is "types, generics, contracts"; family 4 is
ownership.

| ID | Name | Severity | Meaning | Status |
| --- | --- | --- | --- | --- |
| E1001 | `unexpected-token` | error | malformed annotation, empty `<>`, missing `>` | existing |
| E2001 | `unknown-name` | error | type, field or parameter name does not resolve | existing |
| E2015 | `duplicate-definition` | error | duplicate field, argument or generic parameter | proposed (`modules.md`) |
| E2020 | `ambiguous-name` | error | a path prefix has more than one interpretation | proposed (`modules.md`) |
| E3001 | `type-mismatch` | error | two types did not unify; conflicting constraints; infinite type | existing |
| E3009 | `literal-out-of-range` | error | an integer literal does not fit its inferred type | proposed here |
| E3011 | `generic-argument-count` | error | wrong number of type arguments | proposed (`generics.md`) |
| E3012 | `generic-argument-invalid` | error | an argument is not a well-formed type | proposed (`generics.md`) |
| E3013 | `contract-bound-not-satisfied` | error | a type argument does not conform to a required contract | proposed (`generics.md`) |
| E3014 | `generic-argument-ambiguous` | error | inference leaves a parameter undetermined (`cannot infer type`) | proposed (`generics.md`) |
| E3015 | `generic-parameter-uninferable` | error | a routine parameter appears in no parameter or return type | proposed (`generics.md`) |
| E3019 | `contract-not-object-safe` | error | contract used as an object type but not dispatchable | proposed (`generics.md`) |
| E3021 | `associated-type-unresolved` | error | projection does not normalize or is cyclic | proposed (`generics.md`) |
| E3022 | `contract-method-conflict` | error | two candidates for one method name | proposed (`generics.md`) |
| E3023 | `member-not-found` | error | no inherent or contract member of that name | proposed (`generics.md`) |
| E4001 | `use-after-move` | error | read of a moved-from place | existing |
| E4002 | `cannot-mutably-borrow` | error | overlapping borrows | existing |
| E4003 | `borrow-does-not-live-long-enough` | error | region containment failed | existing |
| E4004 | `cannot-assign-to-immutable` | error | assignment to a `value` binding | existing |
| N3014 | `expected-type-from-here` | note | origin of an expectation or of a conflicting constraint | proposed here |

Notes:

- `cannot infer type` is the message used by [`types.md`](types.md) for empty
  array literals and unit variants; E3014 is the proposed identifier for all of
  them ([`generics.md`](generics.md) §11).
- E3020 `monomorphization-limit` is not an inference diagnostic; it is
  enforced after inference (§10.2).
- Pattern diagnostics (`E3002`-`E3010`, `W3001`, `W3002`, `N3001`-`N3003`)
  belong to [`patterns.md`](patterns.md).
- Stage0 emits no identifiers. It prints `SABRE: parse error` and exits 1
  ([`patterns.md`](patterns.md) §Diagnostics).

## 13. Implementation status

What exists today:

- stage0 seed (`bootstrap/stage0/seed.hex`): no type checker and no inference.
  - Type annotations are parsed and ignored. Every value is a 64-bit integer.
    The accepted annotation form is a single identifier word, so
    `value a: Pair<I32>` or `a.B` is a parse error, not an ignored type
    ([`generics.md`](generics.md) §12).
  - There is no unification, no inference variable, no fallback, no `Never`
    type, no contract, no generic instantiation, no borrow type and no region.
  - `true`/`false` are the integers 1 and 0. `select` performs no type check:
    `select true { 1 => { } }` matches, because `true` is 1 at runtime
    ([`patterns.md`](patterns.md) §Implementation status).
  - `as` casts only between the integer type names `I8 I16 I32 I64 U8 U16 U32
    U64` on 64-bit machine values. There is no range checking.
  - The only diagnostics are the parse error (`SABRE: parse error`, exit 1)
    and the I/O error (`SABRE: io error`, exit 2). No E/W/N identifier is
    emitted.
  - `STATUS.md` records the stage0 suites as passing for this subset.
- Native compiler (`compiler/`): IN DEVELOPMENT for the front end
  (`STATUS.md`). The type checker is NOT STARTED. Milestone D "type system and
  semantic analysis" is NOT STARTED.

Everything in this document is specified only. No rule of §2-§11 is
implemented anywhere in the repository.

## 14. Open questions

- **T1. Autoderef and borrowed receivers.** No rule exists for field access or
  method lookup through `borrow`/`mutate`, and the source grammar has no
  dereference operator (§4.10). A rule is needed before borrowed aggregates are
  usable.
- **T2. Regions in type equality.** This document treats regions as erased from
  types (`sir.md` §3.2), so two borrow types with different regions are equal.
  Is any source-level rule sensitive to region identity instead?
- **T3. Region inference for records storing borrows.** The limits of the
  anonymous region parameter are not final (`README.md`; `generics.md` G19).
- **T4. Fallback granularity.** Per-statement fallback follows the decided
  locality rule (§2.1); whether some construct needs a wider or narrower point
  is open.
- **T5. Join and LUB.** No expression joins branches in 0.1. If a match
  expression is added, is the arm join exact unification or a LUB, and does
  `Never` absorb?
- **T6. Explicit generic arguments at call sites.** With no turbofish
  (`generics.md` G1), some calls may be unexpressible even with annotations;
  whether inference can always recover is open.
- **T7. Contract object coercion.** Whether a concrete value coerces to a
  contract object implicitly, and how that interacts with the expected type
  (`generics.md` G9).
- **T8. Expression statements.** May a non-`Unit` expression stand as a
  statement silently, or is it an error or a warning?
- **T9. Associated type projection during inference.** Projections on
  variables are stuck; whether the checker may defer them across statements is
  constrained by the locality rule and by `generics.md` G5.
- **T10. Integer literal range checking.** Whether E3009 is the right
  identifier, and how negative literals are checked (§4.3).
- **T11. Probe observability.** Whether speculative probes may affect
  incremental query fingerprints or diagnostic ordering (§3.4, §10.4).
- **T12. Closure and coroutine inference.** None exists in 0.1. If closures
  or async blocks are added, their inference rules are unspecified (§7).
- **T13. Unresolved region policy.** The proposed least-solution rule (§6.3)
  is not yet confirmed against the borrow checker's error selection.
- **T14. Const generic variables.** If const parameters are added
  (`generics.md` G7), their variable kind, defaulting and equality rules are
  unspecified.
- **T15. Diagnostic identifiers.** E3014 and the other family-3 numbers are
  proposed; another document may claim a number first
  ([`generics.md`](generics.md) §11).
