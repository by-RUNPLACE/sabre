# Concurrency and resource scopes

Specification version 0.1.

This document specifies SABRE's concurrency and resource-scope constructs:
`parallel` scopes, `within` resource scopes, `defer`, the shared-state rules
that apply across tasks, the runtime interface generated code requires, and the
lowering of these constructs to SIR. It extends `ownership.md` (ownership and
concurrency), `semantics.md` (statement semantics), `types.md` (marker
contracts) and `sir.md` (cleanup and lowering).

## 0. Reading this document

Every normative point carries one marker, as in `sir.md` §1.1:

- **[DECIDED]** - normative. It is stated by a normative document or follows
  directly from one. An implementation MUST follow it.
- **[PROPOSED]** - a concrete design recorded for review. It is not normative,
  may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. Items prefixed `O` are the questions of `sir.md`
  §13; items prefixed `C` are listed in §10. An implementation MUST NOT assume
  an answer.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposal, not a requirement.

## 1. Terms

| Term | Meaning |
| --- | --- |
| task | the unit of execution created for one `parallel` branch |
| thread | an OS thread; a runtime may run many tasks on one thread |
| branch | one top-level statement of a `parallel` block, or one element of the iterator form |
| scope | a block that owns cleanup entries; `parallel`, `within`, `defer` and every `{}` block introduce one |
| join | wait until a task has finished |
| cancel | request that a task stop early |
| capture | a use of an enclosing binding inside a branch, `defer` body or `within` body |
| resource | a `within` binding whose type conforms to `Releasable` |
| cleanup stack | the ordered per-scope list of drops, defer bodies and within releases (`ownership.md`) |

## 2. `parallel`

### 2.1 Form and static shape

The grammar (`grammar.ebnf`) has two forms:

```
parallel { <statement> ... }
parallel <identifier> in <expression> { <statement> ... }
```

- `parallel` is a statement. It produces no value and cannot be used where an
  expression is expected. [DECIDED]
- In the block form, each top-level statement of the block is one branch
  (`semantics.md`). A statement that contains a block (for example `repeat`,
  `select` or a nested `parallel`) is one branch that runs the whole construct.
  [DECIDED]
- Consequence: a binding declared at the top level of a `parallel` block is
  local to its branch. It is not visible to sibling branches or after the
  scope. [DECIDED]
- An empty `parallel { }` has no branches and completes immediately.
  [DECIDED, consequence]
- In the iterator form, the block is the body for one element. Whether each
  element is one branch that runs the whole body, or each top-level statement
  is a branch per element, is [OPEN C5]. [PROPOSED] one task per element, with
  the body executed sequentially inside it.
- [PROPOSED] The iterator form requires the collection to conform to
  `Iterable`, as `repeat item in` does (`semantics.md`; the `repeat` rule is
  DECIDED).
- `parallel` is a reserved word (`lexical.md`). [DECIDED]

### 2.2 Task model

