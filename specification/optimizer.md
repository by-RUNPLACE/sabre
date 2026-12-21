# Optimizing SIR

Specification version 0.1.

Implementation state: not implemented. `STATUS.md` records "IR and optimizer"
as NOT STARTED. The only SABRE implementation is the stage0 seed, a
hand-encoded x86-64 interpreter of a SABRE Core subset: it has no SIR and no
optimizer (§12.1). This document is a design contract for the native compiler;
it does not describe existing behavior.

## 1. Scope and conventions

### 1.1 Decided, proposed, open

Every normative point carries one marker, with the meaning used in
[`sir.md`](sir.md) §1.1:

- **[DECIDED]** - normative. An implementation MUST follow it. "Decided"
  means decided by this document or by an existing normative document it
  cites; it does not mean implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not normative,
  may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The P-numbers refer to §13. An implementation MUST
  NOT assume an answer.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposed design, not a normative
requirement.

### 1.2 Scope

[DECIDED] This document specifies the optimizer over SIR: the pass manager,
the dataflow framework that analyses run on, the initial pass set and the
contract of each pass, the correctness rules every pass obeys, and the testing,
performance, debugging and determinism requirements around them.

It does not specify:

- SIR itself, its invariants or its dump format ([`sir.md`](sir.md));
- instruction selection, register allocation or machine IR
  ([`codegen.md`](codegen.md));
- language constant evaluation ([`const-eval.md`](const-eval.md));
- the incremental query database ([`incremental.md`](incremental.md));
- the CLI, its flags or their spelling ([`tooling.md`](tooling.md));
- the front end that produces SIR.

[DECIDED] The optimizer is a pure function of the input SIR module and the
pipeline configuration. It reads no source file, no environment variable, no
clock and no random source, and it writes no file of its own.

### 1.3 Terms

| Term | Meaning |
| --- | --- |
| pass | one named transformation or analysis driver with a stable name |
| pass instance | one execution of a pass in the pipeline, including a repeated round |
| analysis | a dataflow computation with no effect on the module |
| transform | a pass that rewrites the module |
| pipeline | the ordered list of pass instances the driver runs |
| round | one full traversal of the repeating group of the pipeline (§5.1) |
| fixed point | a state in which a round reports no change |
| canonicalization | deterministic renumbering of values and block labels and rewriting of the ownership block (§3.7) |
| phase | one of `built`, `analyzed`, `optimized`, `lowered` ([`sir.md`](sir.md) §9.1) |
| lattice | a partially ordered set with a bottom, a top and a combine operation (§4.2) |
| transfer function | the function from a block's input state to its output state, or the reverse |
| RPO | reverse postorder of the CFG from `bb0` |
| observable behavior | §6.1 |
| trap | a `trap` terminator or a checked operation that aborts without cleanup ([`sir.md`](sir.md) §5.1) |

### 1.4 Relationship to other documents

[DECIDED] The normative facts this document builds on:

- The optimizer runs between the `analyzed` and `optimized` phases and the SIR
  is validated before and after every optimization pass ([`sir.md`](sir.md)
  §9.1, §9.3).
- From `optimized` on, every block is reachable and the ownership block is
  present ([`sir.md`](sir.md) §3.5, §9.1).
- Optimization-time constant folding is not language const-eval; it MUST
  preserve observable behavior, MUST NOT remove a trap and MUST respect the
  build profile's overflow setting ([`sir.md`](sir.md) §8.2,
  [`const-eval.md`](const-eval.md) §1.2).
- A pass that changes borrow structure MUST update the recorded facts and
  re-validate, or run after borrows are erased ([`sir.md`](sir.md) §6.4, O9).
- `assume(%c)` emits no machine instruction; its value may be used by SIR
  optimization passes only ([`codegen.md`](codegen.md) §5.14).
- Compiler output is deterministic ([`incremental.md`](incremental.md) §8.1,
  [`compiler/README.md`](../compiler/README.md)).

## 2. Position in the pipeline and phase boundaries

### 2.1 Phase window [DECIDED]

The optimizer consumes `analyzed` SIR and produces `optimized` SIR. It runs no
lowering pass. The ownership block is present at entry and at exit. The phase
label changes only at the boundary. [PROPOSED] The phase header of an
intermediate per-pass dump is `optimized`, the phase being produced; the dump
grammar has no "in progress" value ([`sir.md`](sir.md) §10.2).

The transition is:

```
analyzed SIR
  -> validate
  -> optimizer pipeline (§5.1)
  -> canonicalize
  -> validate
  -> optimized SIR
  -> lowering passes (not this document)
  -> lowered SIR
```

[DECIDED] The pipeline is rejected if its input does not validate as
`analyzed` SIR. A pass runs on the output of the previous pass, never on the
original module, and validation is performed on the exact module the next pass
will consume.

### 2.2 What the optimizer may not do [DECIDED]

An optimizer pass MUST NOT:

- change the phase, remove the ownership block, or erase borrows to addresses
  (that is a lowering decision, [`sir.md`](sir.md) O9);
- expand checked arithmetic or bounds checks into trap blocks if that
  expansion is a lowering step ([`sir.md`](sir.md) O14); such a pass belongs to
  lowering;
- evaluate a language constant expression; SIR contains none
  ([`sir.md`](sir.md) §8.2);
- read source spans, file paths, debug information or the environment to make
  a decision;
- emit object code, write a file, or print, except through the debugging
  interfaces of §9.

### 2.3 Lowering is out of scope [DECIDED]

Lowering passes (`optimized` to `lowered`) run after this pipeline and validate
at the end of each pass ([`sir.md`](sir.md) §9.1). A transformation that cannot
preserve the `optimized` invariants, for example one that changes borrow
structure without updating facts, MUST be a lowering pass, not an optimizer
pass.

## 3. Pass management

### 3.1 Pass declarations [PROPOSED]

Every pass is declared with:

| Field | Meaning |
| --- | --- |
| `name` | stable lowercase name, unique in the pipeline (`gvn`, `inline`, ...) |
| `kind` | `transform` or `analysis` |
| `scope` | `function` or `module` |
| `required` | whether the pipeline rejects its absence |
| `preserves` | the invariant set it preserves, or a phase change (§3.5) |
| `requires` | analyses it reads |
| `provides` | analyses it computes |
| `invalidates` | analyses it destroys |
| `deterministic` | always true; a pass that cannot be is rejected |

[DECIDED] A pass name, once assigned, keeps its meaning across versions.
Renaming or changing a pass's transformation changes the pipeline identity and,
if optimized SIR is cached, the cache key ([`incremental.md`](incremental.md)
§3.6; [`sir.md`](sir.md) O17).

### 3.2 Pipeline order [PROPOSED]

The pipeline is an ordered list, never a set. It is defined in one place (§5.1)
and printed by `--print-pipeline`. A pass runs only after every earlier pass
instance has completed, except that a module-scoped pass may process functions
in any order as long as its output is independent of that order (§10.1).

[DECIDED] Pass order is fixed for a given pipeline configuration. It MUST NOT
depend on the input module, on timing, on hash order or on the number of
threads.

### 3.3 Required and optional passes [DECIDED]

Required in every pipeline, including `-O0`:

- validation at entry and exit and around every pass ([`sir.md`](sir.md)
  §9.1);
- unreachable-block elimination: S5 requires reachable blocks from `optimized`
  on, and every CFG transform can create unreachable blocks;
- canonicalization (§3.7), because S4 requires a dense index space.

Every other pass, including inlining, GVN, LICM and bounds-check elimination,
is optional. Disabling an optional pass removes its instances from the
pipeline; the pass itself, when disabled, is a no-op on its input (§3.4).

