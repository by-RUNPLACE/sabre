# Memory model

Specification version 0.1.

Implementation state: not implemented. There is no SABRE compiler and no
runtime (`../STATUS.md`). The only existing implementation, the stage0 seed,
is a single-threaded interpreter with no type checker, no ownership checker
and no pointers; `unsafe` blocks parse and run, but no unsafe-only operation
exists yet (`../STATUS.md`, `concurrency.md` §9.1), so it enforces none of this
document. The const-evaluation machine of
`const-eval.md` §6 is specified but not implemented.

This document specifies SABRE's memory model: what memory is, which accesses
are defined, when concurrent accesses are a data race, what `unsafe` changes,
and what a Miri-like interpreter must check. It extends `ownership.md`,
`concurrency.md`, `abi.md`, `sir.md` and `const-eval.md`.

## 0. Reading this document

Every normative point carries one marker, with the meaning used in `sir.md`
§1.1 and `concurrency.md` §0:

- **[DECIDED]** - normative. It is stated by a normative document or follows
  directly from one. An implementation MUST follow it.
- **[PROPOSED]** - a concrete design recorded for review. It is not normative,
  may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. Items prefixed `M` are this document's questions
  (§15); items prefixed `C` or `O` refer to the existing questions of
  `concurrency.md`, `const-eval.md` and `sir.md`. An implementation MUST NOT
  assume an answer.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposal, not a requirement.

## 1. Scope and relationship to other documents

This document adds the abstract memory model and the race-detector rules that
the existing documents leave open. It does not change a decided rule. Where it
restates one, the source document is the authority:

| Document | What it owns |
| --- | --- |
| `ownership.md` | ownership, moves, borrows, parameter modes, regions, initialization, cleanup, the `unsafe` contract |
| `concurrency.md` | `parallel`, `within`, `defer`, shared-state rules, the runtime interface |
| `abi.md` | data layout, pointer size, endianness, validity of `Bool` |
| `sir.md` | places, moves, drops, initialization invariants, ownership invariants, SIR validation |
| `const-eval.md` | the abstract machine, allocations, provenance, UB kinds, E8001-E8006, profiles |
| `types.md` | `Text`, `Bytes`, slices, `Copy`, marker contracts |
| `diagnostics.md` | diagnostic shape and identifier scheme |

Not in scope: the borrow-checking algorithm, code generation, the runtime
symbol list (`runtime/README.md`), the async API, and the meta API.

## 2. Terms

| Term | Meaning |
| --- | --- |
| allocation | a contiguous byte range with an identity, size, alignment, mutability and liveness |
| object | a place of type `T` occupying `size_of(T)` bytes at the type's alignment; it holds a value when initialized; an aggregate object contains its fields and elements as subobjects |
| byte | the addressable unit; carries an initialization bit and a provenance tag |
| place | a SIR place: a base (local, `const` symbol or pointer value) plus projections `.i`, `[i]`, `.deref` (`sir.md` §4.2) |
| access | a read or write of a byte range through a place, with an access mode and an atomicity |
| pointer | a value carrying provenance, an offset and a kind (`Shared`, `Unique`, `Raw`); the raw source type is `Pointer<T>` |
| borrow | a value of type `borrow T` (shared) or `mutate T` (exclusive); SABRE's reference type |
| provenance | an allocation identity that authorizes access to that allocation's bytes, independent of the numeric address |
| region | the set of program points during which a borrow is live; inferred, never written (`ownership.md`) |
| valid | a value that satisfies its type's validity invariant (§5.1) |
| initialized | a place whose value bytes have all been written; padding excluded |
| live allocation | an allocation that has been created and not yet released |
| dead allocation | a released allocation, or one whose scope has ended; no access is allowed |
| task | the unit of execution of one `parallel` branch (`concurrency.md` §1) |
| thread | an OS thread; several tasks may run on one thread |
| happens-before | the order derived from program order and synchronization (§6.3) |
| data race | conflicting accesses by different tasks that are not ordered by happens-before (§6.4) |
| undefined behavior (UB) | an execution for which this document and the documents it references define no meaning |
| trap | a defined abort with a SIR reason (`sir.md` §3.6); not UB |
| leak | an allocation that stays live but is unreachable |

## 3. The basic model

### 3.1 Memory is a set of allocations

[DECIDED, `const-eval.md` §6.4] In the abstract machine, memory is a set of
allocations. Each allocation has an identity (`AllocId`), a kind, a size, an
alignment, byte contents, an initialization bitmap, a per-byte provenance
array, a mutability and an alive flag.

| Kind | Origin | Lifetime |
| --- | --- | --- |
| `Static` | module-level `value`, interned `Text`/`Bytes` | whole process |
| `Local` | function local or parameter | until the scope's cleanup |
| `Temporary` | intermediate value that needs an address | until the temporary's scope ends |
| `Heap` | allocator intrinsics, `allocate` | until `release` |

[DECIDED, `const-eval.md` §6.3] A place resolves to a byte range in exactly
one allocation. An access that would cross an allocation boundary is
out of bounds.

[PROPOSED] The runtime uses the same model: static storage for `Static`, the
stack for `Local` and `Temporary`, and the allocator for `Heap`. Allocation
identity is not the numeric address; an implementation may reuse an address
for a later allocation.

[PROPOSED] A place of a zero-sized type (`Unit`, a record with no fields)
occupies no bytes. An access to it reads or writes nothing and cannot be out
of bounds, but its pointer must still be non-null and aligned for the type.

### 3.2 Bytes, initialization and provenance

[DECIDED, `const-eval.md` §6.5] Each byte of an allocation carries the
provenance of the pointer last stored into it, or no provenance for bytes
written as integers.

- A write of a value initializes the bytes it writes and sets their
  provenance: pointer bytes get the written pointer's provenance, other bytes
  get none.
- Reading a pointer value requires uniform provenance across its bytes; the
  loaded pointer gets that provenance.
- A byte written as an integer has no provenance. Reading it as a pointer is
  therefore a wildcard pointer, not a pointer to the allocation that happens
  to contain the address.
- Provenance is part of memory, not of the numeric address. Two pointers with
  the same address and different provenance may access different allocations,
  or nothing.

[DECIDED, `const-eval.md` §6.5] Strict provenance is the default: a pointer
with no provenance cannot be dereferenced, even if its numeric address falls
inside a live allocation. Integer-to-pointer casts produce no provenance.
Pointer-to-integer casts are rejected in constant contexts. Whether a runtime
address-exposure operation exists, and whether it taints provenance, is
[OPEN] (`const-eval.md` C7; M4).