- Each branch runs as its own task (`semantics.md`). [DECIDED]
- Tasks are structured children of the scope. The scope does not complete
  until every branch has finished or been canceled and joined.
  [DECIDED: `ownership.md`, "every branch finishes or is canceled before the
  scope ends"]
- Tasks are cooperative: they can be suspended and resumed only at the
  `await`-like suspension points defined by the async library. OS threads are
  preemptive and managed by the OS. The async API itself is not specified
  (`README.md` open questions, `runtime/README.md`). [DECIDED for the model;
  OPEN for the API]
- `parallel` does not promise that branches execute simultaneously, on
  distinct threads, or in any particular order. A conforming implementation
  MAY run every branch on one thread. Program correctness MUST NOT depend on
  branch overlap. [PROPOSED, from the task/thread distinction]
- There is no detached form: a branch cannot outlive its scope. [DECIDED]

### 2.3 Spawn and join

[DECIDED] The scope joins all branches before the statement completes. There
is no implicit ordering between branches while they run.

[PROPOSED] Concrete protocol:

1. Spawn branches in source order. Spawn enqueues a task; it does not run the
   body.
2. Join in source order, independent of completion order.
3. If a branch finishes with a failure (error, captured panic, or an early exit
   per §2.6), cancel every branch not yet joined, join them, then propagate the
   failure.
4. If several branches fail, the failure of the lowest branch index wins. The
   other failures are consumed by their joins and discarded.

[OPEN C4] Whether steps 3 and 4 are required, and which branch's failure wins,
is part of O4. Program behavior MUST NOT depend on the answer until it is
decided.

Join order is not observable through branch results because `parallel`
collects no results. It is observable through the timing of cleanup side
effects and through which failure is propagated. [PROPOSED]

Spawn failure (out of memory, thread limit) is a runtime error. [OPEN] Whether
it aborts or is returned as a value.

### 2.4 Captures

A branch body may refer to bindings of enclosing scopes. There is no explicit
capture syntax; captures are implicit. The access made by the branch
determines how the capture is transferred:

| Access in the branch | Capture | Requirement |
| --- | --- | --- |
| read only | shared borrow of the place | referent conforms to `Shareable` |
| assignment or `mutate` call | exclusive borrow | see [OPEN C1] below |
| move, drop, or by-value pass of a non-`Copy` value | move | type conforms to `Sendable` |
| copy of a `Copy` value | copy | [PROPOSED] type conforms to `Sendable` |

[DECIDED] `ownership.md` states:

- A value moved into a branch MUST conform to `Sendable`.
- A value shared by reference between branches MUST conform to `Shareable`.
- A record with borrowed fields cannot cross a `parallel` boundary unless the
  borrowed value has static storage duration (for example a module-level
  value).
- Raw pointers are neither `Sendable` nor `Shareable`.

[PROPOSED] Capture classification is inferred per branch from the uses in that
branch, as closure capture is. A place moved into one branch is unavailable to
the parent and to every other branch for the rest of the scope. A place
borrowed by a branch stays borrowed until the scope completes. Two branches may
share a borrow only if the referent is `Shareable`; an exclusive borrow
excludes every other capture of the place.

[OPEN C1] `mutate` capture. `ownership.md` says mutable access to shared data
happens only through synchronization types, but does not say whether one branch
may capture a `mutate` borrow directly. [PROPOSED] It may when exactly one
branch captures it, the referent conforms to `Sendable`, and the parent does
not touch the place until the scope completes. The alternative is to reject
`mutate` captures outside a synchronization guard.

[OPEN] Whether a `Copy` value copied into a branch must be `Sendable`; the
normative text names only moved values. [PROPOSED] Yes, because a copy still
transfers the value to another task.

[OPEN C6] Marker derivation for borrow types, arrays, slices, `Text`, `Bytes`,
function types and contract objects is not specified. Only these are stated:
primitives conform to both; records and variants derive both from their
fields; raw pointers conform to neither (`ownership.md`).

A `value` binding cannot be assigned, mutably borrowed or moved out
(`semantics.md`), so a branch can only read or shared-borrow it. A `change`
binding can be moved or exclusively borrowed. [DECIDED]

An `unsafe` block does not change the capture rules. [PROPOSED] See §5.5.

### 2.5 `Sendable` and `Shareable`

[DECIDED] `types.md`: `Sendable` and `Shareable` are compiler-understood
marker contracts used by the concurrency checks.

[PROPOSED] Their meanings:

- `Sendable`: a value of the type may be transferred to another task and
  dropped there.
- `Shareable`: a value of the type may be shared by reference between tasks;
  `borrow` from several tasks at once is permitted (`ownership.md`).

The contract declarations, their members (if any), and how a type conforms are
not in the specification. [OPEN C6] `ownership.md` states the derivation rules
that exist today. `InteriorMutable` is a separate proposed marker
(`const-eval.md` §9.3, C11 there); its relation to `Sendable`/`Shareable` is not
specified.

### 2.6 Errors, panics and early exits

[DECIDED] Errors are values; there are no exceptions (`semantics.md`). A panic
is a programming error and aborts; it is not an error value.

[DECIDED] `semantics.md`: an error or panic in one branch cancels the rest.

The following are not specified:

- [OPEN C3] Whether a panic aborts the process or only the task.
  `ownership.md` says "panic aborts the process"; `semantics.md` and `sir.md`
  §7.8 say "the process or the task". The conflict MUST be resolved before
  behavior is relied on.
- [OPEN C4] What `give`, `stop`, `skip` or `attempt` inside a branch means.
  Grammatically they are statements of the enclosing routine or loop, but the
  branch runs on another task. [PROPOSED] They are deferred exits: the branch
  records the exit, the scope cancels and joins the others, and the parent then
  performs the exit. [Alternative] They are rejected in branches (E4009,
  proposed).
- [OPEN O4] How a branch panic that the runtime captures propagates after
  join.

[DECIDED] A process abort does not run cleanup (`ownership.md`, `abi.md`). If a
branch panic aborts the process, no branch runs its cleanup stack.

[PROPOSED] A branch failure is transported to the parent through the join
status and re-raised only after every branch has joined. The branch's own
scope cleanup runs before its task completes.

### 2.7 Cancellation

- [DECIDED] Cancellation is part of the structured guarantee: a canceled
  branch is still joined before the scope ends (`ownership.md`).
- [PROPOSED] Cancellation is cooperative. The scope sets a cancellation flag
  on each task; the task observes it at suspension points and at scope exits.
  The runtime does not terminate a thread or asynchronously unwind a task.
- [OPEN O4] What cancellation does to a canceled branch's cleanup stack. If the
  task exits normally, its cleanup stack runs (`ownership.md` cleanup rules).
  If it is aborted, it does not. No answer is assumed.
- [PROPOSED] A branch that never suspends and never checks cancellation runs to
  completion; it cannot be preempted by cancellation.
- [OPEN C4] Whether a branch can observe cancellation. The language has no
  cancellation type.

### 2.8 Values and nesting

- `parallel` has no value. The 0.1 grammar has no result-collection form.
  [DECIDED]
- A `parallel` inside a branch is a nested scope: it spawns, joins and, on
  failure, cancels its own branches before the outer branch continues. Its
  failure is the outer branch's failure. [PROPOSED, from structured scoping]
- `parallel` inside `within`: the scope joins before the resource is released.
  [DECIDED, block ordering]
- `parallel` inside a `defer` body: [OPEN C8]. Spawned tasks would have to be
  joined before the cleanup entry completes.
- `parallel` inside a loop body: each iteration runs one scope to completion.
  [DECIDED, statement ordering]

## 3. `within`

### 3.1 Form and binding

```
within name = expression { <statement> ... }
```

- `within` is a statement; it has no value. [DECIDED, grammar]
- `name` is a plain identifier binding (`patterns.md`). It is visible only in
  the block. [DECIDED]
- The block is the resource's scope: `release` runs when the block exits.
  [DECIDED from `semantics.md`, "runs at scope exit", and the binding's scope;
  releasing at the end of the enclosing scope would outlive the binding]
- The resource type MUST conform to `Releasable`. The only specified member is
  `release(mutate self)` (`semantics.md`). [DECIDED] The rest of the contract
  is not specified. [OPEN]

[OPEN C2] Binding mode. The grammar writes neither `value` nor `change`.
Whether `name` is immutable, mutable or a distinct binding class is not
specified. [PROPOSED] It is a mutable place that cannot be moved or
reassigned, so `mutate` methods work and the cleanup release always has an
initialized resource. The alternative is an ordinary `value` binding, which
forbids `mutate` calls (`semantics.md`).

### 3.2 Acquisition

[PROPOSED] Evaluation order:

1. `expression` is evaluated in the enclosing scope, before `name` is bound.
   `name` is not visible in its own initializer.
2. The resulting value is stored in the resource local.
3. The release entry is pushed on the block's cleanup stack.
4. The block runs.

If the initializer exits the routine (`attempt` propagation, `give`), traps or
panics, the block is not entered and no release entry exists. [DECIDED for
`attempt`, `give` and trap; OPEN for panic scope, C3]

A fallible acquisition is handled before `within`, for example
`within r = attempt acquire() { ... }` in a routine returning `Result`. A
`Result` value is not `Releasable` and cannot be bound directly. [PROPOSED]

### 3.3 Release and ordering

[DECIDED] `release(mutate self)` runs at scope exit. The release entry is part
of the same LIFO cleanup stack as local drops and `defer` bodies
(`ownership.md`, `sir.md` §7.2).

The resource entry is pushed first in its block, before body locals and body
defers. Within the block:

1. locals initialized after the acquisition are dropped;
2. `defer` bodies registered after the acquisition run;
3. the resource is released;
4. entries of the enclosing scope, including an enclosing `within` or `defer`,
   continue in LIFO order.

Illustrative (the routines are not specified):

```
{
    within outer = acquire() {
        defer { log("defer"); }
        within inner = acquire() {
            value x = make();
        } // x dropped, inner released
    } // "defer" runs, outer released
}
```

[OPEN O6] Whether the resource's ordinary `drop` runs after `release`. If
`release` already frees the resource, a following drop would release it twice;
if it does not, skipping the drop leaks. The specification does not decide.

### 3.4 Early exits

[DECIDED] Normal exit, `give`, `stop`, `skip` and `attempt` propagation all run
the release entry before control leaves the block (`ownership.md`, `sir.md`
§7.5). The exit payload is threaded past the release; the release call does not
consume it.

- `give v;` inside a `within` block: release runs, then the routine returns
  `v`.
- `stop;` / `skip;`: release runs, then the loop exits or continues.
- `attempt e;` on `Err`: release runs, then the error is returned.
- A second early exit from inside `release` itself (for example a panic) is not
  part of this chain. See §3.5.

### 3.5 Failures during acquisition and release

Acquisition:

- A trap (overflow, invalid cast) terminates the statement; no cleanup runs
  (`sir.md` §3.6, §7.8). [DECIDED]
- A panic follows the panic rules; whether cleanup runs depends on C3.
- An error value is not special: the bound value must still be `Releasable`.

Release:

- If `release` traps or panics, remaining cleanup entries of outer scopes do
  not run when the process aborts (`ownership.md`, `abi.md`). [DECIDED under
  process abort; OPEN under task abort, C3]
- [OPEN O6] Whether a value returned by `release` is observed, discarded or
  propagated, and whether a failed release can be handled.
- [OPEN O6] Whether a panicking release is recoverable per resource or always
  aborts.
- [PROPOSED] `release` is called for effect; its result is discarded and the
  same resource is not cleaned again.

### 3.6 Reentrancy

- Acquiring the same resource again inside its own `within` block is
  syntactically allowed (a nested `within`). Whether that is reentrant,
  deadlocks or is undefined is the resource's contract, not a language rule.
  [PROPOSED]
- A `release` that calls back into user code which acquires the same resource
  is likewise the resource's responsibility. [PROPOSED]
- Each acquisition has exactly one compiler-generated release. [DECIDED, one
  cleanup entry per acquisition]
- [OPEN C2] An explicit `release(mutate r)` on a `within` binding is not
  prevented by the specification; it would cause a second release at scope
  exit. [PROPOSED] Reject it (E4010, proposed) or make the binding unusable
  after an explicit release.
- Recursion is ordinary: each activation has its own resource local and
  release entry. [DECIDED]

## 4. `defer`

### 4.1 Registration and LIFO

[DECIDED] `defer { body }` registers `body` on the current scope's cleanup
stack when the statement executes. It does not run at that point
(`ownership.md`, `sir.md` §7.3).

- Entries run in reverse registration order, interleaved with local drops and
  `within` releases: one LIFO stack per scope. [DECIDED]
- A `defer` that is never reached is never registered. [DECIDED]
- A `defer` inside a loop body registers once per iteration and runs at the end
  of each iteration's scope. [PROPOSED, from block scoping]
- A `defer` inside a `select` arm belongs to the arm's block. [PROPOSED, from
  block scoping]