### 3.4 Enabling and disabling for testing [PROPOSED]

The CLI spelling belongs to [`tooling.md`](tooling.md); the semantics are:

- `--passes=<list>` selects pass instances by name, with `-` disabling and `+`
  enabling; `--passes=all` and `--passes=none` are shortcuts.
- An unknown name, a duplicate entry or a conflict is an error (§11.3).
- A disabled transform MUST be a no-op: the module is returned byte-identical,
  including block layout, value indices and the ownership block.
- A single pass can be run alone on a golden input: `--passes=gvn` runs
  `gvn` and the required cleanup, nothing else.
- `--print-pipeline` prints the resolved list with instance numbers and the
  enabled/disabled state, one line per instance, in execution order.

[DECIDED] A disabled pass is indistinguishable from a pass that did not run.
The driver MUST NOT use a disabled pass's analyses or statistics.

### 3.5 Invariant preservation and phase changes [DECIDED]

Every pass declares exactly one of:

- `preserves`: its output satisfies the same phase invariants - S1-S5, T1-T5,
  I1-I5, O1-O5, L1 where `unsafe` is modeled ([`sir.md`](sir.md) O15), L2 and
  L3;
- `phase-change: <from> -> <to>`: it intentionally changes what invariants
  hold.

[DECIDED] The optimizer pipeline admits only `preserves` declarations. A pass
that declares a phase change is a lowering pass and the optimizer driver
rejects it (§11.3). "Fix later" is not a declaration: a pass that leaves invalid
SIR fails validation and is a compiler defect.

[DECIDED] A pass MUST NOT rely on an invariant it does not preserve. If it
deletes or creates values, it renumbers (§3.7). If it changes control flow, it
updates edge operands and ownership positions. If it changes borrows, it
updates the ownership facts or does not run here.

### 3.6 Validation, analysis invalidation and failure [DECIDED]

- The validator runs before the pipeline, after every pass instance, and after
  the pipeline. A failure is a family 5 diagnostic (E5014, §11.3) carrying the
  violated invariant id, the function symbol and the block label.
- An analysis result is valid only until a pass that invalidates it runs. A
  transform that reads a stale analysis is a compiler defect (E5016 in checked
  builds).
- The pass manager invalidates declared analyses after each transform; it
  MUST NOT guess.
- A pass that cannot complete (internal assertion, malformed input) aborts the
  compilation with an internal error and exit code 2 ([`compiler-api.md`](compiler-api.md)
  §3.1). It MUST NOT emit a partial module or object code.
- A pass MUST NOT repair invalid input silently. Invalid input is a defect of
  the previous pass or of the front end.

### 3.7 Canonicalization and renumbering [PROPOSED mechanism; DECIDED requirement]

SIR's index space is dense `%0..%N-1` (S4), with parameters first, then locals,
then block arguments and instruction results in block layout order
([`sir.md`](sir.md) §3.4). Since the validator runs after every pass, a pass
that deletes or inserts definitions MUST leave the function in that canonical
form. The driver implements this as a canonicalization step between a
transform and validation:

1. drop deleted instructions, parameters and blocks;
2. keep values in layout order and renumber them densely;
3. renumber block labels in layout order (a proposed canonical form; S2 only
   requires uniqueness);
4. rewrite every reference: operands, edge arguments, match bindings, and the
   ownership block's values, places and positions;
5. verify that the mapping is a bijection on the surviving entities.

[DECIDED] Canonicalization MUST NOT change the program: it renames indices
only. The mapping is deterministic and idempotent. Golden dumps are compared
after canonicalization. Whether it runs inside each pass or as a driver step
between a pass and validation is [OPEN] P4.

### 3.8 Fixed point and termination [PROPOSED]

The repeating group runs until a round reports no change, or until a
deterministic round bound (proposed: 8) is reached. Each transform reports
whether it changed the module. The driver MUST NOT use wall-clock time or a
memory limit to stop a round.

Termination argument: after the bounded inlining prepass, every pass in the
repeating group is non-expanding in the measure
`instructions + block parameters + blocks`, and a round that changes the module
strictly decreases it. Inlining is bounded because it never inlines a call
cycle and is limited by a deterministic size budget (§5.10).

Hitting the round bound is a missed optimization, not an invalid module. The
driver records it as a statistic; whether it is user-visible is [OPEN] P13.

### 3.9 Statistics and instrumentation [PROPOSED]

`--stats` prints, to stderr, one line per pass instance:

```
gvn: values-numbered=12 values-eliminated=5
dce: instructions-removed=7
```

Lines are sorted by pass name and then by counter name; counters are integers
only. Statistics are diagnostic output, not a stable format, and are never
part of a golden file.

## 4. Dataflow framework

### 4.1 Analysis interface [PROPOSED]

An analysis is a value:

```
Analysis {
    name: Text,
    direction: Forward | Backward,
    scope: Function,
    lattice: Lattice,
    boundary: State,          // entry (forward) or exit (backward)
    initial: State,           // for blocks other than the boundary
    transfer: Block -> State -> State,
    combine: Join | Meet,
}
```

[DECIDED] A transfer function is pure: it reads the block and the input state
and returns a state. It MUST NOT mutate the module, the analysis state of
another block, or shared counters. It MUST be total on every reachable block.

### 4.2 Lattices [DECIDED requirements; PROPOSED instances]

A lattice is a set `L` with a partial order `⊑`, a bottom `⊥`, a top `⊤`, and a
combine operation that is the least upper bound (`join`) or the greatest lower
bound (`meet`) with respect to `⊑`, as the analysis declares.

Requirements:

- `⊑` is a partial order with a decidable comparison.
- Every ascending chain is finite: the lattice has finite height, or the
  analysis only ever produces states from a finite set. This is what
  guarantees solver termination.
- `combine` is commutative, associative and idempotent on the states that
  actually occur.
- The transfer function is monotone: `x ⊑ y` implies
  `f(x) ⊑ f(y)` for every block `f`. Non-monotonicity is a compiler defect
  (E5016).
- A may-analysis (reachability, liveness, constants, ranges) uses `join` and
  iterates upward from `⊥`. A must-analysis (dominators) uses `meet` and
  iterates downward from `⊤`.
- Product lattices (a map from values to a lattice) use the pointwise order and
  the pointwise combine. Maps are dense vectors over the value index space,
  never hash maps with unspecified iteration order.
- Sets are bitsets over dense block or value indices, or sorted vectors when
  indices are not dense. See §10.2.

### 4.3 Transfer functions [DECIDED]

A block transfer is the composition of its instruction transfers in order,
followed by the terminator's edge transfer. For each statement:

- `%v = rvalue`: the rvalue's operands are read, `%v` is defined;
- `store`, `assign`, `drop`: the place and operand are read, and a place may be
  written;
- block parameters are defined at block entry;
- a terminator reads its operands and edge arguments; an edge argument is a
  use at the end of the predecessor and a definition of the target parameter.

[DECIDED] An analysis MUST model writes to places conservatively: a store to
any place that may overlap a place kills facts about it. Without an alias
analysis, a call that may write through a borrow or pointer kills every place
whose address has escaped, and an analysis that cannot prove non-aliasing
assumes aliasing.

### 4.4 Forward and backward equations [DECIDED]

For a forward analysis with combine `⊔`:

```
IN[bb0] = boundary
IN[b]   = ⊔ over predecessors p of OUT[p]        (b != bb0)
OUT[b]  = transfer(b, IN[b])
```

For a backward analysis:

```
OUT[exit] = boundary for every block with no successors
OUT[b]    = ⊔ over successors s of IN[s]
IN[b]     = transfer(b, OUT[b])
```