[PROPOSED] The runtime follows the same per-byte provenance model. Pointer
arithmetic preserves provenance and must stay within the allocation or one
past its end; a dereference must be entirely inside.

### 3.3 Objects and places

An object is a typed value at a place. A place addresses an object or a
subobject (a field, an array element, a slice element). Field and element
offsets are the ABI layout of `abi.md`; SIR itself is layout-agnostic
(`sir.md` §3.2).

[PROPOSED] Two live objects overlap only when one is a subobject of the
other, or when `unsafe` code created the overlap. Safe code cannot create an
overlapping mutable object: a `mutate` borrow is exclusive and a move leaves
the source uninitialized (`ownership.md`).

### 3.4 Pointers and references

SABRE has two families of indirection. The reference types are the borrow
types; `Pointer<T>` is the raw pointer type.

| Property | `Pointer<T>` (raw) | `borrow T` / `mutate T` (reference) |
| --- | --- | --- |
| created by | allocation, casts, integer-to-pointer, raw pointer operations | implied call-site borrow, field or index of a borrow, reborrow (`sir.md` §6.2) |
| may be null | yes as a value; [OPEN] whether the type excludes null | no: it refers to a value |
| may dangle | yes as a value | no: its region is contained in the referent's region (`ownership.md`) |
| aliasing rules | not enforced; the programmer's responsibility | shared: many; exclusive: one |
| dereference | `unsafe` only | safe |
| `Sendable` / `Shareable` | neither (`ownership.md`) | [OPEN] derivation (C6) |
| provenance | carried, may be none | carried, names the referent |

[DECIDED, `ownership.md`] A borrow may not outlive the value it refers to. A
`mutate` borrow excludes every other borrow of the same place. Borrows are
checked with non-lexical regions.

[PROPOSED] A borrow is represented as a pointer-sized address. `abi.md` does
not list the representation of borrow types; `sir.md` O9 allows lowering to
erase borrows to addresses, so the representation is not fixed (M16).

[OPEN] Whether `Pointer<T>` admits the null value or whether a separate
nullable type exists. The SIR trap reason `null_deref` (`sir.md` §3.6) implies
null is representable.

### 3.5 Access modes and atomicity

An access is a read or a write of a byte range, with a mode:

- through `borrow T`: read only [DECIDED, `ownership.md`];
- through `mutate T`: read and write [DECIDED, `ownership.md`];
- through `Pointer<T>`: raw; any mode the programmer performs [DECIDED by the
  `unsafe` contract];
- through a `const` item or an immutable static: read only [DECIDED,
  `sir.md` §4.2].

An access is **atomic** when it is performed by an atomic operation (an
`Atomic<T>` method or an atomic intrinsic), and **non-atomic** otherwise.
[PROPOSED] Volatile accesses are non-atomic for race purposes. The atomic API
is [OPEN] (`concurrency.md` §5.3; C7).

## 4. Ownership and access

### 4.1 Owners and moves

[DECIDED, `ownership.md`]

1. Every value has exactly one owner: a binding, a field, an array element or
   a temporary.
2. When an owner leaves scope, the value is released.
3. Assignment and by-value pass move the value unless its type conforms to
   `Copy`.
4. A moved-from place is uninitialized; reading it is a compile-time error
   (E4001) until it is assigned again.
5. Moving a field out of a record or variant is not allowed.
6. A value cannot contain a borrow of itself.

A move transfers the value, not a byte image: padding and representation
details are not observable through a move [PROPOSED]. There is no partial
move in 0.1, which is why SIR tracks initialization with one bit per local
(`sir.md` §4.5).

### 4.2 Borrows

[DECIDED, `ownership.md`, "Borrows"]

- Any number of shared borrows may exist at once.
- At most one exclusive borrow may exist, and no shared borrow at the same
  time.
- A borrow may not outlive its referent.
- Through `borrow` a value cannot be changed. Through `mutate` it can, and
  while that borrow lives the value cannot be read or moved through another
  path.
- Regions are non-lexical: a borrow ends at its last use.

### 4.3 Parameter modes

[DECIDED, `ownership.md`, "Parameter modes"] Every parameter has a mode.
`take` is the default for ordinary parameters; `self` defaults to `borrow`.

| Mode | `Copy` type | Non-`Copy` type | Access inside the callee |
| --- | --- | --- | --- |
| `take` | copy; the caller keeps its value | move; the caller loses the value | owned |
| `borrow` | shared borrow | shared borrow | read only |
| `mutate` | exclusive borrow | exclusive borrow | read and write |

A call site writes only the argument expression; the compiler applies the
declared mode. In an `extend Type` block, `mutate self` and `take self` are
written explicitly.

### 4.4 Why safe code cannot race

[DECIDED, `ownership.md`] "A data race is a programming error; the type system
prevents it for safe code."

The argument:

- A write requires exclusive access: ownership or a `mutate` borrow.
- Sharing a value across tasks requires a shared borrow, and the referent's
  type must conform to `Shareable`.
- A shared borrow grants no write, except through a type that provides
  interior mutability; the specified such types (`Mutex<T>`,
  `ReadWriteLock<T>`, atomics) synchronize access (§8). `Shared<T>` is shared
  ownership and needs one of them for mutation.
- Moving a value into a branch transfers the sole ownership to that task, so
  the parent and the other branches cannot access it.

So in safe code, two tasks cannot hold conflicting unsynchronized accesses.
The guarantee is conditional:

- it depends on `Sendable`/`Shareable` being sound for every conforming type;
  the conformance mechanism is [OPEN] (C6);
- it does not hold inside `unsafe` [DECIDED, `concurrency.md` §5.2];
- it does not prevent logical races (lost updates) when locks are used
  incorrectly [PROPOSED, `concurrency.md` §5.2];
- a `mutate` capture across a task boundary is [OPEN] (C1): either it is
  allowed with exactly one branch and a `Sendable` referent, or it is rejected
  outside a synchronization guard.

### 4.5 `Copy` and shared descriptors

[DECIDED, `types.md`] `Copy` values are copied on assignment and by-value
pass; all other values move. `Copy` is derived for primitives and for
records/variants all of whose fields conform.

[DECIDED, `sir.md` §4.6] `needs_drop(T)` is false for `Copy` types. A type
that owns a resource cannot be `Copy` without reference counting, because two
owners would release it twice. This is exactly the tension in the `Text` and
`Bytes` question (`sir.md` O1): their data is shared, so either they do not own
it (no drop glue) or they need a counted handle.