### 4.2 Scopes

The current scope is the innermost enclosing block (`sir.md` §7.2-7.3).

- The `defer` body is itself a block and a scope. Its own locals and nested
  `defer` registrations are cleaned up when the body ends, on the same cleanup
  path (`sir.md` §7.3). [DECIDED]
- A nested `defer` inside a `defer` body belongs to the body's scope, not to
  the outer scope's stack. [PROPOSED]

### 4.3 Bodies

The grammar allows any `statement` in a `defer` block.

- A `defer` body runs on normal scope exit, `give`, `stop`, `skip` and
  propagated errors, not on abort. [DECIDED]
- [OPEN O5] `give`, `stop`, `skip` (and `attempt`) inside a `defer` body:
  whether they are legal and which exit wins.
- [OPEN C8] `parallel` inside a `defer` body: whether spawning during cleanup
  is legal and how it joins.
- [PROPOSED] `within` inside a `defer` body is allowed and releases before the
  body completes.
- [OPEN C8] Capture rules for a `defer` body. The body may read enclosing
  locals, but the specification does not say whether captures are borrows,
  what their regions are, or what happens if a captured local is moved or
  dropped before the defer runs. [PROPOSED] Captures are borrows whose regions
  extend to the defer's execution; moving out of a captured place in the body
  is an error.