[DECIDED] Block parameters are part of the equations: on an edge `p -> b`,
the incoming state is `OUT[p]` with `b`'s parameters bound to the edge operands.
An analysis that ignores this is wrong for any function with non-trivial block
arguments.

[DECIDED] Blocks unreachable from `bb0` do not contribute to the state of reachable
blocks. The solver either runs after unreachable-block elimination or assigns
unreachable blocks a distinguished state and never propagates from them.

### 4.5 Fixpoint solver and worklist [PROPOSED]

```
solve(analysis, function):
    reachable = blocks reachable from bb0
    for b in reachable:
        state[b] = boundary(b) if b is the boundary block else initial
    worklist = reachable in RPO (forward) or postorder (backward)
    queued = set(worklist)
    while worklist is not empty:
        b = pop_front(worklist)
        queued.remove(b)
        in = combine over predecessors/successors of their out states
        out = transfer(b, in)
        if out changed in the iteration direction:
            state[b] = out
            for n in neighbors(b) in stable order:
                if n not in queued:
                    push_back(n); queued.add(n)
    return state
```

[DECIDED] "Changed" is directional: for an ascending analysis, the new state
must satisfy `old ⊑ new`; for a descending analysis, `new ⊑ old`. A change in
the opposite direction means the transfer function or the initial value is
non-monotone: a compiler defect (E5016 in checked builds). Equality ends
propagation.

[DECIDED] The fixpoint is unique for a monotone transfer function on a lattice
of finite height, independent of the worklist order. The implementation fixes
the order anyway (§4.6) so analysis traces and debug dumps are reproducible.

### 4.6 Worklist ordering and determinism [DECIDED]

- Initial order: RPO for forward analyses, postorder for backward analyses.
- The worklist is a FIFO queue of block indices.
- Neighbors are enqueued in stable order: successors in terminator order
  (arms in dump order), predecessors in block layout order.
- A block appears at most once in the queue.
- Combining predecessor states is done in layout order, or in an order whose
  result is provably independent of order (a commutative, associative
  combine). The implementation MUST NOT depend on hash iteration.
- The final state is a total map from dense block index to state; it is
  printed in layout order.

### 4.7 Block and instruction modeling [DECIDED]

- Uses and defs are computed from the SIR structure, not from names: an
  operand that names a local is a use of that local (an implicit read, allowed
  only for `Copy` types, [`sir.md`](sir.md) §4.3); a non-`Copy` local is read
  only by `move`.
- A terminator's edge operands are uses in the predecessor.
- `match` bindings are definitions in the terminator; their types are the
  arm's payload types ([`sir.md`](sir.md) §10.3).
- `call.virtual` reads its object operand and arguments; `call.indirect` reads
  the function value.
- An instruction that may trap is not assumed to reach its successor.

### 4.8 Initial analyses [PROPOSED]

| Analysis | Direction | Domain | Combine | Boundary | Used by |
| --- | --- | --- | --- | --- | --- |
| `reachable` | forward | set of blocks | join (union) | `{bb0}` | unreachable-block elimination |
| `dominators` | forward | set of blocks per block | meet (intersection) | entry `{bb0}`; others all blocks | GVN, jump threading, LICM |
| `constants` | forward | per value: `Undefined < Const(c) < Overdefined`, plus executable edges | join | parameters `Overdefined` | constant propagation, CFG simplification, bounds-check |
| `ranges` | forward | per integer value: interval `[lo, hi]` of its type, `⊥` empty, `⊤` full range | join (convex hull) | parameters full range | bounds-check elimination |
| `liveness` | backward | set of values | join (union) | exit `{}` | DCE, drop analysis |

Notes:

- `constants` is a sparse conditional constant propagation: a `branch` on a
  constant `Bool` makes only one successor edge executable; a `switch` marks
  the matching arm; `match` edges are all executable unless the scrutinee's
  case is known. Two different constants at a merge produce `Overdefined`.
- `ranges` must respect signedness and width. Checked operations either trap or
  produce an in-range result; wrapping operations are modeled modulo the
  width; shifts, division and casts widen conservatively. An operation whose
  range cannot be computed is `⊤`, never a guess.
- `liveness` in SSA uses
  `OUT[b] = union over successors s of ((IN[s] minus params(s)) union edge_args(b, s))`
  and `IN[b] = (OUT[b] minus defs(b)) union uses(b)`.
- `dominators` needs the reverse-subset convention stated with its lattice:
  the state of a block is the set of blocks that dominate it, `⊤` is all
  blocks, `⊥` is the empty set, and the combine is intersection. The solver
  treats it as a descending analysis.

### 4.9 Analysis results and invalidation [PROPOSED]

An analysis result is an immutable snapshot keyed by `(function symbol,
analysis name, input module fingerprint)`. The pass manager caches it only
within one pass instance group and invalidates it as declared (§3.6). A pass
that mutates a module while holding a snapshot is a defect. Analysis results
are never persisted across compiler invocations in 0.1; if optimized SIR is
cached ([`sir.md`](sir.md) O17), whether analyses are cached with it is
[OPEN] P15.

## 5. Initial pass set

### 5.1 Pipeline [PROPOSED]

Passes are listed by name. The `repeat` group runs until no change or the round
bound (§3.8).

```
-O0:  unreachable
-O1:  inline, repeat { unreachable, cfg-simplify, ssa-simplify, const-prop,
          copy-prop, gvn, jump-thread, drop-simplify, dce },
      cfg-simplify, unreachable, dce
-O2:  inline, repeat { ... }, bounds-check, licm,
      cfg-simplify, unreachable, dce
-O3:  the -O2 pipeline with a larger inlining budget
```

Every pipeline ends with canonicalization and validation (§2.1); they are
driver steps, not optimization passes. The level names and their exact pass
sets are a proposal; [`tooling.md`](tooling.md) owns how a level is selected.
Every pass is individually selectable (§3.4). The pipeline of this section is
the proposal of P1; escape analysis named in
[`architecture.md`](../docs/architecture.md) is not in the initial set (P20).

| Pass | Kind | Required | Scope | Requires | Invalidates |
| --- | --- | --- | --- | --- | --- |
| `unreachable` | transform | yes | function | reachable | all |
| `cfg-simplify` | transform | no | function | dominators | all |
| `ssa-simplify` | transform | no | function | use-def | constants, liveness, ranges |
| `const-prop` | transform | no | function | constants | all |
| `copy-prop` | transform | no | function | use-def | all |
| `gvn` | transform | no | function | dominators | all |
| `jump-thread` | transform | no | function | dominators | all |
| `drop-simplify` | transform | no | function | liveness, constants | all |
| `inline` | transform | no | module | call graph | all |
| `bounds-check` | transform | no | function | ranges, constants | all |
| `licm` | transform | no | function | dominators, liveness | all |
| `dce` | transform | no | function | liveness, use-def | all |

### 5.2 Unreachable-block elimination

Required. Compute the blocks reachable from `bb0` by following terminator
successors with a worklist seeded with `bb0`, visiting successors in
terminator order; remove every other block and every value defined only
there, then renumber (§3.7). Ownership entries for removed borrows and
regions are removed; a region whose live range mentions a removed position is
rewritten or removed, and a region with remaining entries keeps them. The pass
MUST NOT remove a reachable block, including a block that ends in `trap` or
`unreachable`, MUST NOT change an edge operand of a retained block, and MUST
NOT resurrect or redirect an edge. It is a no-op on valid `analyzed` SIR,
where S5 already forbids unreachable blocks, and is required after every CFG
transform.

### 5.3 CFG simplification