## 5. Validity, initialization and padding

### 5.1 Validity invariants

A value is valid for its type when it satisfies the type's validity
invariant. Reading a place requires the value to be valid and initialized.

| Type | Valid values | Source |
| --- | --- | --- |
| `Bool` | byte 0 (false) or 1 (true); any other byte is invalid | [DECIDED] `abi.md` |
| `I8`..`I128`, `U8`..`U128` | every bit pattern of the width | [DECIDED] `types.md`, `abi.md` |
| `F16`, `F32`, `F64` | every IEEE-754 bit pattern, including NaN payloads and signaling NaNs | [PROPOSED] from `abi.md` |
| `Char` | a Unicode scalar value | [DECIDED] `abi.md`, `types.md` |
| `Unit` | the single value `()`; no bits | [DECIDED] `abi.md` |
| `Never` | no value | [DECIDED] `abi.md`, `types.md` |
| `Text` | a descriptor `{data, length}` whose data addresses `length` initialized bytes; see §9 | [DECIDED] shape `abi.md`; details [OPEN] M8 |
| `Bytes` | same as `Text` | same |
| `[T; N]` | `N` valid `T` values at the ABI stride | [PROPOSED] |
| `[T]` (behind `borrow`/`mutate`) | `length` valid `T` values in one allocation | [PROPOSED] |
| record | every field valid at its ABI offset; padding unconstrained | [PROPOSED] |
| variant | tag is a declared case; payload valid for that case | [PROPOSED] from `abi.md` |
| contract object | data pointer and vtable pointer valid for a live object; see `sir.md` O2 | [OPEN] |
| `borrow T` | non-null, aligned pointer with provenance to a live valid `T`, valid for the whole region | [PROPOSED] |
| `mutate T` | as `borrow T`, exclusive for the region | [PROPOSED] |
| `Pointer<T>` | every bit pattern; dereference validity is checked separately | [PROPOSED] |
| `routine(...) -> R` | a code pointer to a function of that type; null invalid | [PROPOSED] |

Notes:

- Only `Bool` and `Char` have an explicitly documented validity invariant in
  the existing documents. The rest of the table is a proposal to make the
  invariant set explicit; it does not overrule any decided rule.
- A `borrow`'s validity is relative to its region: the referent must be live,
  initialized and valid whenever the borrow is used.
- An invalid value cannot be read as its type. Producing one by a raw write or
  a cast is possible only in `unsafe`, and reading it is UB
  (`const-eval.md` §6.9, `invalid value`).
- Whether invalid UTF-8 makes a `Text` invalid is [OPEN] M8; `Bytes` exists
  for arbitrary byte sequences.

### 5.2 Initialization

[DECIDED, `ownership.md` "Initialization", `sir.md` §9.2 I1-I5]

- Locals must be initialized before use.
- `change x: T;` declares an uninitialized slot; the first assignment
  initializes it.
- After a move the slot is uninitialized again and may be reinitialized.
- Definite-initialization analysis runs on every control-flow path.
- `store` requires an uninitialized place, or a type with no drop glue;
  `assign` requires an initialized place and drops the old value first;
  `drop` requires an initialized place.

The memory model tracks initialization per byte, not per local: a value is
initialized when every byte of its value representation is initialized
(padding excluded). The SIR one-bit-per-local discipline is the checkable
approximation of this.

### 5.3 Padding

[PROPOSED] Padding bytes (between fields, in variant payload gaps, and at the
end of an aggregate) are not part of any value:

- they may stay uninitialized;
- a typed read never reads them;
- `Equal`/`Order` implementations compare fields, never a byte image
  (`types.md`: there is no implicit structural equality);
- a byte-wise copy may copy them, but the copy's padding is unobservable;
- `size_of` includes them (`abi.md`).

[OPEN] M9: whether a machine-level byte copy of an aggregate with
uninitialized padding is allowed, and whether a hash function over bytes (a
library routine, not a language operation) may observe padding.

### 5.4 Uninitialized memory

[DECIDED for the const machine, `const-eval.md` §6.4] Reading an
uninitialized byte as any type, including `U8`, is UB. Dropping an
uninitialized value and reading a moved-from place are UB.

[PROPOSED] The same rule holds at run time. The static checker rejects the
reachable cases (E4001, family 4); the dynamic cases are reachable only through
`unsafe` or a compiler defect.

Copying uninitialized bytes with a byte copy, or overwriting them, is not a
read and is allowed [PROPOSED].

## 6. Concurrency

### 6.1 Execution units

[DECIDED, `concurrency.md` §1, §2.2] A `parallel` branch runs as its own task.
Tasks are structured children of the scope. Threads are OS threads; a runtime
may run many tasks on one thread.

[PROPOSED] A race is defined between tasks, not between physical threads. Two
tasks that happen to run on the same thread still race if their accesses are
unordered, because a different schedule could overlap them. `parallel` does
not promise overlap (`concurrency.md` §2.2), so a single-threaded run may not
expose a race.

### 6.2 Events

[PROPOSED] An execution is a set of events per task:

```
Event = Access { task, allocation, offset, size, mode: Read | Write,
                 atomicity: NonAtomic | Atomic(Ordering) | AtomicRMW(Ordering) }
      | Lock   { task, object, mode: Shared | Exclusive }
      | Unlock { task, object, mode: Shared | Exclusive }
      | Spawn  { parent, child }
      | Join   { parent, child }
      | Allocate   { task, allocation, size }
      | Deallocate { task, allocation }
```

An access event covers a byte range in one allocation. Lock events concern
synchronization objects (`Mutex`, `ReadWriteLock`), not memory.

### 6.3 Happens-before

[PROPOSED] Define two relations:

- `→sb` (sequenced-before): program order within one task, including the
  order of statements in a branch.
- `→sw` (synchronizes-with):
  - `Spawn(p, c)`: the spawn event synchronizes with the first event of `c`.
  - `Join(p, c)`: the last event of `c` synchronizes with the join-return
    event in `p`.
  - a release atomic store synchronizes with an acquire atomic load that
    reads the stored value;
  - a release RMW synchronizes with an acquire RMW that reads from it, and
    release sequences chain RMWs (exact rule [OPEN] M3);
  - a mutex unlock synchronizes with a later lock of the same mutex;
  - a write-lock unlock synchronizes with a later read or write lock; a
    read-lock unlock synchronizes with a later write lock;
  - thread start and join edges are the spawn/join edges.

