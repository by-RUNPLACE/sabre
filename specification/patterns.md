# Patterns and select

Specification version 0.1.

`select` is the only pattern-matching construct in SABRE. It is a statement,
not an expression: there is no `match` keyword and no match expression.
`grammar.ebnf` defines the surface forms, `semantics.md` the statement,
`types.md` the type rules and `ownership.md` the move and borrow rules. This
document is normative for the patterns themselves, for the binding modes they
introduce, and for exhaustiveness and reachability.

Forms marked **proposed** are not part of the 0.1 grammar. A compiler MUST NOT
accept them until `grammar.ebnf`, `lexical.md` (when a new token is needed) and
this document change together. Proposed code examples are illustrative, not
valid SABRE 0.1.

## The match construct and pattern positions

```
select_stmt     = "select", expression, "{", select_arm, { select_arm }, "}" ;
select_arm      = pattern, "=>", block ;
```

- `select` is a statement. It produces no value and cannot appear where an
  expression is required: initializer, argument, condition or `give` operand.
- The scrutinee expression is evaluated exactly once, before any arm is tried.
  It is evaluated in the enclosing scope; arm bindings are not visible to it.
- The scrutinee is type-checked on its own. Patterns do not contribute to its
  inference (section Typing).
- Arms are tried in source order. The first arm whose pattern matches and
  whose guard, if any, succeeds runs.
- There is no fallthrough. When the arm body ends, control continues after the
  `select`, not with the next arm.
- An arm body is a block and therefore a scope. Its pattern bindings are
  visible in the body and in the arm's guard only.
- `select` has at least one arm (grammar).
- A well-formed `select` is exhaustive: every value of the scrutinee type is
  matched by some unguarded arm. The compiler MUST reject a non-exhaustive
  select (section Exhaustiveness and usefulness). With that check, exactly one
  arm runs for every reachable execution of the select.
- `pattern` is reachable only from `select_arm`. No other production accepts a
  pattern: `value`/`change` declarations, parameters, `repeat`, `parallel` and
  `within` bind plain identifiers.

There is no `match` expression. A value-producing match is written as a
routine whose arms `give` the value, or as a `change` local assigned in every
arm of an exhaustive select (section Moves, partial moves and drops).

## Pattern forms

### Forms in grammar 0.1

```
pattern         = "_"
                | literal
                | identifier, [ variant_suffix ] ;
variant_suffix  = ".", identifier, { ".", identifier },
                  [ "(", [ pattern_fields ], ")" ] ;
pattern_fields  = pattern_field, { ",", pattern_field } ;
pattern_field   = identifier, [ ":", pattern ] ;
```

Four forms exist: wildcard, literal, binding and variant path.

#### Wildcard

`_` matches every value and binds nothing; it is irrefutable. It is a token,
not an identifier (`lexical.md`), so `_x` is an identifier and `_` cannot carry
a suffix.

#### Literal patterns

`literal` is the expression-level production: integer, float, `true`/`false`,
char, text, bytes and array literals. In a pattern position:

- The literal is checked against the scrutinee type. There is no defaulting:
  the scrutinee already fixed the type.
- Integer literal: the scrutinee type MUST be an integer type and the value
  MUST fit it. It does not match `Char`, `Bool` or a float type.
- Float literal: only a float type. Comparison is IEEE `==`: `-0.0` equals
  `0.0`, and NaN matches no float pattern, including itself.
- `true`/`false`: only `Bool`.
- Char literal: only `Char`.
- Text literal: only `Text`. Equality is by content (`lexical.md`).
- Bytes literal: only `Bytes`. Equality is by content.
- Array literal: only a fixed array type `[T; N]` with exactly `N` elements.
  The grammar allows arbitrary `expression` elements. A pattern element MUST
  itself be a literal (integer, float, bool, char, text, bytes or a nested
  array literal) and MUST type-check as `T`. Identifiers, calls, operators and
  index expressions are rejected (E1002, proposed): a pattern test has no side
  effects and does not read runtime state. Matching is element-wise with `==`
  on `T`, so `T` must support equality.

A literal pattern is refutable in general. `[]` is the only array pattern for
a zero-length array.

Negative integer literals are not patterns in 0.1: `-` is a unary operator,
not part of `integer_literal`. `select x { -1 => { } }` is a syntax error.
There is no negative pattern until the proposed extension in section Proposed
forms.

#### Binding patterns

A bare `identifier` is always a binding, never a unit variant case.
`Idle => { }` binds a value named `Idle`; it does not match `State.Idle`. Unit
cases are written with their type: `State.Idle`. This follows from the grammar
and name resolution does not change it.

- A binding is irrefutable. Its type and mode follow section Binding modes and
  ownership.
- The binding is immutable. Assigning to it is E4004. Mutation is possible
  only through a `mutate` binding.
