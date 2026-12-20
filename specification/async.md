# Async routines and coroutines

Specification version 0.1.

This document defines SABRE's async and coroutine model: `async` routines,
`await`, generators, the Future-like protocol, ownership across suspension,
pinning, coroutine layout, cancellation, the executor boundary and the lowering
to SIR.

It extends `grammar.ebnf`, `types.md`, `ownership.md`, `semantics.md`,
`concurrency.md`, `sir.md`, `abi.md` and `diagnostics.md`. `concurrency.md`
remains the authority for tasks, `parallel`, `within`, `defer`,
`Sendable`/`Shareable` and the runtime task interface; this document references
it and does not restate it.

Status: `README.md` lists the async model as an open question and says the
`await`-style syntax is owned by the standard library design. This document
records a concrete design for that question. It does not resolve the question
by itself: the grammar, lexical table, `README.md` and `CHANGELOG.md` changes
required to accept it are separate changes and are not made here. Nothing in
this document is implemented (`STATUS.md`).

## 0. Reading this document

Every normative point carries one marker, as in `sir.md` §1.1 and
`concurrency.md` §0:

- **[DECIDED]** - normative. It is stated by an existing normative document or
  follows directly from one. An implementation MUST follow it.
- **[PROPOSED]** - a concrete design recorded for review. It is not normative,
  may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. Items prefixed `A` are the questions of §14. Items
  prefixed `O`, `C` belong to `sir.md` §13 and `concurrency.md` §10. An
  implementation MUST NOT assume an answer.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposal, not a requirement.

Because the async model is itself an open question, [DECIDED] appears here only
for statements that follow from an existing document, and the source is named.

## 1. Terms

| Term | Meaning |
| --- | --- |
| coroutine | a routine body compiled as a resumable state machine with a saved frame |
| suspend point | a program point where the coroutine returns to its caller before completing: `await` in an async context, `yield` in a generator |
| resume | a call that continues a suspended coroutine from its saved state |
| frame | the storage of a coroutine's state tag and of the values live across suspension |
| future | a value conforming to `Future`; polled until ready |
| poll | one attempt to advance a future; returns `Ready` or `Pending` |
| readiness | a future is ready when a poll returns `Ready` |
| waker | a handle that a future uses to request another poll |
| context | the per-poll value carrying the waker and, proposed, cancellation state |
| child future | the future of one `await` expression, stored in the parent frame |
| generator | a coroutine suspended by `yield`, resumed by `next` |
| stream | an async generator, resumed by `pollNext` with a context |
| executor | the loop that polls ready futures and parks when none is ready |
| reactor | the executor component that waits for I/O and wakes futures (not specified) |
| pinning | guaranteeing that a coroutine frame is not moved after its first poll |
| block on | running a future to completion on the current thread |

## 2. Surface syntax

### 2.1 Current grammar

[DECIDED, fact] The 0.1 grammar (`grammar.ebnf`) has no production for
`async`, `await`, `gen`, `yield`, a coroutine type or an async block.
`lexical.md` does not list any of these words as reserved. `semantics.md` states
only that tasks are cooperative at "`await`-like suspension points defined by
the async library"; it defines no such point.

Consequence: in a program accepted by the current grammar, `async`, `await`,
`gen` and `yield` are ordinary identifiers. There is no async SABRE program.

### 2.2 Proposed grammar additions

[PROPOSED] The following productions are to be merged into `grammar.ebnf` when
the design is accepted. They are shown here; they are not in the grammar file.

```
declaration     = ... | gen_decl ;
routine_decl    = [ "async" ], "routine", identifier, [ generic_params ],
                  "(", [ parameters ], ")", [ "->", type ], block ;
gen_decl        = [ "async" ], "gen", identifier, [ generic_params ],
                  "(", [ parameters ], ")", "->", type, block ;
statement       = ... | yield_stmt ;
yield_stmt      = "yield", expression, ";" ;
unary           = ( "!" | "~" | "-" | "+" ), unary | await_expr | attempt | postfix ;
await_expr      = "await", unary ;
```

- `async` is a declaration modifier. It follows visibility and precedes
  `routine` or `gen`: `expose async routine fetch(...) -> Response { ... }`.
- `await` groups with the prefix operators and with `attempt` (§2.3 of the
  current grammar). `await a + b` parses as `(await a) + b`; `await attempt e`
  and `attempt await e` are both grammatical because both operands are unary
  expressions.
- `yield` is a statement, not an expression. It takes a required expression.
- `gen` is a declaration keyword at the same level as `routine`. It may be
  combined with `async` as `async gen`.

Example (illustrative: `connect`, `send`, `File` and `readLine` are not
specified):

```
expose async routine fetch(url: Text) -> Response {
    value connection = await connect(url);
    give await connection.send();
}

gen routine count(limit: I32) -> I32 {
    change i = 0;
    repeat i < limit {
        yield i;
        i += 1;
    }
}

async gen routine lines(file: File) -> Text {
    repeat {
        value line = await file.readLine();
        yield line;
    }
}
```

### 2.3 Reserved words

