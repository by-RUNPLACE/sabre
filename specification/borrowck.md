# Borrow checking

Specification version 0.1.

Implementation state: not implemented. `STATUS.md` records "Ownership / borrow
checker" as NOT STARTED and milestone H as NOT STARTED. The stage0 seed has no
type checker and no ownership checker (§14). This document is a design contract
for the compiler. It describes the language, not existing behavior.

This document specifies SABRE's ownership and borrow checking as an analysis of
a place-based control-flow graph, the form SIR has (`sir.md` §4). It defines the
move and initialization dataflow, liveness, loan creation, region inference,
conflict checking, drop checking, the diagnostics, and the guarantees the
checker provides. The source-level rules it enforces are owned by
[`ownership.md`](ownership.md); this document owns the algorithm that decides
whether a program satisfies them.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.

## 0. Reading this document

Every normative point carries one marker, with the meaning used in `sir.md`
§1.1, `memory-model.md` §0 and `concurrency.md` §0:

- **[DECIDED]** - normative. It is stated by a normative document or follows
  directly from one. An implementation MUST follow it. It means decided by the
  specification, not implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not normative,
  may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The B-numbers refer to §15. An implementation MUST
  NOT assume an answer.

Inside a [PROPOSED] item, `MUST` describes the proposal, not a requirement of
the language today.

A citation of the form [DECIDED, `ownership.md`] records that the rule is
already normative in that document; this document does not restate it as its
own decision.

## 1. Scope and relationship to other documents

### 1.1 What this document owns

- The borrow-checking algorithm: the order of analyses, their inputs and
  outputs, and the accept/reject condition.
- Move paths, initialization dataflow, liveness, loan sets, region
  constraints and their solution, conflict tests, and drop checking.
- The ownership diagnostics: identifiers, spans, labels and the suggestion
  policy.
- The ownership explanation artifact (JSON), marked proposed.
- The invariants the checker guarantees and the soundness argument.

It does not own:

| Document | What it owns |
| --- | --- |
| `ownership.md` | the source rules: owners, moves, borrows, parameter modes, regions, initialization, cleanup, `unsafe`, concurrency guarantees |
| `memory-model.md` | what a borrow is, validity, UB, the data-race guarantee |
| `sir.md` | SIR structure, places, drops, phases, invariants I1-I5 and O1-O5, validation |
| `concurrency.md` | `parallel`, `within`, `defer`, captures, marker requirements |
| `patterns.md` | pattern forms, binding modes, select ownership, partial moves in arms |
| `type-inference.md` | the boundary between type inference and region inference, region variables |
| `types.md` | types, `Copy`, `Sendable`, `Shareable` |
| `diagnostics.md` | the shape of a diagnostic, the identifier scheme, JSON output |

Where this document restates a rule, the owning document is the authority.

### 1.2 Where the analysis runs

[DECIDED, `sir.md` §6.4] Full borrow and region inference runs on typed HIR,
before SIR, so that diagnostics carry source spans and non-lexical regions are
resolved once. SIR records the accepted region assignment and does not re-infer
regions. [DECIDED, `sir.md` §9.1-§9.3] The SIR validator re-checks the local
ownership invariants at every phase boundary because optimization and lowering
passes can invalidate them.

This document therefore defines one analysis over a place-based CFG. It is
normative for:

1. the HIR ownership pass, which decides whether a source program is accepted
   and produces the region assignment recorded in SIR;
2. the SIR validator, which re-checks I1-I5 and O1-O5 on the recorded facts.

The SIR validator sees fewer source facts than HIR: `value` versus `change`
bindings, pattern binding modes and select access modes are erased by SIR
lowering. §14.2 lists which checks are HIR-only for that reason.

[PROPOSED] When the ownership block is absent (`built` SIR), the validator may
solve the constraints to obtain a witness assignment for checking, but it MUST
NOT write that assignment back into the SIR. Writing facts is the job of the
`built` to `analyzed` transition.

## 2. Terms and notation

| Term | Meaning |
| --- | --- |
| program point | `bbN@K`: the boundary before statement `K` of block `bbN`, with `K` from 0 to the number of statements in the block; `K = count` is the terminator point |
| place | a SIR place: a base (local, `const` symbol or pointer value) plus projections `.i`, `[i]`, `.deref` (`sir.md` §4.2) |
| move path | a place in the initialization tree of a local: the root or a projection of it |
| initialized | the move path holds a value on every path reaching the point |
| maybe initialized | the move path holds a value on some path reaching the point |
| move | the transfer of a value out of a place; the source becomes uninitialized |
| copy | a read of a `Copy` value that leaves the source initialized |
| loan | a borrow's permission on a place: `(place, kind, region)`, kind shared or exclusive |
| reservation | a two-phase loan that permits reads and becomes exclusive at its activation point (§7) |
| region | a set of program points during which a borrow may be used |
| universal region | a region constant with a fixed extent: `'static` or a caller region of a parameter |
| placeholder | a universal region standing for a region chosen by the caller (`'caller(i)`) |
| region variable | an unknown region solved by the constraint system |
| outlives constraint | `'a: 'b`, read "`'a` outlives `'b`", meaning every point of `'b` is in `'a` |
| liveness constraint | a point that must belong to a region because a borrow is used there |
| member constraint | `'r in { 'a, 'b, ... }`: the region is one of a set of alternatives |
| SCC | a strongly connected component of the constraint graph |
| drop obligation | an initialized move path whose value must be dropped or moved before the path leaves its scope |
| drop flag | a runtime `Bool` that records whether a local is initialized when a drop is conditional (`sir.md` §7.6) |
| capture | a use of an enclosing binding in a `parallel` branch, `defer` body or `within` body |
| reservation window | the points from creation of a two-phase borrow to its activation at the call |

Notation: `P ⊑ Q` means `P` is a prefix of `Q`. `paths(p)` is the set of move
paths rooted at `p` (including `p`). `init(p)` is the set of definitely
initialized move paths at a point. `live(b)` is the set of points where borrow
value `b` may still be used.

## 3. The ownership model on places

This section states the model the checker enforces. The source rules are
[`ownership.md`](ownership.md); the numbering below is this document's
reference for the algorithm.

### 3.1 Ownership states

A move path is in one of two static states at a point on a given path:

- **initialized**: it holds a value of its type;
- **uninitialized**: it holds no value; it was never initialized, was moved
  out, or was dropped.

Across control flow the analysis tracks two properties per move path:
definitely initialized (every path) and maybe initialized (some path). A
`borrowed` flag is not an initialization state: an initialized place may be
loaned, and a loan does not change initialization.

[DECIDED, `ownership.md`] Every value has exactly one owner at a time: a
binding, a field, an array element or a temporary. Leaving scope releases the
owner's value.

### 3.2 Move, copy, borrow, mutate, take

[DECIDED, `ownership.md`]

- Assignment and by-value pass **move** the value unless its type conforms to
  `Copy`.
- A `Copy` value is copied: the source stays initialized and the destination
  receives an equal value. `Copy` is derived for primitives and for records and
  variants all of whose fields conform (`types.md`).
- `borrow T` is shared, read-only access; any number may exist.
- `mutate T` is exclusive access; at most one exists and no shared borrow may
  exist at the same time.
- `take` is the default parameter mode. For a `Copy` type it copies; for a
  non-`Copy` type it moves. `borrow` and `mutate` parameters are loans. The
  receiver `self` defaults to `borrow`.
- A call site writes only the argument expression; the compiler applies the
  declared mode (`sir.md` §5.2).
- `borrow` and `mutate` are also the names of the borrow kinds and of the
  parameter modes. There is no borrow expression in the source grammar.

`Text` and `Bytes`: whether they are `Copy`, whether they own their data and
whether they need a drop is [OPEN] (`sir.md` O1; `memory-model.md` §9.3). The
checker takes `needs_drop` and `Copy` as type properties and MUST NOT assume an
answer for them.

Whether `borrow T` and `mutate T` themselves conform to `Copy` is [OPEN] B2.
[PROPOSED] `borrow T` is `Copy` and `mutate T` is not, and neither has drop
glue.

### 3.3 Ownership transfer rules

The checker MUST enforce the following. Each rule names the access it
constrains.

**O-1 (single owner).** A move path has at most one owner. A move transfers the
value and its ownership; the source becomes uninitialized.

