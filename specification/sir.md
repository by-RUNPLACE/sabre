# SIR: the SABRE intermediate representation

Specification version 0.1. SIR format version `sir 0.1`.

Implementation state: not implemented. `STATUS.md` records "IR and optimizer"
as NOT STARTED. This document is a design contract for the compiler; it does
not describe existing behavior, and no part of it is claimed as implemented.

## 1. Scope

SIR is the mid-level IR between typed HIR and machine IR. It is the unit of
SIR-level validation, optimization and golden tests. `compiler/README.md`
places it after ownership analysis and before the optimizer and code
generation; `docs/architecture.md` names it "Mid IR (SIR - SABRE IR):
control-flow graph, explicit drops, explicit calls".

This document specifies:

- the structure of SIR modules, functions, blocks and instructions;
- how ownership facts, drops, cleanups and constants are represented;
- the phase list and the invariants a validator checks between phases;
- the textual dump format used by `sabrec ir` and by golden tests;
- the lowering contracts on both sides of SIR.

It does not specify SABRE source syntax or semantics (`grammar.ebnf`,
`types.md`, `ownership.md`, `semantics.md`), data layout or calling
conventions (`abi.md`), or machine IR, instruction selection and register
allocation (not documented yet; O11).

### 1.1 Decided, proposed, open

Every normative point carries one marker:

- **[DECIDED]** - normative. An implementation MUST follow it. "Decided"
  means decided by this document; it does not mean implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not
  normative, may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The O-numbers refer to section 13. An
  implementation MUST NOT assume an answer, in the same sense as the open
  questions in `README.md`.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposed design, not a normative
requirement.

## 2. Position in the pipeline

```
source
  -> lexer, parser, resolver, type checker          HIR, typed
  -> ownership / borrow checking                   HIR, checked
  -> meta expansion, monomorphization, desugaring  THIR
  -> SIR construction                             SIR, phase built
  -> validation and borrow facts                  SIR, phase analyzed
  -> optimization passes                          SIR, phase optimized
  -> lowering passes                              SIR, phase lowered
  -> instruction selection, register allocation    machine IR
  -> object writer, linker
```

The HIR/THIR split is a front-end detail that this repository does not
otherwise specify. What SIR requires is fixed: it receives a fully typed,
name-resolved, monomorphic, ownership-checked program, and nothing in SIR
depends on source syntax or source spans for correctness.

SIR is per module. Cross-module references are symbols, not indices. Whole
program facts (linker symbols, vtables, runtime layout) are not SIR facts.

## 3. Module structure

### 3.1 Items and symbols [DECIDED]

- A SIR module is one source module after meta expansion and
  monomorphization.
- Items are `const`, `extern fn` declarations, `fn` declarations and `fn`
  definitions.
- Symbols are mangled as specified in `abi.md`; foreign symbols are not
  mangled.
- Every function referenced by a call is declared or defined in the module.
- A symbol is defined at most once in a module. Uniqueness across the linked
  program is a linker responsibility.
- There is no mutable module-level state: `semantics.md` makes module-level
  `change` an error, so `const` is the only data item.
- There is no module initializer in SIR 0.1. Module-level constants are
  compile-time values. If runtime initialization is ever introduced it is a
  synthesized function called by the entry stub (O18).

### 3.2 Types [DECIDED]

- SIR types are SABRE types after substitution: no generic parameters, no
  type variables, no inference.
- Contract types remain; dynamic dispatch is not eliminated before SIR.
- Borrow types are region-erased: `borrow T` and `mutate T`. Regions are
  analysis facts (§6.3), not part of the type, because SABRE source has no
  lifetime syntax (`ownership.md`).
- SIR is layout-agnostic. Fields are identified by declaration index and
  variant cases by path, never by byte offset or tag value. Layout is defined
  by `abi.md` and applied by the backend.
- Type aliases are expanded. Nominal types are canonical by declaration.
- Canonical printing: primitive names as in `types.md` (`I32`, `Text`, ...),
  the unit type as `()`, composite types in the surface grammar's syntax,
  nominal types fully qualified as `package.module.Name` with generic
  arguments when present.

### 3.3 Functions and signatures [DECIDED]

- A function has a mangled symbol, a signature and either a body or no body.
- Parameters are explicit and positional. `self` is parameter 0; there is no
  implicit receiver.
- Every parameter has a mode: `take`, `borrow` or `mutate`. `take` is the
  default in source, but SIR always prints the mode.
- Generic parameters do not exist in SIR; every instantiation is a separate
  function with its own symbol.
- The return type is always written; `()` for no value, `Never` for a
  non-returning function.
- Foreign declarations (`extern fn`) use the C ABI at the boundary and have
  only `take` parameters of C-compatible types (`abi.md`).
- Function types in SIR print parameter modes:
  `routine(take I32, borrow Text) -> ()`. The surface grammar's
  `routine(type_list)` does not spell modes; that divergence is a language
  question (O3).

### 3.4 Locals and the value index space [DECIDED]

Each function has one index space for parameters, locals, block arguments and
instruction results:

- Indices are unique and dense: `%0` to `%N-1`.
- Parameters occupy `%0` to `%n-1` in signature order.
- Remaining indices are assigned in textual order: local declarations first,
  then block arguments and instruction results in block layout order.
- An index is either a local or a value:
  - a local is declared storage: a parameter or a `local` declaration; it is
    a place root, not an SSA definition;
  - a value is an SSA definition: a block argument or an instruction result.
- Every index has exactly one type.

Local declarations have no initializer and no definition. A local is
initialized by the first `store` on a path; `assign` requires it to be
initialized already (§4.6).

### 3.5 Blocks [DECIDED]

- A function body is an ordered list of blocks. `bb0` is the entry and has no
  predecessors.
- Layout order is the order in the dump. It is the printer's order and may
  differ from source order; edges are explicit.