- It shadows any enclosing name with the same spelling inside the arm.
- One pattern MUST NOT bind the same name twice (E3008, proposed), including
  through nested patterns and or-pattern alternatives (section Or-patterns).

#### Variant patterns

`identifier, variant_suffix` is a path pattern. The path MUST resolve to
exactly one variant case:

- The last segment is the case name, the segment before it is the variant
  type name, and the segments before that are a module path (possibly empty).
- `State.Idle` (type in the current module), `states.State.Idle` (module path
  `states`) and `states.ConnectionState.Failed` are the three shapes.
- A single-segment path is a binding, not a path (see above).
- Generic arguments are not written in patterns; they are determined by the
  scrutinee type.
- Visibility follows declarations: a case of a private type is usable only in
  its module.

Payload:

- No field list (`State.Busy`) or an empty one (`State.Busy()`): the case is
  matched and its payload is not bound. It is dropped with the residual
  scrutinee at the end of the arm (section Binding modes and ownership). This
  is the only 0.1 spelling for "ignore the payload", because 0.1 has no `..`.
- A non-empty field list MUST cover every payload field exactly once (E3004
  count mismatch, E3005 duplicate, E3006 unknown field; all proposed).
  Positional fields fill fields in declaration order starting at 0. A named
  field MUST NOT name a field already filled positionally.
- A positional field is an `identifier` only (grammar): it binds that field.
  `_` cannot be positional; write `State.Busy(count: _)`. An arbitrary nested
  pattern is possible only in named form: `State.Busy(count: 0)`.
- A field pattern is checked against the field type with the scrutinee's type
  arguments substituted.
- A trailing comma is not allowed in `pattern_fields`, unlike call arguments
  and variant declarations.

The following is a complete, valid 0.1 program:

```
variant State {
    Idle,
    Busy(count: I32)
}

unit main() -> I32 {
    value s = State.Busy(count: 3);
    select s {
        State.Idle => { give 0; }
        State.Busy(count) => { give count; }
    }
}
```

Syntax illustration (overlapping arms, so not a well-formed select):

```
select s {
    State.Idle => { }
    State.Busy => { }              // payload ignored
    State.Busy(count: 0) => { }    // named field, literal pattern
    State.Busy(count: n) => { }    // positional field, binding
}
```

`State.Busy(_)` and `State.Busy(0)` are not valid 0.1.

#### Restrictions of grammar 0.1

The following are NOT patterns in 0.1: negative literals, `_` as a positional
payload field, grouping parentheses, trailing commas, record patterns,
guards, or-patterns, range patterns, rest patterns, explicit binding modes and
a unit `()` pattern. Array pattern elements are expressions in the grammar and
are narrowed semantically as described above.

### Forms with no SABRE counterpart

- Tuple and tuple-struct patterns. SABRE has no tuple types: `types.md` lists
  no tuple composite type, `()` is `Unit`, and the grammar has only
  `( expression )` grouping and `()`. The analogue of a tuple-struct pattern
  is a variant case with positional payload fields.
- `ref` and `ref mut` patterns. SABRE has no `ref` keyword; access modes are
  spelled `borrow` and `mutate` (section Binding modes and ownership).
- `@` bindings. `@` is not a SABRE token.

### Proposed forms

| Form | Proposed syntax (illustrative) | Required change | Defined in |
| --- | --- | --- | --- |
| Parenthesized / unit | `( p )`, `()` | grammar | Typing |
| Record pattern | `Type { field: p, other, .. }` | grammar | Typing |
| Rest pattern | `..` in sequence, payload and record patterns | grammar, `..` token | Rest patterns |
| Or-pattern | `p \| q` | grammar | Or-patterns |
| Range pattern | `lo..=hi` | grammar, `..=` token | Range patterns |
| Guard | `p if g` | grammar, reserved-word change | Guards |
| Never pattern | `!` | grammar | Never patterns |
| Explicit binding mode | `borrow x`, `mutate x`, `take x` | grammar | Binding modes |
| Slice pattern | `[a, .., b]` on `[T]` | grammar, `..` token | Rest patterns |
| Negative literal | `-1`, `-1..=5` | grammar | Proposed forms |
| Constant pattern | `module.NAME` resolving to a `value` | resolution rule | Typing |

Additional notes on the proposed forms:

- Range patterns `lo..=hi` are specified in section Range patterns.
- Negative literals (`-1`) require `-` to be accepted before an integer
  literal in a pattern. They are needed to match signed negative values and
  to write negative range endpoints.
- A constant pattern is a dotted path that resolves to a module-level
  `value`; a single-segment name remains a binding.

## Typing

1. The scrutinee expression has type `S`. Every arm pattern is checked
   against `S`.