- A panic in a `defer` body aborts; remaining cleanup entries do not run under
  process abort. [DECIDED under process abort]

### 4.4 Interaction with `parallel` and `within`

- A `defer` registered before a `parallel` statement runs after the parallel
  scope has joined. [DECIDED, statement order and scope]
- A `defer` registered inside a branch runs when that branch's scope exits, on
  the branch's task. [PROPOSED]
- A `defer` inside a `within` block is registered after the resource and runs
  before the release. [DECIDED, LIFO]
- A `within` inside a `defer` body is nested in it. [PROPOSED]
- A `defer` in a scope that contains a `parallel` scope does not run until the
  parallel scope has joined, because the parallel statement completes before
  the scope exits. [DECIDED]

## 5. Shared state

### 5.1 What the ownership model permits

[DECIDED] `ownership.md` and `types.md`:

- Every value has one owner. A move into a branch transfers ownership to that
  task.
- `borrow T` is shared read-only access; `mutate T` is exclusive access. At
  most one exclusive borrow exists, and it excludes shared borrows.
- `Sendable` gates transfer to another task; `Shareable` gates sharing by
  reference.
- Primitives conform to both; records and variants derive both from their
  fields; raw pointers conform to neither.
- Shared mutable state is reached through synchronization types: `Mutex<T>`,
  `ReadWriteLock<T>`, atomics, `Shared<T>`, `Exclusive<T>`.