- A block has parameters, an optional `unsafe` marker [PROPOSED] (O15), zero
  or more statements, and exactly one terminator as its last line.
- Block arguments replace phi nodes. Every edge passes operands matching the
  target block's parameters in number and type.
- In `built` SIR an unreachable block MAY exist. From `optimized` on, every
  block except the entry MUST be reachable.

### 3.6 Terminators [DECIDED]

Every block ends in exactly one terminator:

| Terminator | Meaning | Successors |
| --- | --- | --- |
| `goto bb(args)` | unconditional edge | one |
| `branch %c, bb1(), bb2()` | `Bool` test | two |
| `switch %v { C => bb(), default => bb() }` | integer or `Bool` equality dispatch | one per arm |
| `match %b { Case(...) => bb(), default(%v) => bb() }` | variant inspection through a borrow; does not consume `%b` | one per arm |
| `match.move %v { Case(...) => bb(), default(%v) => bb() }` | variant consumption; `%v` is moved | one per arm |
| `return [%v]` | function return; consumes `%v` | none |
| `trap reason` | abort (overflow, bounds, ...); no cleanup runs | none |
| `unreachable` | assertion that control cannot reach here; codegen emits a trap | none |

`trap` and `unreachable` are noreturn. A block whose instruction has type
`Never` (a call to a panicking or exiting routine) MUST end in `unreachable`
or `trap`.

The binding grammar of `match` arms is given in §10.2; the semantics of
payload binding and disposal are open (O8). A dispatch with no test at all (a
single wildcard arm) is written as `goto`.

## 4. Values and places

### 4.1 SSA decision [DECIDED]

SIR is SSA for values and non-SSA for places. Every value is defined once and
dominates its uses. Places are not values and are not renamed.

Justification:

1. Ownership, drop and borrow facts are properties of places: "is this slot
   initialized", "is this slot borrowed", "was this field moved". A pure SSA
   value has no identity that such facts can attach to across statements.
2. Borrows need stable place identity. A borrow points at a place, and the
   loan must be checked against every later access to that place.
3. Drops and cleanups are place operations. Making them explicit requires the
   place layer.
4. SSA value form keeps expressions, constants and block arguments simple for
   optimization and for deterministic dumps.
5. Block arguments avoid phi nodes and their parallel-copy edge cases;
   critical edges are explicit in lowering.

Consequence: mutable state lives only in locals. A pass that wants SSA
memory runs a promotion pass that turns non-borrowed, non-address-taken locals
into values. That pass is an optimization, not part of SIR's definition.

### 4.2 Places and projections [DECIDED]

```
place      = base, { projection }
base       = value | symbol
projection = ".", index            ; field by declaration index
           | "[", operand, "]"     ; array or slice element
           | ".deref"              ; pointee of borrow, mutate or pointer
```

- A base is a value index or a `const` symbol. A value base that is not a
  local (a borrow or pointer value) requires `.deref` as its first projection.
- `.i` requires a record type and `i` is a valid field index.
- `[i]` requires `[T; N]` or `[T]`; the index type is the target's index type
  (O14).
- `.deref` requires the current type to be `borrow T`, `mutate T` or a raw
  pointer type. It may follow a field or index projection when that projection's type is a borrow or pointer.
- A place rooted at a `const` is read-only. A place reached through `borrow`
  is read-only. A place reached through `mutate` is writable.
- Places overlap when one is a prefix of the other, or when both index the
  same array and the indices are not provably distinct. Field projections
  with different constant indices are disjoint.

### 4.3 Operands and inline constants [DECIDED]

An operand is either a value or an inline scalar constant:

```
operand = value | scalar
scalar  = integer | float | "true" | "false" | char
```

`Text`, `Bytes`, aggregate and `()` constants are always defined by a `const`
instruction or a `const` item, because they need a typed constant form and,
for text, an interned data payload.

An operand index that names a local is an implicit read of that local. It is
allowed only when the local's type is `Copy`, in which case it means `copy`.
A non-`Copy` local is read only by the explicit `move` instruction.

### 4.4 Aggregate construction [DECIDED]

`make ctor(%a, %b)` constructs a record, variant case or array:

- record: fields in declaration order;
- variant: `Type.Case(...)`, payload fields in declaration order;
- array: `make [T; N](...)` with exactly `N` elements.

Named field initializers and named pattern fields are resolved in HIR; SIR
is positional. Aggregate layout is not visible in SIR.

### 4.5 Aggregate destruction [DECIDED]

- `move` applies only to a whole local (`%n` with no projection). A local
  becomes uninitialized after the move.
- `drop` applies only to a whole local.
- `store` applies only to a whole local.
- `assign` applies to any place.
- `copy` and `borrow` apply to any place.
- `match.move` consumes a whole variant value and distributes its payload to
  the arms (§3.6; arm binding rules are O8). There is no downcast projection
  and no field extraction that moves a field out of an aggregate.