Merge a block into its sole predecessor when the predecessor's terminator is
the only edge into it and is a `goto`, substituting the target's parameters
with the edge operands; fold `branch` on a constant `Bool` to `goto`; fold a
`switch` whose arms all reach the same target with identical operands to
`goto`; and remove a forwarding block that consists of one `goto` when doing so
does not duplicate work. Candidates are processed in layout order until none
remain. The pass MUST keep edge operand counts and types matching target
parameters, MUST rewrite ownership positions after layout changes, and MUST
NOT merge across an `unsafe` marker boundary: if `unsafe` is a block attribute
([`sir.md`](sir.md) O15), an `unsafe` block is not merged into a block without
the marker, and a marker is never extended over instructions that were not in
an `unsafe` block.

### 5.4 SSA simplification

Apply local rewrites that remove block parameters and instructions without
changing values:

- a block parameter that receives the same operand on every incoming edge
  (ignoring self-edges) is replaced by that operand;
- an unused block parameter is removed with its edge operands;
- a parameter passed only to itself is removed;
- `not` of a comparison is folded to the inverse comparison;
- for non-float scalars, `eq x, x` and `le x, x` and `ge x, x` are `true`,
  and `ne x, x`, `lt x, x`, `gt x, x` are `false` (float comparisons are not
  folded because of NaN);
- `Bool` double negation is removed;
- non-trapping integer identities are applied: `add x, 0`, `mul x, 0`,
  `mul x, 1`, `sub x, x`, `div x, 1`, `rem x, 1`, `and x, 0`, `or x, 0`,
  `xor x, x`, `shl x, 0`, `shr x, 0` with its semantics.

Identities that could remove a trap are forbidden: `neg(neg x)` is not
simplified because `x = MIN` traps on the first `neg`; `0 / x` is not folded
because `x = 0` traps. Every rewrite renumbers the index space (§3.7).

### 5.5 Constant propagation and folding

Run the forward `constants` analysis of §4.8 (sparse conditional constant
propagation): the lattice is `Undefined < Const(c) < Overdefined`, block
parameters combine over executable incoming edges by the least upper bound (two
different constants become `Overdefined`), and branch conditions decide which
edges are executable. Replace a value whose final state is `Const(c)` by
the inline constant operand where the operand grammar admits a scalar
([`sir.md`](sir.md) §4.3), fold operations whose operands are all constant, and
mark the successors of a constant condition as executable or unreachable
accordingly; the rest of a block is unreachable when a preceding operation is
known to trap. Folding uses the exact SIR operation semantics:
checked operations consult the overflow profile and MUST NOT be folded to a
value when they overflow or divide by zero; a guaranteed trap MAY become
`trap <reason>` with the exact reason, after which the rest of the block is
unreachable. The pass MUST respect [`sir.md`](sir.md) §8.2: it may not remove a
trap, ignore the profile, or evaluate language constants. It MUST NOT fold a
call: SIR 0.1 has no purity marker, so every call is effectful. `assume(%c)`
contributes `%c = true` on dominated paths; `assume(false)` makes the successor
path unreachable; a fact from an assumption is never used on a path where the
assumption does not execute. Float operations are folded only to exact
IEEE-754 results with round-to-nearest-even and no reassociation; a fold whose
result is NaN is [OPEN] (P21) until [`const-eval.md`](const-eval.md) C8 is
decided, and signed zero is preserved.

### 5.6 Copy propagation

Replace uses of `%v = copy %p` with `%p` while no write that may overlap `%p`
intervenes on any path from the copy to the use, then delete the copy. A write
is `store`, `assign`, `drop`, `move`, or a call that may write an overlapping
place; without an alias analysis, every call is treated as writing every place
whose address may have escaped, and a local whose address was never taken is
only written by explicit statements naming it. For `%p` rooted at a `const`
symbol, a scalar copy is replaced by the constant. The pass MUST NOT propagate
a value whose type is not `Copy`, MUST NOT change initialization or drop state,
and MUST rewrite the ownership block if a propagated value is referenced
there. Local-to-SSA promotion (P12) is not part of the initial set, so the pass
sees only values the front end already made SSA.

### 5.7 Global value numbering

Build congruence classes for SSA values in dominator order and replace each
value by its class representative, the lowest index of the class. Values are
numbered for `const`, `fn`, `make`, pure unary and binary operations, and
`cast`; a `make` is numbered only when neither the representative nor the
duplicate is the base of a borrow or is stored into a place whose address
escapes. Block parameters are congruent when their incoming operand tuples are
congruent. A checked operation may be numbered only when the representative
dominates the duplicate, so that a completed representative guarantees the
duplicate cannot trap; two potentially trapping operations in different
branches are never merged. Loads (`copy` of a non-`const` place), `borrow`,
`move`, calls of every form, and effectful intrinsics are never numbered.
Float operations are numbered only as exact identical expressions, never
reassociated. The pass MUST NOT merge values of different types (S4) and MUST
NOT delete a borrow value referenced by the ownership block. Whether loads
enter the numbering with an alias analysis is P7.

### 5.8 Jump threading

Retarget an edge that enters a forwarding block. If block `C` has exactly one
predecessor, contains no statements, and ends in `goto E(args)`, every edge
into `C` is redirected to `E` with `C`'s parameters substituted by the incoming
operands. If `C` ends in `branch %c` or `switch %v` and the condition is a
known constant at that point, the edge is redirected to the taken successor.
The pass performs no block duplication in 0.1; the duplicating form is
[OPEN] P8. It MUST NOT bypass a block that contains a statement, a drop, a call
or a trap, MUST keep edge operands type-correct, and MUST rewrite ownership
positions after layout changes. `C` may become unreachable; the next
`unreachable` pass removes it.

### 5.9 Drop removal and simplification

Remove `drop %p` when `needs_drop(T)` is false for the type of `%p`, and
simplify drop-flag control flow: when a `Bool` flag guarding a drop is constant
on a path, replace the branch by the taken edge; when both arms of a branch
consist only of a drop of the same place and then reach the same successor,
replace the branch and both drops by one unconditional drop. The pass MUST NOT remove
a reachable drop of a type with drop glue, even when the dropped value has no
other uses, because drop glue releases storage or calls a user `release`
routine; MUST NOT reorder drops, merge two drops of the same place on one
path, or remove the only release on a path; and MUST NOT break the
exactly-once rule (I5) or the LIFO order ([`ownership.md`](ownership.md)).
Removing a guarded drop requires a proof that the guard is true on that path.
The representation of drop flags and whether `drop` remains a primitive
statement are [`sir.md`](sir.md) O7 (P3).

### 5.10 Inlining

Inline a call to a function defined in the same SIR module when the policy
admits it: the callee has a body, is not `extern`, is not in a call-graph
cycle with the caller, and its estimated cost is below the threshold, or it
has one call site, or it carries an `inline(always)` attribute; `inline(never)`
forbids it. The pass is a bounded prepass over the call graph in reverse
postorder; each call site is replaced by a clone of the callee with fresh block
labels and value indices, parameters substituted by the call operands, each
`return %v` replaced by an edge to a continuation block taking `%v`, and the
call result replaced by the continuation parameter. An argument operand that
names a `Copy` local is first materialized as an explicit `copy`, so
substituting it cannot turn a callee's drop of its parameter into a drop of the
caller's local. Cleanup chains, `trap` and `unreachable` blocks are cloned
unchanged; ownership entries of the clone get fresh region ids and remapped
positions. The pass MUST NOT inline a foreign
call, MUST NOT inline through a value unless the callee is known
(devirtualization is [OPEN] P11), MUST keep the number of dynamic executions of
the callee's side effects equal to the original (one clone per syntactic call
site does), MUST preserve `unsafe` markers, and MUST NOT change drop order. The
total inlining budget is a deterministic instruction count, never wall-clock
time (P6).