2. If `S` is `borrow U`, the pattern is checked against `U` with root mode
   `borrow`; if `mutate U`, against `U` with root mode `mutate`; otherwise
   against `S` with root mode `take` (section Binding modes and ownership).
   The rule applies recursively, so `borrow borrow T` is checked against `T`
   with mode `borrow`.
3. Patterns never constrain `S`. An arm cannot change how the scrutinee is
   inferred.
4. Every arm pattern MUST type-check. Whether it may be refutable is
   restricted by the allowed-pattern table.
5. `Never` is a subtype of every type (`types.md`). A pattern checked against
   `Never` may have any well-formed shape; it never matches (section Never
   patterns and uninhabited types).

Allowed patterns by scrutinee type in 0.1:

| Scrutinee type | Allowed patterns in 0.1 |
| --- | --- |
| `Bool` | `_`, binding, `true`, `false` |
| integer types | `_`, binding, integer literal |
| float types | `_`, binding, float literal |
| `Char` | `_`, binding, char literal |
| `Text` | `_`, binding, text literal |
| `Bytes` | `_`, binding, bytes literal |
| `Unit` | `_`, binding |
| `Never` | `_`, binding, any well-formed pattern |
| `[T; N]` | `_`, binding, array literal with `N` elements |
| `[T]` | `_`, binding (slice patterns proposed) |
| variant `V` | `_`, binding, `V.Case` paths |
| record `R` | `_`, binding (record patterns proposed) |
| `borrow T`, `mutate T` | as `T`, with root mode from rule 2 |
| contract type | `_`, binding |
| function type | `_`, binding |
| generic parameter `T` | `_`, binding |

Rationale for the last three: a contract object would need a downcast to reach
its concrete type, which SABRE does not specify; a generic parameter has no
known constructors; a function value exposes no structure. A refutable
pattern against them is E3010 (proposed).

Details:

- The expected type of a literal pattern is the scrutinee type, exactly as in
  section Literal patterns. A literal that does not fit is E3001 or E3002
  (proposed) for out-of-range values.
- A variant path MUST name a case of the scrutinee's variant type after type
  argument substitution. A case of another variant is E3001; a path that does
  not name a case is E2002 (proposed); an ambiguous module/type prefix is
  E2003 (proposed).
- Payload fields are typed as described in section Variant patterns.
- A binding of the whole scrutinee has the scrutinee type, adjusted by the
  binding mode.
- A proposed record pattern `Type { field: p, .. }` follows the same rules:
  `Type` MUST be the scrutinee record type, fields unique and known, and `..`
  covers the rest. Shorthand `field` is a binding of that field.
- A proposed parenthesized pattern `( p )` has the type of `p`. `()` is the
  `Unit` pattern and matches the value `()`.
- A proposed constant pattern `module.NAME` is allowed only when the path
  resolves to a module-level `value` of the scrutinee type that supports
  equality. It behaves as a literal pattern.
- The error pattern is compiler-internal: it is produced by parser recovery
  and is never written by a user. It unifies with any expected type, binds
  nothing, and is handled as described in section Exhaustiveness and
  usefulness.

## Binding modes and ownership

### Modes

Patterns use the same access vocabulary as parameters (`ownership.md`):
`take`, `borrow`, `mutate`.

| Mode | Binding type for a field of type `U` | Effect |
| --- | --- | --- |
| `take` | `U` | move if `U` is not `Copy`, copy if it is |
| `borrow` | `borrow U` | shared borrow |
| `mutate` | `mutate U` | exclusive borrow |

### Default mode and propagation

The root mode of an arm is determined by the scrutinee type:

| Scrutinee type | Root mode |
| --- | --- |
| `borrow U` | `borrow` |
| `mutate U` | `mutate` |
| `U` (owned) | `take` |

The mode propagates into payload fields and array elements:

| Current mode | Field type | Subpattern mode |
| --- | --- | --- |
| `take` | `borrow U` | `borrow` |
| `take` | `mutate U` | `mutate` |
| `take` | other `U` | `take` |
| `mutate` | `borrow U` | `borrow` |
| `mutate` | `mutate U` or other `U` | `mutate` |
| `borrow` | any | `borrow` |

A mode never upgrades: a `borrow` scrutinee yields only `borrow` bindings.

Explicit mode annotations are proposed (`borrow x`, `mutate x`, `take x`, and
the same prefix on a named field). An annotation MUST be compatible with the
propagation table: `take` of a non-`Copy` value requires `take` access,
`mutate` requires `mutate` or `take` access, `borrow` is always allowed.
Violations are E4005 (`take` out of a borrow) and E4006 (`mutate` without
exclusive access). For a `Copy` scrutinee, a `mutate` annotation makes the
select borrow the place exclusively, so mutations are visible, and a `borrow`
annotation makes it a shared borrow; plain bindings copy.

### Access mode of the select

