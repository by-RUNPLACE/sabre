# Ownership and memory

Specification version 0.1.

SABRE has deterministic memory management: no tracing garbage collector.
Ownership is checked statically. The model is SABRE's own: parameter modes are
part of every signature, borrows are values with inferred regions, and cleanup
is a single ordered stack.

## Values and owners

Every value has exactly one owner at a time: a binding, a field, an array
element, or a temporary.

1. When an owner leaves scope, its value is released.
2. Assignment and by-value pass move the value unless its type conforms to
   `Copy`.
3. A moved-from place is uninitialized. Reading it is a compile-time error
   until it is assigned again.
4. Moving a field out of a record or variant is not allowed. Borrow the
   aggregate, or move the whole value.
5. A value cannot contain a borrow of itself.

`Copy` types are copied instead of moved. Primitives conform to `Copy`;
records and variants conform when every field does.

## Borrows

```
borrow  T   shared, read-only access
mutate  T   exclusive access
```

- Any number of shared borrows may exist at once.
- At most one exclusive borrow may exist, and no shared borrow may exist at
  the same time.
- A borrow may not outlive the value it refers to.
- Through `borrow` a value cannot be changed. Through `mutate` it can, and
  while that borrow lives the value cannot be read or moved through another
  path.

Borrows are checked with non-lexical regions: a borrow ends at its last use,
not at the end of its block.

## Parameter modes

Every parameter has a mode. `take` is the default for ordinary parameters; the
receiver `self` defaults to `borrow`.

```
routine inspect(borrow item: Text) { ... }   // shared borrow for the call
routine modify(mutate item: Buffer) { ... }   // exclusive borrow for the call
routine consume(take item: Buffer) { ... }    // ownership moves in
routine plain(item: I32) { ... }              // take; I32 is Copy, so it copies
```

For a `Copy` type, `take` copies and the caller keeps its value. For a
non-`Copy` type, `take` moves: the caller loses the value. A mode belongs to the
callee's signature; a call site writes only the argument expression, and the
compiler applies the declared mode.

Inside `extend Type`, the receiver is implicit: `borrow self` by default.
A method may declare `mutate self` or `take self` explicitly.

## Regions

Regions (lifetime sets of program points) are inferred. SABRE source has no
region annotations in version 0.1.

- A local borrow's region is bounded by the owner's region.
- A returned borrow is tied to an input: if the routine has `self`, to
  `borrow self`/`mutate self`; otherwise to the single borrowed parameter.
  A routine returning a borrow with no such input is an error.
- A record may contain borrowed fields. It is then parameterized by an
  anonymous region inferred at construction, and it may not outlive the
  borrowed value. It cannot be sent across a `parallel` boundary unless the
  borrowed value has static storage duration (for example, a module-level
  value).

## Initialization

- Locals must be initialized before use.
- `change x: T;` declares an uninitialized slot; the first assignment initializes
  it.
- After a move, the slot is uninitialized again and may be reinitialized.
- Definite-initialization analysis runs on every control-flow path.

## Cleanup order

Each scope maintains one cleanup stack. Entries are pushed when a local is
initialized, when a `defer` block is registered, or when a `within` resource is
acquired. On scope exit, entries run in reverse order (LIFO) whether the exit
is normal, `give`, `stop`, `skip`, or a propagated error:

```
{
    value a = open("a");     // pushed
    defer { log("exit"); }  // pushed after a
    value b = open("b");    // pushed last
}                           // b released, then defer, then a
```

A process abort does not run cleanup; `panic` aborts the process.

## Allocation

- Stack: locals and fixed arrays.
- Heap: `allocate(size, alignment) -> Pointer<U8>` and
  `release(pointer, size, alignment)` from core, plus `Allocator` contract for
  custom strategies.
- `Shared<T>`: atomically reference-counted shared ownership. Access is
  `borrow`; mutation requires interior mutability (`Mutex<T>`, `Atomic<T>`).
- `Exclusive<T>`: unique owner that can move across threads and be upgraded to
  `T` when no other handle exists.

These live in `standard/core`, implemented in SABRE on top of the runtime.

## Unsafe

Inside `unsafe { ... }` the compiler does not enforce memory rules for raw
pointer operations and foreign calls. The programmer must uphold validity,
alignment, initialization, aliasing and thread safety.

Only these operations require `unsafe`:

- dereferencing a raw `Pointer<T>`;
- calling a routine declared in a `foreign` block;
- accessing an array without bounds checks through the explicit unchecked API;
- converting integers to pointers.

A safe routine may contain unsafe blocks. Keeping its public behavior safe is
the author's responsibility, documented in the routine's contract.

## Concurrency

`parallel` scopes are structured: every branch finishes or is canceled before
the scope ends.

- A value moved into a branch must conform to `Sendable`.
- A value shared by reference between branches must conform to `Shareable`.
- `Shareable` types permit `borrow` from several threads at once.
  `Mutex<T>`, `ReadWriteLock<T>` and atomics provide it.
- Mutable access to shared data happens only through synchronization types;
  the borrow checker treats `borrow Mutex<T>` as a shared borrow whose interior
  guard hands out `mutate T`.

Primitives are `Sendable` and `Shareable`. Records and variants derive both
from their fields. Raw pointers are neither.

Memory operations use explicit orderings: `Relaxed`, `Acquire`, `Release`,
`AcquireRelease`, `Sequential`. The default for atomics is `Sequential`;
lower orderings are opt-in. A data race is a programming error; the type
system prevents it for safe code.