**O-2 (move requires initialization).** A move, copy, borrow, drop or
assignment through a place requires the place to be definitely initialized at
that point. [DECIDED, `sir.md` I1]

**O-3 (Copy never moves).** If the type conforms to `Copy`, a read copies and
the source stays initialized. A `Copy` type has no drop glue.
[DECIDED, `sir.md` §4.6]

**O-4 (no move under a loan).** A place MUST NOT be moved while a loan on an
overlapping place is live. Moving a borrow value is not a move of its referent:
the loan follows the reference value (§6.3).

**O-5 (assign drops first).** Assignment to an initialized place drops the old
value before storing the new one; the drop follows O-7. Assignment to an
uninitialized place is a store.

**O-6 (store).** A store requires an uninitialized place, or a type with no
drop glue. Storing into an initialized place with drop glue is invalid: the old
value would be leaked. [DECIDED, `sir.md` §4.6, I2]

**O-7 (drop).** A drop requires an initialized place and no live loan on an
overlapping place. After the drop the place is uninitialized.

**O-8 (no field move).** A move path that is a strict projection of a live
aggregate MUST NOT be moved. Borrow the aggregate or move the whole value.
[DECIDED, `ownership.md` rule 4] The exceptions are the owned temporary of a
`select` being destructured and the `match.move` operand, whose payload is
distributed to the arms (`patterns.md`; `sir.md` §4.5).

**O-9 (reinitialization).** A moved-from or dropped path may be initialized
again by store or assign. Loans on it must have ended before the write.

**O-10 (cleanup at scope exit).** On scope exit every initialized move path with
drop glue is dropped exactly once, in reverse initialization order on the
scope's cleanup stack. A path moved out is not dropped. [DECIDED,
`ownership.md`; `sir.md` §7.2]

**O-11 (return).** The return operand is consumed. No live local may have a drop
obligation at `return`; every other owning local is cleaned up on the return
chain. [DECIDED, `sir.md` I4-I5]

**O-12 (task transfer).** A value moved into a `parallel` branch transfers its
ownership to that task. The parent path is uninitialized for the rest of the
scope and is not dropped by the parent; the branch drops or returns it.
[PROPOSED from `concurrency.md` §2.4]

**O-13 (self-borrow).** A value cannot contain a borrow of itself.
[DECIDED, `ownership.md` rule 5] The checker rejects the construction as a loan
conflict: storing the borrow into the value's place is a write while the loan
on that place is live.

### 3.4 Partial moves

[DECIDED, `ownership.md` rule 4; `patterns.md` "Moves, partial moves and drops"]

- Moving a field out of a live record or variant is not allowed. The aggregate
  is borrowed, or moved whole.
- The owned scrutinee temporary of a `select` is destructured: a `take`
  binding moves a payload field out of it. The temporary is not a live
  aggregate; it is consumed by the arm. Unbound fields remain in the residual
  temporary and are dropped at arm end, in declaration order after the arm's
  bindings.
- After a partial move the moved field is uninitialized and the residual is
  still owned. The whole aggregate MUST NOT be read, moved or dropped as a
  unit while any field is uninitialized, unless the type has no drop glue;
  dropping the residual is field-wise.
- [DECIDED, `sir.md` §4.5] SIR 0.1 tracks initialization with one bit per
  local, so it does not represent partial moves. [PROPOSED] Partial moves are
  lowered before SIR into temporaries with per-field drop flags
  (`patterns.md` lowering notes; `sir.md` O7). The move-path tree of §4.2 is
  the HIR model; the SIR validator checks the one-bit-per-local projection of
  it.
- Definite initialization runs per arm path. After an exhaustive select, a
  local assigned on every continuing arm is initialized; arms that `give`,
  `stop` or `skip` do not continue.

### 3.5 Drop obligations

[DECIDED, `sir.md` I5] On every path, every owning value is dropped or moved
exactly once: no double drop, no forgotten drop. A forgotten drop is a leak;
`memory-model.md` §10.4 records which leaks are permitted (reference cycles,
`unsafe`, cancelled tasks under O4/C3).

`needs_drop(T)` is false for `Copy` types and for types with no owning
resources. [DECIDED, `sir.md` §4.6] A type that owns a resource cannot be
`Copy` without reference counting (`memory-model.md` §4.5).

## 4. The borrow-checking view of SIR

### 4.1 Program points

[DECIDED] A point is a pair `(block, index)`, written `bbN@K`. `K` counts
statements before the point; `K = count(bbN)` is the terminator point. Every
block has `count + 1` points. Edges connect the terminator point of a block to
`bbM@0` of each successor. The CFG of a function is finite and may contain
cycles.

[DECIDED, `sir.md` §3.5] Unreachable blocks may exist in `built` SIR and are
removed before `optimized`. The checker processes only reachable blocks;
unreachable blocks are checked structurally by the validator (S5).

### 4.2 Move paths

A move path is a place over a local's initialization tree. The tree of local
`%l` has root `%l` and one child per projection that can appear on the left of a
write: `.i` for a record field and `[i]` for an array element. `.deref` is not a
move path of the local's storage: it projects into another allocation.

[DECIDED, `sir.md` §4.5] In SIR 0.1 the tracked granularity is one bit per
local: `move`, `drop` and `store` apply to whole locals, and `assign` to any
place. The tree exists for the HIR pass (patterns) and for `assign` to a
projected place; an implementation may represent it as a bitset per local.

### 4.3 Events

The checker extracts these events from each statement and terminator:

| SIR form | Events |
| --- | --- |
| `%v = copy %p` | Read(`%p`) |
| `%v = move %l` | Move(`%l`) |
| `%v = borrow shared %p` | Borrow(`%p`, shared) |
| `%v = borrow exclusive %p` | Borrow(`%p`, exclusive) |
| `%v = make ...` | Reads of operands; the result is a new value |
| `%v = call @f(args)` | per argument mode: Move or Read (`take`), Borrow(shared), Borrow(exclusive, reserved) |
| `%v = call.foreign`, `call.indirect`, `call.virtual` | as for calls; foreign calls are unsafe |
| `%v = intrinsic ...` | registry-defined read/write/move effects (`sir.md` §5.3) |
| `store %v, %p` | Write(`%p`) after reading `%v` |
| `assign %v, %p` | Drop(`%p`), then Write(`%p`) |
| `drop %p` | Drop(`%p`) |
| `match %b { ... }` | Read of `%b`; arm payload bindings are reborrows |
| `match.move %v { ... }` | Move(`%v`); arm payload bindings own the fields |
| `return %v` | Move or copy of `%v`; ends the path |
| `trap`, `unreachable` | abort; no cleanup |

A cleanup block's entries are ordinary `drop`, release calls and `defer` bodies;
they are events like any other. `defer` bodies are inlined on the cleanup path
by lowering (`sir.md` §7.3), so the checker sees their statements.

An operand index that names a `Copy` local is an implicit read
[DECIDED, `sir.md` §4.3]; it is a Read event.

### 4.3.1 Place bases and borrow values

A borrow value produced by `borrow` is an SSA value. It can be stored in a
local, passed, matched or returned. The loan is attached to the borrowed place,
not to the borrow value's storage. Copying or moving the borrow value does not
create a new loan; reborrowing through `.deref` does.

[PROPOSED] A move or copy of a borrow value transfers or duplicates the
reference but not the loan; the loan remains live as long as any copy of the
reference is used. A `mutate T` value is not `Copy` (B2), so it is transferred
by move.

### 4.4 The loan table

A loan record is:

```
Loan {
    id:          dense integer, creation order
    place:       normalized place (the referent)
    kind:        Shared | Exclusive
    region:      region variable
    origin:      span and instruction of the borrow
    parent:      Option<LoanId>          // reborrow
    root:        LoanRoot               // Param(i) | Static | Local | Temporary
    activation:  Option<Point>          // two-phase reservation
    source:      BorrowValueId
}
```

[DECIDED, `sir.md` §6.3] The ownership block of an `analyzed` SIR function
records `param %p: kind in 'r` and `borrow %v = kind place in 'r` entries. The
loan table is the same information in analysis form. Region ids in the dump are
per function and are renumbered deterministically.

## 5. The analysis pipeline