For a scrutinee of type `borrow U` the select accesses it by `borrow`; for
`mutate U`, by `mutate`. For an owned scrutinee:

- If the type is `Copy`, the scrutinee is evaluated to a value (a copy when it
  is a place) and the original place is unchanged. Plain bindings copy.
- Otherwise, if any arm contains a `take` binding of a non-`Copy` value, the
  select accesses the scrutinee by `take`: the place is moved into the select
  when the select is entered, before arm selection.
- Otherwise, if any arm contains a `mutate` binding, the select borrows the
  place exclusively.
- Otherwise the select borrows the place shared.

All arms count, including unreachable ones. Binding modes are computed from the
scrutinee type and propagation; the access mode does not weaken them, but a
`take` binding of a `Copy` value only copies. After a select with `take`
access, the scrutinee place is uninitialized on every continuing path. After
`borrow` or `mutate`, it is unchanged except for mutations made through
`mutate` bindings.

### Moves, partial moves and drops

- When the access is `take`, the select owns the scrutinee. A `take` binding
  moves a payload field out of that owned temporary; the prohibition on moving
  a field out of a record or variant (`ownership.md`) applies to live places,
  and the select's temporary is the owned aggregate being destructured.
- Unbound or not-moved fields remain in the temporary and are dropped at the
  end of the arm. Drop order is a lowering decision: the arm's bindings are
  dropped in reverse creation order as ordinary locals, then the residual
  temporary's fields in declaration order (proposed; section Lowering notes).
- When the access is `borrow` or `mutate`, no payload is moved. A `take`
  binding of a non-`Copy` value is E4005.
- `Copy` values are copied; the source stays initialized.
- Definite initialization (`ownership.md`) runs per arm path. After an
  exhaustive select, a local assigned on every continuing arm is initialized.
  Arms that `give`, `stop` or `skip` do not continue.

### Borrows in arms

- A `borrow` or `mutate` binding borrows the scrutinee place (or the select's
  temporary). Its region is inferred as usual and ends at its last use.
- A borrow binding may escape the arm only if the scrutinee is itself a
  `borrow`/`mutate` with a long-enough region; a borrow of an owned temporary
  cannot escape (E4003).
- While a `mutate` binding is live, no other access to the same place is
  allowed. Distinct payload fields are distinct places, so bindings of
  different fields may coexist. Overlapping bindings are E4002 when one of
  them is `mutate`; shared borrows may overlap.
- The borrow checker treats a select arm like any other scope; there is no
  pattern-specific aliasing exception.

### Guards

A guard is evaluated only after its pattern matched. Bindings are visible in
the guard as shared borrows regardless of their final modes; the guard cannot
move, assign to, or mutate through them. Moves performed by the pattern are
committed only after the guard succeeds: a failed guard leaves the scrutinee
unchanged and unmoved. A guard may run at most once per arm alternative.

## Exhaustiveness and usefulness

Definitions:

- A select is **exhaustive** if every value of the scrutinee type is matched
  by at least one unguarded arm.
- A pattern is **useful** with respect to a list of earlier arms if some value
  matches it and none of those arms.
- An arm is **reachable** exactly when its pattern is useful with respect to
  the earlier unguarded arms.
- A **witness** is a pattern that matches at least one value not covered by
  any unguarded arm.

The compiler MUST implement an exhaustiveness and usefulness check with these
observable properties:

1. It operates on typed patterns after normalization: or-patterns expanded to
   alternatives, rest patterns expanded to wildcard sequences with length
   constraints, ranges kept as intervals.
2. Constructor splitting is complete and disjoint: every value of a type
   belongs to exactly one split constructor.
3. It is sound (it never accepts a non-exhaustive select) and complete (it
   accepts every exhaustive select) for the types specified here.
4. It produces a witness for every non-exhaustive select.
5. It terminates on recursive types.
6. It is deterministic: the same input produces the same witness and the same
   diagnostics.
7. Guarded arms do not contribute coverage (section Guards).
8. Every arm is checked, including arms that are themselves unreachable.

Constructor sets:

| Type | Constructors |
| --- | --- |
| `Bool` | `true`, `false` |
| integer types | the full value domain, split into intervals by the literals and range endpoints that appear |
| `Char` | the Unicode scalar values, split into intervals |
| float types, `Text`, `Bytes` | literal constructors; a wildcard is required for exhaustiveness |
| `Unit` | one nullary constructor |
| `Never` | none |
| variant `V` | one per case, arity = field count; a case with an uninhabited field is omitted |
| record `R` | one, arity = field count |
| `[T; N]` | one, arity `N` |
| `[T]` | one per length `n >= 0` |
| `borrow T`, `mutate T` | the constructors of `T` |
| contract, function, generic parameter | opaque: only a wildcard or binding covers |

