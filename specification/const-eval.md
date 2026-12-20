# Compile-time evaluation

Specification version 0.1.

Implementation state: not implemented. `STATUS.md` records no SABRE compiler;
the stage0 interpreter evaluates every expression at run time (§12.2). This
document is a design contract, not a description of existing behavior.

Compile-time evaluation (const-eval) is the part of the compile-time system
that turns a SABRE expression into a value before the program runs. It is
distinct from type checking, from the meta system's declaration expansion, and
from optimization-time constant folding (`sir.md` §8.2). This document
specifies the constant contexts, the evaluator, and the boundary between them.

Related documents: `semantics.md` (compile-time system, meta), `sir.md` §8
(const-eval boundary and constant forms), `types.md` (array types, casts,
numeric semantics), `ownership.md` (cleanup, unsafe), `patterns.md` (constant
patterns), `abi.md` (target data), `diagnostics.md` (diagnostic shape).

## 1. Scope

### 1.1 Decided, proposed, open

Every normative point carries one marker, with the meaning used in `sir.md`
§1.1:

- **[DECIDED]** - normative. An implementation MUST follow it. It means
  decided by this document, not implemented.
- **[PROPOSED]** - a concrete design recorded for review. Not normative, may
  change, not a compatibility promise.
- **[OPEN]** - unresolved. The C-numbers refer to §13. An implementation MUST
  NOT assume an answer.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposed design, not a normative
requirement.

### 1.2 What const-eval covers

[DECIDED] Const-eval is the evaluation of an expression in a constant context
(§2) to a typed value. It includes:

- module-level `value` initializers (§4);
- array lengths in types (§2.1);
- pattern constants when the constant pattern form is accepted (§2.5);
- calls to `meta` routines made from a constant expression (§3.5).

[DECIDED] Const-eval is not:

- type checking, name resolution, or contract conformance;
- `meta` declaration expansion: `emit` produces declarations, which are then
  checked like hand-written code (`semantics.md`);
- optimization-time folding, which is an SIR pass on already-constant-free
  code and MUST preserve observable behavior (`sir.md` §8.2);
- execution of `check` items, which are tests run by `sabre test` (§5);
- execution of a SABRE program on the runtime.

### 1.3 Relationship to SIR

[DECIDED] Constant expressions, array lengths and `meta` routines are
evaluated by the front end before SIR is constructed (`sir.md` §8.2). SIR
modules never contain an unevaluated constant expression.

[PROPOSED] The evaluator's instruction semantics are the SIR instruction
semantics of `sir.md` §4-§5. A constant expression is lowered to a synthetic,
parameterless SIR function that the evaluator executes; a `meta` routine is an
ordinary SIR function executed on the same machine. The synthetic function is
internal to the front end and is never emitted as a SIR module. Sharing the
instruction model keeps one meaning for values, places, calls and traps, and is
what makes §11 possible.

## 2. Constant contexts

[DECIDED] A constant context is a syntactic position whose meaning requires a
value at compile time. The expression written there is a constant expression
(§3) and MUST evaluate to a value of the expected type.

| Context | Source form | Status in 0.1 |
| --- | --- | --- |
| Array length | `[T; e]` in any type position | [DECIDED] `e` is constant |
| Module-level `value` | `value N = e;` at top level or in `extend` | [DECIDED] `e` is constant |
| Pattern constant | `module.NAME` in a `select` arm | [PROPOSED] (`patterns.md`) |
| Const generic argument | `Name<e>` where the parameter is a value | Does not exist in 0.1 |
| Variant discriminant | no source form | Does not exist in 0.1 |
| `check` body | `check "name" { ... }` | Not a constant context (§5) |
| Contract constraint | `T conforms C` | Type checking, not const-eval |
| Attribute argument | `attr name(constant)` in SIR | [OPEN] C5 |

### 2.1 Array lengths

[DECIDED] In `[T; e]`, `e` is a constant expression. It is evaluated while
type-checking the type, because its value is part of the type's identity: two
arrays with different lengths are different types, and each distinct length is
a distinct monomorphization.

[DECIDED] The value of `e` MUST be a non-negative integer, and `N * size(T)`
MUST fit the target's maximum object size (`abi.md`). `[T; 0]` is a valid type.
A length that is negative, too large, or whose layout overflows is rejected.

[PROPOSED] The expected type of `e` is `U64`, matching the `U64` length in the
`Text`, `Bytes` and slice representations (`abi.md` §Data representation).
Integer literals adapt to the expected type; a value of another integer type
requires an explicit `as U64`. There is no implicit numeric conversion
(`types.md`). The choice of the array index and length type is C9 and overlaps
`sir.md` O14.

[DECIDED] If `e` fails const-eval, the array type becomes an error type and
one diagnostic is reported; dependent expressions are not re-diagnosed.

### 2.2 Const generic arguments

[DECIDED] SABRE 0.1 has no const generic parameters. `generic_param` is a type
parameter with optional contract constraints, and `generic_args` contains
types only (`grammar.ebnf`). A value cannot be passed as a generic argument.

[PROPOSED] The only type that carries a value is `[T; N]`, whose length is part
of the type. This covers the use cases of const generics without a separate
mechanism. Adding value parameters is C2.

### 2.3 Module-level `value` items

[DECIDED] Every module-level `value` initializer is a constant context, in a
module or in an `extend` block (`extend_item` includes `binding_decl`). The
initializer MUST be constant-evaluable: SIR 0.1 has no module initializer and
module-level constants are compile-time values (`sir.md` §3.1). Module-level
`change` is already an error (`semantics.md`).