The checks run in the order below. Each stage may produce errors; the final
stage (§5.7) selects and orders them. A stage never assumes the output of a
later stage. Stages 1 and 2 are dataflow; stage 3 builds the loan table; stage 4
solves regions; stages 5 and 6 use the solved regions.

This is the reference pipeline. An implementation MAY use any algorithm that
produces the same accept/reject decision and the same diagnostics for the same
program.

### 5.1 Stage 1: move and initialization dataflow

Forward dataflow over the move-path tree, per function.

Definite initialization:

```
IN[bb0]      = parameters (every parameter is initialized at entry)
IN[b]        = ∩ OUT[p]     for every predecessor p of b, b != bb0
OUT[b]       = transfer_b(IN[b])
```

The meet is intersection: a path is definitely initialized only if every
predecessor initializes it. The transfer function per statement:

| Statement | Precondition | Transfer |
| --- | --- | --- |
| `move %l` | `%l` initialized | remove `paths(%l)` |
| `store %v, %p` | `%p` uninitialized or `needs_drop(T(%p))` false | add `paths(%p)` |
| `assign %v, %p` | `%p` initialized | keep `paths(%p)` (drop old, store new) |
| `drop %p` | `%p` initialized | remove `paths(%p)` |
| `borrow` | place initialized | unchanged |
| call `take` arg, non-`Copy` | arg initialized | remove `paths(arg)` |
| call `take` arg, `Copy` | arg initialized | unchanged |
| call `borrow`/`mutate` arg | arg initialized | unchanged |
| `match.move %v` | `%v` initialized | remove `paths(%v)`; each arm initializes its payload bindings |
| `return %v` | `%v` initialized | consumes `%v`; the path ends |

[DECIDED] A use of a path that is not definitely initialized is an error
(`sir.md` I1; E4001 for a moved-from path, E4024 for a never-initialized or
maybe-initialized path). At a merge, a path initialized on one branch only is
not definitely initialized, and reading it is E4024.

Maybe initialization is the dual analysis, with union at joins:

```
MAY_IN[bb0] = parameters
MAY_IN[b]   = ∪ MAY_OUT[p]
MAY_OUT[b]  = transfer_MAY_b(MAY_IN[b])
```

It is used for drop flags and for conditional drops (§9). A path that is maybe
initialized at a drop without a guard is an error; a path that is maybe
initialized at a merge and dropped on one path needs a drop flag
[DECIDED, `sir.md` §7.6 as a lowering obligation].

[DECIDED, `sir.md` I2] `store` into an initialized place with drop glue is a
validator error; `assign` into an uninitialized place is a validator error.

Error recovery: a place whose analysis failed is marked poisoned. Later
borrow and drop checks on it are suppressed (§5.7).

### 5.2 Stage 2: liveness

Backward liveness per value and per borrow value:

```
LIVE_IN[b]  = USE[b] ∪ (LIVE_OUT[b] \ DEF[b])
LIVE_OUT[b] = ∪ LIVE_IN[s]    for every successor s
```

`USE` is the set of values read by a statement, including implicit reads of
`Copy` locals and the operand of a return. `DEF` is the value defined by the
statement. A move both reads and ends the source path; a drop ends it.

Borrow liveness:

- A borrow value is live at a point if a use of it is reachable without an
  intervening redefinition. Uses include being read, passed, stored, matched,
  returned, reborrowed, or dropped as part of an aggregate with drop glue.
- [PROPOSED] Dropping a value of a type containing borrows is a use of those
  borrows when the type has drop glue, because the drop glue destroys the
  borrow fields. Dropping a bare borrow (no drop glue) is not a use.
- A loan's liveness is not value liveness: it is the region assigned to it in
  stage 4. Reborrow children extend their parent's region by a constraint
  (§8.2), not by liveness.

Liveness feeds stage 4: each point where a borrow is live is a liveness
constraint on its region.

### 5.3 Stage 3: loan creation

Walk the CFG and record a loan for every borrow:

1. **Explicit borrow rvalue** `borrow shared %p` / `borrow exclusive %p`:
   create a loan on `normalize(%p)` with kind shared/exclusive and a fresh
   region variable. [DECIDED, `ownership.md`] A shared borrow requires no live
   exclusive loan on an overlapping place; an exclusive borrow requires no live
   loan. The conflict is detected in stage 5, once the loan regions are solved.
2. **Implicit call borrow**: `sir.md` §5.2 says implicit call-site borrows
   become explicit `borrow` rvalues before the call. For a `mutate` argument the
   borrow is a reservation until the call point (§7).
3. **Borrow parameter**: parameter `%p: borrow T` or `mutate T` is a loan owned
   by the caller, with a caller region placeholder `'caller(p)` and root
   `Param(p)`. It is not a new loan in this function. Access through the
   parameter is access through that loan.
4. **Reborrow** `borrow shared %b.deref` or `borrow exclusive %b.deref`:
   a child loan on the parent's place, parent = loan of `%b`. [DECIDED,
   `sir.md` O4] The child region is contained in the parent's. Shared
   reborrow of shared or exclusive is allowed; exclusive reborrow requires the
   parent to be exclusive.
5. **Pattern binding**: a `borrow`/`mutate` binding of a payload field is a
   reborrow of the scrutinee loan or of the owned temporary.
6. **Parallel capture** (`concurrency.md` §2.4): a shared capture creates a
   shared loan spanning the `parallel` scope; an exclusive capture creates an
   exclusive loan spanning it; a move capture ends the parent's ownership and
   transfers it to the task. [OPEN C1] whether exclusive captures are allowed.
7. **`within` release**: the generated `Releasable.release(mutate %res)` call
   creates an exclusive loan at the release point (`concurrency.md` §3.3).
8. **`defer`**: the body's captures are uses at the cleanup point; a borrow
   capture's region includes the defer execution point. [OPEN C8]

Borrow of an uninitialized place is E4024. Exclusive borrow of an immutable
place is E4031 (HIR only, §14.2).

### 5.4 Stage 4: region inference

The full description is §8. Inputs: the loan table, liveness constraints from
stage 2, and the outlives constraints of §8.2. Output: a region set for every
region variable, or an error.

[DECIDED, `sir.md` §6.4] On HIR this is inference. On SIR it is a check of the
recorded assignment: the recorded region sets are validated against the
constraints; a missing or inconsistent assignment is a validator failure, not
a new inference result.

### 5.5 Stage 5: loan conflict checking

For every access event at point `q`, and every loan `L` whose region contains
`q` and whose place overlaps the accessed place, apply the conflict matrix of
§6.3. The access's borrow ancestry is the chain of loans of the borrow values
through which the access is made (`%b.deref...`).

[DECIDED, `ownership.md`] Shared loans may coexist; an exclusive loan excludes
every other loan on an overlapping place. A live loan also forbids moving,
dropping or reassigning its place.

Errors: E4002 for a conflicting new borrow, E4020 for a read while exclusively
borrowed, E4021 for a write, E4022 for a move, E4023 for a drop.

### 5.6 Stage 6: drop checking

Described in §9. It consumes initialization (stage 1), liveness (stage 2),
loans and regions (stages 3-4) and the cleanup chain structure
[DECIDED, `sir.md` §7.5].

### 5.7 Stage 7: the final error pass

Every stage appends error records:

```
Error {
    code:       DiagnosticId,
    stage:      Init | Loan | Region | Drop | Capture | Within,
    root:       RootKey,        // move path, loan id, region id or capture id
    primary:    Span,
    labels:     [Label],
    structured: Json,
    suggestions:[Suggestion],
}
```

[DECIDED, `diagnostics.md`] Diagnostics are ordered by file, byte offset, then
id. [PROPOSED] Within one span the order is stage priority, then root key.

Selection rules:

1. **Poisoning.** If a place has an initialization error at a point, no loan or
   drop error is reported for that place at that point. If a loan has a region
   error, no conflict error is reported for that loan; the region error is the
   root cause.
2. **One root cause.** At most one error per `(code, root, primary span)`.
   Repeated conflicts with the same loan and the same access are merged.
3. **Determinism.** Roots are visited in creation order; blocks in layout
   order; statements in order.
4. **No cascades.** A place whose type became the error type is skipped
   (`type-inference.md` §11).
5. **Span rule.** The primary span is the offending operation: the use, the
   new borrow, the move, the write, the drop, the return, the capture. Loan
   origins and referent ends are labels, not separate errors.