- `borrow Mutex<T>` is a shared borrow; the interior guard hands out
  `mutate T`.
- `Shared<T>` is atomically reference-counted; access is `borrow`, and
  mutation requires interior mutability. `Exclusive<T>` is a unique owner
  that can move across threads.

### 5.2 Data races

[DECIDED] "A data race is a programming error; the type system prevents it for
safe code" (`ownership.md`). Safe code cannot both alias a place mutably and
share it across tasks without a synchronization type, because `mutate` is
exclusive and sharing requires `Shareable`.

[PROPOSED] A data race is two tasks accessing the same memory location
concurrently, at least one access a write, with no synchronization ordering
between them. The specification has no formal memory model; the definition and
the happens-before rules are [OPEN C7].

The guarantee is conditional:

- it relies on `Sendable`/`Shareable` being sound for every type that
  conforms; the conformance mechanism is [OPEN C6];
- it does not hold inside `unsafe`, where the programmer is responsible for
  thread safety (`ownership.md`). [DECIDED]
- it says nothing about logical races (lost updates) in code that uses locks
  incorrectly.

### 5.3 Atomics and synchronization

[DECIDED] Atomic operations accept one of `Relaxed`, `Acquire`, `Release`,
`AcquireRelease`, `Sequential`. The default is `Sequential`; weaker orderings
are opt-in (`ownership.md`).

[OPEN C7] The atomic API (types, widths, fences, compare-exchange, failure
ordering) is standard-library design and is not specified. Atomic operations
are rejected in constant contexts (`const-eval.md` §3.3, E8003). [DECIDED]

### 5.4 `mutate` across tasks

- Within one task, `mutate` follows the ordinary borrow rules. [DECIDED]
- Across a task boundary: [OPEN C1]. [PROPOSED] Exactly one branch may capture
  a `mutate` borrow, the referent must be `Sendable`, and the parent must not
  touch the place until the scope has joined.
- `mutate` through a mutex guard is the specified pattern for shared data:
  several branches may hold `borrow Mutex<T>`, but only one guard obtains
  `mutate T` at a time. [DECIDED for the borrow rule; the guard API is
  standard library]

### 5.5 `unsafe`

[DECIDED] Inside `unsafe { }` the compiler does not enforce memory rules for
raw pointer operations and foreign calls; the programmer must uphold aliasing
and thread safety (`ownership.md`).

[OPEN C6] Whether `unsafe` also suppresses the `Sendable`/`Shareable` capture
checks is not specified. [PROPOSED] It does not: the marker checks are not raw
pointer operations, and sharing a raw pointer across tasks stays rejected.