### 5.11 Bounds-check elimination (outline)

The pass proves that an array or slice index is in range so that the check can
be omitted. SIR 0.1 has no explicit bounds-check instruction: `[i]` is a place
projection and [`codegen.md`](codegen.md) §5.8 emits the check, so the pass can
act only through a representation that is [OPEN] ([`sir.md`](sir.md) O14, P5):
(a) checks are expanded into explicit trap branches in SIR before
optimization, and the pass removes a branch whose condition is provably true;
(b) the pass records per-index proof facts that the backend consumes; or
(c) the pass inserts `assume` before the index. For a fixed array `[T; N]`, an
index is provably in range when it is a constant `0 <= i < N`, when its type's
range lies inside `0..N`, or when the `ranges` analysis proves it; for a slice,
when a dominating comparison against the same, unmodified length proves it, or
the length is a known constant. A signed index needs a proof of non-negativity
as well as an upper bound. The pass MUST NOT remove a check that can fail on
any path, MUST preserve the `bounds` trap reason where a check remains, and
MUST NOT assume a length fact across a call or write that may mutate the
descriptor. The index type is [`sir.md`](sir.md) O14.

### 5.12 Loop-invariant code motion (outline)

Compute natural loops from dominators and back edges, give each loop a
preheader (splitting an edge deterministically when needed), and hoist a
loop-invariant instruction into the preheader when every operand is defined
outside the loop (or already hoisted) and the instruction is safe to move.
Safe means: no side effects (no call, `store`, `assign`, `drop`, `move`,
`borrow`, volatile or atomic access, or effectful intrinsic); it does not
trap, or it provably executes on every path from the preheader, so hoisting
cannot introduce a trap on a path that did not have one; and it does not cross
a drop, a borrow region or an `assume` boundary. `const`, `fn`, `make`, pure arithmetic and comparisons with
non-trapping operands qualify; checked `add`, `sub`, `mul`, `div`, `rem` and
`cast` qualify only under the guaranteed-execution rule. The pass MUST preserve
dominance (the preheader dominates the loop), MUST NOT hoist a `borrow` or
anything whose region facts would change ([`sir.md`](sir.md) O9), and MUST
update the ownership block for every moved value. Profitability, irreducible
loops, and whether LICM runs at `-O2` are [OPEN] P9.

### 5.13 Dead code elimination

Remove an instruction whose result has no uses and whose removal cannot change
behavior. Pure, total instructions (`const`, `fn`, `make` whose result type has
no drop glue and whose operands are all `Copy`, non-trapping arithmetic and
comparisons, `copy` from a local or `const` place) are removable. Potentially
trapping operations (`add`, `sub`, `mul`, `div`, `rem`, `neg`, trapping
`cast`) are removable only when the `constants` or `ranges` analysis proves
they cannot trap; otherwise they are kept because the trap is observable.
Calls of every form, `borrow`, `move`, `drop`, `store`, `assign`, `copy` through
a pointer or borrow that may fault, and effectful intrinsics are never removed.
`assume` is kept until the final cleanup unless its operand is constant true.
The pass iterates over the use-def graph to a fixpoint; renumbering removes the
deleted indices. The purity model is P18; until it is decided, no call is
removable.

## 6. Correctness requirements

### 6.1 Observable behavior [DECIDED]

For every execution of the input program that is defined by the language
specification, the optimized program has the same observable behavior:

- the same termination: normal return with the same value, the same trap
  reason at the same point, the same panic and abort, or the same non-termination;
- the same bytes written to every output, in the same order;
- the same filesystem and external effects, in the same order;
- the same calls to `release` and other drop glue, in the same order;
- the same volatile and atomic accesses, with the same orderings.

[DECIDED] "Optimization" means exactly this equivalence. A transformation that
is faster but changes any of these is a miscompile, not an aggressive
optimization.

### 6.2 Rules a pass MUST NOT break [DECIDED]

R1. **Traps.** A pass MUST NOT remove a reachable trap, introduce a trap on a
path that did not have one, or change its reason. Moving a trap across an
observable effect is forbidden. A checked operation that may trap is not pure.

R2. **Calls.** A pass MUST NOT remove, duplicate or reorder a call unless it is
proven pure and total. SIR 0.1 has no purity marker, so every call is
effectful. `call.foreign` is never pure.

R3. **Drops and ownership.** Every owning value is dropped or moved exactly
once on every path (I5), in LIFO order ([`ownership.md`](ownership.md)). A pass
MUST NOT add a drop, remove a reachable drop with drop glue, reorder drops, or
move a drop across an effect or a trap. A drop is removed only when
`needs_drop` is false or the block is unreachable.

R4. **Moves and initialization.** A pass MUST NOT remove or duplicate a move,
read an uninitialized place, or break the `store`/`assign`/`drop`
preconditions of [`sir.md`](sir.md) §4.6.

R5. **Borrows and regions.** A pass MUST NOT create a borrow, extend a
region, or violate O1-O5. A borrow value referenced by the ownership block is
not deleted without updating the facts. Region preservation is P2.

R6. **SSA.** Every definition still dominates every use (S3), every edge passes operands matching the target's parameters (S2), every value has one type (S4), and the index space is dense after canonicalization.

R7. **Types.** A replacement has the same type as the value it replaces. No
pass changes an instruction's result type.

R8. **Memory.** Loads and stores are not reordered across an aliasing write or
a call; a load is not eliminated or CSE'd without an alias proof. Volatile and
atomic accesses are never deleted, duplicated or reordered across one another
([`codegen.md`](codegen.md) §5.14).

R9. **Floating point.** No reassociation, no contraction, no fast-math. A fold
is exact IEEE-754 with the target rounding mode, preserving signed zero; NaN
handling is [`const-eval.md`](const-eval.md) C8.

R10. **Unsafe.** An operation that requires an `unsafe` block stays inside one.
A pass MUST NOT move it out or delete it. If `unsafe` is a block attribute, the
marker is preserved per block.

R11. **Assumptions.** `assume(%c)` is a promise, not a check. A fact derived
from it is valid only where the assumption executes and dominates the use; it
MUST NOT be hoisted to a path where it did not execute.

R12. **Undefined behavior.** A pass MUST NOT introduce undefined behavior into
a program that has none. It MAY exploit undefined behavior that is already
reachable, but the compiler MUST NOT report a defined program as undefined.

R13. **Const-eval boundary.** The pass is not an interpreter and does not
evaluate language constant expressions ([`sir.md`](sir.md) §8.2).

R14. **Determinism.** The same input and pipeline produce identical output
bytes, independent of hash seeds, addresses, time, thread count and file
system order (§10).

R15. **Phase.** No optimizer pass changes the phase, removes the ownership
block, or performs a lowering transformation (§2).

R16. **Validation.** Every pass output satisfies S1-S5, T1-T5, I1-I5, O1-O5,
L1 where modeled, L2 and L3, or the pass is rejected (§3.5).

### 6.3 Equivalence evidence [PROPOSED]

Every transform documents:

- the preconditions it checks before rewriting;
- the simulation argument: why each execution of the output corresponds to an
  execution of the input with the same observable behavior, and why it terminates;
- the invariants it preserves and the ownership facts it updates;
- at least one positive and one negative SIR test (§7.2);
- for passes that change control flow, a differential test against the
  interpreter (§7.3).