The result is either "accepted" or a list of diagnostics. The compiler MUST
reject a program with at least one ownership error and MUST accept a program
with none, subject to the other phases.

## 6. Places and conflicts

### 6.1 Place normalization

`normalize(P)` resolves borrow dereferences:

1. Start with `P`.
2. While the first remaining projection is `.deref` applied to a value `%b`
   whose type is `borrow T` or `mutate T`:
   - let `L` be the loan of `%b`;
   - replace the prefix through `.deref` by `L.place`;
   - continue with the remaining projections appended to `L.place`.
3. `.deref` of a raw `Pointer<T>` is opaque: the place is a raw place and is
   outside the loan system (§10).

Normalization is defined only while the loan of `%b` exists at that point; a
use after the borrow's region is exactly the error being checked, so the
checker uses the loan's place regardless of region when normalizing for a
conflict test.

### 6.2 Overlap

Two normalized places overlap, written `P ~ Q`, when one of these holds:

1. **Prefix.** `P ⊑ Q` or `Q ⊑ P` (the same bytes, or one is a subobject of the
   other).
2. **Same base, first differing projection.**
   - both are field projections `.i` and `.j`: overlap iff `i == j`;
   - both are index projections `[i]` and `[j]`: overlap iff the indices are
     not provably distinct (§6.4);
   - a field and an index at the same position cannot both be well-formed for
     one base type; a SIR that contains it is invalid (T2) and is rejected by
     the validator before this analysis.
3. **Different bases.** Two distinct locals or two distinct `const` symbols
   never overlap. A local and a `const` never overlap. A raw place (§6.1)
   overlaps nothing that is tracked; accesses through it are not checked.

[DECIDED, `sir.md` §4.2] Places overlap when one is a prefix of the other, or
when both index the same array and the indices are not provably distinct.
Field projections with different constant indices are disjoint.

`[T; N]` elements at the same base with distinct constant indices are
disjoint. A slice `[T]` behind a borrow: indices are elements of the same
allocation; unknown indices may alias.

### 6.3 The conflict matrix

For an access event at point `q` and a loan `L` with `q ∈ region(L)` and
`L.place ~ accessed place`:

| Access | `L` shared | `L` exclusive | `L` reservation |
| --- | --- | --- | --- |
| Read, unrelated to `L` | allowed | E4020 | allowed |
| Read through `L` or a descendant | allowed | allowed | allowed |
| Write / assign (unrelated) | E4021 | E4021 | E4029 |
| Write through `L` (exclusive) | type error: a shared borrow is read-only (T2) | allowed | not applicable |
| Move (unrelated) | E4022 | E4022 | E4029 |
| Drop (unrelated) | E4023 | E4023 | E4029 |
| New shared borrow | allowed | E4002 | allowed |
| New exclusive borrow | E4002 | E4002 | E4002 |

"Through `L`" means the access is made through the borrow value that owns `L`,
or a reborrow descended from it. A shared loan never grants write access: a
write through a shared borrow is rejected by the type rules (`borrow T` is
read-only) and, if it reached SIR, by T2.

[DECIDED, `ownership.md`] Through `borrow` a value cannot be changed; through
`mutate` it can, and while that borrow lives the value cannot be read or moved
through another path.

A move or copy of a borrow value itself is not an access to the referent
(§4.3.1). It is an ordinary access to the borrow local's storage and is checked
against loans on that storage, if any.

### 6.4 Unknown indices: the may-alias bias

[DECIDED, `sir.md` §4.2] Indices are not provably distinct when they are not
constants.

- If both indices are integer constants, distinct constants are disjoint and
  equal constants overlap.
- If either index is a non-constant operand, the places MAY overlap and the
  analysis treats them as overlapping (conflict).
- If an index is an inline constant of an integer type, it is a constant.
- A cast of a constant is not folded for this test; only an inline scalar
  constant counts. [PROPOSED] An implementation MAY use range analysis to
  prove two indices distinct; an implementation that does not MUST use the
  conservative rule.

The bias is conservative: an unknown index is assumed to alias. This can
reject a correct program that indexes disjoint elements through variables
(`a[i]` and `a[j]` with `i != j` at run time). The suggested workaround is to
split the borrows or use `unsafe` with a documented proof; the checker does not
accept a runtime assertion as a proof.

## 7. Two-phase borrows and reservations

### 7.1 The problem

A call such as

```
// illustrative; the method is a library routine, not specified
values.push(len(values));
```

evaluates the receiver first, then the argument. If the exclusive borrow of
`values` for `push` is created before the argument, the shared borrow inside
`len(values)` conflicts with it.

### 7.2 SABRE's equivalent

[PROPOSED] SABRE uses **deferred borrow materialization** and, where that is
not possible, **reservations**:

1. **Deferred materialization.** Implicit call-site borrows (`sir.md` §5.2)
   are materialized immediately before the call instruction, after all
   arguments have been evaluated. The borrow region starts at the call.
   Under this rule `values.push(len(values))` is accepted without a
   reservation: the shared borrow of `len` ends at its call, before the
   exclusive borrow exists.
2. **Reservations.** If an implementation materializes a borrow before
   argument evaluation (for example to fix an ABI slot), the loan is created as
   a reservation. A reservation permits reads and shared borrows of the
   reserved place. It becomes an exclusive loan at the call's activation
   point. A write, move, drop or exclusive borrow of an overlapping place
   during the reservation window is E4029.
3. **Activation.** At the activation point every shared loan on an overlapping
   place must have ended; otherwise E4002. The reservation itself does not
   conflict with reads that finished before activation.

Reservations apply only to implicit `mutate` borrows created for a call. A
`take` argument is moved when it is evaluated; it is not reserved. A `borrow`
argument is an ordinary shared loan.

[OPEN] B1: whether deferred materialization is the normative lowering, whether
reservations are required, and whether `values.push(len(values))` is accepted
by design or requires the user to bind a temporary.

## 8. Regions

### 8.1 Region entities

A region is a set of program points. Regions are inferred; SABRE source has no
region annotations. [DECIDED, `ownership.md`]

| Entity | Kind | Extent |
| --- | --- | --- |
| `'static` | universal | every point |
| `'caller(i)` | universal placeholder | the caller's region for parameter `i`; inside this function it is assumed to contain every point |
| `'r_borrow` | variable | one per borrow-creating instruction |
| `'r_param(i)` | variable | the usable region of a borrow parameter inside the callee; constrained by `'caller(i)` |
| `'r_anon` | variable | one per value of a type with borrowed fields |
| `'r_ret` | variable | the returned borrow's region |
| `'place(p)` | concrete set | the set of points where place `p` is initialized, ending at its last drop; derived from stage 1 |

[PROPOSED] `'caller(i)` is treated as the whole function for constraints inside
the callee. This is a sound over-approximation: the caller's region contains the
call. A borrow of a parameter may therefore be assigned any subset of the
function.

`'place(p)` is computed from definite/maybe initialization and the drop points:
a point is in `'place(p)` if `p` is maybe initialized there and not certainly
uninitialized by a completed drop. It is the region a borrow of `p` must not
exceed. Storage liveness markers are [OPEN] O16; this derivation does not need
them.

### 8.2 Constraints

All constraints have the form `'a: 'b` ("`'a` outlives `'b`", `b ⊆ a`), a
liveness constraint `q ∈ 'r`, or a member constraint (§8.4).

| Origin | Constraint |
| --- | --- |
| borrow `%v = borrow k %p` | `'place(p): 'r(v)` |
| use of borrow `%v` at point `q` | `q ∈ 'r(v)` |
| store borrow into local `%l` | no new constraint: later uses of `%l` are uses of the borrow and seed `'r(borrow)` |
| pass `%b` to parameter `i` | `'caller(i): 'r(b)` and `call ∈ 'r(b)` |
| parameter borrow usable in callee | `'caller(i): 'r_param(i)` |
| reborrow `%c` of `%b` | `'r(b): 'r(c)` |
| return `%b` from a routine with source parameter `i` | `'caller(i): 'r_ret`, `'r(b): 'r_ret`, `ret ∈ 'r_ret` |
| return from a `self` method | source is `self` |
| return of a static/const borrow | `'static: 'r_ret` |
| record with borrowed fields, construction | `'r(field): 'r_anon` for every borrowed field |
| use of a record value at `q` | `q ∈ 'r_anon` |
| shared `parallel` capture of `%p` | `'place(p): 'r(capture)`, every point of the scope `∈ 'r(capture)` |
| `within` release of `%res` | `'place(res): 'r(release)`, release point `∈ 'r(release)` |
| `defer` borrow capture | `'place(capture): 'r(capture)`, cleanup point `∈ 'r(capture)` |