## 6. Runtime interface

Everything in this section is [PROPOSED]. There is no runtime implementation
(`STATUS.md`) and no symbol list; `abi.md` says the exact symbol list is
versioned in `runtime/README.md` when the runtime is implemented. The names
below are descriptive, not ABI names. `Task` and `TaskOutcome` are
runtime-internal types, not SABRE language types.

### 6.1 Required operations

| Capability | Proposed operation | Requirements |
| --- | --- | --- |
| spawn | `task_spawn(entry, environment) -> Task` | allocate a task and enqueue it; `entry` takes the environment pointer |
| join | `task_join(Task) -> TaskOutcome` | block until the task is finished; consume the handle |
| cancel | `task_cancel(Task) -> Unit` | request cancellation; idempotent |
| observe cancellation | `task_cancelled() -> Bool` | checked at suspension points by the async library |
| yield / suspend | owned by the async library | not specified here |
| panic | `panic(payload) -> Never` | abort per C3 |
| environment allocation | the ordinary allocator | one record per branch |
| synchronization | `mutex_lock`/`mutex_unlock`, `rwlock_*`, atomic operations | standard-library types in SABRE over runtime primitives |

`TaskOutcome` encodes at least: completed normally, exited early (with the
payload the parent needs), or panicked. The exact encoding is [OPEN O4].

### 6.2 Thread pool

[PROPOSED]

- A fixed pool of OS worker threads. The default count is the number of usable
  hardware threads; the runtime may configure it.
- Tasks are queued. A branch may run on any worker or on the thread that
  spawned it. There is no affinity, no ordering guarantee, and no guarantee
  that two branches run at the same time.
- A task that suspends at an await point frees its worker; a task that blocks
  in a non-cancellable operation occupies one.
- Targets without threads (future freestanding/WASM) use one worker. Tasks run
  sequentially and `parallel` still joins.
- The pool provides no priority, fairness or bounded-queue guarantee.
  [OPEN C5] Whether the task count for `parallel item in` is bounded is not
  specified.

### 6.3 Cancellation and panic

[PROPOSED]

- `task_cancel` sets a flag. The runtime never kills a thread and never
  asynchronously unwinds a task. A task observes the flag at suspension points
  and at scope exits.
- `task_join` on a canceled task waits for it to finish.
- A scope that is itself canceled cancels its branches, joins them, then
  exits.
- Panic handling depends on C3: process abort by default (`ExitProcess(101)`
  / `exit_group(101)` per `runtime/README.md`), or task-local capture followed
  by join and re-raise.

### 6.4 Runtime obligations

[PROPOSED]

- No task outlives its `parallel` scope; generated code is offered no detached
  spawn.
- No panic is silently discarded (`runtime/README.md`).
- Allocation failure is reported, not ignored.
- Environment records are released exactly once, after join.

## 7. Lowering to SIR

Everything in this section is [PROPOSED] unless marked otherwise. It follows
`sir.md` §7 (cleanup), §7.9 (`parallel`) and §11.1 (THIR to SIR).

### 7.1 Common rules

[DECIDED] `sir.md` §7.5 and §7.8:

- There are no unwind edges. `give`, `stop`, `skip` and `attempt` propagation
  branch to explicit cleanup blocks; the payload is threaded as block
  arguments; cleanup chains satisfy L2.
- Abort, trap and panic are not CFG successors. A panicking call returns
  `Never` and is followed by `unreachable`.
- The backend may assume that `defer`, `within` and `parallel` are lowered and
  that every drop is explicit (`sir.md` §11.3).

[PROPOSED] Cancellation is runtime state, not a CFG edge. A branch's
cancellation check is a call returning `Bool` followed by an ordinary branch.

### 7.2 `parallel`

1. Classify captures (§2.4) in HIR and check the marker requirements. Build
   one environment type per branch. Fields are the captured places in a
   deterministic order (for example, first use in source).
2. Lift each branch into a task function
   `@<parent>$parallel$<n>$branch$<k>` taking a pointer to its environment. The
   function's scope cleanup covers the branch's locals, defers and within
   releases.
3. Emit spawn calls in branch order and store the handles in locals.
4. Emit join calls in branch order. Each join returns a status. On failure,
   branch to a cancel block that cancels every unjoined handle, joins them,
   then propagates.