A pass whose equivalence depends on an assumption (for example "no call can
write this local") lists that assumption as a precondition that is either
checked or an [OPEN] item.

### 6.4 Traps, calls and cleanup [DECIDED]

Checked arithmetic and trapping casts abort without running cleanup
([`sir.md`](sir.md) §5.1). They are not CFG successors. A pass MUST preserve
that: it may not turn a potentially trapping operation into a branch that runs
cleanup, and it may not sink a trap past a drop or a call. If a lowering pass
later expands them into explicit trap blocks ([`sir.md`](sir.md) O14), those
blocks are ordinary CFG and the rules of this document apply to them unchanged.

### 6.5 Ownership facts and renumbering [DECIDED]

Every pass that renames values or moves blocks MUST rewrite the ownership block
consistently: values, places and `bbN@K` positions. Every pass that changes
borrow structure MUST update region facts and re-validate, or MUST NOT run in
the optimizer ([`sir.md`](sir.md) §6.4, O9; P2). A pass MUST NOT leave an
ownership entry that names a deleted value or an out-of-range position.

### 6.6 Unsafe and undefined behavior [DECIDED]

The optimizer treats `unsafe` as a permission boundary, not as a license to
change behavior: an unsafe operation is still an operation with defined
semantics when its preconditions hold. The compiler's undefined behavior is
the language's, not the optimizer's: an optimization may rely on a promise
(`assume`, non-aliasing, validity) only where the language makes that promise.
If a precondition is not guaranteed, the pass must be conservative.

## 7. Pass testing

### 7.1 Golden SIR dumps [PROPOSED]

The format is the canonical SIR dump of [`sir.md`](sir.md) §10. Golden files
live next to SIR cases:

```
tests/sir/<case>/
    input.sir               analyzed input, or input.sabre
    optimized.sir           final optimized dump
    passes/
        00-unreachable.sir
        01-cfg-simplify.sir
        ...
    pipeline.txt            optional: the pass list for this case
```

- Every file is a complete dump with the `sir 0.1` header and `phase optimized`.
- Comparison is byte-exact after converting CRLF to LF. Nothing else is
  normalized: no whitespace trimming, no index renumbering.
- Files are produced by the canonical printer and reviewed as a diff.
  Hand-editing a golden file is forbidden ([`sir.md`](sir.md) §10.6).
- A format change bumps the SIR version and updates every golden file in one
  reviewed change.
- Each pass has at least one positive case (the transformation fires) and one
  negative case (it must not fire).
- A disabled pass produces a dump byte-identical to its input (§3.4).

### 7.2 Unit and negative tests [PROPOSED]

Every pass is tested in isolation with `--passes=<name>` on small functions
covering its edge cases: empty block, one predecessor, loop, unreachable
block, trap, drop flag, aggregate constant, non-`Copy` local, borrow, unsafe
block, and a function with block parameters. A negative test asserts that the
pass leaves the input byte-identical.

### 7.3 Differential testing against an interpreter [PROPOSED]

The oracle is a SIR interpreter. There is no SIR interpreter today. The only
specified SIR execution model is the const-eval machine
([`const-eval.md`](const-eval.md) §6 and §11), which can run SIR functions in
its Miri-like profile with a host that provides I/O; until it exists, this
test is specified only.

When it exists, for a corpus of programs with no reachable undefined behavior:

- run the `analyzed` input and the `optimized` output under the same machine
  configuration (same target data, same limits, same host services);
- compare: return value, trap reason and point, panic message, exit code,
  stdout and stderr bytes, final allocation state (live allocations and their
  initialized bytes), and a drop log recorded by the host;
- compare per pass as well as at the end when a pass is suspected;
- classify a difference as a pass defect unless the interpreter or the test
  program is shown wrong; a difference is never silenced by updating the
  expected output.

The stage0 seed is not this oracle: it interprets SABRE source, not SIR, so it
cannot judge a SIR-to-SIR transformation.

Once native code generation exists, the same corpus runs native versus
interpreter ([`testing.md`](testing.md) §9.1).

### 7.4 Fuzzing [PROPOSED]

Targets: the SIR validator, each pass, and the whole pipeline.

- Generate inputs from the golden SIR corpus by grammar-aware mutation
  (constants, branch targets with matching argument types, pure instruction
  duplication, block parameter permutations), re-validate, and discard
  invalid inputs. A front-end generator can produce SIR from random SABRE
  programs once the front end exists.
- Oracles: (1) the input and every pass output validate; (2) the differential
  test of §7.3 agrees; (3) two runs produce byte-identical dumps; (4) the
  final fixed point is idempotent (§7.5).
- A crash, hang, validation failure after a pass, or non-deterministic output
  is a bug. A rejected input is a normal result.
- Corpus: `tests/fuzz/corpus/sir/`; minimized crashes under
  `tests/fuzz/crashes/` with the seed and command, as in
  [`testing.md`](testing.md) §9.1.
- The fuzzing engine, time budget and CI integration are [OPEN] ([`testing.md`](testing.md)
  T14).

### 7.5 Properties and determinism tests [PROPOSED]

- Idempotence: running the pipeline on its own output produces the same dump.
- Disabled-pass identity: each skipped pass leaves its input unchanged.
- Canonicalization: renumbering twice equals renumbering once.
- Determinism: the same input and pipeline run twice, with different
  `--jobs` values and with hash seeds perturbed in a checked build, produce
  identical bytes.
- Every pass is run on every golden input, not only on its own cases, and the
  validator must accept every result.

### 7.6 CI gates [PROPOSED]

A change to the optimizer is accepted only when: the SIR validator accepts
every pass output; all optimizer goldens match; the differential suite passes
(once the interpreter exists); the determinism tests pass; and the benchmarks
show no regression beyond the configured threshold (§8.3) or the regression is
recorded and justified. The current repository has none of these suites; the
stage0 CI runs the seed, the stage0 suite and the forbidden-language audit
([`testing.md`](testing.md) §11.1).

## 8. Performance measurement and regression policy

### 8.1 Metrics [PROPOSED]

- runtime of benchmark programs;
- compile time, per pass and total;
- optimized code size;
- peak compiler memory;
- startup time and concurrency results when their suites exist.

Every measurement records the compiler version and commit, pass list, target,
profile, command line and machine.

### 8.2 Methodology [DECIDED, repository rule]

The benchmark methodology of [`benchmarks/README.md`](../benchmarks/README.md)
applies: the same workload, optimization level and hardware for every compared
implementation; record the compiler and version, command line and machine;
record compilation time, executable size, peak memory and runtime; separate
cold and warm runs; report medians of at least 20 runs; never extrapolate. A
benchmark's checksum exit code is a correctness guard, not a performance gate
([`testing.md`](testing.md) §9.3).

[DECIDED] Measurement output is volatile: timings are never golden files and
are never hashed into a cache key or a build artifact.

### 8.3 Regression policy [PROPOSED; threshold OPEN]

- A pass is kept only if it shows a measured improvement on at least one
  benchmark and no unexplained regression on the others. A pass with no
  measured benefit is disabled by default or removed.
- A change is a regression when a benchmark's median runtime, compile time or
  code size worsens beyond the configured threshold with a repeatable
  measurement on the same machine. The threshold and its statistical rule are
  [OPEN] (overlaps [`testing.md`](testing.md) T16).
- Until a threshold is configured, results are recorded and reviewed, not
  gated.
- Regressions are never hidden by switching benchmark machines or by
  extrapolating from a subset.

### 8.4 Compile-time budget [OPEN] P14

Whether a pass may cost more compile time than it saves at `-O2`, and the
budget that would decide it, are undecided. Any budget is a deterministic
counter (instructions, blocks), never wall-clock time (§10.1).

## 9. Debugging

### 9.1 Dump filters [PROPOSED]

`tooling.md` defines `sabrec ir <file.sabre> [--json]` and
`--emit ir`. The optimizer's filters extend that surface; the spelling is
presentation, owned by `tooling.md` (P16):

| Option | Effect |
| --- | --- |
| `--print-after=<pass>` | dump after the named pass instance; repeatable |
| `--print-after=all` | dump after every pass instance |
| `--print-before=<pass>` | dump before the named pass instance; repeatable |
| `--print-function=<symbol>` | restrict dumps to one function; repeatable |
| `--print-pipeline` | list resolved pass instances with numbers and state |
| `--stats` | per-pass counters (§3.9) |

Each dump is the canonical SIR form of §7.1. With `--print-after`, a
comment line `; after pass 6 gvn (round 2)` precedes the header; comments are
whole lines ([`sir.md`](sir.md) §10.1) and this mode is for debugging, not for
golden files. Dumps go to stdout; progress and statistics go to stderr when a
machine format is selected ([`compiler-api.md`](compiler-api.md) §3.1).

### 9.2 Graphviz output [PROPOSED]

The compiler emits DOT text; it does not render images and does not depend on
Graphviz.

- `--graph=cfg` emits one `digraph` per function: one node per block in layout
  order, labeled with the block header and its instructions, one edge per
  terminator edge in arm order, labeled with the edge operands.
- `--graph=dataflow --analysis=<name>` adds each block's `IN` and `OUT` state
  to its label, in lattice order, one entry per line.
- Output is deterministic: nodes in layout order, edges in terminator order,
  sets sorted by index, no addresses, timestamps or absolute paths.
- Labels escape quotes, backslashes and newlines (`\l`), per DOT.
- The DOT format is a debugging aid, not a stable interface; it has no schema
  and no golden tests.

Example shape:

```
digraph "sbr$example$demo$f" {
    rankdir=TB;
    bb0 [label="bb0()\l  %2 = call @make_a()\l  goto bb1()\l"];
    bb1 [label="bb1()\l  return %2\l"];
    bb0 -> bb1;
}
```

### 9.3 opt-bisect [PROPOSED]

Pass instances are numbered from 0 in execution order across rounds, including
inlining. `--opt-bisect=<N>` runs instances `0..N-1`, then stops and emits the
result. `--opt-bisect=-1` runs everything (the default). `--opt-bisect-verbose`
prints `BISECT: running pass <n>: <name>` before each instance.

Use: when a miscompile appears only with optimization, binary-search `N` for
the first instance after which the behavior is wrong. The numbering is
deterministic and independent of the machine; it is printed by
`--print-pipeline` and is stable for a fixed pipeline. A bisect run MUST NOT
change the output of the passes that ran: instance `N` sees exactly the input
it would see in a full run.

### 9.4 Statistics and assertions [PROPOSED]

Checked builds assert after every pass: dense index space, valid edge
arguments, matching ownership entries, monotone analysis updates, and
idempotent canonicalization. `--stats` counters are integers, sorted. No pass
prints on its own.

## 10. Determinism

### 10.1 Requirements [DECIDED]

For the same input SIR and pipeline configuration, the optimized SIR, the
diagnostics and every artifact derived from them are byte-identical regardless
of:

- hash seeds and process identity;
- parallelism and function processing order;
- working directory and absolute paths;
- file mtimes and creation order;
- environment and locale;
- the order in which independent passes or functions happen to run.

[DECIDED] A pass decision MUST NOT depend on wall-clock time, memory pressure,
address values, thread scheduling or random numbers. If a pass gives up on a
budget, the budget is a deterministic counter.

### 10.2 Containers and iteration [DECIDED]

- Hash-map or hash-set iteration is banned wherever it can influence output, a
  dump, an analysis result, a worklist, an inlining decision or a diagnostic.
- A hash map may be used for lookup only. When iteration is needed, keys are
  collected and sorted by a stable key (index, symbol, or canonical text) first.
- Sets over dense indices are bitsets; sets over sparse keys are sorted
  vectors.
- If hashing participates in a decision, the hash function and seed are fixed
  constants, never randomized per process.
- This repeats the rule of [`incremental.md`](incremental.md) §8.3 and
  [`sir.md`](sir.md) L3.

### 10.3 Tie-breaking and numbering [PROPOSED]

- Functions are processed in module item order (or in parallel with output
  assembled in that order).
- Blocks are processed in layout order; labels are renumbered in layout order
  at canonicalization.
- Values are renumbered per [`sir.md`](sir.md) §3.4.
- New blocks get the next unused label in creation order; new values get the
  next index in layout order after renumbering.
- Worklist: RPO (forward), postorder (backward); FIFO; neighbors in terminator
  or layout order.
- GVN representatives are the lowest index; inlining decisions break ties by
  call site order; range widenings pick the conservative bound.
- A heuristic that cannot be stated without a hash order is not used.

### 10.4 Reproducibility tests [PROPOSED]

Run the pipeline twice on every golden input with different thread counts and
in a checked build with a perturbed hash seed; compare bytes. Run with a
disabled pass and compare to the documented skip. Once optimized SIR is
cached, the cold/warm cache comparison of [`incremental.md`](incremental.md)
§8.2 applies (P15).

## 11. Diagnostics

### 11.1 Scheme [DECIDED]

Identifiers follow [`diagnostics.md`](diagnostics.md): `E`/`W`/`N`, family
digit, three digits. Family 5 is IR, optimization and code generation. A
diagnostic is a structured value, never a formatted string.

### 11.2 Existing family 5 identifiers

None of these is implemented; they are named by other documents.

| ID | Name | Owner |
| --- | --- | --- |
| E5001 | `unsupported-instruction` | [`diagnostics.md`](diagnostics.md), [`codegen.md`](codegen.md) |
| E5002 | `unsupported-sir-operation` | [`codegen.md`](codegen.md) |
| E5003 | `invalid-xir` | [`codegen.md`](codegen.md) |
| E5004 | `register-allocation-failed` | [`codegen.md`](codegen.md) |
| E5005 | `frame-too-large` | [`codegen.md`](codegen.md) |
| E5006 | `abi-lowering-unsupported` | [`codegen.md`](codegen.md) |
| E5007 | `unwind-info-invalid` | [`codegen.md`](codegen.md) |
| E5008 | `inline-asm-invalid` | [`codegen.md`](codegen.md), only if [`sir.md`](sir.md) O12 is adopted |
| E5010 | `task-handle-not-joined` | [`concurrency.md`](concurrency.md) |
| E5011 | `within-release-missing` | [`concurrency.md`](concurrency.md) |
| E5012 | `coroutine-state-invalid` | [`async.md`](async.md) |
| E5013 | `coroutine-drop-mismatch` | [`async.md`](async.md) |
| W5001 | `debug-info-incomplete` | [`debug-info.md`](debug-info.md) |
| W5090 | `unused-assignment` | [`lints.md`](lints.md) |
| W5091 | `unreachable-code` | [`lints.md`](lints.md) |

E5009 is unassigned.

### 11.3 Proposed by this document

Every identifier below is [PROPOSED] and MUST be registered in the catalog
before use (P22). It continues family 5 after E5013 and W5001.

| ID | Name | Severity | Meaning |
| --- | --- | --- | --- |
| E5014 | `invalid-sir` | error | the SIR validator failed at a phase or pass boundary; `structured` carries the invariant id, function and block |
| E5015 | `optimizer-pass-invalid` | error | an unknown, duplicate or conflicting pass name, an invalid pipeline order or dependency, or a phase-change declaration inside the optimizer |
| E5016 | `optimizer-analysis-invalid` | error | a non-monotone transfer, a stale analysis result, or a non-deterministic analysis (compiler defect, checked builds) |
| W5002 | `optimizer-not-converged` | warning | the repeating group hit its round bound; the output is valid but some opportunities were missed |

Notes:

- E5014 is the pass-boundary failure required by [`sir.md`](sir.md) §9.3; it
  is not a reuse of E5003, which is XIR-specific.
- E5015 is a driver/CLI configuration error, not a property of the input
  program.
- E5016 is a compiler defect. In release builds it is an internal error with
  exit code 2; the checked build reports the identifier.
- W5002 is emitted at most once per compilation. Whether it is user-visible
  at all is [OPEN] P13.
- A pass failure that is not a diagnostic is an internal error: exit code 2,
  no object code.

### 11.4 Structured fields [PROPOSED]

E5014:

```json
{
  "invariant": "S3",
  "function": "@sbr$example$demo$f",
  "block": "bb2",
  "pass": "gvn"
}
```

E5015: `{ "pass": "gvn", "reason": "unknown-pass" }` or
`{ "pass": "inline", "reason": "phase-change-in-optimizer" }`.

E5016: `{ "pass": "gvn", "analysis": "dominators",
"reason": "non-monotone-transfer" }`.

W5002: `{ "rounds": 8 }`.

## 12. Implementation status

### 12.1 Stage0 today

Fact, exactly: stage0 is an interpreter with no SIR and no optimizer.

- The only runnable SABRE implementation is `bootstrap/stage0/seed.exe`, a
  49664-byte hand-encoded PE32+ for Windows x64 generated from `seed.hex`. It
  parses and evaluates a SABRE Core subset of source text directly.
- It has no SIR producer, no SIR consumer, no `built`/`analyzed`/`optimized`/
  `lowered` phases, no pass manager, no dataflow framework, no optimization
  pass and no `-O` flag. `STATUS.md` records "IR and optimizer" as NOT
  STARTED.
- It performs no optimization. It re-parses a loop body on every iteration
  ([`incremental.md`](incremental.md) §11.1), which is repeated work, not
  optimization.
- It has runtime checks for array bounds, integer overflow and division by
  zero. Those are correctness checks with fixed trap text, not optimizer
  output and not compiler diagnostics.
- It has no `sabrec` executable, no `sabrec ir` command, no SIR dump, no
  Graphviz output and no opt-bisect.
- It has no incremental cache and no persisted compiler state
  ([`incremental.md`](incremental.md) §11.1).

### 12.2 Native compiler

`STATUS.md` records the native compiler, type checker, ownership checker and
IR and optimizer as NOT STARTED, and the object writer/linker as IN
DEVELOPMENT (the minimal PE emitter in `linker/src/emit.sabre`). There is no SABRE
compiler written in any language, so no pass of this document has an
implementation.

### 12.3 Implemented versus specified

| Area | Implemented |
| --- | --- |
| pass manager (§3) | none |
| dataflow framework (§4) | none |
| any pass (§5) | none |
| correctness rules (§6) | no implementation to check |
| golden SIR tests (§7.1) | none |
| differential interpreter (§7.3) | none; no SIR interpreter exists |
| fuzzing (§7.4) | none |
| performance policy (§8) | none; milestone O is NOT STARTED |
| dump filters, Graphviz, opt-bisect (§9) | none |
| determinism tests (§10) | none |
| optimizer diagnostics (§11.3) | none; the catalog is not implemented |

Everything in §3-§11 is specified only. Nothing is implemented.

### 12.4 Integration

This document is not yet listed in the document table of
[`README.md`](README.md) and has no `CHANGELOG.md` entry; adding both is part of
the integration change required by the specification rules.

## 13. Open questions

- **P1. Pipeline and levels.** The final pass order, the number of repeating
  rounds, and which passes each `-O` level selects; whether a level is a
  compiler flag or a manifest profile ([`tooling.md`](tooling.md)).
- **P2. Ownership facts across passes.** Which passes update region facts,
  which run only after borrows are erased, and how region ids are renumbered
  deterministically. Overlaps [`sir.md`](sir.md) O9.
- **P3. Drop representation.** Drop flags versus per-path splitting, whether
  `drop` stays a primitive SIR statement, and which pass lowers it. Overlaps
  [`sir.md`](sir.md) O7.
- **P4. Renumbering mechanics.** Whether every deleting pass renumbers
  immediately or the driver canonicalizes between pass and validation, and how
  the ownership block is rewritten.
- **P5. Bounds-check representation.** Explicit trap branches in SIR, a proof
  record consumed by the backend, or `assume`; the array index type. Overlaps
  [`sir.md`](sir.md) O14.
- **P6. Inlining policy.** Cost metric and threshold, call-graph order,
  recursion limits, whether inlining runs at `-O1`, and whether cross-module
  inlining via LTO ever feeds SIR.
- **P7. GVN scope.** Whether loads are numbered with an alias analysis, which
  alias analysis, and whether block-parameter congruence is included in 0.1.
- **P8. Jump threading duplication.** Whether the duplicating form (cloning a
  block per incoming edge) is ever enabled and how code growth is bounded.
- **P9. LICM.** Profitability model, which trapping operations may be
  speculated, handling of irreducible loops, and whether new preheaders are
  created.
- **P10. Alias analysis.** Whether 0.1 has one, its lattice and interface, and
  which passes use it.
- **P11. Devirtualization.** Whether `call.virtual` can be devirtualized and
  inlining through `fn` values is allowed. Overlaps [`sir.md`](sir.md) O2.
- **P12. Local-to-SSA promotion.** [`sir.md`](sir.md) §4.1 says promotion of
  non-borrowed, non-address-taken locals is an optimization; it is not in the
  initial pass set. Whether it is required for GVN and copy propagation to be
  effective, and where it runs, is undecided.
- **P13. Convergence diagnostic.** The round bound and whether W5002 is
  user-visible.
- **P14. Compile-time budget.** Whether a pass may cost more compile time than
  it saves at `-O2`, and the deterministic budget that would decide it.
- **P15. Optimized SIR as a cache artifact.** Whether the `optimized` phase is
  the incremental cache value and whether analysis results are cached with it.
  Overlaps [`sir.md`](sir.md) O17 and [`incremental.md`](incremental.md) I5.
- **P16. CLI and dump surface.** The spellings of `--passes`, `--print-after`,
  `--graph` and `--opt-bisect`, and whether the JSON dump schema
  ([`sir.md`](sir.md) O10) covers per-pass dumps.
- **P17. Unsafe markers.** Whether `unsafe` is a SIR block attribute in 0.1 and
  how merging across a marker is handled. Overlaps [`sir.md`](sir.md) O15.
- **P18. Purity model.** Whether SIR ever gains purity or effect markers for
  calls and intrinsics, which would let DCE, GVN and LICM do more than the
  conservative rules of §5.
- **P19. Granularity and parallelism.** Whether passes run per function or per
  module, and whether functions are optimized in parallel with output
  reassembled in module order.
- **P20. Escape analysis.** [`architecture.md`](../docs/architecture.md) names
  escape analysis; it is not specified here. Whether it is an optimizer pass,
  a lowering analysis, or out of 0.1 is open.
- **P21. Float folding.** Whether folding a float operation that produces NaN
  is allowed and how NaN payloads and cross-host determinism are handled.
  Overlaps [`const-eval.md`](const-eval.md) C8.
- **P22. Diagnostic registration.** The final ids, names and catalog entries of
  E5014-E5016 and W5002, and whether W5002 is a warning at all.