Happens-before `→hb` is the transitive closure of `→sb ∪ →sw`.

[DECIDED, consequence] Real time is not an edge. Two tasks that ran at
different wall-clock times can still race if no `→hb` edge orders their
accesses.

[PROPOSED] `Sequential` atomic operations additionally lie in one total order
`S` consistent with `→hb`; each `Sequential` load reads the last `Sequential`
store before it in `S`, or a store ordered by the per-location modification
order. The exact semantics are [OPEN] (C7; M3).

### 6.4 Data race

[PROPOSED] Two access events conflict when they touch the same byte and at
least one is a write. A data race is a pair of conflicting access events from
different tasks that are unordered by `→hb` and of which at least one is
non-atomic.

[DECIDED, `ownership.md`] A data race is a programming error.

[PROPOSED] A data race is undefined behavior. The language has no meaning for
a racy execution.

[OPEN] C7: `concurrency.md` §5.2 records that the definition and the
happens-before rules are not specified. The definition above is a proposal;
an implementation MUST NOT assume it. Note that `concurrency.md`'s proposed
definition ("two tasks accessing the same memory location concurrently, at
least one access a write, with no synchronization ordering") does not mention
atomicity; this document's version adds the standard "at least one non-atomic
access" clause. Both are proposals.

Consequences of the proposed definition:

- two atomic accesses never race, whatever their ordering;
- an atomic and a non-atomic conflicting access can race;
- two non-atomic writes race if unordered;
- a read and a read never conflict;
- accesses in one task never race, because `→sb` orders them.

[OPEN] Whether volatile accesses are non-atomic, and whether a race on them
has additional rules (M3).

### 6.5 Synchronization primitives

[DECIDED] The specification names these types and their roles:

| Construct | Stated facts | Memory-model role |
| --- | --- | --- |
| `Atomic<T>` | named in `ownership.md`; orderings `Relaxed`, `Acquire`, `Release`, `AcquireRelease`, `Sequential`; default `Sequential` | atomic accesses |
| `Mutex<T>` | named; `borrow Mutex<T>` is a shared borrow whose guard hands out `mutate T` | lock acquire / unlock release |
| `ReadWriteLock<T>` | named in `ownership.md` | shared and exclusive lock |
| `Shared<T>` | atomically reference-counted; access is `borrow`; mutation needs interior mutability | refcount atomics; deallocation at zero |
| `Exclusive<T>` | unique owner; moves across threads; upgraded to `T` when no other handle exists | ownership transfer; no lock needed for exclusive access |
| `parallel` | structured; `Sendable`/`Shareable` capture rules | spawn/join edges |

[PROPOSED] Ordering semantics:

| Ordering | Load | Store | RMW | Synchronizes |
| --- | --- | --- | --- | --- |
| `Relaxed` | yes | yes | yes | no |
| `Acquire` | yes | no | yes | with a release operation it reads |
| `Release` | no | yes | yes | with an acquire operation that reads it |
| `AcquireRelease` | no | no | yes | both |
| `Sequential` | yes | yes | yes | acquire/release plus the total order `S` |

[DECIDED] `concurrency.md` §5.3: the atomic API (types, widths, fences,
compare-exchange, failure ordering) is standard-library design and is not
specified. Atomics are rejected in constant contexts (`const-eval.md` §3.3,
E8003).

[OPEN] Whether condition variables, channels, barriers or other synchronization
types exist. They are not named in the specification.

### 6.6 The safe-code guarantee

Recap of §4.4 as a memory-model statement: safe code has no data races, no
use-after-free, no double free, no uninitialized read and no invalid value,
subject to marker soundness (C6) and excluding `unsafe`. [DECIDED as the stated
guarantee; the formal model is OPEN C7.]

### 6.7 Weak memory

[OPEN] M1. Whether SABRE adopts:

- sequential consistency for all accesses;
- release/acquire for atomics and happens-before for everything else;
- a hardware-driven weak model (store buffers, per-location modification
  orders);
- a C++-style model with `Sequential` fences and "out of thin air" restrictions.

The five ordering names imply at least acquire/release distinctions
[PROPOSED], but no document defines them beyond their names. An
implementation MUST NOT assume any particular model until M1 is resolved.

## 7. `unsafe`

### 7.1 The contract

[DECIDED, `ownership.md`, "Unsafe"] Inside `unsafe { ... }` the compiler does
not enforce memory rules for raw pointer operations and foreign calls. The
programmer must uphold validity, alignment, initialization, aliasing and
thread safety.

A safe routine may contain unsafe blocks. Keeping its public behavior safe is
the author's responsibility, documented in the routine's contract.

### 7.2 What remains guaranteed

- The type system, ownership, moves and cleanup still apply outside the raw
  operations. An `unsafe` block is not an escape from the borrow checker for
  ordinary places. [DECIDED, from the contract's scope]
- The const machine still checks provenance, bounds, alignment,
  initialization and mutability inside `unsafe`; `unsafe` changes the static
  checker, not the machine's capabilities. [DECIDED, `const-eval.md` §10.1]
- The marker checks in `parallel` capture: [OPEN] C6. [PROPOSED] `unsafe` does
  not suppress them, because they are not raw pointer operations.
- A data race remains a programming error. `unsafe` shifts responsibility; it
  does not make a race defined. [DECIDED for the error; PROPOSED for the UB
  statement]

### 7.3 Operations that require `unsafe`

[DECIDED, `ownership.md`] Only these operations require `unsafe`:

- dereferencing a raw `Pointer<T>`;
- calling a routine declared in a `foreign` block;
- accessing an array without bounds checks through the explicit unchecked
  API;
- converting integers to pointers.

[PROPOSED, `sir.md` §5.3] Intrinsics that dereference raw pointers, perform
volatile or atomic access, or convert integers to pointers are unsafe-only.
Atomic operations performed through the safe `Atomic<T>` API are not raw
operations; the intrinsic inside the type is.

### 7.4 Unsafe is not permission for UB

[PROPOSED] An `unsafe` block is where the programmer proves the obligations
the compiler cannot check. An execution that violates them is still UB, and
the compiler may optimize assuming they hold. The obligations are exactly
those of §7.1: validity, alignment, initialization, aliasing, thread safety.

## 8. Interior mutability

### 8.1 Definition

[PROPOSED] A type provides interior mutability when a value can be mutated
through a shared borrow (`borrow T`). This is the `UnsafeCell`-like concept.

### 8.2 How SABRE spells it

- Interior-mutable types: `Mutex<T>`, `ReadWriteLock<T>` and `Atomic<T>`.
  `Shared<T>` provides shared ownership and needs one of them for mutation;
  `Exclusive<T>` is a unique owner with an upgrade operation, not an
  interior-mutable type. [DECIDED that these types are named,
  `ownership.md`]
- A marker contract `InteriorMutable`, proposed in `const-eval.md` §9.3
  (C11), in the same family as `Sendable` and `Shareable`. [PROPOSED]
- There is no SABRE type named `UnsafeCell`. The primitive cell at the base of
  `Mutex` and `Atomic` is a standard-library implementation detail. [OPEN] M6
  whether it is exposed and under what name.

### 8.3 Rules

- `borrow Mutex<T>` is a shared borrow; the guard hands out `mutate T`, and
  only one guard holds it at a time. [DECIDED for the borrow rule;
  `concurrency.md` §5.4]
- Mutation through a shared borrow is allowed only through such a type and
  its API. Writing to immutable memory (a `const`, an interned `Text`) is UB.
- A type with interior mutability is never promoted to an immutable static.
  [DECIDED, `const-eval.md` §9.3]
- `InteriorMutable` types are `Shareable` when their API synchronizes; the
  relation between the markers is [OPEN] (C6, C11).

## 9. `Text` and `Bytes`

### 9.1 Representation

[DECIDED, `abi.md`] Both are 16 bytes, alignment 8:
`{ Pointer<U8> data, U64 length }`. They are not NUL-terminated; the runtime
appends a terminator only when handing a string to a C API.

### 9.2 Immutability and sharing

[DECIDED, `types.md`] `Text` is an immutable UTF-8 string; `Bytes` is an
immutable byte sequence. Their data is shared safely: a copy copies the
descriptor (pointer and length), not the bytes. Mutable storage is provided by
`TextBuffer` and `ByteBuffer`.

Consequences:

- Writing to the data allocation of a `Text` or `Bytes` value is UB.
  [PROPOSED at run time; DECIDED for interned constants in `const-eval.md`
  §6.4]
- A copy of the descriptor is not a copy of the data. Two descriptors may
  share one allocation, with different offsets and lengths [PROPOSED for
  slicing].
- Reassigning a `change` binding of type `Text` replaces the descriptor; it
  does not affect other descriptors.
- What `mutate Text` permits is [OPEN] M8; [PROPOSED] it permits replacing the
  descriptor, never writing into the shared data.

### 9.3 Ownership, `Copy` and drop

[OPEN] `sir.md` O1: whether `Text` and `Bytes` are `Copy`, whether they own
their data, and whether they have drop glue. This is unresolved.

The options and their memory-model consequences:

- If they do not own the data (the data is static or borrowed), they can be
  `Copy` with no drop glue. The owner of the allocation is elsewhere.
- If they own the data, `Copy` requires reference counting or another shared
  ownership mechanism; otherwise two copies would free one allocation twice.

`types.md` says the data is shared; it does not say who frees it. `needs_drop`
for these types is undecided.

### 9.4 Lifetimes

[PROPOSED]

- A `Text`/`Bytes` value's data outlives the descriptor. A `borrow U8` into the
  data is tied to the descriptor's region.
- A literal is an interned immutable static with static duration
  (`const-eval.md` §10.3).
- A slice keeps the same allocation and provenance with an adjusted offset and
  length.

Marker conformance for `Text`/`Bytes` is [OPEN] C6: `ownership.md` says
primitives are `Sendable` and `Shareable`, while `concurrency.md` lists
`Text`/`Bytes` derivation as unspecified. The immutable-data design suggests
both, but no answer is assumed.

## 10. Drop, deallocation and lifetimes

### 10.1 Drop

[DECIDED, `ownership.md`, `sir.md` §7.1-7.2]

- Each scope has one cleanup stack; entries run LIFO on normal exit, `give`,
  `stop`, `skip` and propagated errors.
- Entries are pushed on local initialization, `defer` registration and
  `within` acquisition.
- `drop` destroys a whole local. Drop glue follows the type: fields, active
  variant payload, and heap-owning types release their storage.
- Field drop order is [PROPOSED] declaration order (`sir.md` O7).
- `needs_drop(T)` is false for `Copy` types and types with no owning
  resources.
- After a drop the place is uninitialized.
- A process abort does not run cleanup. [DECIDED] Whether a panic aborts the
  process or the task is [OPEN] C3.

[PROPOSED] Every owning value is dropped or moved exactly once on every path
(`sir.md` I5). A double drop is UB; a forgotten drop is a leak (§10.4).

### 10.2 Deallocation

[DECIDED, `const-eval.md` §6.4] `release` marks an allocation dead; later
access is an error. Heap memory comes from `allocate(size, alignment)` and
`release(pointer, size, alignment)` (`ownership.md`, "Allocation").

[PROPOSED]

- `release` must name the same allocation, size and alignment that
  `allocate` produced. A mismatch is UB.
- A `Local` or `Temporary` allocation dies at the end of its scope; a `Static`
  is never deallocated.
- `Shared<T>` deallocates its payload when the reference count reaches zero.
- `Exclusive<T>` drops its payload when the handle is dropped.
- Storage liveness and stack-slot reuse are `sir.md` O16; SIR 0.1 carries no
  `storage_live`/`storage_dead` markers.

### 10.3 Undefined memory errors

| Error | Meaning | Static treatment | Dynamic treatment |
| --- | --- | --- | --- |
| use-after-move | read of a moved-from place | E4001 | UB if reached |
| use-after-free | access to a dead allocation | borrows cannot outlive their referent; raw pointers may | UB (`const-eval.md`: dangling pointer) |
| double free | release or drop of the same allocation twice | moves and I5 reject it | UB (`double drop`) |
| uninitialized read | read of uninitialized bytes | definite initialization (I1) rejects it | UB |
| invalid value | read of bytes that do not inhabit the type | type checker prevents most cases | UB |
| out-of-bounds | access outside the allocation | bounds check traps for safe indexing | UB through raw pointers |
| misaligned | access at a bad address | type system prevents for typed places | UB or trap (`alignment`) |
| write to immutable | write to a `const`, an interned `Text`, or through `borrow` | borrow checker rejects | UB |
| data race | conflicting unordered access | marker/borrow checks (C6) | UB; detected by §12 |

Traps are defined aborts, not UB: `sir.md` §3.6 lists `overflow`,
`divide_by_zero`, `bounds`, `invalid_cast`, `invalid_bool`, `null_deref`,
`alignment` and `abort`. Which violations trap and which are UB is partly
[OPEN] (M13): a safe bounds check traps, while a raw pointer access out of
bounds is UB.

### 10.4 Leaks

[DECIDED for the const machine, `const-eval.md` §6.4] Leaking a value with
drop glue at function return is UB (E8001).

[PROPOSED] At run time a leak is not UB. The allocation stays live and valid; only the process's memory is consumed. A leak can arise from:

- a reference cycle in `Shared<T>` (refcount never reaches zero);
- `unsafe` code that forgets a value;
- a cancelled task whose cleanup does not run (O4, C3).

[OPEN] M10: whether an intentional leak operation (`forget`-like) exists, whether cycles are collected, and whether the const machine's stricter rule should apply to a runtime checker.

[DECIDED, `const-eval.md` §2.3] Module-level `value` items have static storage duration and are never dropped at run time.

### 10.5 Lifetime summary

| Entity | Becomes invalid |
| --- | --- |
| local value | at scope exit after cleanup |
| moved-from place | at the move, until reinitialized |
| heap allocation | at `release` |
| `Shared<T>` payload | when the refcount reaches zero [PROPOSED] |
| `Static` | never |
| `Text`/`Bytes` data | with its owner or static; [OPEN] O1 |
| borrow | at the end of its region |

## 11. The abstract machine

### 11.1 Definition

The abstract machine is the machine of `const-eval.md` §6. It is parameterized
by `MachineConfig` (`const-eval.md` §11.1). This document does not restate the
evaluator; `const-eval.md` is the definition of values, places, allocations,
provenance, checks, limits and outcomes. This section records which of its
parts are the memory model and how the Miri-like profile extends them.

### 11.2 Memory-model components

| Concept | Where it is specified |
| --- | --- |
| values | `const-eval.md` §6.2 |
| places and projections | `const-eval.md` §6.3, `sir.md` §4.2 |
| allocations, initialization, liveness | `const-eval.md` §6.4 |
| pointers and provenance | `const-eval.md` §6.5 |
| access checks (provenance, bounds, alignment, initialization, mutability) | `const-eval.md` §6.5 |
| `store`/`assign`/`drop` preconditions | `const-eval.md` §6.3, `sir.md` §4.6 |
| UB kinds and outcomes | `const-eval.md` §6.9 |
| machine configuration and profiles | `const-eval.md` §11.1, §11.3 |
| diagnostics | `const-eval.md` §8 |

### 11.3 Profiles

[PROPOSED, `const-eval.md` §11.3] The same core runs under two configurations:

| Capability | Const profile | Miri-like profile |
| --- | --- | --- |
| `address_exposure` | false | true, with taint |
| `foreign_calls` | false | true, through host shims |
| `volatile_access` | false | true |
| `atomic_access` | false | true, with a defined memory model |
| `threads` | false | optional |
| `host_io` | false | true |
| `dynamic_dispatch` | false | true |
| `borrow_tracking` | false | true |
| `panic_unwind` | false | false (SABRE aborts) |

[PROPOSED] The Miri-like profile with `threads = true` runs tasks on a
scheduler and records the events of §6.2 for the detector of §12. With
`threads = false` there is no concurrency and no race.

[OPEN] The dynamic borrow model behind `borrow_tracking` is not specified.
[PROPOSED] It is a per-location permission stack with shared and unique
entries, but no choice is made (M16).

### 11.4 Determinism

[DECIDED, `const-eval.md` §7.1] For a fixed program, target and configuration,
two evaluations of the same constant context produce the same value and the
same diagnostic. The memory model inherits this: allocation identities,
provenance and UB reports are deterministic functions of the configuration.

[OPEN] A concurrent Miri-like run is not deterministic in the same sense: the
scheduler is not specified. Determinism holds per schedule, not across
schedules (M12).

## 12. Data-race detector

### 12.1 Status and purpose

[PROPOSED] This section defines the rules a dynamic race detector for the
Miri-like profile (and for a future runtime sanitizer) should follow. It is
not a static check and it is not a proof: it observes one schedule. The type
system remains the primary guarantee for safe code.

The detector checks the proposed definition of §6.4. If M2/C7 changes the
definition, the rules change with it.

### 12.2 State

```
Detector {
    vc:      Map<TaskId, VectorClock>,     // one per task
    sync:    Map<SyncId, VectorClock>,     // one per mutex/rwlock
    seqcst:  VectorClock,                 // approximation of the S order
    write:   Map<ByteAddr, ShadowWrite>,
    reads:   Map<ByteAddr, Set<ShadowRead>>,
    lockset: Map<ByteAddr, Set<LockId>>,
    raced:   Set<ByteAddr>,
}

ShadowWrite { task: TaskId, clock: VectorClock, atomic: Bool }
ShadowRead  { task: TaskId, clock: VectorClock, atomic: Bool }
```

A vector clock maps a task id to a counter. `a ≤ b` is componentwise
comparison; `a ⊔ b` is componentwise maximum. `HB(e1, e2)` means
`clock(e1) ≤ clock(e2)`.

### 12.3 Vector-clock rules

[PROPOSED]

- **R1 (task creation).** For `Spawn(p, c)`: `vc[c] = vc[p]`, then
  `vc[c][c] = vc[c][c] + 1`; `vc[p][p] = vc[p][p] + 1`.
- **R2 (join).** For `Join(p, c)`: `vc[p] = vc[p] ⊔ vc[c]`, then
  `vc[p][p] = vc[p][p] + 1`.
- **R3 (lock).** On `Lock(t, m)`: `vc[t] = vc[t] ⊔ sync[m]`. On
  `Unlock(t, m)`: `sync[m] = sync[m] ⊔ vc[t]`. A read-write lock uses
  separate clocks for its read and write modes.
- **R4 (release/acquire).** On an atomic release store to location `x`:
  record `releaseClock[x] = vc[t]`. On an acquire load from `x` that reads that
  store: `vc[t] = vc[t] ⊔ releaseClock[x]`.
- **R5 (RMW).** An RMW performs the acquire rule for the value it reads and
  then the release rule for the value it writes. Release sequences are [OPEN]
  M3.
- **R6 (`Sequential`).** [PROPOSED approximation] Each `Sequential` operation
  does `vc[t] = vc[t] ⊔ seqcst` and then `seqcst = seqcst ⊔ vc[t]`. This
  approximates a single total order; an exact implementation of `S` is
  [OPEN] M12.
- **R7 (relaxed).** No clock is updated. Relaxed atomics still count as
  atomic accesses for the race test.

### 12.4 Race test

[PROPOSED] On each access event `e = (t, [x, x+n), kind)`:

```
for b in [x, x+n):
    if write[b] exists and not HB(write[b], e):
        if not (write[b].atomic and e.atomic) and b not in raced:
            report(previous = write[b], current = e)
            raced.add(b)
    if e is a write:
        for r in reads[b]:
            if not HB(r, e):
                if not (r.atomic and e.atomic) and b not in raced:
                    report(previous = r, current = e)
                    raced.add(b)
    update shadows:
        if e is a write:
            write[b] = ShadowWrite(t, vc[t], e.atomic)
            reads[b] = {}
        else:
            reads[b].add(ShadowRead(t, vc[t], e.atomic))
```

Notes:

- Two atomic accesses are never reported, whatever their ordering.
- A mixed pair (one atomic, one non-atomic) is reported when conflicting.
- The test checks only whether the earlier shadow access happens-before the
  current one. The reverse direction is not checked; the detector runs one
  interleaving, and a consistent vector clock cannot put the current event
  before an event it already observed. [PROPOSED assumption]
- A read-read pair never conflicts.
- Shadow entries for a byte are overwritten or cleared exactly as above; an
  RMW is treated as a write after its read check.

### 12.5 Lockset alternative

[PROPOSED] A lockset detector keeps, per byte, the intersection of the locks
held by every task that accessed it:

```
on Lock(t, m):   held[t].add(m)
on Unlock(t, m): held[t].remove(m)
on Access(t, x):
    if atomic: skip
    if lockset[x] is unset: lockset[x] = held[t]
    else: lockset[x] = lockset[x] ∩ held[t]
    if lockset[x] = {} and a previous conflicting access exists:
        warn("potential data race")
```

Limitations:

- It reports a false positive when ordering comes from task spawn/join rather
  than a lock; it needs the happens-before edges of R1/R2 to avoid them.
- It cannot see `Relaxed` atomic synchronization, because there is none.
- It does not distinguish read from write locks unless the held set is split
  into read and write locks.

[PROPOSED] The vector-clock detector is preferred; a hybrid (vector clocks for
task edges and atomics, lockset for mutexes) is also acceptable.

### 12.6 Atomics and weak memory

[PROPOSED]

- `Relaxed` accesses are atomic and never race with other atomics, but create
  no happens-before edge.
- `Acquire`/`Release`/`AcquireRelease` create edges as in R4/R5.
- `Sequential` adds the total-order approximation of R6.
- Fences, if the API has them, are [OPEN] M3.

[OPEN] M1/M12: whether the detector simulates reorderings or only the
happens-before relation. The race definition is happens-before based, so an
HB-only detector reports the races of the schedule it observes. Without
schedule exploration it can miss a race that another schedule exposes. This
matches the fact that `parallel` gives no overlap guarantee.

### 12.7 Reporting

[PROPOSED]

- Report once per raced byte or location; later accesses to a raced location
  are suppressed.
- Each report names the two conflicting accesses (read/write, atomic or not,
  task ids), the allocation and offset, and whether a happens-before edge is
  missing.
- Both access stacks are recorded, innermost frame first, like a const-eval
  call chain (`const-eval.md` §8.2).
- Output is deterministic for a fixed schedule; the schedule itself is not
  specified.

## 13. Diagnostics

The identifier scheme is `E<family><3 digits>` with family 4 for ownership,
borrow and initialization, and family 8 for the meta system
(`diagnostics.md`). No memory-model-specific identifier is registered today.

### 13.1 Existing identifiers

| ID | Name | Source | Use in this area |
| --- | --- | --- | --- |
| E4001 | use-after-move | `diagnostics.md` example | read of a moved-from place |
| E4002 | cannot-mutably-borrow | `diagnostics.md` example | overlapping `mutate`/borrow |
| E4003 | borrow-does-not-live-long-enough | `diagnostics.md` example | borrow outlives its referent |
| E4004 | cannot-assign-to-immutable | `diagnostics.md` example | write to a `value` or `const` |
| E8001 | const-eval-failed | `const-eval.md` §8.1 [PROPOSED] | const-machine trap, panic or UB |
| E8002 | const-eval-limit | `const-eval.md` §8.1 [PROPOSED] | step/depth/stack/heap limit |
| E8003 | const-eval-unsupported | `const-eval.md` §8.1 [PROPOSED] | operation unavailable in the profile |
| E8004 | const-eval-target-dependent | `const-eval.md` §8.1 [PROPOSED] | unknown target property |
| E8005 | const-eval-not-constant | `const-eval.md` §8.1 [PROPOSED] | non-meta call, mutable state |
| E8006 | const-eval-invalid-result | `const-eval.md` §8.1 [PROPOSED] | no constant form or wrong type |

SIR trap reasons are not diagnostic IDs: `overflow`, `divide_by_zero`,
`bounds`, `invalid_cast`, `invalid_bool`, `null_deref`, `alignment`, `abort`
(`sir.md` §3.6).

Concurrency proposals (unregistered, `concurrency.md` §8.2): E4007
capture-not-sendable, E4008 capture-not-shareable, E4009 task-exit-across-scope,
E4010 within-binding-modified, E3011 within-resource-not-releasable, E3012
parallel-item-not-iterable, E5010 task-handle-not-joined, E5011
within-release-missing. `patterns.md` proposes E4005 and E4006.

### 13.2 Proposed identifiers

[PROPOSED] For the dynamic memory checker (Miri-like profile) when it is not
reported through E8001. Numbers are placeholders and are not registered:

| Proposed ID | Name | Trigger |
| --- | --- | --- |
| E4011 | data-race | §12 reports a conflicting unordered access |
| E4012 | use-after-free | access to a dead allocation |
| E4013 | double-free | release or drop of a dead allocation |
| E4014 | invalid-value | bytes read as a type they do not inhabit |
| E4015 | uninitialized-read | read of uninitialized bytes |
| E4016 | misaligned-access | access at a misaligned address |
| E4017 | out-of-bounds-access | access outside the allocation |
| E4018 | write-to-immutable | write to a `const`, interned `Text`, or shared borrow |
| E4019 | wildcard-pointer | dereference of a pointer with no provenance |

[OPEN] M11: whether the dynamic checker uses family 4, family 8, or both
(E8001 for the const profile and family 4 for the Miri-like profile). The
numbers above assume family 4 and MUST NOT be relied on.

### 13.3 How the interpreter reports undefined behavior

[DECIDED, `const-eval.md` §6.9, §8]

- An evaluation ends in `Ok`, `Trap`, `Panic`, `UndefinedBehavior`,
  `Limit`, `Unsupported`, `TargetDependent` or `NotConstant`. All but `Ok` are
  compile errors in a constant context.
- The const profile reports UB as **E8001** `const-eval-failed` with a
  `structured` field. The UB kinds of `const-eval.md` §6.9 are the vocabulary:
  `dangling-pointer`, `wildcard-pointer`, `out-of-bounds`, `misaligned`,
  `uninitialized`, `double-drop`, `write-to-immutable`, `invalid-value`.
- A trap is also E8001, with a reason (`divide_by_zero`, `overflow`, ...);
  a limit is E8002. The `structured` field distinguishes them.
- The primary span is the innermost source expression whose evaluation
  failed; the call chain is reported as related locations, innermost first
  (`const-eval.md` §8.2).
- UB is never silent: the machine stops and reports. It does not produce a
  value.

[PROPOSED] Example `structured` payload:

```json
{ "kind": "out-of-bounds", "allocation": 7, "offset": 40, "size": 8 }
```

[PROPOSED] The Miri-like profile interprets a program that is meant to run. It
reports the failing SIR instruction, the access information and a call stack,
with source spans when the SIR carries them (`sir.md` §10.4). It reuses the
E8001 kinds, with `data-race` added to the vocabulary because the const profile
has no threads, until M11 assigns dedicated IDs.

## 14. Implementation state

This section records facts. The normative rules are above.

| Area | Specified | Enforced by stage0 |
| --- | --- | --- |
| moves and use-after-move | [DECIDED] `ownership.md` | no (no type or ownership checker) |
| borrow exclusivity, NLL | [DECIDED] `ownership.md` | no |
| definite initialization | [DECIDED] `ownership.md`, `sir.md` | no |
| cleanup stack, `defer`, `within` | [DECIDED] `ownership.md` | partial (`defer` runs LIFO at scope exit; `within` is not parsed; no ownership checker) |
| `unsafe` contract | [DECIDED] `ownership.md` | no (`unsafe` parses and runs, but no unsafe-only operation exists to check) |
| raw pointer provenance | [DECIDED] for the const machine, `const-eval.md` §6.5 | no (no pointers) |
| validity invariants | partial: `Bool` [DECIDED], the rest [PROPOSED] | no (no type checker) |
| `Text`/`Bytes` immutable sharing | [DECIDED] `types.md` | partial: descriptors are shared; no mutation operations exist |
| array bounds | [DECIDED] checked unless the unsafe API is used | partial (every array index read and write is bounds checked; no type or ownership checker) |
| heap reclamation | [DECIDED] allocator interface | no (4096-byte bump heap, never reclaimed) |
| data race definition | [PROPOSED] (C7 open) | no (single-threaded) |
| happens-before | [PROPOSED] | no |
| atomic semantics | names [DECIDED]; API and model [OPEN] | no |
| race detector | [PROPOSED] | no |
| interior-mutability marker | [PROPOSED] (`const-eval.md` §9.3) | no |

stage0 facts (`../STATUS.md`, `concurrency.md` §9.1): single-threaded
interpreter; all values are 64-bit integers; records and variants exist only
in their basic forms; no contracts, generics, pointers, module resolution,
`within`, `parallel` or meta; `defer` and `unsafe` blocks are parsed and run;
arrays are literals, indexing and element assignment with bounds checks and no
reclamation; `Text` supports literals and escapes, bindings,
`console.write`, file I/O, content equality and ordering, and `len`. Last
recorded results: 475/475 stage0 tests and 129/129 spec cases
(`tests/` suite runs, 2026-12-21).

The const machine, the borrow checker, the Miri-like interpreter and the race
detector are not implemented. `STATUS.md` records the native compiler, type
checker, ownership checker, IR and runtime as NOT STARTED.

## 15. Open questions

New in this document:

- **M1. Weak memory model.** Which memory model SABRE adopts, and whether the
  five ordering names have conventional acquire/release/SC semantics. (C7)
- **M2. Data-race definition.** Whether the §6.4 definition is normative and
  whether a data race is UB. (C7)
- **M3. Atomic API and semantics.** Widths, fences, compare-exchange, failure
  orderings, release sequences, volatile accesses. (C7, `concurrency.md` §5.3)
- **M4. Runtime provenance and address exposure.** Strict versus exposed
  provenance outside const-eval, and the taint model if addresses may be
  exposed. (C7, `const-eval.md` C7)
- **M5. `Text`/`Bytes` ownership.** `Copy`, ownership of data, drop glue,
  `needs_drop`. (`sir.md` O1)
- **M6. The interior-mutability primitive.** Whether a public cell type exists,
  what it is called, and whether `InteriorMutable` becomes a marker contract.
  (`const-eval.md` C11, `concurrency.md` C6)
- **M7. Marker derivation.** `Sendable`/`Shareable` for borrows, arrays,
  slices, `Text`, `Bytes`, function types and contract objects; whether
  `unsafe` suppresses capture checks. (C6)
- **M8. `Text`/`Bytes` validity.** Whether an empty value may have a dangling
  pointer, whether UTF-8 is a validity invariant for `Text`, what `mutate
  Text` permits, and whether slicing preserves provenance as proposed.
- **M9. Padding.** Whether byte copies of aggregates with uninitialized
  padding are allowed, and whether any language operation can observe padding.
- **M10. Leaks.** Whether a runtime leak is defined, whether an intentional
  leak operation exists, and whether `Shared<T>` cycles are collected.
- **M11. Dynamic checker diagnostics.** The identifier family and numbers for
  data races and memory errors, and whether E8001 is reused.
- **M12. Detector exactness.** How `Sequential` order is implemented, how
  vector clocks scale, and whether schedules are explored.
- **M13. Panic and trap scope.** Process or task abort (C3), and which memory
  violations trap instead of being UB.
- **M14. `within` release protocol.** Whether `release` is followed by the
  resource's drop. (`sir.md` O6)
- **M15. `mutate` capture across tasks.** Allowed or rejected. (C1)
- **M16. Borrow representation and dynamic borrow tracking.** How borrows are
  represented in the ABI, what model `borrow_tracking` uses, and whether SIR
  carries storage liveness. (`sir.md` O9, O15, O16)