Integer and `Char` domains are finite and known, so interval coverage is exact:
a select over `U8` whose arms cover `0..=255` is exhaustive without `_`. A
select over `Text` never is, whatever literals it lists. Float patterns never
match NaN, so a float scrutinee always needs `_`.

Witness generation and format:

- The witness MUST be a well-formed pattern of the scrutinee type that is not
  matched by any unguarded arm, using the syntax in force for that select.
- Variant cases are type-qualified.
- Payload subpatterns use named fields when they are not plain bindings, for
  example `Maybe.Some(value: false)`.
- When a whole case is missing, the witness SHOULD name it instead of a
  wildcard.
- For `Bool` and integers the witness SHOULD be a concrete small value when
  one exists; for infinite literal sets `_` is acceptable.
- Witnesses contain no guards.

Examples: `false` for `Bool` with only `true`; `ConnectionState.Connecting`
when a case is missing; `Maybe.Some(value: _)` when only some payloads are
covered; `_` for a `Text` scrutinee without a wildcard arm.

Special cases:

- Guards: a guarded arm is removed from the coverage matrix. The witness may
  be matched by a guarded arm; the diagnostic notes each such arm (N3001).
- Or-patterns: every alternative contributes to coverage.
- Rest patterns: `..` covers the remaining elements; for `[T; N]` the count is
  fixed, for `[T]` it is a length constraint `length >= prefix + suffix`.
- Ranges: intervals are merged; coverage of the full domain makes the select
  exhaustive.
- Never and uninhabited types: a scrutinee type with no constructors is
  exhaustively matched by any arm list. An arm that can match only empty
  constructors is unreachable. When the scrutinee type itself is uninhabited,
  per-arm unreachable warnings are suppressed.
- Error pattern: if any arm contains an error pattern, the compiler MUST NOT
  emit exhaustiveness or reachability diagnostics for that select. It still
  type-checks the remaining patterns and guards.
- Opaque types: only wildcard/binding patterns are well-typed; a select
  without one gets the witness `_`.

Required rejections (errors):

- non-exhaustive select: E3003;
- zero arms: a syntax error (E1001);
- duplicate bindings, inconsistent or-pattern bindings, bad payload fields,
  bad ranges, non-`Bool` guards, invalid rest placement: the identifiers in
  section Diagnostics.

Required acceptances: every exhaustive select, including coverage by all
variant cases, by `true` and `false`, by full integer or `Char` interval
coverage, by a wildcard or binding arm, and by any arm list when the scrutinee
type is uninhabited.

Non-exhaustive diagnostic requirements (E3003):

- It reports the witness, the scrutinee type and, when finite, the uncovered
  top-level cases.
- It carries a suggestion that inserts an arm `witness => { }` when the
  witness is expressible in the current grammar.
- It notes every guarded arm that matches part of the uncovered set.
- It MUST NOT be emitted when a pattern in the select has a type error or an
  error pattern, to avoid cascades.

Unreachable arms are warnings (section Reachability), not errors by default.
A build profile MAY deny warnings.

## Reachability of arms

- Arm `i` is reachable if and only if its pattern is useful with respect to
  the unguarded arms before it. Earlier guarded arms do not make later arms
  unreachable, because their guards may fail.
- An unguarded irrefutable arm (wildcard or binding) makes every later arm
  unreachable.
- Duplicate literals: the second arm is unreachable.
- Or-patterns: an arm is reachable if at least one alternative is useful. If
  the arm is reachable but some alternative is not, the compiler SHOULD emit
  W3002 (proposed) for that alternative. If no alternative is useful, emit
  W3001 only.
- Ranges: a later range fully covered by earlier arms is unreachable; partial
  overlap alone is not reported.
- Guards: a guarded arm is unreachable when its pattern is covered by earlier
  unguarded arms. Its own guard does not affect reachability (a guard that is
  constantly false is not detected).
- Uninhabited scrutinee: suppressed as above.
- Unreachable arms are still type-checked and ownership-checked; they must be
  well-formed.
- W3001 (proposed) reports the arm pattern and points at the arm that covers
  it (N3002).

## Rest patterns (proposed)

`..` matches zero or more remaining elements or fields and binds nothing.

- At most one `..` per sequence pattern: array, slice, variant payload field
  list or record field list. A second one is E1003 (proposed).
- In array and slice patterns `[a, .., b]`, prefix elements match from the
  start and suffix elements from the end. The matched length is at least
  `prefix + suffix`. For `[T; N]` the middle length is exactly
  `N - prefix - suffix`; for `[T]` it is any length satisfying the bound.
- `[..]` is allowed and matches any length; on an array it is equivalent to
  `_`.
- In a payload or record field list, `..` covers every field not otherwise
  covered. Positional fields before `..` are numbered from the start;
  positional fields after `..` are numbered from the end. Named fields may
  appear on either side. There MUST be at least as many fields as positional
  patterns.