[PROPOSED] A module-level `value` whose initializer is not constant is
rejected with E8005, not deferred to a runtime initializer. If runtime
initialization is ever allowed, the SIR change is `sir.md` O18 (C14).

[DECIDED] A module-level `value` is immutable and has static storage duration.
Its evaluated value becomes a SIR `const` item. It is never dropped at
runtime: statics live until the process ends.

### 2.4 Discriminants

[DECIDED] Variant case tags are assigned in declaration order starting at 0
(`abi.md` §Variants). They are a layout fact, not a source constant. No source
expression denotes a discriminant in 0.1, so there is no discriminant constant
context. `select` arms name cases (`Type.Case`) or match literals of the
payload type; they do not compare tags.

[OPEN] C4: if explicit discriminants (`Case = e`) are added, `e` becomes a
constant context with the tag's integer type.

### 2.5 Pattern constants

[PROPOSED] Following `patterns.md`: the constant pattern `module.NAME` is
accepted only when the dotted path resolves to a module-level `value` of the
scrutinee type conforming to `Equal`. It behaves as a literal pattern. The
`value` is const-evaluated before pattern checking, so this is a constant
context. A single-segment name remains a binding.

[DECIDED] Literal patterns (integer, float, bool, char, text, bytes, array
literals of literals) are constants by construction and need no evaluation
beyond literal checking.

### 2.6 `check` items

[DECIDED] `check "name" { ... }` declares a test case, not a compile-time
check. `sabre test` discovers each block, runs it in isolation, and reports
PASS/FAIL (`tooling.md`). It is not const-evaluated and produces no constant.
Its body may of course contain constant contexts, such as an array-length type
or a reference to a module-level `value`. See §5.

### 2.7 Contracts and `extend` blocks

[DECIDED] A contract constraint (`T conforms C`) is discharged by the type
checker. Conformance is a type-level fact, not a constant. Associated type
resolution (`alias Item;`) is type-level computation.

[DECIDED] The constant contexts that appear in contract-related code are the
ordinary ones: array lengths in signatures, and `value` declarations in
`extend` blocks (§2.3). A contract's default routine bodies are ordinary
routine bodies, evaluated at run time like any other routine.

## 3. Constant expressions

### 3.1 Definition

[DECIDED] An expression is constant if it is type-correct and every operation
in it is available in a constant context (§3.2), every name it reads denotes a
constant, and its evaluation terminates within the limits of §6.8.

[DECIDED] Constant leaves:

- literals, including integer, float, bool, char, text and bytes literals and
  array literals of constants;
- a module-level `value` of the current module (`NAME`) or of an imported
  module (`module.NAME`);
- a `const` symbol in SIR terms.

[DECIDED] Constant expressions are closed over the program's already-evaluated
constants. There is no read of mutable state: no `change` binding, no field of
a mutable object, no runtime global (none exist in the language).

### 3.2 Allowed operations

[DECIDED] The following are allowed when their operands are constant:

- unary `!`, `~`, `-`, `+` on primitive values;
- binary arithmetic, comparison, bitwise and shift operators on primitive
  values, with the semantics of `types.md`: checked arithmetic traps on
  overflow unless the build profile selects wrapping, division by zero traps,
  shifts mask;
- `as` casts listed in `types.md`; a trapping cast traps;
- record, variant and array construction from constants;
- field access and indexing on constants; indexing is bounds checked;
- `select` on a constant scrutinee inside a `meta` routine body;
- calls to `meta` routines with constant arguments (§3.5).

[PROPOSED] The full evaluator supports the statements and terminators of
`sir.md` §5 for `meta` routine bodies: local `value`/`change` bindings,
assignment, `give`, `select`, `repeat`/`until`, `stop`, `skip`, `defer`,
`attempt` and `unsafe` blocks. A call to an ordinary routine is not constant
unless the machine's call policy permits it (§11).

[DECIDED] `&&` and `||` short-circuit and evaluation order is left to right
(`semantics.md`), including in constant expressions. A `meta` routine can
therefore observe order through its effects on compiler state; see §7.

### 3.3 Rejected operations

[DECIDED] The following are rejected in a constant context with E8003 or
E8005 as noted:

- a call to a routine that is not a `meta` routine (E8005);
- a foreign call (`call.foreign`), and any I/O, console, file, thread or
  process operation (E8003);
- `parallel` blocks (E8003);
- `within` resource acquisition, because `release` is an ordinary call
  (E8003);
- virtual dispatch through a contract object (`call.virtual`) (E8003; C15);
- volatile or atomic memory access (E8003);
- reading an uninitialized place, a moved-from place, or a dead allocation
  (E8001, undefined behavior);
- a loop or recursion that does not terminate within the limits (E8002);
- an operation that depends on a target property that is not known (E8004,
  §7.2);
- a result that has no constant representation (E8006, §6.10).

[DECIDED] `unsafe` does not by itself make an operation constant. It disables
the static checker's rules, not the machine's capabilities (§10).

### 3.4 Evaluation order and side effects

[DECIDED] Constant evaluation is deterministic (§7). A `meta` routine is part
of the compiler, so its observable effects are limited to what the meta host
exposes: reflection results and `emit`. `emit` is a declaration-producing
effect and is only available in a `meta` block, not in a `value` initializer
[PROPOSED].

### 3.5 Meta values and meta routines