[PROPOSED] `async`, `await`, `gen` and `yield` become reserved words in
`lexical.md`. This is a breaking lexical change for existing programs that use
them as identifiers and MUST land with the grammar change, a `tests/spec` case
and a `CHANGELOG.md` entry (none of that is part of this document's change).

### 2.4 Context rules

[PROPOSED]

- `await` is allowed only in the body of an `async routine`, an `async gen`, or
  a `parallel` branch whose task is a coroutine (§10.4). It is rejected in a
  plain `routine`, a plain `gen`, a `defer` body, and on a drop path (§9).
- `yield` is allowed only in a `gen` or `async gen` body.
- `give` is allowed in every routine form. In a `gen` it ends the sequence and
  carries no value (§3.3).
- `async` requires a body: `foreign` items, contract routine items ending in
  `;`, and declarations without a block cannot be `async`.

### 2.5 What is not proposed

[PROPOSED] There is no `async` block or closure (the grammar has no closures),
no `for await` form (`repeat item in stream` is not proposed; iteration stays
synchronous), no `await` in `select` guards, no async `main` (§10.2), and no
`spawn` expression in the language: spawning is a library or runtime routine
(§10.3).

## 3. Coroutine kinds and desugaring

### 3.1 Kinds

[PROPOSED] Four kinds:

| Kind | Declaration | Suspends at | Resume input | Result of one resume | Generated type conforms to |
| --- | --- | --- | --- | --- | --- |
| plain | `routine` | never | n/a | the return value | n/a |
| async | `async routine` | `await` | `borrow Context` | `Poll<T>`, `T` the declared return type | `Future` |
| generator | `gen` | `yield` | `()` | `Maybe<T>`, `T` the element type | `Iterator` |
| async generator | `async gen` | `await`, `yield` | `borrow Context` | `Poll<Maybe<T>>` | `Stream` |

- The declared return type of a `gen` or `async gen` is the element type, not
  the type of the generated value. The generated type is anonymous and
  compiler-generated.
- An `async routine` call has a compiler-generated nominal type (written
  `@name$Future` in this document's sketches), conforming to `Future` with
  `Output` equal to the declared return type. It is nameable only through the
  contract type.
- `Iterator` is the contract in `types.md`
  (`next(mutate self) -> Maybe<Item>`). `Stream` is proposed in §4.5.

### 3.2 Call semantics

[PROPOSED]

- Calling an `async routine` evaluates the arguments, allocates or reserves
  the frame, stores the parameters, and returns the coroutine value. It does
  not execute the body. The body runs on the first poll.
- Calling a `gen` or `async gen` constructs the generator. The body runs on
  the first `next`/`pollNext`.
- This is the same lazy model for all three kinds. An eager alternative
  (run to the first suspend point in the call) is rejected because it makes
  side effects before the first poll observable and complicates cancellation.
- A coroutine value is a normal value: it is owned, moved, stored and dropped
  like any other value, subject to §7.

### 3.3 Completion

[PROPOSED]

- `give v;` in an `async routine` completes it with `v`; the next poll returns
  `Ready(v)`. `give;` completes it with `()`.
- `give;` in a `gen` or `async gen` ends the sequence: `next` returns `None`,
  `pollNext` returns `Ready(None)`. `give v;` with a value is rejected
  (proposed E3017, §12).
- Falling off the end of the body is `give;`.
- After a coroutine has completed, it MUST NOT be resumed again. A resume
  after completion is a programming error (panic) [PROPOSED].

### 3.4 Desugaring model

[PROPOSED] Every coroutine is compiled to a resume function over a frame
(§5, §8). The kind determines the resume signature and the value delivered at
a suspend point:

```
async        resume(frame: mutate Frame, context: borrow Context) -> Poll<T>
gen          resume(frame: mutate Frame)                       -> Maybe<T>
async gen    resume(frame: mutate Frame, context: borrow Context) -> Poll<Maybe<T>>
```

`await` and `yield` become suspend points. Their desugaring is given in §5.
The rest of the body is ordinary code inside the resume function.

## 4. The Future-like protocol

### 4.1 Types

[PROPOSED] These types belong to the standard library, not to the language.
They are written in SABRE and use only grammar 0.1 constructs.

```
contract Future {
    alias Output;
    routine poll(mutate self, context: borrow Context) -> Poll<Output>;
}

variant Poll<T> {
    Ready(value: T),
    Pending,
}

contract Waker {
    routine wake(take self);
    routine clone(borrow self) -> Waker;
}

record Context {
    waker: Waker;
}
```

- `Waker` is a contract type used as a type, so a value of it is a contract
  object: a fat pointer `{ data, table }` (`abi.md`).
- `Poll.Pending` is a unit case.
- `Stream` (§4.5) and any stream iterator extension are proposed later.

[OPEN A11] `Future` uses an associated type like `Iterator` in `types.md`.
The syntax for naming `F.Output` (needed by `blockOn`) is part of the contract
system and is not specified. A generic contract `Future<T>` instead of an
associated type is the alternative.

### 4.2 Readiness contract

[PROPOSED] The following rules define the protocol. A future that breaks them
is incorrect; the language does not check them.

1. `poll` is the only operation that advances a future. It MUST NOT block:
   it performs bounded work and returns.
2. `Ready(v)` is terminal. The future is complete, its output has been moved
   out, and it MUST NOT be polled again. The executor MUST NOT poll it again.
3. `Pending` means no value yet. Before returning `Pending`, the future MUST
   arrange that its waker is called when progress may be possible, or MUST
   have another registered wake source. A future that returns `Pending`
   without arranging a wakeup may never be polled again.
4. Spurious polls and spurious wakes are allowed. A future MUST tolerate a
   poll that finds no progress and a wake that does not correspond to its own
   event.
5. The `Context` borrow is valid only during the poll call. A future that needs
   the waker after returning MUST `clone` it.
6. The waker passed to a poll replaces any waker stored from an earlier poll.
   A future keeps at most the latest one.
7. `wake` may be called from any thread and at any time, including after the
   future has been dropped. A waker for a dropped task is a no-op; the
   executor validates the task identity.
8. The output may be any type. [PROPOSED] It MUST NOT contain a borrow whose
   region is derived from `self`: the frame may be dropped as soon as `Ready`
   is returned (`ownership.md`'s returned-borrow rule would otherwise tie it
   to `self`). [OPEN A12]
9. A panic in `poll` follows the panic rules (`concurrency.md` C3).

### 4.3 Waker requirements

[PROPOSED]

- `Waker` MUST conform to `Sendable` and `Shareable`: a waker is stored by a
  future that may migrate between worker threads, and it may be woken from a
  reactor thread. Marker conformance for contract objects is `concurrency.md`
  C6.
- `wake` consumes one handle (`take self`); `clone` produces an independent
  handle. Waking more than once is allowed.
- The waker's implementation is executor-specific (§10).

### 4.4 Context

[PROPOSED] `Context` carries the waker. [OPEN A5] A cancellation query, for
example `routine cancelled(borrow self) -> Bool`, is proposed but not
normative; it depends on `concurrency.md` C4 (whether a branch can observe
cancellation). Adding a field or method to `Context` later is a source-level
compatible change for futures that do not name the record exhaustively.

### 4.5 Stream

[PROPOSED] An async generator conforms to:

```
contract Stream {
    alias Item;
    routine pollNext(mutate self, context: borrow Context) -> Poll<Maybe<Item>>;
}
```

`Ready(Some(item))` delivers one element, `Ready(None)` ends the stream,
`Pending` suspends. After `Ready(None)` the stream MUST NOT be polled again.
The `repeat item in` statement is synchronous and does not consume a stream in
0.1 (§2.5).

## 5. `await` and `yield` lowering

### 5.1 State machine

[PROPOSED]

- Every coroutine has a state value. State `0` is the entry. Each suspend point
  gets one state, numbered in program order from 1.
- State `k` means "suspended at suspend point `k`". A state stores exactly the
  values needed after resumption (plus the child future for an `await`).
- Resume dispatch switches on the state and jumps to the resume block of that
  state. A resume of state `0` starts the body.
- The final state is completion; the coroutine returns `Ready` and is not
  resumed again.

### 5.2 `await e`

[PROPOSED] Algorithm, for `e` of type `F` conforming to `Future` with output
`T`:

1. Evaluate `e` once into a fresh frame slot `child: F`. The slot is part of
   the frame because the child lives across suspension.
2. Poll `child` with the current context:
   `child.poll(context)`.
3. On `Poll.Ready(v)`: drop `child` (its frame slot), then the value of the
   `await` expression is `v`; continue.
4. On `Poll.Pending`: set the state to the resume state of this await and
   return `Pending` from the resume function.
5. Resume state: jump to step 2.

The child future is stored in the parent frame and is therefore pinned in
place once the parent is pinned (§7). Nested awaits form a stack of child
futures inside the frame.

Illustrative pseudo-SABRE (not valid syntax: the suspension is compiler
generated):

```
change child = e;                 // frame slot
// resume point r:
select child.poll(context) {
    Poll.Ready(value) => {
        // child is dropped here; value continues the enclosing expression
    }
    Poll.Pending => {
        // save state r, return Pending
    }
}
```

### 5.3 `yield e`

[PROPOSED] In a `gen`, `yield e;`:

1. evaluate `e`;
2. set the state to the resume state;
3. return `Maybe.Some(e)` from `next`.

On the next `next` call, the resume block continues after the `yield`
statement. The resumed value is `()`; `yield` is not an expression and cannot
receive a sent value in 0.1 ([OPEN A10] for a sent-value protocol).

In an `async gen`, the same steps return `Poll.Ready(Maybe.Some(e))`; an
`await` inside the generator suspends with `Poll.Pending`.

### 5.4 Resume values

| Kind | What the resume function receives | What a suspension returns to the caller |
| --- | --- | --- |
| async | `borrow Context` | `Poll.Pending` |
| gen | `()` | `Maybe.Some(element)` |
| async gen | `borrow Context` | `Poll.Pending` at an await, `Poll.Ready(Maybe.Some(element))` at a yield |

A `gen` cannot `await`; it has no context. An `async gen` can do both.

### 5.5 Local liveness

[PROPOSED] A local or temporary whose live range contains no suspend point
stays on the machine stack of the resume function. A local or temporary live
across at least one suspend point is stored in a frame slot. This is the
standard coroutine liveness rule and is the reason the frame exists.

## 6. Ownership across suspension

The general rules are in `ownership.md`; this section states what suspension
adds. Everything is [PROPOSED] unless marked [DECIDED].

### 6.1 What may be held across a suspend point

- Every value live across a suspend point is owned by the suspended coroutine
  and stored in its frame. The owner of the frame owns those values.
  [DECIDED, from ownership.md: every value has one owner]
- Any type may be stored in a frame. Restrictions apply to moving the frame to
  another thread (§6.3) and to borrowing inside it (§6.2).
- A suspended coroutine is not a scope exit: `defer` bodies, `within` releases
  and local drops do not run at a suspend point. They run on completion,
  early exit, or drop (§9). [DECIDED, from the cleanup rules]

### 6.2 Borrows across suspension

[DECIDED] A borrow may not outlive its referent (`ownership.md`), and regions
are inferred over program points. A suspension is not a use, a scope exit, or
a lifetime end.

[PROPOSED] Consequences:

- A borrow held across a suspend point MUST have a region that encloses the
  coroutine value's residence, or MUST refer to a place in the same frame.
- A borrow of a frame slot by another frame slot is a self-reference. It is
  allowed only under the pinning rule (§7), because the frame must not move.
- A `mutate` borrow held across an await keeps exclusivity for the whole
  suspension. This is sound but can deadlock other tasks; the checker does not
  diagnose it.
- A borrow captured into a `parallel` branch that then awaits is bounded by
  the branch join, because the scope is structured (`concurrency.md` §2.2).
  The exact region rule across task boundaries is part of `concurrency.md`
  C1/C6 and is [OPEN A7].

### 6.3 Transfer between tasks

[PROPOSED]

- A future that may be resumed on another thread MUST have a `Sendable` frame:
  every value live across a suspend point MUST conform to `Sendable`. Tasks
  are queued and may run on any worker (`concurrency.md` §6.2), so a suspended
  task's frame is transferred between threads.
- A value that is not `Sendable` may cross a suspend point only in a future
  confined to one thread, for example under a single-threaded `blockOn`.
- A future stored in a task handle for cross-thread spawn MUST itself conform
  to `Sendable`. `spawn` checks this; `blockOn` does not.
- Raw pointers are neither `Sendable` nor `Shareable` (`ownership.md`), so a
  future capturing one cannot be spawned across threads. Inside `unsafe` on
  one thread the ordinary unsafe rules apply.

### 6.4 `Text` and byte data

[DECIDED, types.md] `Text` is a 16-byte immutable descriptor `{ data, length }`;
a copy copies the descriptor and the bytes are shared safely. Holding a `Text`
across suspension does not create an aliasing hazard. Whether `Text` has drop
glue is `sir.md` O1 [DECIDED that it is open]; the drop shim follows that
answer.

### 6.5 References and frame layout

- A borrow value stored in a frame occupies a pointer-sized slot. The referent
  may be outside the frame (caller or module storage) or another frame slot.
- Because the frame's address is fixed after pinning, internal borrows stay
  valid. Before pinning, no internal borrow exists: the body has not run
  (§7.3).
- Moving a value out of a frame slot is an ordinary local move limited to the
  current resume segment. SIR's whole-local rules apply (§11).

### 6.6 Recursive coroutines

[PROPOSED] An `async routine` whose frame would contain itself through an
`await` has infinite size. Direct or mutual recursion through `await` MUST be
diagnosed (proposed E3018) unless the child future is type-erased behind a
pointer or a contract object, which breaks the cycle because a contract object
is a fat pointer (`abi.md`).

## 7. Pinning and self-referential coroutines

### 7.1 Why pinning is required

[PROPOSED] A frame can contain a borrow of one of its own slots when a borrow
of a local is live across an `await`. Moving the frame after that borrow exists
would invalidate it (`ownership.md`: a borrow may not outlive its referent, and
a moved referent invalidates the address). Therefore the frame must not move
after the first resume.

### 7.2 Rules

[PROPOSED]

- P1. A coroutine value is movable until its first poll. It MUST be moved to
  its final location before the first poll.
- P2. After the first poll, moving a coroutine value is an error (proposed
  E4012). The compiler enforces this; it is not a runtime check.
- P3. There is no way to unpin a coroutine, even in a state that currently
  holds no self-borrow. The state is dynamic; the conservative rule is per
  value.
- P4. Child futures stored in a frame are pinned in place because the parent
  frame is pinned.

### 7.3 Construction order

[PROPOSED] The compiler orders operations as: allocate or reserve the frame,
store the parameters, move the coroutine value into its pinned location, then
poll. Internal borrows are created only by the body, which runs after pinning,
so an internal borrow always stores the final address. No relocation or fixup
of internal borrows is needed.

### 7.4 Spelling

[PROPOSED] Pinning is a standard-library type plus one compiler rule.

```
record Pinned<T> {
    storage: Pointer<T>;
}

// Signatures (bodies are standard-library implementation):
expose routine pin<T>(value: T) -> Pinned<T>;      // allocates, moves value in
expose routine borrow<T>(mutate self) -> mutate T; // exclusive access, no move
```

- `Pinned<T>` owns a heap allocation containing `T`. There is no operation
  that moves `T` out. Dropping the `Pinned` drops `T` in place and frees the
  allocation.
- The compiler rule: a value of a coroutine type can be mutably borrowed for
  `poll` only through a `Pinned` handle. `poll(mutate self, ...)` on an
  unpinned local is rejected (E4012).
- `Pinned<T>` conforms to `Sendable` when `T` does (manual conformance; marker
  derivation is `concurrency.md` C6).
- [OPEN A2] Whether pinning is a language type, a library convention with a
  compiler attribute, or a built-in type. The proposal above is the library
  type plus one rule. The name `Pinned` is a proposal; it is an English word
  with the same meaning in any source, not a borrowing of another language's
  spelling.

## 8. Coroutine layout (ABI)

[DECIDED, fact] `abi.md` version 0.1 has no coroutine layout section. The
following is a proposal for a future ABI revision; it is not in `abi.md`.

### 8.1 Frame

[PROPOSED] The frame is a compiler-generated nominal variant type laid out by
the existing variant rules (`abi.md`):

- a 4-byte tag at offset 0, padding to the maximum payload alignment, the
  payload union at that offset, size rounded up to the maximum alignment;
- case tags are the state numbers in state order, so the tag is the state:
  `Start` = 0, suspend point `k` = `k`;
- the payload of case `k` holds exactly the values live when suspended at `k`,
  in a deterministic order (for example first use in source), including child
  futures;
- no separate drop flag is needed: the tag identifies the active payload, so
  ordinary variant drop glue drops exactly the live values;
- the frame's alignment is the maximum of its fields' alignments (8 for a
  frame containing `Text`, `U64` or pointers).

The frame is allocated once. Nothing is allocated per suspension. `pin` and
`spawn` allocate it on the heap; `blockOn` MAY keep it on the stack when the
compiler can prove the address is stable.

### 8.2 Erased futures

[PROPOSED] A `Future` contract object is a fat pointer `{ data, table }`
(`abi.md`). Its vtable is the contract object vtable: size, alignment, release
routine, then one pointer per contract routine. `poll` is the contract routine;
the release routine is the coroutine's drop entry. No extra vtable slot is
required for drop.

### 8.3 Sizes

[PROPOSED] With `abi.md`'s primitive sizes:

| Type | Size | Align |
| --- | --- | --- |
| `Poll<T>` | variant: `4 + pad + size(T)`, rounded to align | align of payload or 4 |
| `Context` | 16 (`Waker` fat pointer) | 8 |
| `Waker` | 16 (contract object) | 8 |
| `Pinned<T>` | 8 (one pointer) | 8 |
| frame | variant of the per-state payloads | max field alignment |

### 8.4 Stability

[PROPOSED] Frame layout is an implementation detail of the generated type and
is not a stable ABI. The published standard-library types (`Poll`, `Context`,
`Waker`, `Pinned`) are ordinary SABRE types and follow the normal ABI stability
of their declarations.

## 9. Cancellation, drop, `within` and `defer`

### 9.1 Existing rules

[DECIDED, `concurrency.md` §2.7, §6.3 and `ownership.md`] Cancellation is
cooperative and structured: a canceled task is still joined; the runtime sets
a flag and never kills a thread or unwinds a task asynchronously. Each scope
has one LIFO cleanup stack. `give`, `stop`, `skip` and propagated errors run
it; abort does not.

### 9.2 Dropping a suspended coroutine

[PROPOSED]

- Dropping a coroutine that has not been polled drops its parameters and any
  initialized values, like an ordinary value.
- Dropping a suspended coroutine runs its drop entry: the frame is dropped as
  a value of the frame type, which drops the active state's payload in LIFO
  order. `defer` bodies registered so far and `within` releases active in that
  state run on the same path as ordinary scope cleanup.
- The drop entry MUST NOT suspend. There is no async drop (§9.3).
- If a `defer` body or a release traps or panics during drop, the panic rules
  apply; under process abort the remaining cleanup does not run
  (`concurrency.md` C3).
- After a coroutine returns `Ready`, the executor drops the frame; the output
  has been moved out.

### 9.3 Async drop

[OPEN A6] SABRE has no async drop. Nothing in the specification defines a
destructor that can suspend, a coroutine-aware `release`, or a drop queue. The
proposal is:

- drop is synchronous everywhere;
- `await` on a drop path is rejected (proposed E4013);
- a resource that needs asynchronous cleanup must be released explicitly by
  the program before the coroutine is dropped, for example with `within` whose
  release is synchronous, or by an explicit `await resource.close()` in normal
  code;
- the executor may provide a deferred-cleanup queue at the library level, but
  it is not a language construct.

### 9.4 Cancellation model

[PROPOSED]

- Cancellation of a suspended task is performed by dropping its future at a
  suspension point. The executor never resumes a canceled future.
- A future may cooperate by checking `Context.cancelled()` after a resume and
  returning early. Returning `Ready` after cancellation is allowed; the
  executor discards the output. [OPEN A5; depends on `concurrency.md` C4]
- A canceled `parallel` branch is joined before the scope ends
  (`concurrency.md` DECIDED). The join outcome of a canceled task is
  `concurrency.md` O4/C4 territory.
- A task that never suspends cannot be canceled by this mechanism; it runs to
  completion (`concurrency.md` §2.7).

### 9.5 `within` and `defer` interaction

[PROPOSED]

- A `within` resource acquired before an `await` is held across the
  suspension. Its release runs at scope exit on normal completion, or in the
  drop entry on cancellation. Release is an ordinary synchronous call
  (`semantics.md`), so it is legal on the drop path.
- A `defer` registered before an `await` runs after the awaited code on normal
  exit, or during drop if the coroutine is canceled.
- `await` in a `defer` body is rejected (E4013) because the defer may run
  during drop. `give`, `stop`, `skip` and `attempt` in a defer body remain
  `sir.md` O5.
- `await` in a `within` block is allowed; `await` in the acquisition
  expression is allowed in an async context; `await` inside `release` is a
  property of the release routine, which is synchronous.
- A `parallel` scope inside an async routine joins before the enclosing scope
  exits. Whether its join suspends the parent is §10.4.

## 10. Executor model

### 10.1 Division of responsibility

[PROPOSED]

| Layer | Provides |
| --- | --- |
| language | `async`/`await`/`gen`/`yield` syntax, coroutine lowering, the pin rule, context rules, diagnostics |
| standard library | `Future`, `Poll`, `Context`, `Waker`, `Stream`, `Pinned`, `blockOn`, `spawn` wrappers, timers |
| runtime | thread pool, task spawn/join/cancel primitives, I/O driver hooks, process lifecycle (`concurrency.md` §6) |

The language defines no executor. A program that polls a future without an
executor is doing it manually.

### 10.2 `main`

[DECIDED, `semantics.md`] `main` runs on the process's first thread.

[OPEN A4] Whether `main` may be `async` is not specified. [PROPOSED] For 0.1
`main` stays synchronous: `unit main` has no `async` modifier in §2.2, and async
work is entered explicitly with `blockOn`. An `async unit main` would require a
grammar change and a runtime that starts an executor; it is not proposed here.

### 10.3 `blockOn` and spawning

[PROPOSED]

```
// Signature; the body is standard-library implementation.
expose routine blockOn<F conforms Future>(future: F) -> F.Output;
```

- `blockOn` pins the future, runs an executor loop on the current thread until
  the future is `Ready`, and returns the output. Nested `blockOn` is allowed
  and blocks the thread.
- In a `parallel` branch or a task, `blockOn` occupies a worker; `await`
  frees it (`concurrency.md` §6.2). Programs SHOULD prefer `await` inside
  async code.
- Spawning is the task interface of `concurrency.md` §6.1: `task_spawn`,
  `task_join`, `task_cancel`. This document adds only that a spawned entry may
  be a coroutine polled with a waker. The exact `spawn` signature, the handle
  type and whether the task is structured or detached are `concurrency.md`
  O4/C4-C5 and [OPEN A9]; no detached spawn is specified.
- The executor loop [PROPOSED]: a ready queue of tasks; pop one, poll it with
  a waker that re-enqueues it; on `Pending` wait until woken; when the queue is
  empty, park. There is no priority or fairness guarantee, matching
  `concurrency.md` §6.2.

### 10.4 `parallel` and async

[DECIDED, `concurrency.md`] Each `parallel` branch is a task on its own,
structured and joined.

[PROPOSED] An `await` inside a branch suspends that branch's task. If the
enclosing routine is async, the parent's join may itself suspend; if not, the
join blocks. The branch bodies are coroutines when they contain `await`. The
lowering of this interaction is `concurrency.md` O4 and [OPEN A9]. This
document does not restate the branch, capture, spawn, join or cancellation
rules; see `concurrency.md` §2, §6 and §7.

## 11. Lowering to SIR

### 11.1 Position

[DECIDED, fact] `sir.md` 0.1 has no coroutine instruction, terminator or type,
just as it has no `parallel` instruction (`sir.md` §7.9). Nothing in this
section is in `sir.md`.

[PROPOSED] The state machine is lowered to ordinary SIR plus compiler-generated
functions and a synthesized frame type. No new SIR opcode is required for the
shape; the transition encoding is open (§11.5).

### 11.2 Generated functions

[PROPOSED] For `async routine fetch`:

```
fn @sbr$pkg$mod$fetch$new(<source params>) -> Frame
fn @sbr$pkg$mod$fetch$poll(%0: mutate Frame, %1: borrow Context) -> Poll<Response>
fn @sbr$pkg$mod$fetch$drop(%0: take Frame) -> ()
```

`Frame` is the generated frame type; its nominal name is
implementation-chosen.

For `gen`, `poll` is replaced by
`fn ...$next(%0: mutate Frame) -> Maybe<T>`; for `async gen`,
`fn ...$pollNext(%0: mutate Frame, %1: borrow Context) -> Poll<Maybe<T>>`.

The frame type is a synthesized nominal variant (§8.1).

### 11.3 Resume dispatch

[PROPOSED] Illustrative, with invented symbols:

```
fn @sbr$pkg$net$fetch$poll(%0: mutate FetchState, %1: borrow Context) -> Poll<Response> {
    bb0() {
        %2 = borrow exclusive %0.deref
        match %2 {
            FetchState.Start => bb_start(),
            FetchState.Sent(%3, %4) => bb_sent(%3, %4),
        }
    }
    bb_start() {
        ; ... connect ...
        goto bb_suspend_sent(...)
    }
    bb_sent(%5: mutate Future<Response>, %6: mutate Text) {
        ; ... poll %5 with %1 ...
        goto bb_more()
    }
    bb_suspend_sent(...) {
        ; store the Sent state with its payload [OPEN A8]
        %7 = make Poll.Pending()
        return %7
    }
    bb_more() {
        ; ... on Ready: return Poll.Ready(result)
    }
}
```

- The resume argument is the poll parameter `%1` (`borrow Context`); for
  `gen` there is no context parameter.
- A suspension is a store of the state followed by `return` of the `Pending`
  value. `return` is the only terminator needed.
- Completion returns `Poll.Ready(result)` (or `Maybe.Some`/`None`).
- The entry `match` on the frame is a borrow; its payload bindings are
  reborrows (`sir.md` §6.2).

### 11.4 Drop entry

[PROPOSED]

```
fn @sbr$pkg$net$fetch$drop(%0: take FetchState) -> () {
    bb0() {
        drop %0
        return
    }
}
```

`%0` is a whole local of a variant type, so `drop` is legal under `sir.md`
§4.5, and variant drop glue drops the active case's fields (`sir.md` §7.1).
No projection drop is required if the frame is the variant of §8.1.

### 11.5 Open encoding

[OPEN A8] The exact SIR operations that transition the frame from state `k`
to state `k+1` are not expressible in SIR 0.1 as written. Moving payload values
out of a `mutate` frame and dropping individual slots is not allowed by the
whole-local rules for `move` and `drop` (`sir.md` §4.5), and `sir.md` O7 leaves
drop elaboration open. Candidate encodings:

- (a) `poll` takes the frame by value and returns it with the result. This is
  expressible today but is unsound for self-referential frames, which move on
  every suspension.
- (b) extend SIR with projection moves/drops or a coroutine operation, tied to
  `sir.md` O7 and a SIR version bump.
- (c) a record frame of `Maybe<T>` slots plus drop flags. It avoids per-state
  payload moves but still cannot move a value out of a borrow.

No choice is made. A dedicated `suspend` terminator is the alternative to
`return Pending`; it would also be a SIR grammar change and version bump.
Resolution must precede any implementation.

### 11.6 Proposed validator invariants

[PROPOSED] In addition to `sir.md` §9.2:

- **R1** Every stored state tag names a declared frame case, and every resume
  block is reachable only from the entry dispatch or from a state store that
  targets it.
- **R2** A suspension stores its state before returning, and the return value
  is the `Pending` (or yielded) value of that kind.
- **R3** No drop path contains an `await`.
- **R4** The frame is not moved after the first poll (may be checked in HIR
  rather than SIR).
- **R5** Each state's variant drop glue covers exactly the payload of that
  state (follows from the variant layout; checked as ordinary drop glue).

Region facts for loans live across a suspension extend the ownership block of
`sir.md` §6.3 [PROPOSED].

## 12. Diagnostics

The identifier scheme is `diagnostics.md`: `E<family><3 digits>`. No async
identifier is registered today, and none is implemented (there is no
compiler).

### 12.1 Existing identifiers that apply

| ID | Name | Use in this area |
| --- | --- | --- |
| E4001 | use-after-move | a future or frame value used after being moved or after completion |
| E4002 | cannot-mutably-borrow | overlapping borrows of a coroutine or its slots |
| E4003 | borrow-does-not-live-long-enough | a borrow held across suspension outliving its referent |
| E4004 | cannot-assign-to-immutable | assigning to a `value` binding across a resume |
| E3001 | type-mismatch | resume value or output type mismatch |
| E4007 | capture-not-sendable | proposed by `concurrency.md`; applies to a non-`Sendable` frame |
| E4008 | capture-not-shareable | proposed by `concurrency.md`; applies to shared borrows |

Only the E4xxx examples in `diagnostics.md` are documented uses; none is
implemented.

### 12.2 Proposed identifiers

Not registered. Numbers are placeholders, as in `concurrency.md` §8.2.
E4005 and E4006 are proposed by `patterns.md`; E4007-E4010 by
`concurrency.md`; E3011-E3012 by `concurrency.md`. They are not reused.

| Proposed ID | Name | Trigger |
| --- | --- | --- |
| E1011 | await-missing-operand | `await` without an operand |
| E3013 | await-not-future | the operand type does not conform to `Future` |
| E3014 | await-outside-async | `await` in a plain routine or plain `gen` |
| E3015 | yield-outside-generator | `yield` in a routine that is not a `gen` |
| E3016 | yield-type-mismatch | the yielded expression does not match the element type |
| E3017 | give-value-in-generator | `give value;` in a `gen` or `async gen` |
| E3018 | recursive-coroutine | the frame would contain itself (§6.6) |
| E4011 | borrow-across-suspend | a borrow live across a suspension does not outlive the coroutine |
| E4012 | move-of-active-coroutine | moving a coroutine after its first poll |
| E4013 | await-in-drop-path | `await` in a `defer` body or another drop path |
| E4014 | future-not-sendable | a future spawned across threads has a non-`Sendable` frame |
| E5012 | coroutine-state-invalid | SIR invariant R1/R2 |
| E5013 | coroutine-drop-mismatch | SIR invariant R5 |

[PROPOSED] Exact numbers and structured fields are assigned when a check is
implemented and registered in `diagnostics.md`; this document does not reserve
them.

## 13. Implementation state

### 13.1 stage0 (`bootstrap/stage0/seed.exe`)

- `async`, `await`, `gen` and `yield` are not parsed and not executed. They
  are not reserved words, so they lex as identifiers; the grammar addition
  that would make them keywords does not exist.
- `parallel`, `within`, `defer` and `unsafe` are also not parsed or executed
  (`bootstrap/stage0/README.md`, `concurrency.md` §9.1).
- stage0 is single-threaded and has no task, thread, join, cancellation or
  coroutine support (`STATUS.md`).
- `tests/spec` has cases 01-76; 76/76 pass (`STATUS.md`,
  `tests/spec/README.md`, 2026-12-20). None covers async, await, gen or yield.

### 13.2 Compiler, runtime, library and SIR

- Native compiler, type checker, ownership checker, IR, runtime and
  milestone J (concurrency): NOT STARTED (`STATUS.md`).
- `stdlib/core` has three modules (`prelude`, `array`, `math`); none defines
  `Future`, `Poll`, `Context`, `Waker`, `Stream` or `Pinned`.
- `abi.md` has no coroutine layout section; §8 here is a proposal.
- `sir.md` has no coroutine construct; §11 here is a proposal.
- `specification/README.md` does not list this document; adding it and a
  `CHANGELOG.md` entry is a separate change.

### 13.3 Split

| Item | Specified | Implemented |
| --- | --- | --- |
| async/await/gen/yield syntax | proposed only (§2) | no |
| Future/Poll/Context/Waker protocol | proposed (§4) | no |
| await/yield lowering | proposed (§5) | no |
| ownership across suspension | partly decided (general rules), async rules proposed (§6) | no |
| pinning | proposed (§7) | no |
| coroutine frame layout | proposed here, absent from `abi.md` (§8) | no |
| cancellation and drop of a coroutine | general cleanup decided; coroutine specifics proposed (§9) | no |
| async drop | not specified (§9.3) | no |
| executor and `blockOn` | not specified; proposed division (§10) | no |
| SIR coroutine lowering | proposed with an open transition encoding (§11) | no |

## 14. Open questions

- **A1. Language syntax at all.** `README.md` says the async model and
  `await`-style syntax are owned by standard library design. Whether SABRE
  gets `async`/`await` keywords or only library combinators over `Future`
  (as `parallel` already exists as a language construct) is unresolved. This
  document proposes the keyword form.
- **A2. Pinning.** Whether pinning is a language type, a library type with a
  compiler rule, or a built-in. The proposed spelling is `Pinned<T>` with a
  heap anchor and one compiler rule (§7).
- **A3. Frame layout.** Variant-per-state with exact payloads (proposed) versus
  a tag plus slots and drop flags; whether any of it is ABI-stable (§8).
- **A4. Async `main`.** Whether `unit main` may be `async`; proposed no (§10.2).
- **A5. Cancellation semantics.** Drop as cancellation (proposed) versus an
  observable cancellation result; the join outcome; whether `Context` exposes
  cancellation. Depends on `concurrency.md` C4.
- **A6. Async drop.** Whether a coroutine-aware destructor or deferred cleanup
  exists. Not specified; proposed no (§9.3).
- **A7. Borrows across suspension.** The exact region rule for borrows crossing
  suspend points, `Sendable` frame requirements, and the interaction with
  `concurrency.md` C1/C6.
- **A8. SIR encoding.** State transition operations, whether `suspend` is a
  terminator, drop-shim encoding; depends on `sir.md` O7 and would bump the SIR
  version (§11.5).
- **A9. Executor and spawn API.** The `blockOn`/`spawn` signatures, whether
  spawned tasks are structured, and how a `parallel` join suspends an async
  parent. Overlaps `concurrency.md` O4 and C4-C5.
- **A10. Generator protocol.** `yield` as a statement (proposed) versus an
  expression receiving sent values; the `Iterator`/`Stream` contracts and
  whether `repeat item in` ever accepts a stream.
- **A11. `Future` output type.** Associated type plus a projection syntax
  (proposed, mirroring `Iterator`) versus a generic `Future<T>`.
- **A12. Poll output borrows.** Whether the compiler needs an explicit rule
  forbidding an output that borrows from `self` beyond the region rule (§4.2
  rule 8).
- **A13. Waker contract details.** Thread-safety marker conformance for
  contract objects, waking after drop, and waker cost (allocation per clone).