[DECIDED, `ownership.md`] A borrow may not outlive the value it refers to: this
is the `'place(p): 'r` row. A returned borrow is tied to `self` or to the single
borrowed parameter; a routine returning a borrow with no such input is an
error: this is the return rows plus E4027.

[PROPOSED] Borrow regions follow subtyping: a borrow of a longer region can be
used as a shorter one. This is why a stored borrow can end at its last use
rather than at the end of the local's scope. The uses of the local are the
liveness seeds; no equality between the borrow's region and the local's scope
is required.

### 8.3 Solving

The constraint graph has one node per region and an edge `b -> a` for each
`'a: 'b` (points flow from the shorter region to the longer one). Liveness
constraints seed point sets.

[DECIDED, `ownership.md`] Regions are non-lexical: a borrow ends at its last
use, not at the end of its block. The solver computes the least solution: the
smallest point sets that contain every seed and are closed under the edges.

Algorithm:

1. Build the graph. Universal regions and concrete `'place(p)` sets are fixed
   nodes.
2. Compute SCCs with Tarjan's algorithm, visiting nodes in deterministic order
   (region index). Two regions in one SCC are equal: they receive the union of
   their seeds.
3. Build the condensation DAG. Process components in reverse topological order
   (a component before its predecessors), so a region's set is final before it
   flows to its predecessors.
4. For each edge `b -> a`, add the points of `b` to `a`. For a fixed region
   `a`, a point not in its fixed set is a violation: record `(edge, point)` and
   do not add it.
5. The result is the least fixpoint. It is unique; iteration order affects
   only performance and the order in which violations are recorded, which
   §8.5 normalizes.

A cycle of constraints is allowed; it forces the regions in the cycle to
contain the union of their uses.

### 8.4 Member constraints

A member constraint is `'r in { 'a, 'b, ... }`: the region must be one of a set
of alternatives. It arises when a region variable is shared by several
instantiations of a higher-ranked value and must equal one of their regions.

[PROPOSED] SABRE 0.1 emits no member constraints. Regions are not part of
types (`sir.md` §3.2), every value carries its own region variable, and there
are no closures or higher-ranked function values (`type-inference.md` §7). The
anonymous region of a record with borrowed fields is per value, not per type,
so it needs only subset constraints.

If a future construct needs them (for example function values with region
parameters, `sir.md` O3), the rule is: solve the system once per member
alternative, discard the solutions that violate a fixed region, and take the
least valid solution; if none is valid, report the member constraint as
unsatisfiable. [OPEN] B6 tracks this.

### 8.5 Error selection

For every fixed region `F` that received a point outside its set, choose one
violation to report:

- The primary span is the origin of the borrow whose liveness seed reached
  `F` (the borrow creation, or the use that extended it).
- The earliest such seed in program order is reported; the others are
  suppressed by the final error pass.
- Labels: the offending use (`borrow used here`), the end of `F` (`value
  dropped here` or `region ends here`), and the constraint origin if it is a
  call or return (`borrowed for this call`).

E4003 is the code for every region containment failure. E4027 is used when a
returned borrow's root is a local.

## 9. Drop checking

### 9.1 Drop obligations

A backward "must-drop" analysis computes, for each point, the set of move
paths that are initialized on some incoming path and must be dropped or moved
on every path from that point.

At a `return`, `trap` or abort the obligation set is empty. At a block
terminator the obligations are the union over the successors' entry
obligations; each statement is then processed backward with the transfer
below.

Statement transfer (backward):

- `drop %p`: remove `paths(%p)` from the obligation set; the drop discharges
  them.
- `move %l`: remove `paths(%l)`; the move discharges them.
- `store %v, %p` / `assign %v, %p`: add `paths(%p)` if `needs_drop(T(%p))`.
- call `take` arg: remove the argument's paths.
- calls and borrows: unchanged.
- `return %v`: the operand is consumed; no obligation may remain for it.

A drop is a use of the dropped place: the place must be live at the drop,
initialized, and free of conflicting loans. The live requirement follows from
liveness (stage 2): a drop with a later use of the value's storage extends the
value's live range to the drop.

At a point with an obligation for `p`:

1. `p` MUST be definitely initialized on every path that reaches the point,
   otherwise the drop would read uninitialized memory (E4024 or a validator
   I1 failure).
2. No live loan may overlap `p`, otherwise the drop conflicts (E4023).
3. If `p` is maybe initialized, a drop flag MUST guard the drop
   [DECIDED, `sir.md` §7.6 as a lowering obligation]. The validator checks
   definite initialization on each guarded path, but does not prove that the
   flag exactly matches initialization (`sir.md` O7).

### 9.2 Conditional drops

At a merge where a local is initialized on one path and not another, lowering
inserts a `Bool` flag, sets it on initialization, clears it on move or drop, and
branches on it before the drop (`sir.md` §7.6). The checker treats the guarded
drop as a drop on the true edge and no access on the false edge. Both edges
must satisfy §9.1.

### 9.3 `defer`

[DECIDED, `ownership.md`; `sir.md` §7.3] A `defer` body is registered on the
scope's cleanup stack when the statement executes and runs LIFO on scope exit.
For ownership:

- A `defer` body is a use of its captures at the cleanup point. The region of a
  captured borrow extends to that point. [OPEN C8: the capture rules are not
  specified; the proposed rule is borrows.]
- A local captured by a `defer` cannot be moved or dropped before the defer
  runs. LIFO makes this natural for locals initialized before the `defer`:
  they are dropped after it.
- A conditionally executed `defer` (inside a select arm or a loop) is
  registered only on the paths that execute it. Lowering guards the cleanup
  entry with a registration flag (`concurrency.md` §7.4, proposed). The
  checker treats an unregistered entry as absent: no capture liveness on that
  path.
- If `give`, `stop`, `skip` or `attempt` inside a defer body is legal (O5 is
  open), the body's exit edges are checked like any other early exit.

### 9.4 `within`

[DECIDED, `concurrency.md` §3.3] `within name = expr { ... }` acquires a
resource whose type conforms to `Releasable`; `release(mutate self)` runs at
scope exit on the same LIFO stack as drops and defers.

- Acquisition stores the resource in a local and pushes the release entry.
- The binding is not moved, reassigned or explicitly released while in scope
  [PROPOSED, `concurrency.md` E4010]. The checker enforces that as an access
  restriction.
- The release is an exclusive borrow at the cleanup point (§5.3). No other loan
  may overlap the resource there.
- Whether the resource's ordinary drop runs after release is [OPEN] O6. Until
  it is decided the checker MUST accept either lowering: release alone, or
  release followed by a drop. A drop after release is checked as an ordinary
  drop (the release loan ends at its last use).
- Every acquisition has exactly one release on every cleanup path
  [PROPOSED, `concurrency.md` L5].

### 9.5 Return, abort and leaks

- At `return` no live local may have a drop obligation (`sir.md` I4).
- `trap`, `unreachable` and a panicking `Never` call end the path without
  cleanup; no drop obligation is checked after them [DECIDED, `sir.md` §7.8].
- A leak is an unsatisfied obligation on a path that does not continue. The
  checker reports it as an I5 failure except for the permitted leaks:
  `Shared<T>` cycles, `unsafe` code that intentionally leaks, and a cancelled
  task under O4/C3. `memory-model.md` §10.4 lists them.

## 10. `unsafe`

[DECIDED, `ownership.md` "Unsafe"; `memory-model.md` §7]

Inside `unsafe { ... }` the compiler does not enforce memory rules for raw
pointer operations and foreign calls. The programmer upholds validity,
alignment, initialization, aliasing and thread safety.

What `unsafe` permits:

- dereferencing a raw `Pointer<T>`;
- calling a routine declared in a `foreign` block;
- accessing an array without bounds checks through the explicit unchecked API;
- converting integers to pointers.