- `name @ ..` is not available: `@` is not a SABRE token.
- `..` (rest) and `..=` (inclusive range) are separate tokens by longest
  match; the pattern context decides which is meant. `[a, .., b]` contains a
  rest pattern, `1..=5` a range. A half-open range `1..5` is not part of the
  proposal (open question).
- `..` is irrefutable in the positions it covers. Duplicate or misplaced `..`
  is E1003.

## Range patterns (proposed)

`lo..=hi` matches values `v` with `lo <= v && v <= hi`.

- Endpoints are literals of the scrutinee type: integer literals for integer
  types, char literals for `Char`. No float, `Bool`, `Text`, `Bytes` or path
  endpoints.
- Both endpoints MUST fit the scrutinee type and `lo <= hi`; otherwise E3002.
  An empty range is an error, not an unreachable arm.
- Negative endpoints require the proposed negative literal form.
- `..=` is one token by longest match; `..` remains the rest pattern. The
  pattern context distinguishes `1..=5` from `[a, .., b]`.
- Comparison is by value; `Char` compares Unicode scalar values.
- A range pattern is refutable. Its constructor is an interval, so ranges can
  make an integer or `Char` select exhaustive when they cover the domain
  (section Exhaustiveness and usefulness).
- `|` binds looser than a range: `1..=3 | 5..=7`.
- A range and a literal of the same type may overlap; reachability follows the
  interval analysis.

## Or-patterns (proposed)

`p | q` matches when either alternative matches.

- `|` has the lowest precedence inside a pattern. A guard applies to the whole
  or-pattern: `p | q if g` is `(p | q) if g`. Range patterns bind tighter:
  `1..=3 | 5` is `(1..=3) | 5`.
- Alternatives associate freely and may be nested through field patterns:
  `Maybe.Some(value: 0 | 1)`.
- Binding consistency: every alternative MUST bind exactly the same set of
  names, and for each name the same type and the same binding mode (E3007,
  proposed). A name bound twice inside one alternative is E3008.
- The arm's bindings are the common set and are visible in the guard and body
  whichever alternative matched.
- Exhaustiveness: every alternative contributes coverage.
- Reachability: as described in section Reachability of arms.
- Array literal patterns: in 0.1 their elements are expressions, so
  `[1 | 2]` is an expression (bitwise or), not an or-pattern. Or-patterns in
  array patterns require the proposed pattern-specific array grammar.

## Guards (proposed)

```
select_arm = pattern, [ "if", expression ], "=>", block ;
```

- `if` is not a reserved word in 0.1. Adopting it requires a change to
  `lexical.md` and `grammar.ebnf`; a contextual keyword is the alternative
  (open question).
- The guard is checked as `Bool` in the scope of the arm's bindings. A
  non-`Bool` guard is E3001.
- The guard runs only after the pattern matched, in arm order. A false guard
  continues with the next arm. A guard is never re-run for the same arm
  alternative; or-pattern alternatives are separate instances.
- Bindings are shared borrows inside the guard (section Guards under Binding
  modes).
- Moves are committed only after the guard succeeds.
- Guards do not contribute to exhaustiveness. A select whose only arms are
  guarded is rejected. Since the unguarded arms must be exhaustive, a
  well-formed select always has a matching arm at runtime; no trap block is
  required.

## Never patterns and uninhabited types

- `Never` has no values (`types.md`).
- A type is uninhabited when it has no finite value: `Never`; a record or
  array with an uninhabited component; a variant all of whose cases have an
  uninhabited field. The computation is the least fixpoint over recursive
  declarations, so a self-recursive variant with no base case is uninhabited.
- A case with an uninhabited field has no values. It is omitted from
  constructor splitting. A select over an uninhabited type is exhaustive with
  any arm list; its arms are unreachable and per-arm warnings are suppressed.
- A binding of type `Never` is well-typed and never runs.
- The never pattern `!` is proposed. It matches no value, is allowed only when
  the expected type is uninhabited, is irrefutable for that type and binds
  nothing. Against an inhabited type it is E3010. It makes the impossibility
  explicit and keeps a payload field covered if the type later changes.
  `!` is already a token (logical not), so no lexical change is needed.
- Future compatibility: making a variant case inhabited later turns a
  previously exhaustive select into a non-exhaustive one. Adding a case to a
  variant has the same effect. Both are ordinary consequences of nominal
  variants.

## Lowering notes (proposed)

The repository does not currently use the terms HIR or MIR
(`docs/compiler-internals.md`): the pipeline names are AST, typed IR, SIR and
Machine IR (`compiler/README.md`, `docs/architecture.md`). This section uses
HIR for the typed IR and MIR for the pre-codegen IR, and fixes only the
obligations of pattern lowering. The IR definitions themselves belong to the
IR documents.