[DECIDED] A `meta` routine is executed by the compiler (`semantics.md`). Its
arguments may include compile-time-only values: `Type` values produced by
reflection, and opaque `Declarations` handles. These values exist only during
const-eval. They MUST NOT be stored in a SIR `const` item and cannot be the
result of a `value` item.

[PROPOSED] Meta-only values are: `Type`, `TypeInfo`, `Declarations` and any
other type the meta API introduces. They may be constructed, passed, stored in
locals and inspected through meta API routines, and must be dropped before the
evaluation returns. The exact API is open (`specification/README.md`).

[DECIDED] A `meta` routine returns `Text`, `Bool`, integers, types or
`Declarations` (`semantics.md`). A result of a type that has no constant form
is rejected when it is used as a constant (§6.10).

[PROPOSED] A `meta` routine has the same capabilities as const-eval: no
foreign calls, no I/O, no atomics, no threads. It gets reflection and `emit`
from the host instead. The host interface is §11.2 (C12).

## 4. `value` items

### 4.1 Module-level evaluation

[DECIDED] Each module-level `value` is evaluated once per program, in dependency
order, after name resolution and type checking of its initializer:

1. resolve names and check the declared or inferred type;
2. check ownership (the initializer is a normal expression);
3. const-evaluate the initializer with the machine of §6;
4. check the produced value against the expected type;
5. record it as a SIR `const` item and make it available to other constants.

[DECIDED] If the type is omitted, it is inferred from the initializer before
evaluation (`types.md`). Const-eval never infers a type from an evaluated
value.

[DECIDED] The value is immutable, has static storage duration, and is shared by
every use. A `Text` or `Bytes` constant is an interned immutable sequence.

### 4.2 Dependencies and cycles

[DECIDED] A constant may reference another module-level `value` in any module.
The dependency graph is over these references. Initialization cycles are
rejected by the resolver (`semantics.md`); the exact diagnostic id belongs to
the name-resolution family (E2xxx) and is not fixed here.

[DECIDED] Evaluation order is a topological order of the dependency graph. It
MUST NOT change any result: independent constants cannot observe each other,
and a `meta` routine with compiler-wide effects is restricted to deterministic
effects (§7).

### 4.3 Local bindings

[DECIDED] A `value` or `change` binding inside a routine is a local, immutable
or mutable binding, not a constant by itself (`semantics.md`). It is evaluated
at run time unless it appears in a constant context.

[OPEN] C1: whether an immutable local `value` initialized with a constant may
be used in a constant context, for example as an array length in a later local
type annotation. Flow-sensitive evaluation would be required; 0.1 does not
promise it.

### 4.4 Rejections

[DECIDED] A module-level `value` is rejected when:

- the initializer is not a constant expression (E8005);
- evaluation traps, panics, or has undefined behavior (E8001);
- a limit is exceeded (E8002);
- it depends on an unknown target property (E8004);
- the result has no constant form or the wrong type (E8006);
- it participates in an initialization cycle (E2xxx, resolver).

## 5. `check` items

### 5.1 Evaluation model

[DECIDED] `check "name" { body }` is a test declaration. `sabre test` compiles
the body as an isolated test function and runs it on the normal runtime with
the normal semantics, including ownership, cleanup and panics (`tooling.md`).
`expect` comes from `testing.expect` and fails the test with its source
location (`semantics.md`).

[DECIDED] The body is not evaluated by the const machine, is not required to be
constant, and produces no compile-time value. A `check` body may contain
constant contexts; they are evaluated during its compilation like any other
code.

### 5.2 What is rejected

[DECIDED] In test mode, ordinary type, ownership and runtime errors apply; a
failed `expect` is a test failure, not a compile error.

[PROPOSED] In a build that does not run tests, `check` items are parsed but
neither type-checked nor evaluated, so a broken test does not break a normal
build. `sabre test` type-checks them.

### 5.3 Compile-time assertions

[OPEN] C3: SABRE has no compile-time assertion form today. Whether one is added
(for example a `check` body evaluated during compilation, or a separate
`meta` assertion) is not decided. It must not be assumed.

## 6. The evaluator

### 6.1 Program form and interface

[PROPOSED] The machine is a function:

```
eval(program: SirProgram, entry: Symbol, config: MachineConfig, host: Host)
    -> Ok(Value) | Err(EvalError)
```

- `program` is an in-memory SIR program (`sir.md` §3-§5): monomorphic
  functions with SSA values and places, no source syntax.
- `entry` is a function symbol. Constant expressions are synthetic functions;
  `meta` routines are ordinary functions.
- `config` (§11.1) fixes the target data and the capabilities.
- `host` (§11.2) supplies the operations the core does not implement: meta
  reflection, foreign shims, and so on.

[DECIDED] The machine never reads process-global state for target facts. The
pointer width, endianness, type layout and maximum object size come from
`config`; host effects go through `host`. This is the reuse requirement of
§11.

### 6.2 Values

[DECIDED] A machine value is one of:

```
Value = Unit
      | Bool(bool)
      | Int(IntegerType, mathematical integer in range)
      | Float(FloatType, bit pattern)
      | Char(Unicode scalar value)
      | Text(bytes) | Bytes(bytes)          immutable, interned
      | Fn(Symbol)
      | Pointer(Pointer)
      | Aggregate(Type, [Value])            record fields, variant case + payload,
                                           array elements
      | TypeValue(Type) | MetaValue(...)    meta-only, not constants
```

`Never` has no value: an expression of type `Never` diverges, traps or panics.