- A `Copy` field of a record is read with `copy %r.i`; a non-`Copy` field
  cannot be moved out. This mirrors `ownership.md` rule 4 ("Moving a field out
  of a record or variant is not allowed").

Justification: with whole-local moves and drops, initialization is one bit
per local, and partial-move tracking is unnecessary. Aggregate-level
operations (`match.move`, `assign`) are the only ways to touch a component
of a live aggregate.

### 4.6 Place writes [DECIDED]

| Statement | Precondition | Effect |
| --- | --- | --- |
| `store %v, %p` | `%p` uninitialized, or `needs_drop(T)` is false | `%p` becomes initialized |
| `assign %v, %p` | `%p` initialized | old value at `%p` is dropped, then `%v` stored |
| `drop %p` | `%p` initialized and `needs_drop(T)` | `%p` becomes uninitialized |

`needs_drop(T)` is a type property: false for `Copy` types and for types with
no owning resources. Whether `Text` and `Bytes` need a drop is not settled by
the language specification (O1).

## 5. Instructions

### 5.1 Statements and rvalues

Statements:

```
%v = rvalue
store %v, %p
assign %v, %p
drop %p
```

Rvalues:

| Form | Result | Rules |
| --- | --- | --- |
| `const C : T` | `T` | fully evaluated constant (§8) |
| `copy %p` | type of `%p` | `%p`'s type MUST conform to `Copy` |
| `move %l` | type of `%l` | `%l` is a whole local, not `Copy`; `%l` becomes uninitialized |
| `borrow shared %p` | `borrow T` | see §6 |
| `borrow exclusive %p` | `mutate T` | see §6 |
| `make ctor(...)` | constructed type | field count and types match the declaration |
| `fn @sym` | routine type | function value |
| `neg`, `neg.wrap`, `not`, `bit_not`, `fneg` | operand type | `not` is `Bool` only |
| `add`, `sub`, `mul`, `div`, `rem` | operand type | checked; abort on overflow or zero divisor |
| `add.wrap`, `sub.wrap`, `mul.wrap`, `neg.wrap` | operand type | two's complement wrap |
| `fadd`, `fsub`, `fmul`, `fdiv` | operand type | IEEE-754, no fast-math |
| `bit_and`, `bit_or`, `bit_xor`, `shl`, `shr` | operand type | integers only; shift amount masked per `types.md` |
| `eq`, `ne`, `lt`, `le`, `gt`, `ge` | `Bool` | primitive scalars only; user types use contract calls |
| `cast %v as T` | `T` | only the conversions in `types.md`; may abort |
| `call @sym(args)` | callee return type | SABRE ABI |
| `call.foreign @sym(args)` | callee return type | C ABI; unsafe-only |
| `call.indirect %f(args)` | function type's return | SABRE ABI |
| `call.virtual %obj, slot(args)` | contract method return | dynamic dispatch |
| `intrinsic @name<types>(args)` | registry-defined | §5.3 |

Checked arithmetic and trapping casts abort the process (or the task) without
running cleanup, matching `ownership.md` and `abi.md`. They are not CFG
successors. A lowering pass MAY expand them into explicit branches to `trap`
blocks (O14).

Operator overloading never reaches SIR: `a + b` on a user type is already a
call to `Add.add`, and comparisons on aggregates are contract calls.

### 5.2 Calls and dispatch [DECIDED]

- Direct calls name a symbol declared or defined in the module. Argument
  count and types match the signature.
- Argument modes are checked against the signature:
  - `take`: the operand is an owned value (result of `move`, `copy`, `make`,
    `const`, a call, or `fn`), a `Copy` local read, or an inline constant.
    The callee owns it.
  - `borrow`: the operand has type `borrow T` (or `mutate T`, a shared
    reborrow [PROPOSED]).
  - `mutate`: the operand has type `mutate T`.
- Implicit call-site borrows from the source language become explicit
  `borrow` rvalues in SIR before the call.
- `call.foreign` targets an `extern fn` and MUST occur in an `unsafe` block
  (§9, L1) [PROPOSED].
- `call.indirect` uses the modes in the function type (O3).
- `call.virtual %obj, n(args)`: `%obj` is a contract object (fat pointer,
  `abi.md`); `n` is the vtable slot in contract declaration order; `args`
  exclude the receiver, which is supplied from `%obj`. The exact ownership of
  the data pointer and the coercion into a contract object are open (O2).
- Calls returning `Never` are followed by `unreachable` (§3.6).

### 5.3 Intrinsics [DECIDED boundary, OPEN registry]

Intrinsics are the only target-specific or unchecked operations that enter
SIR. They are named `@package.module.name` and may carry type arguments:

```
%3 = intrinsic @sbr.core.size_of<I32>()
%4 = intrinsic @sbr.core.ptr_offset(%3, %1)
```

- The registry is compiler-known and versioned with the compiler. An unknown
  intrinsic is a validator error.
- Intrinsics that dereference raw pointers, perform volatile or atomic
  access, or convert integers to pointers are unsafe-only [PROPOSED].
- The contents of the registry are open (O13). A minimum set is expected to
  cover `size_of`, `align_of`, pointer offset/read/write, volatile access,
  atomic operations, and `assume`.

### 5.4 Inline assembly boundary [DECIDED]

The SABRE 0.1 grammar has no inline assembly construct, so SIR has none.
Syscall instructions and entry stubs are generated by the backend, not
written in SIR. If the language later gains inline assembly, it enters SIR as
an opaque intrinsic with an explicit template, operand list, clobber list and
unsafe requirement (O12).

## 6. Ownership in SIR

### 6.1 Access modes [DECIDED]

The source-level vocabulary maps to SIR operations as follows:

| Source | SIR operation |
| --- | --- |
| `take` of a non-`Copy` value | `move` (or an owned rvalue) |
| `take` of a `Copy` value | `copy` |
| `borrow` | `borrow shared` |
| `mutate` | `borrow exclusive` |

`move` is an operation, not a mode. Modes exist only in signatures.

### 6.2 Borrow values [DECIDED]

- `borrow shared %p` yields a `borrow T` value; `borrow exclusive %p` yields
  `mutate T`.
- Borrows are values: they can be stored in locals, passed, returned and
  matched.
- A borrow's region is an analysis fact, not part of its type.
- A reborrow borrows through an existing borrow: `borrow shared %b.deref`.
- Pattern bindings of a `match` on a borrow are reborrows of the payload with
  the scrutinee's borrow kind [PROPOSED].

### 6.3 Regions and the ownership table [PROPOSED]

Regions are numbered `'0`, `'1`, ... per function. Each region has an origin
(`caller` for a region that outlives the call, `local` otherwise) and, for
local regions, a live range expressed as `bbN@K` positions, where `K` is the
0-based index of a statement in the block. Regions follow non-lexical
lifetimes (`ownership.md`): a region ends at the last use of the borrow.

In `analyzed` and `optimized` dumps the function MUST contain one ownership
block listing the facts; in `lowered` dumps it MAY be present. For a function
`inspect(%0: borrow Holder)` with `%1: Holder` and
`%2 = borrow shared %1.0`:

```
ownership {
    param %0: shared in '0
    borrow %2 = shared %1.0 in '1
    region '0: caller
    region '1: local live [bb0@1, bb0@2]
}
```

Entries:

- `param %p: kind in 'r` - a parameter of borrow or mutate type, with the
  caller's region.
- `borrow %v = kind place in 'r` - every value produced by a borrow
  instruction. Match-arm reborrows are derived from the scrutinee region and
  are not required to have entries.
- `region 'r: origin [live [start, end]]` - origin is `caller` or `local`;
  `local` regions carry a live range.

The exact table syntax is proposed and may change; the facts it records are
the contract.

### 6.4 Where borrow checking happens [DECIDED]

- Full borrow and region inference runs on typed HIR, before SIR, so that
  diagnostics carry source spans and the language's non-lexical regions are
  resolved once. `ownership.md` is the normative rule set.
- SIR records the accepted region assignment; it does not re-infer regions.
- The SIR validator re-checks the local ownership invariants (§9, O1-O5)
  because optimization and lowering passes can invalidate them.
- A pass that changes borrow structure MUST either update the recorded facts
  and re-validate, or run after borrows have been erased (O9).

### 6.5 Ownership invariants

See §9. The rules in `ownership.md` are the authority; SIR invariants are the
checkable subset of them after lowering.

## 7. Cleanup

### 7.1 Drop [DECIDED]

- `drop %l` destroys a whole local and is a primitive SIR statement.
- Drop glue is defined by the type: fields are dropped in declaration order
  [PROPOSED; `ownership.md` does not fix the order], variants switch on the
  active case, and heap-owning types release their storage.
- Dropping a type with `needs_drop(T) = false` is not represented: there is
  nothing to do.
- Drop does not run on abort. `ownership.md`: a process abort does not run
  cleanup; `abi.md`: there are no unwind tables for language semantics.

### 7.2 Scope cleanup stack [DECIDED]

Each source scope has one ordered cleanup stack. Entries are pushed when a
local is initialized, when a `defer` block is registered, or when a `within`
resource is acquired. On scope exit the entries run in reverse order (LIFO),
whether the exit is normal, `give`, `stop`, `skip` or error propagation
(`ownership.md`).

### 7.3 `defer` lowering [DECIDED structure, OPEN control flow]

`defer { body }` registers `body` on the current scope's cleanup stack at the
point where the `defer` statement executes. In SIR:

- the body is emitted as ordinary blocks reachable only from the cleanup
  edges of that scope;
- its own nested scopes and drops are emitted on the same cleanup path;
- multiple defers run in reverse registration order, interleaved with local
  drops and `within` releases according to the single LIFO stack.

Control flow out of a `defer` body (`give`, `stop`, `skip`) is not specified
by the language documents (O5).

### 7.4 `within` lowering [PROPOSED]

`within name = expr { body }`:

1. evaluate `expr` into a local;
2. push the resource on the cleanup stack;
3. emit `body`;
4. on scope exit, emit a call to `Releasable.release(mutate %res)`.

Whether the release call is followed by the resource's ordinary drop is open
(O6). Release failure and panic behavior are open (O6).

### 7.5 Early exits and the cleanup protocol [DECIDED]

`give`, `stop`, `skip` and `attempt` propagation MUST run the cleanup stacks
of every exited scope. SIR represents this with ordinary blocks; there are no
unwind edges.

Protocol:

- Each early exit branches to the innermost cleanup block it must run.
- Cleanup blocks are chained: each runs the entries of one scope, then
  branches to the next outer cleanup block or to a final block.
- The exit payload is threaded as block arguments. A `give` chain carries the
  return value; an `attempt` chain carries the error value; `stop` and `skip`
  carry nothing.
- The final block of a return chain ends in `return`; the final block of an
  `attempt` chain constructs `Err` and returns; the final block of `stop` or
  `skip` jumps to the loop exit or continue block.
- Cleanup blocks are entered only at scope exit: from the end of a scope's
  body or from an early-exit edge. They are never targets of ordinary
  intra-scope branches.
- Each chain drops exactly the entries of the scopes it crosses, once, in
  LIFO order.

Example. Source:

```
routine f() -> I32 {
    value a = make_a();
    select 0 {
        0 => {
            value b = make_b();
            give 1;
        }
        _ => {
            give 0;
        }
    }
}
```

SIR shape for the `give` path, with `A` and `B` owning types:

```
fn @sbr$example$demo$f() -> I32 {
    %0: A
    %1: B
    bb0() {
        %2 = call @make_a()
        store %2, %0
        %3 = call @make_b()
        store %3, %1
        %4 = const 1 : I32
        goto bb1(%4)
    }
    bb1(%5: I32) {
        drop %1
        goto bb2(%5)
    }
    bb2(%6: I32) {
        drop %0
        return %6
    }
}
```

Every exit from the inner scope, normal or `give`, enters `bb1`; every exit
from the outer scope enters `bb2`.

### 7.6 Drop flags [PROPOSED]

Initialization is one bit per local (§4.5). If a local may or may not be
initialized at a merge point, lowering MUST make the state definite before
any operation that requires it:

- materialize a `Bool` local flag;
- set it on initialization paths, clear it on move or drop;
- guard the conditional drop with a branch, for example
  `branch %flag, bb1(), bb2()` where `bb1` drops the local and both arms
  rejoin at `bb3`.

The validator checks definite initialization (§9, I1) but does not prove that
a flag exactly corresponds to a local's initialization state; the flag
discipline is a lowering obligation, not a checked invariant in 0.1 (O7).

### 7.7 `attempt` lowering [DECIDED]

`attempt e` in a routine returning `Result<U, E>` with `e: Result<T, E>`:

```
%0 = <e>
match.move %0 {
    Result.Ok(%1) => bb1(%1),
    Result.Err(%2) => bb2(%2),
}
bb1(%3: T) { ... }
bb2(%4: E) {
    goto bb3(%4)   ; cleanup chain, then build Err and return
}
```

The error payload travels through the cleanup chain exactly like a return value
(§7.5).

### 7.8 Abort, panic and unwind [DECIDED]

- SIR has no unwind edges. SABRE has no exceptions; panics abort the process or
  the task, and aborts do not run cleanup (`ownership.md`, `abi.md`).
- `trap reason` terminates a block and runs no cleanup.
- A runtime panic is a call to a `Never`-returning routine, followed by
  `unreachable`.
- Structured `parallel` scopes join or cancel their branches. What cancellation does to a canceled branch's cleanup stack is open (O4).

### 7.9 `parallel` lowering [PROPOSED]

`parallel` is structured concurrency. Each top-level statement in a parallel
block is one branch on its own task; the scope joins them and cancels the
rest on error or panic (`semantics.md`).

The proposed lowering, before the `optimized` phase:

- each branch becomes a lifted task function; captured values are an
  environment record passed to it;
- moved captures follow `Sendable`; shared captures follow `Shareable` and are
  passed as borrows;
- the scope emits calls to runtime spawn, join and cancel primitives.

SIR therefore has no parallel-specific instruction. The runtime symbol
interface is not specified (`runtime/README.md`), and closure representation
is open (O3, O4).

## 8. Constants and the const-eval boundary

### 8.1 Constant forms [DECIDED]

A constant is typed and fully evaluated:

```
constant = scalar | "true" | "false" | char | text | bytes | "()"
         | "fn", symbol
         | ctor, "(", [constant {, constant}], ")"
         | "[", [constant {, constant}], "]"
```

- Integer constants are decimal, with an optional leading `-`; the validator
  checks they fit the ascribed type.
- Float constants are printed as exact IEEE-754 bit patterns:
  `f64(0x3ff0000000000000)`, `f32(0x3f800000)`. This keeps golden files exact
  for NaN payloads, infinities and signed zero.
- `Text` and `Bytes` constants are printed with SABRE escapes; the dump is
  ASCII, so non-ASCII scalar values are printed as `\u{...}`.
- Aggregate constants use the constructor form; the expected type supplies
  the meaning.
- Borrows are not constants. A borrow of a `const` is a place operation with
  static duration, not a constant value.

### 8.2 Const-eval boundary [DECIDED]

- Constant expressions, array lengths, generic arguments and `meta` routines
  are evaluated by the front end, before SIR. SIR is not an interpreter and
  never evaluates a language constant expression.
- Every `const` operand in SIR is fully evaluated and typed.
- Module-level `value` items are constants (`semantics.md`); their
  initializers are evaluated before SIR and appear as `const` items.
- Optimization-time constant folding is not language const-eval. It MUST
  preserve observable behavior: it may not remove a trap (overflow, division
  by zero, invalid cast) and it must respect the build profile's overflow
  setting.

## 9. Phases and validation

### 9.1 Phase list [DECIDED]

| Phase | Produced by | Requires | Ownership block |
| --- | --- | --- | --- |
| `built` | THIR to SIR lowering | S, T, I invariants | absent |
| `analyzed` | validation and borrow facts | S, T, I, O invariants | present |
| `optimized` | optimization passes | same as `analyzed`, re-checked around every pass | present |
| `lowered` | lowering passes | S, T, I; O while borrows remain | optional |

Transitions:

- `built` to `analyzed`: attach the ownership facts and validate.
- `analyzed` to `optimized`: run passes. The SIR MUST be validated before and
  after every optimization pass (`compiler/README.md`).
- `optimized` to `lowered`: run lowering passes, validating at the end of
  each.
- `lowered` is terminal for SIR. The backend consumes only `lowered` SIR.

The phase is recorded in the dump header. Whether a SIR phase is also the
incremental-compilation cache artifact is open (O17).

### 9.2 Invariants

The validator checks the following. Each has a stable identifier used in
diagnostics.

Structural:

- **S1** `bb0` is the entry and has no predecessors. Every block ends with
  exactly one terminator, as its last line.
- **S2** Block labels are unique and every referenced label is defined. Every
  edge passes operands matching the target's parameters in number and type.
- **S3** Every value index is defined exactly once and dominates every use.
  Block parameters are defined at block entry.
- **S4** The index space is dense `%0..%N-1`, each index has one type, and the
  layout is the one defined in §3.4. Parameters match the signature.
- **S5** Reachability: unreachable blocks are allowed only in `built` and MUST
  be removed before `optimized`.

Types:

- **T1** Every instruction is well-typed: operand types, result type, and
  opcode restrictions (for example `not` on `Bool`, `eq` on primitive
  scalars, checked arithmetic on integers).
- **T2** Every place is well-formed: valid base, valid projection sequence,
  field index in range, index type correct, `.deref` only on borrow, mutate
  or pointer types, no writes through `borrow` or `const`.
- **T3** Every call matches its callee's signature in arity, types and modes;
  foreign calls use only C-compatible types.
- **T4** `switch` arm constants have the discriminant type and no duplicate
  arms; `match` arms name declared cases exactly once and cover all cases or
  have a `default`.
- **T5** `return` matches the function's return type and consumes its
  operand; `trap` and `unreachable` are noreturn; a `Never` instruction is
  followed only by `unreachable` or `trap`.

Initialization:

- **I1** Every read, move, borrow, drop or assign through a place is
  definitely initialized on every path that reaches it.
- **I2** `store` sees an uninitialized place or a type with no drop glue;
  `assign` sees an initialized place; `drop` sees an initialized place.
- **I3** `move` applies to a whole local of non-`Copy` type; `copy` applies
  only to `Copy` types.
- **I4** At `return`, no live local has a drop obligation, and the return
  operand is consumed.
- **I5** On every path, every owning value is dropped or moved exactly once:
  no double drop, no forgotten drop.

Ownership:

- **O1** No move, write or drop through a place while an incompatible loan on
  an overlapping place is live. Shared loans may coexist; an exclusive loan
  excludes every other loan.
- **O2** Loan/access rules for assignments and drops: the place of a live loan
  is not moved, dropped or reassigned.
- **O3** Region containment: a borrow's region is contained in its referent's region; a returned borrow derives from a parameter or a static `const`.
- **O4** Reborrow rules: the child region is inside the parent region; a
  reborrow of a shared borrow is shared; a reborrow of an exclusive borrow may
  be shared or exclusive.
- **O5** Call argument access matches the declared modes (§5.2).

Lowering:

- **L1** [PROPOSED] Raw pointer dereference and foreign calls occur only in
  blocks marked `unsafe`.
- **L2** Every early-exit edge enters a cleanup chain that drops exactly the
  crossed scope entries once, LIFO (§7.5).
- **L3** The dump is canonical (§10): deterministic ordering, no timestamps,
  no absolute paths, no addresses.

### 9.3 Validator policy [DECIDED]

- The validator runs at every phase boundary and around every optimization
  pass.
- A failure is a family 5 diagnostic (`diagnostics.md`). The `structured`
  field SHOULD carry the violated invariant id, the function symbol and the
  block label.
- A validation failure on `built` SIR is a compiler defect. The compiler MUST
  NOT emit object code from invalid SIR.
- The validator is not a substitute for the front-end checks: it sees fewer
  source facts than HIR does.

## 10. Textual dump

### 10.1 Encoding and canonical layout [DECIDED]

- ASCII only, UTF-8 encoding. Non-ASCII constant content is escaped.
- LF line endings, single trailing newline at end of file.
- One instruction, terminator, declaration or block header per line.
- 4-space indentation per nesting level (function body, block body,
  ownership block). No tabs, no trailing whitespace.
- `;` starts a comment. A comment occupies a whole line: the first
  non-space character is `;`. There are no trailing comments.
- One blank line after the header and between top-level items; no blank lines
  inside a function.
- The dump contains no timestamps, absolute paths, memory addresses or
  hash-map iteration order.

### 10.2 Grammar

Line-oriented. `NL` is a newline; `line` productions are complete lines.

```
dump            = header, { item } ;
header          = "sir", version, NL, "target", target, NL,
                  "phase", phase, NL, "module", module_id, NL ;
version         = "0.1" ;
target          = "x86_64-windows" | "x86_64-linux" ;
phase           = "built" | "analyzed" | "optimized" | "lowered" ;
module_id       = mod_char, { mod_char } ;
mod_char        = letter | digit | "_" | "-" | "$" ;

item            = const_item | extern_item | fn_decl | fn_def ;
const_item      = "const", symbol, ":", type, "=", constant, NL ;
extern_item     = "extern", "fn", symbol, signature, NL ;
fn_decl         = "fn", symbol, signature, NL ;
fn_def          = "fn", symbol, signature, { attribute }, "{", NL,
                  { local_decl }, { block }, [ ownership_block ], "}", NL ;
attribute       = "attr", name, [ "(", constant, ")" ] ;
signature       = "(", [ param, { ",", param } ], ")", "->", type ;
param           = [ value, ":" ], mode, type ;
mode            = "take" | "borrow" | "mutate" ;

local_decl      = value, ":", type, NL ;
block           = label, "(", [ block_param, { ",", block_param } ], ")",
                  [ "unsafe" ], "{", NL, { statement | terminator }, "}", NL ;
block_param     = value, ":", type ;

statement       = value, "=", rvalue, NL
                | "store", operand, ",", place, NL
                | "assign", operand, ",", place, NL
                | "drop", place, NL ;

rvalue          = "const", constant, ":", type
                | "copy", place
                | "move", place
                | "borrow", borrow_kind, place
                | "make", ctor, "(", [ operand, { ",", operand } ], ")"
                | "fn", symbol
                | unop, operand
                | binop, operand, ",", operand
                | "cast", operand, "as", type
                | "call", symbol, args
                | "call.foreign", symbol, args
                | "call.indirect", operand, args
                | "call.virtual", operand, ",", index, args
                | "intrinsic", intrinsic, args ;
args            = "(", [ operand, { ",", operand } ], ")" ;
intrinsic       = "@", name, { ".", name }, [ "<", type, { ",", type }, ">" ] ;
borrow_kind     = "shared" | "exclusive" ;
ctor            = type, [ ".", name ] ;

terminator      = "goto", edge
                | "branch", operand, ",", edge, ",", edge
                | "switch", operand, "{", switch_arm, { ",", switch_arm },
                  [ ",", default_arm ], "}"
                | "match", operand, "{", match_arm, { ",", match_arm },
                  [ ",", default_match_arm ], "}"
                | "match.move", operand, "{", match_arm, { ",", match_arm },
                  [ ",", default_match_arm ], "}"
                | "return", [ operand ]
                | "trap", trap_reason
                | "unreachable" ;
edge            = label, "(", [ operand, { ",", operand } ], ")" ;
switch_arm      = constant, "=>", edge ;
default_arm     = "default", "=>", edge ;
match_arm       = type_path, ".", name, [ "(", [ value, { ",", value } ], ")" ],
                  "=>", edge ;
default_match_arm = "default", "(", value, ")", "=>", edge ;
trap_reason     = "overflow" | "divide_by_zero" | "bounds" | "invalid_cast"
                | "invalid_bool" | "null_deref" | "alignment" | "abort" ;

ownership_block = "ownership", "{", NL, { ownership_entry }, "}", NL ;
ownership_entry = "param", value, ":", borrow_kind, "in", region, NL
                | "borrow", value, "=", borrow_kind, place, "in", region, NL
                | "region", region, ":", region_origin,
                  [ "live", "[", position, ",", position, "]" ], NL ;
region          = "'", index ;
region_origin   = "caller" | "local" ;
position        = label, "@", index ;

place           = base, { projection } ;
base            = value | symbol ;
projection      = ".", index | "[", operand, "]" | ".deref" ;

operand         = value | scalar ;
value           = "%", index ;
label           = "bb", index ;
index           = digit, { digit } ;

symbol          = "@", symbol_char, { symbol_char } ;
symbol_char     = letter | digit | "_" | "$" | "." | "-" ;

type            = type_path
                | "(", ")"
                | "[", type, [ ";", integer ], "]"
                | "routine", "(", [ type_mode, { ",", type_mode } ], ")",
                  [ "->", type ]
                | "borrow", type
                | "mutate", type ;
type_mode       = [ mode ], type ;
type_path       = name, { ".", name }, [ "<", type, { ",", type }, ">" ] ;
name            = identifier ;

constant        = scalar | "true" | "false" | char | text | bytes | "()"
                | "fn", symbol
                | ctor, "(", [ constant, { ",", constant } ], ")"
                | "[", [ constant, { ",", constant } ], "]" ;
scalar          = integer | float ;
integer         = [ "-" ], digit, { digit } ;
float           = ( "f32" | "f64" ), "(", "0x", hexdigit, { hexdigit }, ")" ;
char            = "'", char_content, "'" ;
text            = '"', text_content, '"' ;
bytes           = 'b"', text_content, '"' ;
unop            = "neg" | "neg.wrap" | "not" | "bit_not" | "fneg" ;
binop           = "add" | "add.wrap" | "sub" | "sub.wrap" | "mul" | "mul.wrap"
                | "div" | "rem" | "fadd" | "fsub" | "fmul" | "fdiv"
                | "bit_and" | "bit_or" | "bit_xor" | "shl" | "shr"
                | "eq" | "ne" | "lt" | "le" | "gt" | "ge" ;
NL              = newline ;
```

`identifier`, `letter`, `digit` and `hexdigit` are as in `lexical.md`.
`char_content` and `text_content` use its escapes; the dump prints every
non-ASCII scalar as `\u{HEX}`.

### 10.3 Indexing and naming [DECIDED]

- Values and locals: `%` and a decimal index (§3.4).
- Blocks: `bb` and a decimal index in layout order.
- Regions: `'` and a decimal index.
- Symbols: `@` and the mangled name from `abi.md`.
- Types: canonical form (§3.2).
- Field projections: declaration index, not name.
- Variant cases: `Type.Case` by name.
- Parameters: a function definition prints `%i: mode type`; a declaration
  (`extern fn`, `fn` without a body) omits the index and prints
  `mode type`.
- Match bindings are values defined by the terminator. Their types are the
  matched case's field types, or borrows of them when the scrutinee is a
  borrow; the edge passes them to the successor's parameters.

### 10.4 Spans and annotations [PROPOSED]

Source spans are metadata, not structure. The canonical dump omits them. A
printer option (`--spans`) adds full-line comments before the affected
instruction:

```
; span src/main.sabre:12:9-12:17
%3 = call @sbr$pkg$mod$f(%2)
```

Paths are relative to the package root so the output stays deterministic.
Span comments are ignored by readers.

### 10.5 Example

The following is illustrative SIR for a function that branches on an integer,
merges a return value in `bb4` and reassigns a local. It conforms to the
grammar above and to the invariants; it is not output of an existing
compiler.

```
sir 0.1
target x86_64-windows
phase analyzed
module example$demo

const @LIMIT: I32 = 10

extern fn @ExitProcess(take U32) -> ()

fn @sbr$example$demo$merge_demo(%0: take I32) -> I32 {
    %1: I32
    bb0() {
        store %0, %1
        goto bb1()
    }
    bb1() {
        %2 = eq %1, 0
        switch %2 { true => bb2(), false => bb3() }
    }
    bb2() {
        %3 = copy @LIMIT
        goto bb4(%3)
    }
    bb3() {
        goto bb4(%1)
    }
    bb4(%4: I32) {
        %5 = const 1 : I32
        %6 = add %1, %5
        assign %6, %1
        return %4
    }
}
```

### 10.6 Golden files [PROPOSED]

- Golden dumps live next to SIR test cases, one file per phase, for example
  `tests/sir/<case>/<phase>.sir`.
- Comparison is byte-exact after normalizing CRLF to LF. Nothing else is
  normalized: no whitespace trimming, no index renumbering.
- The `sir 0.1` version line is part of every golden file. A format change
  bumps the version and updates all golden files in one reviewed change.
- A golden file is regenerated by the canonical printer and reviewed as a
  diff. Hand-editing a golden file is not allowed.
- The JSON form of `sabrec ir --json` promised by `tooling.md` has no schema
  yet (O10).

## 11. Lowering

### 11.1 THIR to SIR [PROPOSED]

Input: fully typed, monomorphized, ownership-checked THIR. Steps:

1. **Declarations.** Every routine becomes a SIR function with a mangled
   symbol; method receivers become parameter 0; contract methods get vtable
   slots. Module-level constants become `const` items. `check` blocks become
   test functions with a `test` attribute (the attribute set is open).
2. **Locals.** Each source binding becomes a local; each subexpression that
   needs storage becomes a temporary local. Copy scalars may stay as SSA
   values.
3. **Expressions.** Left-to-right evaluation (`semantics.md`); short-circuit
   `&&` and `||` become branches; operator sugar is already desugared to
   contract calls or primitive ops; casts become `cast`.
4. **Calls.** Implicit call-site borrows become explicit `borrow` rvalues;
   named arguments become positional.
5. **Statements.** Binding initialization becomes `store`; assignment becomes
   `store`, `assign` or a drop/store pair according to definite
   initialization; `give` becomes a cleanup chain and `return`; `attempt`
   becomes a `Result` match and an error cleanup chain (§7.7).
6. **Control flow.** `select` becomes `switch` (literal arms) or `match`
   (variant arms) in source arm order; `repeat` forms become loop blocks;
   `stop` and `skip` become cleanup chains to the loop exit or continue
   block.
7. **Scopes and cleanup.** Each scope gets its exit chain; `defer` and
   `within` entries are interleaved LIFO with local drops (§7).
8. **Borrows.** Borrow values for parameters and field accesses are created;
   regions from HIR are recorded.
9. **`parallel`.** Lowered per §7.9 before optimization (O4).
10. **Drop elaboration.** Drop flags are inserted where initialization is
    not definite at a merge (§7.6).

The result is `built` SIR.

### 11.2 SIR to machine IR [PROPOSED]

The backend consumes only `lowered` SIR. Its job, per `abi.md` and
`targets/`:

- legalize aggregates to registers or stack per the SABRE aggregate rules;
- lower calls to the platform ABI (Win64 or System V), including hidden
  return pointers and shadow space;
- expand drop glue, checked arithmetic and bounds checks into explicit
  branches and trap blocks (O14);
- load vtable slots for `call.virtual`;
- assign stack slots to locals and spills (storage liveness is O16), allocate
  registers;
- lay out blocks and emit target instructions from the target description
  tables.

Machine IR is target-specific, three-address and register-based, with virtual
registers, and is not specified by this document (O11). A SIR local maps to a
stack slot, a register, or nothing (zero-sized types); a SIR block maps to one
or more machine blocks.

### 11.3 What the backend may assume

The backend may assume every invariant in §9 holds for its input, that all
source-level constructs (`defer`, `within`, `select`, `repeat`, `attempt`,
`parallel`) are lowered, that all types are monomorphic, and that every drop is
explicit. It must not assume that borrows still exist: a lowering pass may
erase them to addresses (O9).

## 12. Versioning

[DECIDED] The SIR format version (`sir 0.1`) is independent of the language
version and of the diagnostic schema version. Any change to the dump grammar,
to the canonical layout of a normative part, or to the meaning of an opcode
bumps it. Readers MUST reject a major version they do not know. The ownership
block is [PROPOSED] and is excluded from that rule until it is made
normative.
The invariants S1-S5, T1-T5, I1-I5, O1-O5, L2 and L3 are normative; L1 is
proposed.

## 13. Open questions

- **O1. `Text` and `Bytes` ownership.** Are they `Copy`, do they own their
  data, and do they have drop glue? `types.md` says their data is shared and a
  copy copies pointer and length, but does not say whether they conform to
  `Copy` or how their storage is released. This decides `needs_drop` and the
  move rules in SIR.
- **O2. Contract objects.** How a concrete value is coerced to a contract
  object (move or borrow, allocation or in-place), how vtable slots are
  numbered and checked, and whether devirtualization is a SIR pass.
- **O3. Function values and closures.** Whether function types carry
  parameter modes (the surface grammar does not spell them), how closures are
  represented, and how `parallel` branch captures become environment records.
- **O4. `parallel` lowering and the runtime task interface.** Structured
  region in SIR versus runtime calls, spawn/join/cancel symbols, what
  cancellation does to a task's cleanup stack, and how a branch panic
  propagates. Depends on `runtime/README.md`.
- **O5. Control flow in `defer` bodies.** Whether `give`, `stop` or `skip`
  inside a `defer` block is legal, and if so which exit wins.
- **O6. `within` release protocol.** Whether `release` is followed by the
  resource's drop, what happens when release fails or panics, and whether the
  release result is observable.
- **O7. Drop elaboration.** Explicit drop flags versus splitting cleanup
  paths per initialization state; field drop order; whether `drop` stays a
  primitive SIR statement or expands into generated drop routines; which phase
  expands it; and the fact that flag discipline is not validator-checked in
  0.1.
- **O8. Consuming `match` semantics.** The proposed rule is that every
  payload field is bound by the arm and the arm owns their disposal, and the
  wildcard binds the whole value. An alternative is implicit payload passing
  to successor block parameters. Nested patterns and guard projections also
  need a final rule.
- **O9. Region maintenance across passes.** Whether optimization passes
  re-run region inference, update the recorded facts, or run only after
  borrows are erased to addresses; how region ids are renumbered
  deterministically.
- **O10. JSON dump schema.** `tooling.md` declares `sabrec ir --json`, but no
  schema exists. Also whether spans are included in the JSON form.
- **O11. Machine IR.** There is no machine IR specification. Whether it gets
  its own document, whether it shares the SIR envelope, and how ABI lowering
  and register allocation are specified are all open.
- **O12. Inline assembly.** Not in the 0.1 grammar. If added, its SIR
  representation, operand and clobber model, and unsafe rules are open.
- **O13. Intrinsic registry.** The exact names, signatures, type arguments
  and versioning of intrinsics; which operations are core rvalues instead.
- **O14. Check lowering.** Whether bounds and overflow checks are expanded to
  trap blocks in SIR or in the backend; the built-in array index type; how the
  unchecked API is represented; how the `overflow` build profile interacts
  with `unsafe`.
- **O15. `unsafe` in SIR.** Whether `unsafe` is a block attribute that SIR
  validates, or a front-end-only concept that SIR does not model.
- **O16. Storage liveness.** Whether SIR carries `storage_live`/`storage_dead`
  markers for stack-slot reuse or the backend computes liveness itself.
- **O17. SIR as a cache format.** Whether optimized or lowered SIR is the
  incremental-compilation cache artifact, and what stability that requires.
- **O18. Module-level runtime initialization.** Module-level `change` is an
  error today, so no runtime init exists. If it is ever allowed, the SIR
  representation (a synthesized init function called by the entry stub) is
  open.