- Front end: `Select { scrutinee, arms: [Arm { pattern, guard, block }] }`.
- Resolution: variant paths become case declaration IDs, bindings become local
  IDs, literals get their scrutinee type.
- HIR normalization: or-patterns flattened into alternatives; rest patterns
  expanded to wildcard sequences with length bounds; ranges kept as interval
  constructors; array literal patterns as array constructors with element
  patterns; guards attached to the arm; error patterns marked.
- Exhaustiveness and usefulness run on the normalized HIR. Their result is
  diagnostics only and does not change the code.
- Decision tree (HIR-level nodes):

  ```
  SwitchTag(place, [case -> node], default)
  TestEq(place, literal)
  TestRange(place, lo, hi)
  TestLen(place, min, max)
  Bind(local, mode, place)
  Guard(expr, onTrue, onFalse)
  Arm(index)
  Unreachable
  ```

  It is built by the same specialization as the usefulness check and preserves
  arm order (first match wins).

- MIR lowering:
  - Variant tag at offset 0 (4 bytes) and payload at the ABI offset
    (`abi.md`); the tag switch uses declaration order.
  - `Bool` compares its byte; integers and `Char` compare values; `Text` and
    `Bytes` compare content; floats use `==`; array elements are tested in
    order with short-circuit.
  - A `take` binding becomes an SSA value; `borrow`/`mutate` become references
    with the inferred region.
  - Guards: test the structure, evaluate the guard with bindings as shared
    borrows, branch; on success commit moves and enter the arm.
  - Arm bodies are separate CFG regions with a join after the select.
    `give`, `stop` and `skip` unwind as usual.
  - For an owned scrutinee, drop flags are tracked per payload field and the
    residual is dropped at arm end, after the arm's bindings, with the
    remaining fields in declaration order. A borrow scrutinee has no drops.
  - An exhaustive unguarded select has no failure edge. If an implementation
    emits a trap block for debugging, it MUST be unreachable.
  - Uninhabited cases emit no edge; their blocks are unreachable and may be
    omitted.
- Example decision tree (illustrative):

  ```
  select m {
      Maybe.None => A
      Maybe.Some(value: 0) => B
      Maybe.Some(value) => C
  }
  ```

  lowers to: switch tag `None` -> A, `Some` -> test payload `== 0` -> B if
  true, C if false.

- Optional optimizations (not semantics): dense integer arms to a jump table;
  a final wildcard to the default edge; redundant tag tests removed; a
  single-arm select to straight-line code.
- Determinism: same input, same tree and same blocks.

## Diagnostics

Identifiers follow `diagnostics.md`. "Existing" means the identifier is already
named in that document; "proposed" means it must be added to `diagnostics.md`
and its catalog before use. An I32 select requires an irrefutable arm,
either a wildcard or an identifier binding. Omitting it is E3003.

| ID | Proposed name | Severity | Meaning | Status |
| --- | --- | --- | --- | --- |
| E1001 | `unexpected-token` | error | malformed pattern, trailing comma, missing `=>`, zero arms | existing |
| E1002 | `pattern-expression-not-allowed` | error | array pattern element is not a literal | proposed |
| E1003 | `rest-pattern-invalid` | error | duplicate or misplaced `..` | proposed |
| E2001 | `unknown-name` | error | unknown module, type or case in a path | existing |
| E2002 | `pattern-path-not-variant-case` | error | dotted path does not name a variant case | proposed |
| E2003 | `pattern-path-ambiguous` | error | path prefix could be module or type | proposed |
| E3001 | `type-mismatch` | error | literal/field/guard type does not match | existing |
| E3002 | `pattern-value-invalid` | error | literal or range bound out of range, or empty range | proposed |
| E3003 | `select-non-exhaustive` | error | witness not covered by unguarded arms | existing |
| E3004 | `payload-field-mismatch` | error | payload field missing or too many positional fields | proposed |
| E3005 | `payload-field-duplicate` | error | payload field covered twice | proposed |
| E3006 | `payload-field-unknown` | error | named field does not exist | proposed |
| E3007 | `or-pattern-bindings-mismatch` | error | alternatives differ in names, types or modes | proposed |
| E3008 | `binding-duplicate-in-pattern` | error | one pattern binds a name twice | proposed |
| E3010 | `pattern-shape-mismatch` | error | refutable pattern on opaque type, wrong array length, invalid never pattern | proposed |
| E4001 | `use-after-move` | error | scrutinee or binding used after a move | existing |
| E4002 | `cannot-mutably-borrow` | error | overlapping borrows in an arm | existing |
| E4003 | `borrow-does-not-live-long-enough` | error | borrow binding escapes its region | existing |
| E4004 | `cannot-assign-to-immutable` | error | assignment to a pattern binding | existing |
| E4005 | `move-out-of-borrow-in-pattern` | error | `take` binding of a non-`Copy` value from a borrow | proposed |
| E4006 | `binding-mode-not-allowed` | error | `mutate` binding without exclusive access | proposed |
| W3001 | `select-arm-unreachable` | warning | arm covered by earlier unguarded arms | proposed |
| W3002 | `or-pattern-alternative-unreachable` | warning | one alternative is covered | proposed |
| N3001 | `guarded-arm-not-exhaustive` | note | guarded arm does not count for exhaustiveness | proposed |
| N3002 | `arm-covered-here` | note | location of the covering arm | proposed |
| N3003 | `binding-first-bound-here` | note | first binding of a duplicated name | proposed |