[DECIDED] Integer values are exact integers kept in the range of their type.
Operations are defined by the type's width and two's complement (`types.md`);
an out-of-range result is a trap for checked operations and wraps for the
`.wrap` operations. The machine MUST apply the build profile's overflow
setting exactly as the runtime would.

[DECIDED] Aggregate values are typed and their fields are in declaration
order; a variant value carries its case. Layout (offsets, padding, tags) is not
part of the value; it is applied when a place is addressed (§6.3).

[PROPOSED] `Text` and `Bytes` values hold their byte content, not a
pointer/length pair. If an operation needs their address (a borrow, a pointer
cast), the machine materializes an interned immutable allocation for the
content.

### 6.3 Places

[DECIDED] A place is a SIR place (`sir.md` §4.2): a base (local, `const`
symbol, or pointer value) plus projections `.i`, `[i]`, `.deref`. The machine
resolves a place to a byte range in exactly one allocation, using the target
layout for field and element offsets.

[DECIDED] Reading a place copies or moves according to the operation
(`sir.md` §4.3-§4.6). A place rooted at a `const` is read-only. A place
reached through a `borrow` is read-only; through `mutate` it is writable.

[DECIDED] The machine enforces the dynamic preconditions of `sir.md` §4.6:

- `store`: the place is uninitialized, or its type has no drop glue;
- `assign`: the place is initialized; the old value is dropped first;
- `drop`: the place is initialized and its type needs drop.

A violation is undefined behavior, reported as E8001.

### 6.4 Allocations

[DECIDED] Memory is a set of allocations:

```
Allocation {
    id: AllocId,
    kind: Static | Local | Temporary | Heap,
    size: u64, align: u64,
    bytes: [u8],
    init: [bool; size],
    provenance: [Option<AllocId>; size],
    mutability: Immutable | Mutable,
    alive: bool,
}
```

- `Static`: a module-level `value`. Immutable, alive for the whole
  evaluation.
- `Local`: a function local or parameter. Mutable, dead after its scope's
  cleanup.
- `Temporary`: an intermediate value that needs an address.
- `Heap`: produced by allocator intrinsics, bounded by the const heap limit.

[DECIDED] Reading an uninitialized byte, reading or dropping a dead
allocation, dropping twice, or leaking a value with drop glue at function
return is undefined behavior (E8001). `release` marks an allocation dead;
later access is an error.

[PROPOSED] A `Text`/`Bytes`/`const` interned allocation is immutable and
shared; writing to it is undefined behavior.

### 6.5 Pointers and provenance

[DECIDED] A pointer is:

```
Pointer { provenance: Option<AllocId>, offset: integer, kind: Shared | Unique | Raw }
```

- `provenance = Some(a)` means the pointer may access allocation `a`.
- `provenance = None` is a pointer with no provenance (a wildcard). It cannot
  be dereferenced, even if its numeric address happens to fall inside a live
  allocation. Strict provenance is the default.

[DECIDED] Each byte of an allocation carries the provenance of the pointer last
stored into it, or none for bytes written as integers. Reading a pointer value
requires a uniform provenance across its bytes; the loaded pointer gets that
provenance. This makes pointer provenance part of memory, not of the numeric
address.

[DECIDED] Dereferencing a pointer requires: provenance names a live
allocation; the whole access range is inside it; alignment holds; the accessed
bytes are initialized; the access mode is allowed (no write through a shared
borrow of immutable memory). A failure is E8001.

[DECIDED] `borrow shared p` yields `Shared`; `borrow exclusive p` yields
`Unique`; a pointer cast keeps the provenance and becomes `Raw`.

[PROPOSED] Integer-to-pointer casts produce a pointer with `None` provenance.
Pointer-to-integer casts are rejected in const contexts (§10.2), so an address
cannot leak into a constant. A Miri-like profile may allow address exposure
with a taint (§11.3).

### 6.6 Instructions

[PROPOSED] The machine executes the SIR statements, rvalues and terminators of
`sir.md` §5 with these rules:

| SIR form | Const profile |
| --- | --- |
| `const`, `copy`, `move`, `make`, `fn` | allowed |
| `borrow shared`, `borrow exclusive` | allowed |
| `neg`, `not`, `bit_not`, `fneg`, `neg.wrap` | allowed |
| `add`, `sub`, `mul`, `div`, `rem` | allowed; trap on overflow or zero divisor |
| `add.wrap`, `sub.wrap`, `mul.wrap` | allowed |
| `fadd`, `fsub`, `fmul`, `fdiv` | allowed, IEEE-754, no fast-math |
| `bit_and`, `bit_or`, `bit_xor`, `shl`, `shr` | allowed |
| `eq`, `ne`, `lt`, `le`, `gt`, `ge` | allowed on primitive scalars |
| `cast` | allowed as in `types.md`; may trap |
| `call @sym` | only if the call policy permits `sym` (§11) |
| `call.foreign @sym` | rejected (E8003) |
| `call.indirect %f` | allowed if `%f` is a permitted function value |
| `call.virtual %obj, n` | rejected (E8003; C15) |
| `intrinsic @name` | by category, §6.6.1 |
| `store`, `assign`, `drop` | allowed with the preconditions of §6.3 |
| `goto`, `branch`, `switch`, `match`, `match.move`, `return` | allowed |
| `trap reason` | E8001 with the reason |
| `unreachable` | E8001 (undefined behavior) |