5. Put the cancel-and-join sequence on the scope's cleanup chain so an early
   exit of the parent still joins. The cleanup protocol of `sir.md` §7.5
   carries the exit payload.
6. After join, drop or end the environment records: moved fields were consumed
   by the branches, borrowed fields end.

Illustrative shape (symbols are invented; this is not current SIR):

```
%h0 = call @task_spawn(@branch0, %env0)
%h1 = call @task_spawn(@branch1, %env1)
%s0 = call @task_join(%h0)
%s1 = call @task_join(%h1)
```

[OPEN O4] The task function signature, status encoding, spawn/join/cancel
symbols and environment representation. Closure representation is also open in
`sir.md` O3.

[OPEN C5] Iterator form: the number of tasks is not known statically. Two
proposed lowerings, with no choice made:

- a loop that spawns one task per element, stores handles in a growable task
  list, then joins them;
- a bounded task group that keeps at most N tasks running.

### 7.3 `within`

[DECIDED structure] `sir.md` §7.4 gives four steps. [PROPOSED] Elaboration:

```
%r = call @acquire()            ; initializer, in the enclosing scope
store %r, %res                  ; %res: resource local
; push cleanup entry, emit body
```

The cleanup block:

```
bb_release(%payload...):
    %b = borrow exclusive %res
    %u = call @Releasable.release(%b)
    ; [OPEN O6] drop %res or not
    goto bb_next(%payload...)
```

- Every exit of the body branches to `bb_release` with the exit payload as
  block arguments (`sir.md` §7.5).
- The release entry is on the `within` block's cleanup chain, after the body's
  own drops and defer bodies.
- Acquisition cannot fail in the CFG: if the initializer traps or panics the
  block is not reached and no cleanup entry exists. An `attempt` initializer
  exits before the block.
- If `release` is `Never`-returning on some path, that path ends in
  `unreachable` and does not reach outer cleanup entries.
- [OPEN O6] Whether `%res` is dropped after release and how a release failure
  is represented.

### 7.4 `defer`

[DECIDED structure] `sir.md` §7.3. [PROPOSED] Details:

- At the `defer` statement, create the body's entry block and link it into the
  scope's cleanup chain at the current position.
- If registration is conditional (the `defer` is inside a `select` arm or a
  loop), guard the link with a registration flag: a `Bool` local set when the
  `defer` executes, and a branch in the cleanup chain that enters the body or
  skips to the next entry. This is a lowering obligation analogous to drop
  flags (`sir.md` §7.6, O7).
- The body runs as a nested region: its own locals, defers and within releases
  are cleaned before the next outer entry.
- [OPEN O5] If `give`/`stop`/`skip` in the body is legal, the body needs its
  own exit edges; the cleanup chain then has more than one successor and the
  winning exit must be defined.

### 7.5 Proposed validator invariants

These are not in `sir.md` and are [PROPOSED]:

- **L4** Every task handle spawned by a `parallel` scope is joined on every
  path out of the scope.
- **L5** Every `within` acquisition has exactly one release on every cleanup
  path, before any drop of the resource local.
- **L6** A task handle does not escape its `parallel` scope.

## 8. Diagnostics

The identifier scheme is in `diagnostics.md`: `E<family><3 digits>`, with
family 3 for types and contracts, 4 for ownership, borrow and initialization,
and 5 for IR. No concurrency-specific identifier is registered today.

### 8.1 Existing identifiers that apply

| ID | Name | Use in this area |
| --- | --- | --- |
| E4001 | use-after-move | a value moved into one branch and used in another |
| E4002 | cannot-mutably-borrow | overlapping `mutate`/borrow captures |
| E4003 | borrow-does-not-live-long-enough | a captured borrow does not cover the scope |
| E4004 | cannot-assign-to-immutable | assignment to a `within` binding if immutable |
| E8003 | rejected in constant context | `parallel` or `within` in a constant expression (`const-eval.md` §3.3) |

These are example identifiers in `diagnostics.md`; only E8003 has a documented
use in this area. None is implemented: there is no compiler.

### 8.2 Proposed identifiers

Not registered. Numbers are placeholders; E4005 and E4006 are proposed by
`patterns.md` and are not reused here.