## Implementation status

Implemented today (stage0, `bootstrap/stage0/README.md`, `STATUS.md`):

- `select expression { pattern => { ... } }` with `_`, integer, Text, Char,
  `true`/`false` and array literal patterns, identifier binding patterns,
  `Name.Case` variant path patterns and payload patterns
  `Name.Case(field)` / `Name.Case(field: pattern)` with literal, binding or
  `_` subpatterns;
  the first matching arm runs. Array patterns match by length and
  element-wise. A binding is irrefutable, immutable, shadows enclosing
  names and is visible only inside its arm block; a payload field binding is
  arm-scoped the same way.
- No exhaustiveness check and no arm reachability check.
- A select that matches nothing falls through to the code after it. This
  contradicts the specification, which requires exhaustiveness, but only
  non-exhaustive selects are affected, and those are ill-formed.
- An empty select is rejected with a parse error, as the grammar requires at
  least one arm.
- No type checking: `select true { 1 => { } }` matches, because `true` is the
  integer 1 at runtime.
- No nested variant or record patterns inside a payload field, no duplicate
  binding rejection, no guards, no rest, or, range or record patterns.
- Evidence: `tests/spec/cases/13_select_integer_arm.sabre` through
  `17_select_nested.sabre`, `109_text_pattern.sabre`, `110_char_pattern.sabre`,
  `111_select_binding.sabre`, `112_select_binding_scope.sabre`,
  `tests/spec/manifest.txt`, `tests/stage0/run_tests.ps1`.

Specified in 0.1 but not implemented:

- Every pattern form in the 0.1 grammar beyond `_`, integer/Text/Char/
  `true`/`false`/array literals, identifier bindings, unit-case variant
  paths and payload patterns with literal/binding/`_` subpatterns:
  float and bytes literals;
  nested variant or record patterns inside payload fields.
- Payload field coverage rules.
- Typing of patterns against the scrutinee type.
- Binding modes and the ownership rules of select.
- Exhaustiveness and usefulness checking.
- The existing diagnostic identifiers relevant to patterns (E1001, E2001,
  E3001, E4001-E4004). Stage0 emits none of them; it prints
  `SABRE: parse error`.

Proposed, not in grammar 0.1: parenthesized and unit patterns, record
patterns, rest patterns, slice patterns, or-patterns, range patterns, guards,
never patterns, explicit binding modes, negative literals, constant patterns,
and every proposed diagnostic identifier in the table above.

## Open questions

1. Payload omission: this document lets `Case` (and `Case()`) match a payload
   case and drop the payload. The alternative is to require `..` or a field
   list, making it an error.
2. Partial payload lists: this document requires every field or none. Should
   `Case(a)` bind one field and drop the rest without `..`?
3. Guard keyword: `if` is not reserved in 0.1. Adopt `if` as a reserved word or
   use a contextual keyword?
4. Range syntax: inclusive only (`..=`) or also half-open (`a..b`)? How is
   `..` disambiguated from rest? Negative endpoints need unary `-` in
   patterns.
5. Or-pattern token: `|` is also bitwise or inside array literal elements.
   Does a pattern-specific array grammar resolve it, or is a separate token
   needed?
6. Slice binding: `name @ ..` needs `@`, which SABRE does not have. Is plain
   `..` enough?
7. Scrutinee access: the join rule of this document (move only when an arm can
   move a non-`Copy` value) versus always moving an owned scrutinee.
8. Drop order of residual payload fields relative to the arm's bindings.
9. Should arms that match only uninhabited constructors warn (W3001) or stay
   silent?
10. Should float literal patterns be allowed at all, given NaN?
11. Uninhabitedness through recursion: this document requires a least fixpoint.
    Is that compatible with the intended stability policy?
12. Record pattern syntax: `Type { field: p, .. }`, shorthand `Type { field }`,
    and whether `..` is mandatory.
13. Explicit binding mode syntax (`borrow x`, `mutate x`, `take x`) and whether
    modes may mix within one arm.
14. Can a guard use `mutate` bindings?
15. Is the witness text part of the stable diagnostic surface?
16. Should `select` ever gain an expression form (`match`), or is the
    statement plus `give` sufficient?