What is still checked inside `unsafe`:

- moves, initialization and drops of ordinary places;
- borrows of ordinary places and their conflicts;
- regions of borrows;
- type checking;
- `Sendable`/`Shareable` capture checks [PROPOSED; whether `unsafe` suppresses
  them is C6];
- cleanup obligations of ordinary locals.

Raw pointer accesses are not tracked by the loan system: a dereference of
`Pointer<T>` creates no loan and conflicts with no loan. That is the aliasing
freedom `unsafe` grants, and the corresponding obligation is on the programmer.
A `borrow` of an ordinary place written inside an `unsafe` block is still an
ordinary loan. `unsafe` does not permit use-after-move or an uninitialized read
of a local.

## 11. `parallel` captures and `within` releases

This section records how ownership interacts with concurrency. The rules are
[`concurrency.md`](concurrency.md)'s; this document defines what the borrow
checker does with them.

### 11.1 Captures

[DECIDED, `concurrency.md` §2.4] A branch's use of an enclosing binding is
classified:

| Access in the branch | Capture | Requirement |
| --- | --- | --- |
| read only | shared borrow | referent `Shareable` |
| assignment or `mutate` call | exclusive borrow | [OPEN C1] |
| move, drop or by-value pass of non-`Copy` | move | type `Sendable` |
| copy of a `Copy` value | copy | [PROPOSED] `Sendable` |

The borrow checker's treatment:

- A shared capture creates a shared loan on the place that spans the whole
  `parallel` scope: from before spawn to after join. The parent may read the
  place while the scope runs, and no branch may write it.
- An exclusive capture creates an exclusive loan spanning the scope. The
  parent may not access the place while the scope runs. [OPEN C1] whether it
  is allowed at all.
- A move capture transfers ownership to the task at spawn. The parent path is
  uninitialized for the rest of the scope and is not dropped by the parent.
  The environment record owns it until the branch consumes it.
- A capture's borrow region must outlive the scope: `'place(p)` contains the
  scope points, so the referent must not be dropped before join.
- The environment record is an aggregate owned by the scope. After join its
  moved fields are consumed and its borrowed fields end.
- A record with borrowed fields cannot cross a `parallel` boundary unless the
  borrowed value has static storage duration
  [DECIDED, `ownership.md`].

The marker requirements (`Sendable`, `Shareable`) are obligations checked at
the same boundary. Their failures are E4007 and E4008, owned by
`concurrency.md`. Marker derivation is [OPEN C6]; the borrow checker's
guarantee is conditional on it (§13.3).

### 11.2 `within`

`within` is covered in §9.4. Its ownership effect here: the release entry is
part of the cleanup chain, so a `parallel` scope inside a `within` block joins
before the resource is released [DECIDED, block ordering], and a `parallel`
scope that captures the resource borrows it for the scope, which ends before
release.

### 11.3 `defer`

A `defer` registered before a `parallel` statement runs after the scope has
joined [DECIDED, statement order]. A `defer` inside a branch runs on the
branch's task [PROPOSED]. A `defer` inside `within` runs before release
[DECIDED, LIFO]. Capture regions extend to the cleanup point (§9.3).

## 12. Diagnostics

### 12.1 Shape

[DECIDED, `diagnostics.md`] Every diagnostic carries a stable id, severity,
category, message, file and span (byte offset and one-based line/column),
snippet, explanation, `structured` JSON details, zero or more machine-applicable
suggestions and zero or more related locations.

Ownership diagnostics use family 4. SIR validator failures use family 5
[DECIDED, `sir.md` §9.3]. Notes are attached to a parent error and never appear
alone.

### 12.2 Existing identifiers

These are named in `diagnostics.md` (as examples) and are the only registered
ownership identifiers today. None is implemented.

| ID | Name | Owner | Trigger |
| --- | --- | --- | --- |
| E4001 | `use-after-move` | `diagnostics.md` | read, borrow, move, drop or assign of a moved-from place |
| E4002 | `cannot-mutably-borrow` | `diagnostics.md` | a new borrow conflicts with a live loan |
| E4003 | `borrow-does-not-live-long-enough` | `diagnostics.md` | region containment fails |
| E4004 | `cannot-assign-to-immutable` | `diagnostics.md` | assignment to a `value` binding |

### 12.3 Proposed identifiers

Proposed elsewhere and referenced here (not owned by this document):

| ID | Name | Proposed by |
| --- | --- | --- |
| E4005 | `move-out-of-borrow-in-pattern` | `patterns.md` |
| E4006 | `binding-mode-not-allowed` | `patterns.md` |
| E4007 | `capture-not-sendable` | `concurrency.md` |
| E4008 | `capture-not-shareable` | `concurrency.md` |
| E4009 | `task-exit-across-scope` | `concurrency.md` |
| E4010 | `within-binding-modified` | `concurrency.md` |

Proposed here. Numbers are placeholders after the existing proposals; they MUST
be registered in `diagnostics.md` before use and MUST NOT be relied on.

| ID | Name | Trigger |
| --- | --- | --- |
| E4020 | `read-while-borrowed` | read through a place while an exclusive loan is live |
| E4021 | `write-while-borrowed` | assign, store or field write while an incompatible loan is live |
| E4022 | `move-while-borrowed` | move while a loan on an overlapping place is live |
| E4023 | `drop-while-borrowed` | drop or cleanup while a loan on an overlapping place is live |
| E4024 | `use-of-uninitialized` | read, borrow, move, drop or assign of a never-initialized or maybe-initialized place |
| E4027 | `return-borrow-without-source` | a returned borrow is rooted in a local, or several borrowed parameters leave the source ambiguous |
| E4028 | `invalid-reborrow` | exclusive reborrow through a shared borrow, or a child region not inside its parent |
| E4029 | `reservation-conflict` | write, move, drop or exclusive borrow during a two-phase reservation window |
| E4030 | `move-out-of-aggregate` | move of a field from a live record or variant |
| E4031 | `mutate-borrow-of-immutable` | exclusive borrow of a `value` binding or of an immutable place |

The SIR validator's ownership failures use family 5. [PROPOSED] E5002
`sir-ownership-invariant` with `structured: { "invariant": "I1", "function":
"@sbr$...", "block": "bb0" }`. `sir.md` §9.3 requires the invariant id, the
function symbol and the block label in `structured`; it does not name the id.
E5001 is the existing example `unsupported-instruction`.

### 12.4 Error details

For each error: primary span, labels, suggestion policy. Labels are secondary
locations with their own messages. The numbering N4001-N4006 is proposed.

**E4001 `use-after-move`**

- Primary: the use of the moved place.
- Labels: `value moved here` (N4002) at the move; `moved into parameter of `f`` when the move is a call argument.
- Suggestion: "borrow instead of move" only when the callee parameter can change to `borrow` in the same module and the edit type-checks; otherwise "reinitialize `x` before this use" if a store dominates the use on some path. No edit when the value is used again later.

**E4002 `cannot-mutably-borrow`**

- Primary: the new borrow.
- Labels: `first borrow here` (N4001) at the existing loan; `borrow used here` at its last use.
- Suggestion: if the new borrow is exclusive and the existing is shared and every use of the new borrow is a read, "use `borrow` instead"; if the existing loan is exclusive, "end the earlier borrow before this point" (no edit). In a loop, add the note "the borrow may be live across iterations".

**E4003 `borrow-does-not-live-long-enough`**

- Primary: the borrow creation whose region exceeds its referent, or the use that extends it.
- Labels: `borrow used here` (N4004); ``x` dropped here` (N4003); `borrowed for this call` when a call region is involved.
- Suggestion: if the referent is a temporary, "bind the temporary to a local first: `value tmp = ...;`" (machine-applicable when the temporary is a simple expression); if the borrow is stored, "move the last use before the drop"; if returned, "return the borrow of the parameter instead" (no edit).

**E4004 `cannot-assign-to-immutable`**

- Primary: the assignment target.
- Labels: `declared as `value` here` (N4006).
- Suggestion: "declare `x` as `change`" (machine-applicable when the declaration is in the same function).

**E4020 `read-while-borrowed`**

- Primary: the read.
- Labels: `exclusive borrow here` (N4001); `borrow used here` (N4004).
- Suggestion: `copy the value before borrowing` or `end the borrow before this read` (no edit).

**E4021 `write-while-borrowed`**

- Primary: the write.
- Labels: `borrowed here` (N4001).
- Suggestion: `end the borrow before this write`; if the write is a drop of an old value in an assignment, `assign after the borrow ends` (no edit).

**E4022 `move-while-borrowed`**

- Primary: the move.
- Labels: `borrowed here` (N4001).
- Suggestion: `move after the borrow's last use` (no edit).