| Proposed ID | Name | Trigger |
| --- | --- | --- |
| E4007 | capture-not-sendable | a value transferred to a branch does not conform to `Sendable` |
| E4008 | capture-not-shareable | a value shared by reference between branches does not conform to `Shareable` |
| E4009 | task-exit-across-scope | `give`, `stop`, `skip` or `attempt` in a branch if such exits are rejected |
| E4010 | within-binding-modified | move, reassignment or explicit release of a `within` binding |
| E3011 | within-resource-not-releasable | resource type does not conform to `Releasable` |
| E3012 | parallel-item-not-iterable | iterator-form collection does not conform to `Iterable` |
| E5010 | task-handle-not-joined | SIR invariant L4 |
| E5011 | within-release-missing | SIR invariant L5 |

[PROPOSED] Exact numbers and structured fields are assigned when a check is
implemented and registered in `diagnostics.md`; this document does not reserve
them.

## 9. Implementation state

This section records facts. The normative rules are above.

### 9.1 stage0 (`bootstrap/stage0/seed.exe`)

- `parallel` and `within` are **not parsed and not executed**.
  `tests/spec/README.md` records them as rejected (exit 1). `defer` and
  `unsafe` are parsed and run (`bootstrap/stage0/README.md`): `defer` runs its
  blocks LIFO at scope exit, and `unsafe` is an ordinary block because no
  unsafe-only operation exists yet. The spec test manifest asserts the exit
  code, not a message.
- stage0 is single-threaded and has no task, thread, join or cancellation
  support (`STATUS.md`: the runtime is single-threaded).
- `Sendable`, `Shareable` and `Releasable` do not exist in `stdlib/core`.
- stage0 has no `Bool` type, contracts or generics; records and variants exist
  only in their basic forms (`bootstrap/stage0/README.md`, `STATUS.md`); the
  concurrency checks depend on all of them.
- Last recorded results: 475/475 stage0 tests and 129/129 spec cases
  (`tests/` suite runs, 2026-12-21).

### 9.2 Compiler, runtime and SIR

- Native compiler, type checker, ownership checker, IR, runtime and milestone J
  (concurrency): NOT STARTED (`STATUS.md`).
- SIR is specified but not implemented (`sir.md` header).
- No `parallel`, `within` or `defer` program can be compiled today.

### 9.3 Split

| Construct | Specified | Implemented |
| --- | --- | --- |
| `parallel` block | yes (`semantics.md`, `ownership.md`; details here) | no |
| `parallel item in` | grammar yes; branch granularity [OPEN C5] | no |
| `within` | yes (`semantics.md`; details here) | no |
| `defer` | yes (`semantics.md`, `sir.md` §7.3) | no |
| `Sendable`/`Shareable` checks | rule stated; derivation partial | no |
| atomics and orderings | names stated; API not specified | no |
| runtime task interface | not specified; [PROPOSED] here | no |

## 10. Open questions

### Existing

- **O4** (`sir.md`) `parallel` lowering and the runtime task interface:
  spawn/join/cancel symbols, cancellation and cleanup, branch panic
  propagation.
- **O5** (`sir.md`) control flow in `defer` bodies.
- **O6** (`sir.md`) `within` release protocol: drop after release, release
  failure, observability of the result.
- Async model and `await`-style syntax (`README.md`): owned by standard
  library design.
- `within` syntax for resources beyond the simple binding form (`README.md`).

### New in this document

- **C1** `mutate` capture across a task boundary: allowed, and under which
  marker and aliasing rules?
- **C2** `within` binding mode, mutability, move or assignment, and explicit
  `release` by user code.
- **C3** Panic scope: process abort or task abort? `ownership.md` says process;
  `semantics.md` and `sir.md` say process or task.
- **C4** Early exits from a `parallel` branch (`give`, `stop`, `skip`,
  `attempt`) and deterministic selection among failing branches.
- **C5** Iterator form: one branch per element or per statement, `Iterable`
  requirement, and task count or backpressure.
- **C6** Marker contracts: derivation for borrows, arrays, `Text`, contract
  objects; manual conformance versus compiler derivation; whether `unsafe`
  suppresses capture checks.
- **C7** Memory model: no formal model; data race definition and atomic
  ordering semantics.
- **C8** `defer` capture rules, conditional registration, and `parallel` or
  `within` inside a defer body.