[DECIDED] The `unsafe` block marker in SIR has no effect on the machine. It is
a front-end/validator fact (`sir.md` O15). The machine's checks are the same
inside and outside `unsafe`.

#### 6.6.1 Intrinsics

[PROPOSED] An intrinsic is const-available when the target description can
compute it deterministically and it touches no host resource:

| Category | Const profile |
| --- | --- |
| `size_of`, `align_of` | allowed; target data |
| `ptr_offset`, `ptr_read`, `ptr_write` | allowed under §6.5 |
| `assume` | allowed, no effect |
| allocator allocate/release | allowed with the heap limit; release marks dead |
| `abort`, `exit`, panic | E8001 |
| volatile access | rejected (E8003) |
| atomic operations | rejected (E8003) |
| integer-to-pointer | allowed with `None` provenance |
| pointer-to-integer | rejected (E8003) |

The intrinsic registry is open (`sir.md` O13); this table is a category rule,
not the registry.

### 6.7 Calls, frames and recursion

[DECIDED] A call pushes a frame `{ function, locals: [AllocId], return place,
caller span, arguments }`. Parameters follow their modes (`sir.md` §5.2):
`take` copies or moves the argument, `borrow` passes a `Shared` pointer to the
argument place, `mutate` passes a `Unique` pointer.

[DECIDED] On `return`, the return value is written to the caller's return
place and the frame's cleanup stack runs in LIFO order (`ownership.md`): local
drops, `defer` bodies, and `within` releases interleaved. `give`, `stop`,
`skip` and `attempt` propagation run the cleanup of every exited scope
(`sir.md` §7.5).

[DECIDED] Recursion and mutual recursion are allowed. There is no tail-call
guarantee; every call consumes a frame and counts against the depth limit.

[PROPOSED] A function without a body (an `extern fn`) can only be called when
the host provides it; in the const profile the host provides nothing, so it is
rejected (E8003).

### 6.8 Limits and accounting

[DECIDED] Every evaluation is bounded. An implementation MUST define and
document finite limits for at least:

- **steps**: one step is charged for each executed instruction or terminator,
  plus one for each function entry and one for each return. Cleanup
  instructions are instructions and are charged normally.
- **call depth**: the number of live frames.
- **stack bytes**: the sum of the sizes of live `Local` and `Temporary`
  allocations across all frames, each rounded to its alignment.
- **heap bytes**: the sum of live `Heap` allocations.
- **allocation count**: the number of live allocations of all kinds.

[DECIDED] The step counter is per constant context: each `value` item, each
array length expression and each pattern constant gets a fresh budget. Calls
made from it, including `meta` routine calls, are charged to that budget.

[DECIDED] Exceeding a limit is E8002. It is never a hang and never a partial
value.

[PROPOSED] Starting defaults, adjustable by the implementation:
1,000,000 steps; call depth 256; 16 MiB stack; 64 MiB const heap; 65,536
allocations. The exact defaults are C10.

[DECIDED] Limits are part of the machine configuration, so two runs with the
same configuration hit the same limit at the same step (determinism, §7).

### 6.9 Termination, traps and undefined behavior

[DECIDED] An evaluation ends in exactly one of:

- `Ok(value)`;
- `Trap(reason)`: checked overflow, division by zero, bounds, invalid cast,
  invalid bool, null dereference, misalignment, or an explicit abort;
- `Panic(message)`: a panic call or an intrinsic that aborts;
- `UndefinedBehavior(kind)`: dangling or wildcard pointer, out-of-bounds,
  misaligned access, uninitialized read, double drop, write to immutable
  memory, invalid value;
- `Limit(kind)`: a limit of §6.8;
- `Unsupported(operation)`: a capability the configuration lacks;
- `TargetDependent(property)`: a target property that is not defined;
- `NotConstant(reason)`: a call to a non-meta routine or a read of mutable
  state.

[DECIDED] All but `Ok` are compile errors. A trap that would abort the process
at run time is a compile error in a constant context: the constant does not
exist. `attempt` does not catch traps or panics; it propagates `Result`
errors, which are ordinary values.