**E4023 `drop-while-borrowed`**

- Primary: the drop or the cleanup entry.
- Labels: `borrowed here` (N4001); `value dropped here` (N4003).
- Suggestion: `end the borrow before the drop`; if the borrow is stored in the value, `move the borrowed value out first` (no edit).

**E4024 `use-of-uninitialized`**

- Primary: the use.
- Labels: `declared without an initializer here` (N4006) or `moved here` (N4002); for a maybe-initialized path, `initialized only on this path`.
- Suggestion: `initialize `x` before this use` (no edit); if the place is a moved-from local, `reassign `x``.

**E4027 `return-borrow-without-source`**

- Primary: the return operand.
- Labels: `borrow of a local here` (N4001); ``x` dropped at return` (N4003).
- Suggestion: `tie the returned borrow to `self` or to one borrowed parameter` (no edit).

**E4028 `invalid-reborrow`**

- Primary: the reborrow.
- Labels: `parent borrow here` (N4001).
- Suggestion: `use a shared `borrow` through a shared borrow` (machine-applicable when the kind is the only error).

**E4029 `reservation-conflict`**

- Primary: the write, move or drop.
- Labels: `reserved for this call here` (N4005).
- Suggestion: `evaluate the argument into a temporary before the call` (no edit).

**E4030 `move-out-of-aggregate`**

- Primary: the field move.
- Labels: `aggregate declared here` (N4006).
- Suggestion: `move the whole value` or `borrow the aggregate` (no edit).

**E4031 `mutate-borrow-of-immutable`**

- Primary: the exclusive borrow.
- Labels: `declared as `value` here` (N4006).
- Suggestion: "declare `x` as `change`" (machine-applicable when the declaration is in the same function).

**Family 5, E5002 `sir-ownership-invariant`**

- Primary: the offending SIR instruction.
- Labels: the block entry and the definition of the place.
- No source suggestion; the dump is the artifact. `structured` carries the
  invariant id (I1-I5, O1-O5), the function symbol and the block label.

### 12.5 Notes

Proposed note identifiers:

| ID | Name | Attached to |
| --- | --- | --- |
| N4001 | `loan-created-here` | borrow conflicts, region errors |
| N4002 | `value-moved-here` | E4001, E4024 |
| N4003 | `value-dropped-here` | E4003, E4023, E4027 |
| N4004 | `borrow-used-here` | E4002, E4003, E4020 |
| N4005 | `reservation-created-here` | E4029 |
| N4006 | `binding-declared-here` | E4004, E4024, E4031 |

### 12.6 Suggestion policy

[PROPOSED]

1. A suggestion is either a machine-applicable edit or a help note. Only an
   edit appears in the `suggestions` array; a help note is part of
   `explanation` or a related location.
2. An edit MUST be local (one file, one contiguous span), MUST preserve type
   correctness, and MUST NOT change a public signature outside the edited
   module.
3. At most one machine-applicable edit per diagnostic.
4. No suggestion may introduce `unsafe`, suppress a check, or depend on
   runtime values.
5. No suggestion is emitted for a place or type that is poisoned by an earlier
   error.
6. SABRE has no `clone` operation; a "copy instead" suggestion exists only for
   `Copy` types.
7. The wording of suggestions is not stable; their presence and span are
   covered by tests.

### 12.7 Ownership explanation artifact (JSON)

[PROPOSED] The compiler MAY emit a machine-readable explanation of the
ownership analysis:

```
sabrec check --ownership=json path/to/file.sabre
```

The schema version is `"0.1"`. It is not registered in `tooling.md` yet, and it
is not the `sabrec ir --json` schema (`sir.md` O10). Example:

```json
{
  "schemaVersion": "0.1",
  "compiler": { "name": "sabrec", "version": "0.1.0" },
  "function": "@sbr$example$demo$f",
  "phase": "analyzed",
  "result": "rejected",
  "regions": [
    { "id": "'0", "origin": "param", "param": 0, "fixed": "caller" },
    { "id": "'1", "origin": "borrow", "point": "bb0@2", "live": ["bb0@2", "bb1@0"] }
  ],
  "loans": [
    { "id": 0, "region": "'1", "place": "%1.0", "kind": "shared",
      "root": "param:0", "origin": "bb0@2" }
  ],
  "moves": [
    { "place": "%2", "point": "bb1@3", "kind": "move" }
  ],
  "captures": [
    { "place": "%1", "kind": "shared", "region": "'2", "scope": "parallel$0" }
  ],
  "releases": [
    { "place": "%4", "point": "bb3@1", "region": "'3" }
  ],
  "conflicts": [
    { "kind": "exclusive-vs-shared", "loan": 0, "access": "bb2@1" }
  ],
  "diagnostics": [ "E4002" ]
}
```

Rules:

- Fields: `schemaVersion`, `compiler`, `function` (mangled symbol), `phase`
  (`built`, `analyzed`, `optimized` or `lowered`), `result` (`accepted` or
  `rejected`), and optional `regions`, `loans`, `moves`, `captures`,
  `releases`, `conflicts`, `diagnostics`.
- Unknown optional fields are omitted, never null.
- Ordering is deterministic: regions by id, loans by id, moves and conflicts
  by point then loan id, captures by scope then place.
- Points are `bbN@K`; no addresses, timestamps or absolute paths appear.
- The artifact is an explanation, not an input: a compiler MUST NOT consume it
  as SIR or as ownership facts.
- It contains no source text beyond symbol and place names; spans are omitted
  or expressed as `file:line:column` with paths relative to the package root.

[OPEN] B7: whether this artifact is a separate command, part of
`sabrec ir --json`, or part of the diagnostic JSON.

## 13. Guarantees and soundness

### 13.1 Invariants the checker guarantees

If the checker accepts a program (and every other phase accepts it), then:

1. **Initialization.** Every read, move, borrow, assign and drop through a
   place is definitely initialized on every path that reaches it.
2. **Moves.** No place is used after a move on any path; after a move it is
   uninitialized until reinitialized.
3. **Linear ownership.** On every path, every owning value is dropped or moved
   exactly once; no double drop; no forgotten drop except a permitted leak.
4. **Loans.** No access conflicts with a live loan on an overlapping place:
   shared loans admit reads and shared borrows; an exclusive loan admits only
   accesses through itself.
5. **Region containment.** Every loan's region is contained in its referent's
   region; every returned borrow is rooted in `self`, a single borrowed
   parameter or a static `const`.
6. **Reborrows.** A child region is contained in its parent; exclusive
   reborrows have exclusive parents.
7. **Exclusivity.** At most one exclusive loan exists per place, and no shared
   loan overlaps it.
8. **Captures.** Moved captures are `Sendable`; shared captures are
   `Shareable`; a capture's borrow does not outlive the `parallel` scope.
9. **`within`.** Every acquisition has exactly one release on every cleanup
   path, and the binding is not moved, reassigned or released explicitly.
10. **No double drop.**

Invariants 8 and 9 are conditional on `concurrency.md`'s open questions
(C1, C6) and on L5.

### 13.2 Soundness argument

Claim: safe code accepted by the checker cannot trigger undefined behavior
from an ownership violation. Safe code means no `unsafe` block, sound marker
derivation and correct drop flags.

The argument is by cases over the ownership-related UB classes of
`memory-model.md` §10.3:

- **Use-after-move.** Stage 1 rejects a read of a moved-from path (E4001).
- **Use-after-free.** An allocation is freed by the drop of its owner or by
  `release`. A borrow of a value keeps a live loan on that value's place until
  the borrow's region ends (liveness constraints), and the region is contained
  in the referent's place region (§8.2). A drop or move of the owner is an
  access to an overlapping place and conflicts with the live loan (E4022,
  E4023). Therefore no borrow can be used after its referent is freed. Raw
  pointers are excluded from safe code.
- **Double free.** Every owning value has one owner (O-1), a move leaves the
  source uninitialized, a drop requires initialization and leaves it
  uninitialized, and I5 requires exactly one drop or move per path. A second
  drop sees an uninitialized place and is rejected.
- **Uninitialized read.** Stage 1 (I1) rejects it.
- **Invalid value.** The type checker rejects most cases; validity is not an
  ownership property. `unsafe` is required to produce an invalid value.
- **Out-of-bounds / misaligned.** Not ownership properties: bounds checks and
  the type system. `unsafe` is required to bypass them.
- **Write to immutable.** A write needs exclusive access. Through a shared
  borrow there is no exclusive loan; through a `value` binding E4004/E4031
  rejects it; through a `const` the type checker rejects it.
- **Data race.** Sharing a value across tasks requires a shared borrow and a
  `Shareable` referent; mutation requires an exclusive borrow or interior
  mutability. Exclusivity means at most one task can hold the exclusive
  access, and shared access cannot write except through synchronization types
  whose API is responsible for ordering (`memory-model.md` §4.4).

Since every case is excluded, an execution of accepted safe code cannot reach
these UB classes from an ownership violation.

### 13.3 Assumptions and limits

The guarantee is conditional:

- **`unsafe`.** Inside `unsafe` the programmer upholds the aliasing and validity
  contract; the checker still checks ordinary places but not raw pointer
  accesses (`memory-model.md` §7).
- **Marker soundness.** `Sendable` and `Shareable` conformance is [OPEN C6].
  If a type conforms unsoundly, the concurrency guarantee fails.
- **Drop flags.** The validator does not prove that a drop flag matches
  initialization (`sir.md` O7). The guarantee assumes correct lowering.
- **`Text`/`Bytes`.** Their `Copy`/ownership/drop is [OPEN] O1. The guarantee
  is stated for whatever `needs_drop` and `Copy` the language finally assigns.
- **Cancellation and panic.** Whether a cancelled or panicking task runs
  cleanup is [OPEN] O4/C3. If it does not, the leak is permitted, not a
  memory-safety violation.
- **Leaks.** A leak is not UB at run time. The checker rejects leaks on normal
  paths; permitted leaks are listed in §9.5.
- **Dynamic borrow tracking.** The Miri-like profile's `borrow_tracking` model
  is [OPEN] M16; this document is about the static checker.

The argument is a proof sketch, not a mechanized proof. The specification does
not claim a formal soundness proof.

## 14. Implementation state

This section records facts. The normative rules are above.

### 14.1 stage0

The stage0 seed (`bootstrap/stage0/seed.exe`) does **not** implement ownership
or borrow checking. Exactly:

- `STATUS.md`: the Ownership / borrow checker is NOT STARTED. stage0 has no
  type checker and no ownership checker.
- Parameter syntax is `name: Type` only. The `borrow`, `mutate` and `take`
  modes are not parsed.
- `within` and `parallel` are not parsed and not executed; `defer` and
  `unsafe` are parsed and run (`bootstrap/stage0/README.md`; `concurrency.md`
  §9.1).
- All values are 64-bit integers. Records and variants exist only in their
  basic forms; there are no contracts, generics, pointers, module resolution
  or meta.
- There are no moves: assignment and passing copy a 64-bit word. A binding is
  always initialized by its declaration (`change name[: Type] = expression;`);
  there is no uninitialized local.
- There is no borrow type, no region, no loan and no drop. The heap is a bump
  allocator that is never reclaimed.
- `Text` descriptors are shared; there are no mutation operations on them.
- stage0 emits no diagnostic identifiers. A parse error prints
  `SABRE: parse error` and exits 1; an I/O failure prints `SABRE: io error`
  and exits 2.
- Last recorded results: 475/475 stage0 tests and 129/129 spec cases
  (`tests/` suite runs, 2026-12-21). Counts in other documents may be older.

### 14.2 Split

| Area | Specified | Enforced by stage0 | Checkable on SIR |
| --- | --- | --- | --- |
| move, use-after-move | [DECIDED] `ownership.md` | no | yes |
| `Copy` versus move | [DECIDED] `types.md`, `ownership.md` | no | yes |
| borrow exclusivity, loans | [DECIDED] `ownership.md` | no | yes |
| non-lexical regions | [DECIDED] `ownership.md` | no | yes (recorded facts) |
| region inference | [PROPOSED] §8, `type-inference.md` §6 | no | check only (`sir.md` §6.4) |
| definite initialization | [DECIDED] `ownership.md`, `sir.md` | no | yes |
| drop obligations, cleanup | [DECIDED] `ownership.md`, `sir.md` | no | yes |
| partial moves in select | [DECIDED] `patterns.md` | no | no (lowered before SIR) |
| `value`/`change` immutability | [DECIDED] `semantics.md` | no | no (erased) |
| pattern binding modes | [DECIDED] `patterns.md` | no | partial (lowered) |
| two-phase reservations | [PROPOSED] §7 | no | yes if materialized |
| `parallel` captures | [DECIDED] `ownership.md`; details `concurrency.md` | no | yes (markers [OPEN C6]) |
| `within` release | [DECIDED] `concurrency.md` §3 | no | yes |
| `unsafe` contract | [DECIDED] `ownership.md` | no | yes for ordinary places |
| diagnostics E4001-E4004 | named in `diagnostics.md` | no | yes |
| diagnostics E4020-E4024, E4027-E4031 | [PROPOSED] §12 | E4024 for native I32 reads | yes |
| ownership JSON artifact | [PROPOSED] §12.7 | no | yes |

The native seed checks definite initialization for I32 locals with direct
assignment and control-flow joins. `tests/native/run_native_tests.ps1`
exercises both accepted and rejected programs. The native seed currently
tracks binding slots. The SIR move-path, borrow and region analysis described
here is pending. `compiler/src/ownership.sabre` contains ownership helpers.

## 15. Open questions

New in this document:

- **B1. Two-phase borrows.** Whether deferred borrow materialization is the
  normative lowering, whether reservations are required, and whether
  `values.push(len(values))` is accepted by design (§7).
- **B2. `Copy` and drop of borrow types.** Whether `borrow T` is `Copy`,
  whether `mutate T` is, and whether either has drop glue. [PROPOSED] shared
  yes, exclusive no, no drop glue.
- **B3. Partial moves and move-path granularity.** How partial moves from a
  select are represented after lowering, given the one-bit-per-local SIR
  discipline (`sir.md` O7).
- **B4. Drop of borrow-containing values.** Whether dropping an aggregate with
  drop glue extends the region of its borrow fields to the drop point
  (§5.2).
- **B5. Unknown-index aliasing.** Whether range analysis may refine the
  may-alias bias of §6.4, and whether a rejected program gets a documented
  workaround.
- **B6. Member constraints.** Whether any future construct needs them and
  how they are solved (§8.4).
- **B7. Ownership artifact.** Whether §12.7 becomes a separate command, part
  of `sabrec ir --json` (`sir.md` O10), or part of the diagnostic JSON.
- **B8. Diagnostic registration.** The final numbers for the proposed E4xxx
  block and N4001-N4006, and whether the SIR validator's ownership failures
  use E5002.
- **B9. Defer captures.** The capture rules of a `defer` body and their
  regions (`concurrency.md` C8).
- **B10. `mutate` capture.** Whether a `mutate` capture across a task boundary
  is allowed (`concurrency.md` C1), and how the borrow checker represents it.
- **B11. Marker derivation.** `Sendable`/`Shareable` for borrows, arrays,
  `Text`, `Bytes` and contract objects (`concurrency.md` C6).
- **B12. `within` release protocol.** Whether release is followed by drop
  (`sir.md` O6), and how it interacts with the drop obligation (§9.4).
- **B13. Records with borrowed fields.** The limits of anonymous-region
  inference (`type-inference.md` T3; `README.md`).
- **B14. Region maintenance across passes.** Whether optimization passes
  re-infer, update or erase regions (`sir.md` O9).
- **B15. Multiple borrowed parameters.** Which parameter a returned borrow is
  tied to when there is no `self` and more than one borrowed parameter; the
  proposed rule is E4027 (§8.2).
- **B16. HIR and SIR agreement.** Whether the HIR pass and the SIR validator
  must produce identical loan ids, region ids and ownership blocks, or only
  the same accept/reject decision.