[DECIDED] There is no unwinding in the const profile. A panic ends the
evaluation and runs no cleanup, matching `ownership.md` ("a process abort does
not run cleanup").

### 6.10 Result representation

[DECIDED] The result must be expressible as a SIR constant (`sir.md` §8.1):

```
constant = scalar | true | false | char | text | bytes | ()
         | fn symbol
         | ctor(constant, ...)
         | [constant, ...]
```

[DECIDED] A result containing a borrow, a raw pointer, a contract object, or a
meta-only value has no constant form and is rejected with E8006. This includes
a `value` of type `borrow T`, even when it refers to a module-level `value`
with static duration: a borrow of a `const` is a place operation, not a
constant (`sir.md` §8.1).

[DECIDED] The result type must equal the expected type. A mismatch is a
compiler defect, reported as E8006 with the expected and found types.

## 7. Determinism

### 7.1 Requirement

[DECIDED] For a fixed program, target and machine configuration (including
limits), two evaluations of the same constant context MUST produce the same
value, and the same canonical printed form (`sir.md` §10), or the same
diagnostic: same id, same reason, same primary span.

[DECIDED] An implementation MUST NOT let any of the following influence a
constant: allocation addresses, hash-map or set iteration order, file paths,
timestamps, locale, environment variables, random seeds, host pointer width or
host endianness, or the order in which independent modules are compiled.

### 7.2 Target-dependent facts

[DECIDED] Target-dependent values are allowed only through the target
description: pointer width, endianness, alignment, `size_of`, `align_of`,
maximum object size and type layout. In SABRE 0.1 every supported target is
64-bit, little-endian, with 8-byte pointers (`abi.md` §Targets), so these
properties are known for every supported target.

[DECIDED] If a constant depends on a target property the target description
does not define, evaluation fails with E8004. It never assumes a default. This
is the required "defined error" for unknown target dependence. For example, a
future 32-bit or big-endian target must either define the property or reject
the constant; the compiler must not use the host's value.

[DECIDED] Cross-compilation uses the target description, never the host's.
`size_of<Pointer<U8>>()` is 8 for every 0.1 target regardless of the machine
running the compiler.

[DECIDED] A constant that depends on target data is not portable between
targets. It is valid for each target on which it is evaluated, and its value
may differ.

### 7.3 Addresses

[DECIDED] No address is observable in a constant. Pointer-to-integer casts are
rejected in const contexts (§6.5, §10.2), so a constant cannot depend on where
an allocation was placed. Equality of two pointers to distinct allocations is
unspecified: a given machine configuration returns a fixed result, but a
program MUST NOT depend on it, and it may differ between configurations.

### 7.4 Floating point

[DECIDED] Floating-point evaluation follows `types.md`: IEEE-754, round to
nearest ties to even, no fast-math, no contraction of `a * b + c` into an FMA.
Signed zero is preserved.

[PROPOSED] A NaN produced by a floating operation in const-eval is
canonicalized to one fixed quiet-NaN bit pattern per float type, because NaN
payload propagation differs between hosts and would break §7.1. Comparisons
with NaN follow IEEE regardless of payload.

[OPEN] C8: whether NaN payloads are observable at all in SABRE, and how `F16`
operations are evaluated on targets without hardware support, is not decided.
If payloads are observable at run time, const-eval cannot canonicalize them
without changing semantics.

### 7.5 Caching

[PROPOSED] A cached constant is keyed by at least: the module source hash, the
hashes of the constants it depends on, the target triple, and the machine
configuration version (limits and capabilities). A cache entry from another
target or configuration is invalid. C13.

## 8. Errors and diagnostics

### 8.1 Identifiers

[PROPOSED] Const-eval uses diagnostic family 8, the compile-time family.
Family 8 is documented as "meta system" (`diagnostics.md`); const-eval is part
of the compile-time system. If the catalog later splits, these ids move as a
minor change.

| Id | Name | Meaning |
| --- | --- | --- |
| E8001 | `const-eval-failed` | evaluation trapped, panicked, or had undefined behavior |
| E8002 | `const-eval-limit` | a step, depth, stack, heap or allocation limit was exceeded |
| E8003 | `const-eval-unsupported` | the operation is not available in this machine configuration |
| E8004 | `const-eval-target-dependent` | the result depends on an unknown target property |
| E8005 | `const-eval-not-constant` | the expression is not a constant expression |
| E8006 | `const-eval-invalid-result` | the value has no constant form or the wrong type |

[PROPOSED] `structured` carries machine-readable detail, for example
`{ "reason": "divide_by_zero" }` for E8001,
`{ "limit": "steps", "used": 1000000, "max": 1000000 }` for E8002,
`{ "operation": "call.foreign", "symbol": "@ExitProcess" }` for E8003,
`{ "property": "pointer_width" }` for E8004,
`{ "reason": "reads mutable local" }` for E8005, and
`{ "expected": "I32", "found": "borrow I32" }` for E8006.

### 8.2 Spans and backtraces

[DECIDED] Every error carries the span required by `diagnostics.md`: the
innermost source expression whose evaluation failed. For an array length, the
span is inside the length expression, not the whole type.

[PROPOSED] The call chain is reported as related locations, innermost first,
each with a message such as "in call to `f` here". For a limit error the
primary span is the instruction that exceeded the limit and the related
locations are the call stack. A `meta` routine's frames appear in the chain.

### 8.3 Interaction with type checking

[DECIDED] Const-eval runs only on typed, name-resolved, ownership-checked
expressions. It never reports a type error and never chooses an overload or
infers a type.

[DECIDED] Array lengths are evaluated during type checking because they are
part of the type. A failure yields an error type `[T; error]`; uses of it are
suppressed instead of cascading.

[DECIDED] A `value` whose evaluation fails gets an error type. Uses of it do
not cascade. Other items are still checked; code generation is skipped for
items that depend on an erroneous constant.

[DECIDED] Diagnostics are ordered by file, byte offset and id
(`diagnostics.md`), regardless of module evaluation order.

## 9. Promotion

### 9.1 Definition

[PROPOSED] Promotion is the replacement of a constant temporary by an
anonymous immutable static allocation, so that a borrow of the temporary can
have static storage duration.

[DECIDED] In SABRE 0.1 promotion does not extend the region of a borrow. A
borrow of a temporary is bounded by the temporary's region (`ownership.md`);
returning or storing it beyond that region is rejected by the borrow checker.
Promotion is therefore an unobservable storage optimization, never a lifetime
extension.

### 9.2 Eligible temporaries

[PROPOSED] A temporary is promotable only when all of the following hold:

1. its value is a constant expression (§3);
2. `needs_drop(T)` is false;
3. `T` does not conform to the compiler-understood marker `InteriorMutable`;
4. `T` contains no borrow, `mutate`, raw pointer, contract object, function
   type or `Never` component;
5. it is not the receiver of a `mutate` borrow.

Condition 4 is a structural, checkable rule. Condition 3 is the marker
described in §9.3.

### 9.3 Interior mutability, drops and statics

[DECIDED] A type with interior mutability is never promoted. Writing through a
shared borrow of a promoted static would mutate immutable memory and is
undefined behavior (§6.4).

[PROPOSED] `InteriorMutable` is a compiler-understood marker contract in the
same family as `Sendable` and `Shareable` (`types.md`). Core types with
interior mutability (`Atomic`, `Mutex`, `Shared`, `Exclusive`) conform;
records and variants derive it when a field conforms. A user type can conform
explicitly. The marker does not exist yet; C11.

[DECIDED] A type with drop glue is never promoted: promotion extends the
value's lifetime and moves its drop point, which changes program behavior.

[DECIDED] Module-level `value` items are already static and are not promoted.
A promoted temporary is an anonymous internal static: immutable, never
dropped, and not visible to name resolution.

### 9.4 Observability

[PROPOSED] Promotion MUST NOT be observable. Since pointer-to-integer casts
are rejected in const contexts and address identity is not a language
guarantee (§7.3), deduplication of equal promoted constants is allowed but not
required.

## 10. Unsafe, raw pointers and static references

### 10.1 `unsafe` blocks

[DECIDED] An `unsafe` block is allowed in a constant expression and in a
`meta` routine. It does not change the machine's capabilities: the same
operations are available inside and outside, and the machine still checks
provenance, bounds, alignment, initialization and mutability (§6.6).

[DECIDED] The purpose of `unsafe` remains the one in `ownership.md`: the
compiler does not enforce the static memory rules for raw pointer operations
and foreign calls. In const-eval, undefined behavior is detected (E8001)
instead of being passed to the runtime.

### 10.2 Pointer operations

[PROPOSED] The const profile permits and rejects:

| Operation | Const profile |
| --- | --- |
| create a borrow of a local or static | allowed |
| dereference a raw pointer with valid provenance | allowed inside `unsafe` |
| dereference a pointer with no provenance | rejected: E8001 (undefined behavior) |
| pointer offset within or one past an allocation | allowed |
| read/write through a valid pointer | allowed; writes to immutable memory rejected |
| integer to pointer | allowed; result has no provenance |
| pointer to integer | rejected: E8003 |
| volatile or atomic access | rejected: E8003 |
| foreign call | rejected: E8003 |
| unchecked array access intrinsic | allowed; the machine still bounds checks |
| `allocate`/`release` | allowed with the heap limit; release marks dead |

[DECIDED] The conversion from a borrow to a raw pointer is not in the 0.1
conversion table (`types.md`). Its syntax and semantics are C7.

### 10.3 Static references and function values

[DECIDED] A borrow of a module-level `value` points into an immutable static
allocation with static duration. It is a valid pointer during evaluation.

[DECIDED] It is not a constant value: `sir.md` §8.1 says borrows are not
constants. A `value` item whose result is such a borrow is rejected with
E8006. A `value` item may read the pointee (`LIMIT + 1`), which is an ordinary
constant read.

[DECIDED] A function value (`fn @sym`) is a constant form. Whether source
syntax can produce one is open (`sir.md` O3, C6).

[DECIDED] A `Text` or `Bytes` constant is a byte sequence in the constant
model even though its ABI representation is pointer and length (`abi.md`).

### 10.4 Forbidden operations

[DECIDED] Even inside `unsafe`, the const profile rejects: foreign calls,
volatile and atomic access, thread and task creation, I/O, `parallel`,
`within`, virtual dispatch, pointer-to-integer casts, and any access to host
state. A capability the configuration lacks cannot be obtained by `unsafe`.

## 11. Machine configuration and interpreter reuse

### 11.1 Configuration

[PROPOSED] The machine is parameterized by:

```
MachineConfig {
    target: TargetId,
    pointer_width_bits: u16,
    endianness: Little | Big,
    max_object_size: u64,
    limits: Limits,                 // §6.8
    capabilities: Capabilities,
    provenance: Strict | Exposed,
}

Capabilities {
    address_exposure: bool,
    foreign_calls: bool,
    volatile_access: bool,
    atomic_access: bool,
    threads: bool,
    host_io: bool,
    dynamic_dispatch: bool,
    borrow_tracking: bool,
    panic_unwind: bool,
}
```

[DECIDED] All target data and all capability decisions come from this
configuration. The machine core has no compile-time switch for "const" versus
"Miri": behavior differs only through the configuration and the host.

### 11.2 Capability host

[PROPOSED] Operations the core cannot perform itself go through a host interface:

```
Host {
    call_foreign(symbol, args) -> Result<Value, HostError>,
    meta_reflect(type) -> TypeInfo,
    meta_emit(declaration) -> (),
    expose_address(pointer) -> integer,
    ...
}
```

The const host implements `meta_reflect` and `meta_emit` (in `meta` blocks) and
nothing else. A Miri-like host implements foreign shims, host I/O and address
exposure. The exact meta API is open (`specification/README.md`, C12).

### 11.3 Profiles

[PROPOSED] Two configurations exercise the same core:

| Capability | Const profile | Miri-like profile |
| --- | --- | --- |
| `address_exposure` | false | true (with taint) |
| `foreign_calls` | false | true, via host shims |
| `volatile_access` | false | true |
| `atomic_access` | false | true, with a defined memory model |
| `threads` | false | optional |
| `host_io` | false | true |
| `dynamic_dispatch` | false | true |
| `borrow_tracking` | false | true |
| `panic_unwind` | false | false (SABRE aborts) |

In the const profile the static borrow checker is authoritative, so the
machine does not maintain a borrow stack; it still checks allocation
mutability and provenance. In the Miri-like profile `borrow_tracking` enables
the dynamic borrow model for programs that were not statically checked.

### 11.4 Requirements on the core

[DECIDED] The core MUST be free of compiler globals, host assumptions and
hard-coded target facts. It MUST be possible to run the same SIR function
under two configurations and get the same result for every operation both
configurations permit. This is the reuse requirement: const-eval is one
configuration of the machine, not a separate interpreter.

[PROPOSED] A conformance test runs a set of SIR functions under both profiles
and compares values, traps and memory state.

## 12. Implementation requirements

### 12.1 Stage1 and later [PROPOSED]

The first SABRE compiler that implements const-eval needs, in dependency
order:

1. Constant classification in the type checker: decide whether an expression
   is a constant context and report E8005 (with error types).
2. Array length evaluation with the expected length type, error type `[T;
   error]`, and a layout-overflow check (§2.1).
3. Module-level `value` evaluation: dependency graph across modules,
   topological order, cycle diagnostics, SIR `const` emission (§4).
4. The machine of §6 over SIR: values, places, allocations, provenance,
   initialization, cleanup, calls, traps, limits.
5. Deterministic constant serialization and a target-keyed cache (§7).
6. Meta routine execution on the same machine with the reflection/emit host
   (§3.5, §11).
7. Diagnostic catalog entries E8001-E8006 with spans and call-chain related
   locations (§8).
8. Conformance tests: repeated runs produce identical dumps; a run under a
   second host pointer width produces identical results for the same target;
   every limit is tested; every rejected operation has a compile-fail test.
9. Pattern constant evaluation once `patterns.md` accepts the constant
   pattern form (§2.5).
10. A second consumer configuration (Miri-like) as the proof of §11; it may
    come after the const profile.
11. Promotion only if it proves unobservable (§9); it is not required in 0.1.

`check` items are a test-runner milestone, not a const-eval milestone: they
need `sabre test`, not this machine.

### 12.2 stage0 today

The stage0 seed is the only existing implementation, and it implements none
of this document. Exactly:

- stage0 is an interpreter written in machine code. It parses a Core subset
  and executes it at run time (`STATUS.md`).
- `value` and `change` are runtime bindings in that interpreter; their
  initializers are evaluated at run time. Nothing is constant-folded.
- Type annotations are parsed and ignored, and every value is a 64-bit
  integer, so array-length types and const generics do not exist in stage0.
- There is no `check`, no `meta`, no module-level constant item, no
  compile-time array length, and no constant evaluation of any expression.
- Integer arithmetic, comparisons, arrays, `Text`, calls, recursion, loops and
  `select` all run at run time. Array literals are allocated on the
  bump-allocated heap at run time; `select` arms are integer literals compared
  at run time.
- The only data present before execution are the encoded program and the
  static descriptors of `Text` literals, which is program image content, not
  const-eval.

So stage0's const-eval support is: none. The stage0 subset has no construct
that this document evaluates.

## 13. Open questions

- **C1. Local values in constant contexts.** May an immutable local `value`
  initialized with a constant be used as an array length or another constant?
  Flow-sensitive rules would be needed.

- **C2. Const generic parameters.** 0.1 has type-only generics. Whether value
  parameters (`Name<N>`) are added, and how they interact with `[T; N]`, is
  undecided.

- **C3. `check` in normal builds and compile-time assertions.** Whether
  non-test builds type-check `check` bodies, and whether SABRE gains a
  compile-time assertion form at all.

- **C4. Explicit variant discriminants.** 0.1 assigns tags by declaration
  order and has no source syntax for them. If `Case = e` is added, `e` is a
  constant context.

- **C5. Attribute arguments.** SIR attributes carry constants
  (`attr name(constant)`). Whether source-level attribute arguments are a
  constant context, and which attributes exist, is open with the attribute
  set.

- **C6. Pointer constants.** SIR constant forms contain no pointers or
  borrows. Whether static references, raw pointers with provenance, or
  function values become source-level constants is open, and depends on
  `sir.md` O3.

- **C7. Borrow-to-pointer conversion and provenance.** The 0.1 conversion
  table has no borrow-to-pointer cast. The provenance model for such casts,
  and whether strict provenance stays the only mode, is undecided.

- **C8. Floating-point determinism.** NaN payload observability and `F16`
  evaluation on targets without hardware support.

- **C9. Array length and index type.** Whether the length expression has
  expected type `U64`, a dedicated index type, or accepts any integer type.
  Overlaps `sir.md` O14.

- **C10. Default limits.** The step, depth, stack, heap and allocation defaults,
  and whether a package can configure them.

- **C11. Promotion and `InteriorMutable`.** Whether promotion stays an
  optimization and whether the `InteriorMutable` marker contract is added.

- **C12. Meta host API.** What a `meta` routine may observe and do, whether it
  may call ordinary routines, and how the meta API is versioned.

- **C13. Constant cache key.** What exactly identifies a cached constant for
  incremental compilation, and where it is stored.

- **C14. Runtime initialization of module values.** Whether a non-constant
  module-level `value` can ever be initialized at load time. Overlaps
  `sir.md` O18.

- **C15. Contract objects and virtual dispatch in the machine.** Whether a
  Miri-like profile must model contract objects and `call.virtual`, and what
  const-eval does when a vtable is needed.
