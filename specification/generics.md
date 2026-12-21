# Generics and contracts

Specification version 0.1.

Implementation state: not implemented. `STATUS.md` records the type checker as
NOT STARTED and the stage0 seed has no generic or contract construct; it rejects
the syntax (§12). This document is a design contract for the compiler. It
describes the language, not existing behavior.

This document owns the meaning of generic parameter lists, generic arguments,
contract declarations and implementations, `extend` blocks, monomorphization,
dynamic dispatch through contract objects, and the symbol and metadata
requirements that follow. It does not restate the type system
([`types.md`](types.md)), ownership ([`ownership.md`](ownership.md)), the IR
([`sir.md`](sir.md)) or the compile-time evaluator
([`const-eval.md`](const-eval.md)). Where one of those documents already decides
a rule, the marker cites it.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.

## 1. Scope

### 1.1 Decided, proposed, open

Every normative point carries one marker, with the meaning used in `sir.md`
§1.1 and `const-eval.md` §1.1:

- **[DECIDED]** - normative. An implementation MUST follow it. It means decided
  by this document, not implemented.
- **[PROPOSED]** - a concrete design recorded for review. It is not normative,
  may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The G-numbers refer to §13. An implementation MUST
  NOT assume an answer, in the same sense as the open questions in
  [`README.md`](README.md).

Inside a [PROPOSED] item, `MUST` describes the proposed design, not a
requirement of the language today.

### 1.2 What this document does not cover

- The type system, inference rules and conversions: `types.md`.
- Region inference and borrow checking of generic values: `ownership.md`.
- The exact lowering of monomorphized code: `sir.md`; this document fixes what
  is instantiated and the symbol requirements, not the instruction sequence.
- The final metadata container format: `modules.md` §7 and §11 record it as
  proposed; this document records what generic metadata must contain.
- A complete trait system. §5-§6 are an outline; associated type
  normalization, coherence algorithms and specialization may need their own
  document.

### 1.3 Terms

| Term | Meaning |
| --- | --- |
| generic declaration | A declaration with a `generic_params` list: `routine`, contract `routine` item, `record`, `variant`, `contract`, `alias`. |
| generic parameter | A type variable declared by `generic_params`. |
| type argument | A `type` supplied for a parameter at a use site, in `generic_args`. |
| instantiation | One generic declaration applied to one argument list. |
| contract | A named set of required routines, default routines and associated types. |
| conformance / implementation | The fact that a type satisfies a contract, declared by `extend Type conforms Contract`. |
| associated type | A type-level member declared by `alias` in a contract and defined by `alias` in an implementation. |
| extend block | `extend Type { ... }` (inherent) or `extend Type conforms Contract { ... }` (implementation). |
| contract object | A value whose static type is a contract type, represented as a fat pointer (`abi.md`). |
| monomorphization | Generating one concrete instantiation per distinct type argument list. |

## 2. Grammar positions in 0.1

[DECIDED] `grammar.ebnf` is normative. The productions that mention generics:

```
alias_decl      = "alias", identifier, [ generic_params ], "=", type, ";" ;
routine_decl    = "routine", identifier, [ generic_params ], "(", [ parameters ], ")",
                  [ "->", type ], block ;
generic_params  = "<", generic_param, { ",", generic_param }, ">" ;
generic_param   = identifier, [ "conforms", contract_list ] ;
contract_list   = type_path, { "+", type_path } ;
record_decl     = "record", identifier, [ generic_params ], "{", { field_decl }, "}" ;
variant_decl    = "variant", identifier, [ generic_params ], "{", ... } ;
contract_decl   = "contract", identifier, [ generic_params ], "{", { contract_item }, "}" ;
contract_item   = routine_item | alias_sig ;
routine_item    = "routine", identifier, [ generic_params ], "(", [ parameters ], ")",
                  [ "->", type ], ( ";" | block ) ;
alias_sig       = "alias", identifier, [ "=", type ], ";" ;
extend_decl     = "extend", type, [ "conforms", contract_list ],
                  "{", { extend_item }, "}" ;
extend_item     = routine_decl | binding_decl | alias_decl ;
type_path       = identifier, { ".", identifier }, [ generic_args ] ;
generic_args    = "<", type, { ",", type }, ">" ;
```

Consequences that this document relies on:

- [DECIDED] One parameter kind exists: a type parameter with an optional
  contract constraint. There is no lifetime parameter syntax and no value
  (const) parameter syntax.
- [DECIDED] `generic_args` contains types only. There is no associated-type
  binding syntax (`Item = T`), no named type argument and no value argument.
- [DECIDED] `generic_args` appears only at the end of a `type_path`, after every
  dotted segment.
- [DECIDED] Generic parameters are not allowed on `unit_decl`, `foreign_item`,
  `extend_decl`, `binding_decl`, `alias_sig`, `check_decl` or a `meta` block.
- [DECIDED] Generic arguments are not allowed anywhere in an expression except
  through a `type_path` that the expression grammar already contains
  (`type_path { ... }` and `type_path . identifier (...)` in `primary`).

## 3. Generic parameters

### 3.1 Kinds and ordering

- [DECIDED] In 0.1 a generic parameter is a type parameter. Regions are
  inferred and never written (`ownership.md`, Regions), and `const-eval.md`
  §2.2 records that 0.1 has no const generic parameters.
- [DECIDED] A parameter list is never empty and has no trailing comma. `< >` and
  `<T,>` are syntax errors (E1001).
- [DECIDED] Parameters are written in declaration order, and use-site arguments
  are matched to them positionally in that order (§4.2).
- [PROPOSED] If lifetime or value parameters are ever added, one list holds
  every kind, ordered lifetimes first, then type and const parameters in
  declaration order; a use-site argument list follows the same order, and a
  lifetime argument may be elided. This is not 0.1 syntax; it requires a
  grammar change and depends on the region question in `README.md` and on
  `const-eval.md` C2.

### 3.2 Where parameters may appear

[DECIDED] By the grammar of §2: `routine_decl`, contract `routine_item`,
`record_decl`, `variant_decl`, `contract_decl` and `alias_decl`, including an
`alias_decl` inside an `extend` block and a `routine_decl` inside an `extend`
block. A `meta routine` is a `routine_decl` and may be generic.

[DECIDED] Not on: `unit_decl` (so the entry `unit main` is never generic),
`foreign_item` (no generic foreign functions), `extend_decl` itself (no
blanket implementations, §6.4), `binding_decl`, `alias_sig` (no generic
associated types), `check_decl`, or a `meta { ... }` block.

### 3.3 Scope and naming

- [DECIDED] A generic parameter is a type name in the type namespace
  (`modules.md` §5.1). It is visible only inside its declaration: the
  declaration's parameter types, return type, field types, contract items,
  aliased type or body, as appropriate.
- [DECIDED] It shadows module and prelude type names inside that declaration
  (`modules.md` §4.3), and type lookup consults generic parameters before
  module and prelude types (`modules.md` §4.1).
- [DECIDED] Two parameters with one spelling in one list are E2015
  `duplicate-definition` (`modules.md` §4.4).
- [DECIDED] Naming follows `lexical.md`: PascalCase, usually one letter (`T`,
  `Key`).
- [PROPOSED] All parameters of one list are in scope in every constraint of
  that list, including their own, so `A conforms Equal<B>, B conforms Equal<A>`
  is well-formed as a parameter list. Satisfaction is still checked per
  instantiation (§4.2).
- [PROPOSED] A contract bound MUST name a contract declaration. Naming a
  record, variant, alias to a non-contract, or an unconstrained generic
  parameter is E3001 or E3013. Higher-order bounds (`T conforms U`) are not
  part of 0.1.

### 3.4 Constraints

- [DECIDED] `T conforms A + B` requires the type argument to conform to every
  listed contract (`types.md`, Contracts: a type argument must conform to every
  listed contract). The list is an intersection, not a choice.
- [DECIDED] The entries are `type_path`s, so a contract may itself receive
  arguments: `T conforms Iterator<I32> + Order`.
- [PROPOSED] The list is a set: a repeated contract adds no requirement. A
  duplicate MAY be reported as a lint (G17).
- [PROPOSED] There are no implied bounds beyond the listed contracts. `T
  conforms A` satisfies a requirement `U conforms B` only when `A` and `B` are
  the same contract with equal arguments. In particular `Order` does not imply
  `Equal` because 0.1 has no supercontracts (§5.3).
- [PROPOSED] Constraints are checked after inference, not used to search for a
  substitution (§4.3).

### 3.5 What a parameter permits

- [DECIDED] A generic parameter is opaque to pattern matching: only `_` and a
  binding pattern are allowed against it (`patterns.md`, Typing). A refutable
  pattern is E3010 (proposed there).
- [PROPOSED] In a generic body, a value of type `T` may be bound, moved,
  copied only when `T conforms Copy`, borrowed, mutated through a borrow,
  stored in an aggregate, passed, returned, dropped, and matched with `_` or a
  binding.
- [PROPOSED] Any operation that needs more structure requires a bound:
  `==`/`!=` need `T conforms Equal`, `<`/`<=`/`>`/`>=` need `T conforms Order`
  (`types.md`, Truth and equality), `repeat item in items` needs
  `T conforms Iterable` (`semantics.md`), arithmetic needs the corresponding
  operator contract (`semantics.md`, Operators), and crossing a `parallel`
  boundary needs `T conforms Sendable` or `T conforms Shareable`
  (`ownership.md`, Concurrency).
- [PROPOSED] Member access on an unconstrained `T` is E3023. Field access on a
  `T` with a bound is not allowed either: contracts expose routines and
  associated types, not fields.
- [PROPOSED] `as` on a `T` is not allowed; the conversion table is defined for
  concrete types only (`types.md`, Conversions).
- [PROPOSED] A routine parameter that appears in neither a parameter type nor
  the return type cannot be inferred at any call (§4.3) and is E3015 at the
  declaration. For a record, variant or contract an unused (phantom) parameter
  is allowed; every use site must still supply it.

## 4. Generic arguments at use sites

### 4.1 Syntax

- [DECIDED] `Name<A, B>` in any type position, as the last element of a
  `type_path` (§2): field types, parameter and return types, local annotations,
  array element types, function types, borrow types (`borrow Name<A>`),
  constraints (`T conforms Iterator<A>`), alias right-hand sides and `extend`
  targets.
- [DECIDED] In expression position the only admitted spellings are the ones
  `primary` already has: a constructor `Name<A> { field: value }` and a dotted
  member `Name<A>.member(...)`. A bare `Name<A>` is not an expression.
- [DECIDED] In patterns no generic arguments are written; the scrutinee type
  determines them (`patterns.md`, Variant patterns).
- [PROPOSED] `>>` and `>=` are single tokens under longest match
  (`lexical.md` lists both). The parser therefore splits `>>` when it closes
  two nested `generic_args` (`Pair<Pair<I32>>`) and splits `>` from `=` when a
  generic argument list is followed by `=` (for example `alias X<T>= I32;`).
  This rule is not written in `grammar.ebnf` today (G16).

### 4.2 Arity and matching

- [PROPOSED] Arguments match parameters by position. Named type arguments do
  not exist.
- [PROPOSED] The number of arguments MUST equal the number of parameters.
  A mismatch is E3011. There is no partial application: `Pair` alone is not a
  type. An empty argument list `Name<>` is a syntax error (E1001), since
  `generic_args` requires one type.
- [PROPOSED] Every argument MUST be a well-formed type (§9) and MUST satisfy the
  parameter's constraints after substitution (E3013). Constraints on earlier
  parameters are checked against the whole substitution, so
  `Pair<A, B>` with `B conforms Equal<A>` is checked with both arguments known.
- [PROPOSED] `Never` is an ordinary type argument. It is not rejected, and it
  does not make the instantiation a subtype of another instantiation (§9).
- [PROPOSED] A contract type is an ordinary type argument when the contract is
  object-safe (§8); otherwise E3019.

### 4.3 Inference

- [DECIDED] At a call site, generic arguments are inferred from argument types
  and the expected return type; when inference would be ambiguous the compiler
  reports an error instead of choosing (`types.md`, Inference).
- [PROPOSED] Inference is bidirectional first-order unification: argument
  expressions are checked against parameter types under the current
  substitution, the return type is unified with the expected type, and the
  substitution is solved. Constraints are checked after solving and do not
  drive the search.
- [PROPOSED] If any parameter of the callee remains unsubstituted, the call is
  E3014 with the message `cannot infer type` (`types.md` already uses that
  message for empty array literals and unit variants; the identifier is
  proposed here).
- [PROPOSED] An expected type may determine a parameter that no argument
  mentions, and an argument may determine a parameter that the return type
  does not. Conflicting solutions are a type mismatch (E3001), not an
  ambiguity error.
- [PROPOSED] Integer and float literals default as in `types.md` only after
  inference: an unconstrained integer literal is `I32`, a float literal `F64`.
- [PROPOSED] Inference never looks at later statements, other functions or
  contract implementations to choose a type (`types.md`, Inference).

### 4.4 Defaults

[DECIDED] There are no default generic arguments in 0.1: `generic_param` has
no `= type` form. Every parameter must be supplied or inferred.

[OPEN] G6: whether default type arguments are added, and whether a type
annotation may omit arguments and infer them from the initializer. Today a
type annotation is complete: `value p: Pair<I32, I32> = ...;`.

### 4.5 Explicit arguments and turbofish

[DECIDED] 0.1 has no syntax for explicit type arguments at an expression call site. `identity<I32>(42)` is not a well-formed expression: the expression grammar has no postfix `<...>`, and `a < b > (c)` is already a valid comparison expression, so the token sequence is parsed as comparisons. Call-site arguments are inferred (§4.3).

[OPEN] G1: whether explicit call-site arguments are added. A design must be unambiguous against comparison. The grammar already admits `Type<Args>.member(args)` as a `primary` (the arguments attach to the type path, not to the routine), which can disambiguate an associated function but not a free routine. A `::<>`-style form needs a token SABRE does not have.

### 4.6 Constructors

[PROPOSED] Record construction `Pair { first: 1, second: 2 }` and variant construction `Maybe.Some(1)` infer type arguments like a call, from field/argument expressions and the expected type. The explicit forms `Pair<I32, I32> { ... }` and `Maybe<I32>.Some(1)` are admitted by the grammar and are checked without inference. `Maybe.Some<I32>(1)` is not admitted: arguments must sit at the end of the path.

### 4.7 Records and variants

- [DECIDED] `record Name<Params> { ... }` and `variant Name<Params> { ... }` may use their parameters in field and payload types (`grammar.ebnf`).
- [PROPOSED] Each distinct argument list denotes an instance of the nominal type with its own layout: `Pair<I32, Text>` and `Pair<Text, I32>` are different types, while `Pair<I32, I32>` is one type however often it is written. Nominal identity is the declaration plus the argument list.
- [PROPOSED] Construction infers arguments (§4.6). A unit variant with no context is E3014 (`cannot infer type`, `types.md`): `Maybe.None` alone does not determine `T`.
- [PROPOSED] Patterns never write arguments (`patterns.md`); the scrutinee type substitutes them.
- [PROPOSED] Derived marker contracts and uninhabitedness are computed per instantiation: `Wrap<I32>` and `Wrap<Text>` may differ in `Copy` (§5.7), and a variant whose only case has a `Never` payload is uninhabited at that instantiation.
- [PROPOSED] Recursive instantiations are bounded by §7.4.

## 5. Contracts

### 5.1 Declaration

- [DECIDED] `contract Name<Params> { items }` declares a contract named in the type namespace (`modules.md` §5.1). Its parameters are in scope in every item.
- [DECIDED] Items are `routine_item` or `alias_sig` only. A contract has no fields, no associated constants, no nested types, no nested contracts.
- [DECIDED] `routine Name(...) -> T;` (no body) is a required routine. `routine Name(...) -> T { ... }` is a default routine. `alias Item;` is a required associated type; `alias Item = Type;` has a default.
- [DECIDED] `self` is a parameter, not a type: `parameter = [ parameter_mode ], identifier, ":", type | [ parameter_mode ], "self"` (`grammar.ebnf`). The receiver defaults to `borrow self` (`ownership.md`, Parameter modes).
- [DECIDED] A contract routine item may declare its own generic parameters (grammar). §8 limits when such a routine can be dispatched dynamically.

### 5.2 Required and default items

- [PROPOSED] An implementation MUST provide every required routine and every required associated type exactly once. A missing item is E3016.
- [PROPOSED] An implementation MAY override a default routine or a default associated type by declaring an item with the same name.
- [PROPOSED] An implementation item MUST match the contract declaration after substituting the contract's type arguments and the implementation's associated types: same parameter count, types and modes (including the receiver mode), and same return type. A mismatch is E3017.
- [PROPOSED] An item in an `extend Type conforms C` block whose name is not a member of `C` is an inherent member of `Type`, not an error. Because a type has one member namespace (`modules.md` §5.5), a name can be only one thing: if it matches a contract member with a different signature, that is E3017, not a separate inherent method.
- [PROPOSED] Default routine bodies are ordinary routine bodies: they are type-checked abstractly against the contract, may call other contract routines on `self`, and are instantiated per implementation that uses them (§7.1).

### 5.3 Supercontracts

[DECIDED] `contract_decl` has no `conforms` clause in grammar 0.1, so a contract cannot declare a supercontract. `conforms` appears only on a generic parameter (§3.4) and on `extend_decl` (§5.4).

[PROPOSED] The syntax `contract C conforms Base { ... }` would add supercontracts. It requires a grammar change and is not 0.1 SABRE. The following is illustrative only:

```
contract Iterator conforms Iterable {
    alias Item;
    routine next(mutate self) -> Maybe<Item>;
}
```

[OPEN] G4: if supercontracts are added, whether an implementation of `C` must also implement `Base`, how required and default items are inherited, how name conflicts are resolved, how the vtable is laid out, and whether upcasting a `C` object to a `Base` object is allowed.

### 5.4 Implementations

- [DECIDED] A type gains a contract implementation through
  `extend Type conforms Contract { ... }`, and a type may conform to any
  number of contracts (`types.md`, Contracts).
- [DECIDED] The implementation is written as ordinary `extend_item`s:
  `routine_decl` for methods, `alias_decl` for associated types, and
  `binding_decl` for a constant member. A contract cannot require one (§5.1), so such a member is inherent to the type.
- [PROPOSED] One `extend` block may list several contracts
  (`conforms A + B`); its items are then checked against each. A name that
  exists in both contracts needs one item whose signature satisfies both, or
  it is E3017.
- [PROPOSED] At most one implementation of one contract for one type exists in
  a program (coherence, §6.3). A second is E3018 with a note to the first.
- [PROPOSED] Orphan rule: an implementation of contract `C` for type `T` is
  allowed only if `T` or `C` is declared in the same package as the `extend`
  block. Otherwise E3024. This prevents two packages from implementing a
  foreign contract for a foreign type. Details across packages are G8.
- [PROPOSED] Type aliases are transparent (`types.md`), so `extend Alias
  conforms C` and `extend Underlying conforms C` are the same implementation;
  the second is E3018.

### 5.5 Default method conflicts

- [DECIDED] Two default routines with the same name from different contracts
  are a conflict at the use site unless the type's `extend` block overrides the
  name (`types.md`, Contracts).
- [PROPOSED] An override is an item of that name in any `extend` block for the
  type. It resolves the name for every contract that declares the same name,
  so its signature must be compatible with each (E3017 otherwise). If no
  single signature fits, the conflict cannot be resolved (G11).

### 5.6 Associated types

- [DECIDED] `alias_sig = "alias", identifier, [ "=", type ], ";"`. An associated type has no generic parameters and no constraints of its own; generic associated types are not expressible in 0.1.
- [PROPOSED] Inside the declaring contract, `Item` is in scope as a type name and denotes the associated type of the (yet unknown) implementation.
- [PROPOSED] An implementation defines an associated type with `alias Item = Type;` in its `extend` block. A default is used when the implementation omits it. A required one that is missing is E3016. Two definitions of one name are E2015.
- [PROPOSED] Outside the contract, an associated type is a member of a type and is named by a dotted type path that `modules.md` §4.2 resolves through a type's member namespace: `T.Item` for a generic parameter with a bound that declares `Item`, and `Type.Item` for a named type in scope. `module.Type.Item` is not covered by the current resolution rule, which treats every segment after a module as a module lookup (§4.2); projection from a type reachable only by a module path is G5.
- [PROPOSED] `Pair<I32>.Item` is not expressible: generic arguments must be the last element of a `type_path` (§2), so an argument list cannot be followed by a member segment. Projection from an instantiated generic type needs new syntax (G5).
- [PROPOSED] Normalization replaces `ConcreteType.Item` with the implementation's `alias` value and leaves `T.Item` opaque during abstract checking, to be reduced at instantiation. Normalization MUST terminate; a cycle is E3021.
- [PROPOSED] Because `extend` items live in the type's single member namespace (`modules.md` §5.5), one type cannot provide two associated types of the same name from different contracts; the second is E2015. Whether associated items should be scoped per contract instead is G5.

### 5.7 Marker contracts

- [DECIDED] `Copy`, `Sendable` and `Shareable` are compiler-understood marker contracts (`types.md`, `ownership.md`). `Copy` has no routines and is derived for primitives and for records/variants all of whose fields conform. Primitives are `Sendable` and `Shareable`; records and variants derive both from their fields; raw pointers are neither.
- [PROPOSED] Derivations are computed per instantiation: `Wrap<I32>` and `Wrap<Text>` may differ in `Copy` because their fields differ. A generic type does not need an `extend` for a derived marker.
- [PROPOSED] `Copy`, `Sendable` and `Shareable` cannot be implemented explicitly with `extend ... conforms`; they are derived only. `InteriorMutable` (`const-eval.md` §9.3) is a proposed marker that a user type may conform to explicitly. Whether any marker may be implemented explicitly is G9.
- [PROPOSED] In generic code, the marker bound is required at the definition, not the instantiation: copying a `T` value needs `T conforms Copy`, moving it into a `parallel` branch needs `T conforms Sendable`, sharing it by borrow needs `T conforms Shareable`.

### 5.8 The self-type gap

[OPEN] G3: the implementing type is not nameable in a contract signature. `self` is a parameter, not a type, and the grammar has no `Self` type. A contract that must relate its arguments and result to the implementing type can only use an associated type:

```
contract Add {
    alias Result;
    routine add(borrow self, other: I32) -> Result;
}
```

Three directions are possible: an implicit associated type `Self`; a contract type parameter (`contract Add<T> { routine add(borrow self, rhs: T) -> T; }`); or keeping explicit associated types. The choice affects operator contracts (`semantics.md`, Operators), object safety (§8) and the vtable layout (`abi.md`, Contract objects).

## 6. Extend blocks, method resolution and coherence

### 6.1 Forms and items

- [DECIDED] `extend Type { ... }` adds inherent members. `extend Type conforms Contract { ... }` implements one or more contracts (§5.4).
- [DECIDED] The target is a `type`, so it may be a primitive (`extend I32`), a record, a variant, a contract, an alias, or an instantiated generic type (`extend Pair<I32>`). It cannot be a bare generic parameter, because a top-level `extend` has no enclosing parameter scope.
- [DECIDED] Items are `routine_decl`, `binding_decl` or `alias_decl` (grammar).
- [DECIDED] A module-level `value` in an `extend` is a constant (`const-eval.md` §2.3); a `change` is a module-level `change` and is an error (`semantics.md`, Declarations).
- [DECIDED] `self` is the receiver: `borrow self` by default, or an explicit `mutate self`/`take self` (`ownership.md`, Parameter modes).
- [DECIDED] Extension items are members of the type (`modules.md` §5.5) and share the one member namespace with fields and variant cases (E2015).

### 6.2 Method resolution

[DECIDED] Dispatch depends on the receiver's static type: a concrete type is dispatched statically; a contract type goes through the vtable (`types.md`, Contracts).

[PROPOSED] Resolution of `receiver.name(args)`:

1. Type-check the receiver and infer its type.
2. An inherent member named `name` declared by an `extend` block for the receiver's static type wins.
3. If the receiver is a contract object, `name` is a routine of that contract and becomes `call.virtual` with the declaration-order slot (`sir.md` §5.2). A default routine has a slot too.
4. If the receiver is a generic parameter `T`, methods of `T`'s listed contracts are candidates; a single bound declaring `name` selects it, and the call resolves statically at instantiation. Two bounds declaring `name` are E3022.
5. Otherwise, for a concrete type, the contract methods available through its implementations are considered: an override declared in an `extend` block, or a default routine of an implemented contract. Exactly one candidate must remain; a tie between two defaults is E3022 unless an override exists (§5.5). Such a call is statically dispatched to the implementation.
6. Otherwise E3023.

- [PROPOSED] Inherent methods shadow contract methods of the same name; W3011 `contract-method-shadowed` MAY be reported.
- [PROPOSED] Method syntax and field access share the `.` postfix. A field and a routine cannot share a spelling on one type (E2015), so `value.name` is unambiguous once `name` is resolved. Calling a field of function type (`value.callback(args)`) depends on function values, which are open (`sir.md` O3).
- [OPEN] G10: whether a contract method requires the contract's module to be imported, or is always visible because lookup is type-based. 0.1 imports modules, not names (`modules.md` §3.4).
- [OPEN] G11: there is no qualified spelling to call a specific contract's default routine from an override (`C.method(self)`), because members are addressed through the type, not the contract.

### 6.3 Coherence

- [PROPOSED] Implementations do not overlap: for a given type and contract there is exactly one implementation in the linked program (§5.4). Because `extend` cannot introduce fresh generic parameters (§6.4), overlap occurs only through type equality (including alias expansion) or through the same concrete type.
- [PROPOSED] Default method availability does not create implementations; only an `extend ... conforms` does.
- [PROPOSED] Coherence is checked across packages using the metadata of §7.6. The orphan rule (§5.4) is what makes this check local enough.

### 6.4 Generic limits of extend

[DECIDED] `extend_decl` has no `generic_params`, so an extend block cannot bind fresh type parameters. `extend Pair<I32>` is a concrete instantiation; `extend Pair<T>` is not writable (T is unknown, E2001).

Consequences:

- Blanket implementations (`extend<T> Maybe<T> conforms Monad`) cannot be written in 0.1.
- A generic type needs one `extend` per instantiation that needs the member, or an inherent method on a non-generic type.
- Generic methods are still allowed inside a concrete extend: `extend I32 { routine map<T>(...) -> T { ... } }` is admitted by the grammar.

[OPEN] G2: whether `extend<T> Type<T> { ... }` is added. It needs a grammar change and a rule for how fresh parameters interact with coherence.

## 7. Monomorphization

### 7.1 What is instantiated

- [DECIDED] Generic declarations are checked once, abstractly, against their constraints. Each use is monomorphized: a separate native instantiation is generated for each distinct set of type arguments (`types.md`, Generics).
- [DECIDED] SIR contains no generic parameters and no type variables; every instantiation is a separate function with its own symbol (`sir.md` §3.2-§3.3).
- [PROPOSED] The following are instantiated:
  - every used generic routine, including contract default routines and methods in extend blocks;
  - every used generic record or variant, producing a concrete layout;
  - every used contract implementation, producing its vtable and the concrete functions for its methods;
  - every associated type projection that is needed to type an instantiation.
- [PROPOSED] A generic item that is never used produces no code, but it is still type-checked abstractly.
- [PROPOSED] A default routine used by two different implementations is two instantiations, because the associated types and the receiver type differ.

### 7.2 When

- [DECIDED] Monomorphization runs after meta expansion and before SIR construction: `source -> ... -> meta expansion, monomorphization, desugaring -> THIR -> SIR` (`sir.md` §2). A SIR module is one source module after meta expansion and monomorphization (`sir.md` §3.1).
- [DECIDED] Monomorphization is a compile-time process; there is no runtime generic dispatch except through contract objects (§8).
- [PROPOSED] Collection is demand-driven: start from `unit main` and from every non-generic item that must be emitted, follow calls and type references, and add one instantiation per distinct key. A library's exported generic declarations produce no code in the defining package unless used there; downstream packages instantiate them from metadata (§7.6).
- [OPEN] G8: in a multi-package build, which package emits an instance of a generic declared in a dependency, and how duplicate instances are merged.

### 7.3 Identity and instantiation keys

- [PROPOSED] The key of an instantiation is the declaration's identity plus the ordered list of fully normalized type arguments.
- [PROPOSED] Normalization expands type aliases and resolves associated type projections, so `Pair<I32>` and `Pair<MyI32Alias>` are one instantiation, and two spellings of one type never produce two copies.
- [PROPOSED] Type identity is structural after normalization; the source spelling is irrelevant.
- [PROPOSED] Regions are not part of a type (`sir.md` §3.2): arguments that differ only in inferred regions, such as `borrow I32` under two regions, are one instantiation.
- [PROPOSED] Contract constraints are not part of the key. Two instantiations with the same arguments are the same even if reached through different bounds; the constraints were checked where the instantiation was requested.

### 7.4 Termination

- [DECIDED] Recursive generic instantiations must terminate; the compiler reports infinite monomorphization (`types.md`, Generics).
- [PROPOSED] Termination is enforced by documented limits, not by a general decision procedure: an instantiation-depth limit and a per-declaration instantiation count limit, both configurable like the const-eval limits. Exceeding either is E3020, never a hang.
- [PROPOSED] A recursive type that would have infinite size (`record R<T> { x: R<R<T>>; }`) is caught by the same limit or by the layout check (§9).
- [OPEN] G15: the exact limits and whether they are part of the build profile.

### 7.5 Symbol mangling

- [DECIDED] Symbols are mangled as `sbr$<package>$<module path>$<name>[ $<instantiation hash> ]`; `$` separates components, `_` is escaped as `_u`, `$` as `_d`, `.` as `_p`; the hash is the first 16 hex digits of the structural type argument encoding; foreign symbols are not mangled (`abi.md`, Symbol names).
- [PROPOSED] Requirements on the encoding:
  - deterministic for the same normalized argument list, independent of compilation order, file paths and hash-map iteration;
  - includes every argument in order, with nested arguments, array lengths (as evaluated integers), contract objects (contract identity and its arguments) and function types;
  - region-erased (§7.3);
  - a non-generic item has no hash suffix.
- [PROPOSED] The same declaration instantiated with the same arguments in two packages produces the same symbol. This is required for separate compilation, but it makes the two definitions collide at link time.
- [OPEN] G8: how duplicate instances are handled: a COMDAT-like section merged by the linker, weak symbols, one designated owning package, or internal linkage per package with no sharing.
- [OPEN] G15: the 16-hex-digit hash is a 64-bit prefix. Whether collisions must be detected, and whether the encoding itself is normative in `abi.md`, is open.
- [PROPOSED] Vtables, associated type helpers and default method instances also need mangled names. `abi.md` defines only the scheme above; a vtable symbol needs a contract and a concrete type in its name, and no form is decided (G9).

### 7.6 Metadata

- [PROPOSED] Following `modules.md` §7, an item record includes the canonical signature, generic parameter count and contract conformances (`api.json` already has a `contracts` field, `tooling.md`).
- [PROPOSED] To type-check and instantiate a generic declaration in a downstream package, metadata MUST also carry:
  - the generic parameter list with each parameter's constraints;
  - for contracts: routine items (required or default, with signatures), associated types with their defaults, and the contract's own parameters;
  - for implementations: which type conforms to which contract, the associated type bindings, and the signatures and visibility of implementation items;
  - the visibility of extend items, since a private extension is not callable from another module (`modules.md` §3.1).
- [PROPOSED] Metadata is versioned. A change to the argument encoding, normalization or associated type rules changes the metadata format version, and an incompatible version is not guessed at; the build recompiles from source (`modules.md` §7).
- [PROPOSED] Monomorphized instances are not required in metadata: a downstream package re-instantiates from the declaration. Whether instances are shipped for cross-package inlining is [OPEN] (G8; `sir.md` O17 for the cache artifact).
- [PROPOSED] `core.meta.reflect(Type)` exposes generic arguments (`semantics.md`). For a generic parameter, reflection sees the parameter; whether its constraints are visible is [OPEN] (G14).

## 8. Dynamic dispatch and object safety

SABRE has dynamic dispatch through contract objects; this section specifies when it applies.

- [DECIDED] A contract name is usable as a type, for dynamic dispatch (`types.md`, Composite types).
- [DECIDED] A contract object is a fat pointer `{ data: Pointer<Unit>, table: Pointer<VTable> }`. The vtable starts with the concrete type's size, alignment and release routine, followed by one pointer per contract routine in declaration order. Associated types are not stored in the vtable (`abi.md`, Contract objects).
- [DECIDED] `call.virtual %obj, slot(args)` dispatches through the vtable; the slot is the declaration-order index and the receiver comes from `%obj` (`sir.md` §5.2).
- [PROPOSED] A contract is usable as an object type only when every routine item is dispatchable:
  - it has `self` as its first parameter;
  - it declares no generic parameters of its own;
  - its parameter and return types mention no associated type of the contract, because the vtable does not carry them and the object type has no syntax to bind them.
  A contract used as a type while failing these rules is E3019. Its methods may still be called statically on concrete types. Under this rule a contract such as `Iterator` with `next(mutate self) -> Maybe<Item>` is not an object type; a contract intended for dynamic dispatch must keep associated types out of dispatched signatures (G5, G9).
- [PROPOSED] A contract object conforms to its own contract, and its methods dispatch through the vtable.
- [PROPOSED] No downcast from a contract object to its concrete type exists; `patterns.md` allows only `_` and binding patterns against contract types for the same reason.
- [OPEN] G9: the coercion from a concrete value to a contract object (move or borrow, allocation or in-place), the ownership of the data pointer, `take self` through the vtable, whether a contract object is `Copy`, `Sendable` or `Shareable`, how an object's associated type is named, and the vtable symbol form. `sir.md` O2 records the same questions.

## 9. Variance and well-formedness

### 9.1 Variance

- [DECIDED] The only subtype relation in SABRE is `Never <: T` (`types.md`, Primitive types).
- [PROPOSED] Generic parameters are invariant. Type arguments are matched by type equality after normalization, not by subtyping, and there is no variance annotation or inference. `Pair<Never, I32>` is not a `Pair<I32, I32>`.
- [PROPOSED] No variance is observable through a contract object either: no upcast or downcast exists (§8).
- [OPEN] G12: whether any covariance is wanted for immutable containers. Adding it requires a soundness argument for mutable fields and a syntax.

### 9.2 Well-formedness

[PROPOSED] A use of a generic declaration is well-formed when:

1. the name resolves to a generic declaration of the right namespace (E2001 otherwise);
2. the argument count matches (E3011);
3. every argument is itself a well-formed type (E3012);
4. every parameter's constraints are satisfied by the substitution (E3013);
5. alias expansion and associated type normalization terminate (E3021);
6. the resulting type has a finite layout (a type that contains itself without an indirection such as `borrow`, `mutate`, a slice or a pointer has no finite size), and its size fits the target's maximum object size (`abi.md`; `const-eval.md` §2.1 for arrays);
7. monomorphization reaches the instantiation within the limits of §7.4 (E3020).

[PROPOSED] A failure produces an error type and one diagnostic; dependent expressions are not re-diagnosed, following the `[T; error]` rule in `const-eval.md` §2.1.

### 9.3 Recursive types

[PROPOSED] Type definitions are checked as a least fixpoint, like the uninhabitedness computation in `patterns.md`: a record, variant or array that contains itself without an indirection has no finite size and is rejected. A generic definition is checked for every instantiation that is actually used; an infinite family is caught by §7.4.

## 10. Const generics and evaluation limits

- [DECIDED] 0.1 has no const generic parameters. `generic_param` is a type parameter and `generic_args` contains types only (`const-eval.md` §2.2; §2 of this document). A value cannot be a generic argument.
- [DECIDED] `[T; e]` carries a value in a type: `e` is a constant expression evaluated during type checking, it must be a non-negative integer, `N * size(T)` must fit the maximum object size, `[T; 0]` is valid, and each distinct length is a distinct type and a distinct monomorphization (`const-eval.md` §2.1).
- [PROPOSED] Because there is no const parameter, a routine cannot be generic over an array length: `routine sum<T>(items: [T; N]) -> T` is not expressible. A routine takes a slice `[T]` or fixes the length in its parameter type. The length still participates in monomorphization when the array type is a type argument (`Pair<[I32; 2]>` and `Pair<[I32; 3]>` are two instantiations).
- [PROPOSED] Array lengths in generic code are evaluated with the const-eval machine and its limits (`const-eval.md` §6.8). Exceeding a limit is E8002; a failed evaluation yields `[T; error]` and one diagnostic.
- [PROPOSED] If const parameters are added, `generic_param` gains a kind and a parameter type, arguments are constant expressions evaluated like array lengths, identity is the evaluated value, the instantiation hash encodes it, and the same limits and diagnostics apply. This is `const-eval.md` C2, open (G7).

## 11. Diagnostics

Identifiers follow `diagnostics.md`. "Existing" means the identifier is already named there; "proposed" means it must be added to `diagnostics.md` and its catalog before use. Family 3 is "types, generics, contracts". E3001-E3008 and E3010 are already used by `patterns.md` for pattern meanings and are not reused here; the proposed identifiers start at E3011 and may move if another document claims a number first.

| ID | Proposed name | Severity | Meaning | Status |
| --- | --- | --- | --- | --- |
| E1001 | `unexpected-token` | error | malformed generic list: empty `<>`, trailing comma, missing `>` | existing |
| E2001 | `unknown-name` | error | generic parameter, type or contract does not resolve | existing |
| E2015 | `duplicate-definition` | error | two generic parameters with one spelling; duplicate member | existing |
| E2020 | `ambiguous-name` | error | a path prefix has more than one viable interpretation | existing |
| E3001 | `type-mismatch` | error | a bound names a non-contract; conflicting inferred substitutions | existing |
| E8002 | `const-eval-limit` | error | an array length exceeded a const-eval limit | proposed in `const-eval.md` |
| E3011 | `generic-argument-count` | error | wrong number of type arguments | proposed |
| E3012 | `generic-argument-invalid` | error | an argument is not a well-formed type | proposed |
| E3013 | `contract-bound-not-satisfied` | error | a type argument does not conform to a required contract | proposed |
| E3014 | `generic-argument-ambiguous` | error | inference leaves a parameter undetermined (`cannot infer type`) | proposed |
| E3015 | `generic-parameter-uninferable` | error | a routine parameter appears in no parameter or return type | proposed |
| E3016 | `contract-item-missing` | error | implementation lacks a required routine or associated type | proposed |
| E3017 | `contract-item-mismatch` | error | implementation item does not match the contract declaration | proposed |
| E3018 | `conflicting-implementations` | error | two implementations of one contract for one type | proposed |
| E3019 | `contract-not-object-safe` | error | contract used as an object type but not dispatchable | proposed |
| E3020 | `monomorphization-limit` | error | instantiation exceeds the documented limits | proposed |
| E3021 | `associated-type-unresolved` | error | projection does not normalize or is cyclic | proposed |
| E3022 | `contract-method-conflict` | error | two default methods of one name and no usable override | proposed |
| E3023 | `member-not-found` | error | no inherent or contract member of that name | proposed |
| E3024 | `orphan-implementation` | error | foreign contract implemented for a foreign type | proposed |
| W3011 | `contract-method-shadowed` | warning | an inherent method has the same name as a contract default | proposed |
| N3011 | `required-item-declared-here` | note | contract declaration of a missing item | proposed |
| N3012 | `first-implementation-here` | note | earlier conflicting implementation | proposed |
| N3013 | `instantiation-requested-here` | note | call site that caused a monomorphization limit | proposed |

The message `cannot infer type` is already used by `types.md` for empty array literals and unit variants; E3014 is the proposed identifier for all of them. `structured` details SHOULD carry the declaration, the expected and found argument lists, and the unsatisfied contract, following `diagnostics.md`.

## 12. Implementation status

What exists today:

- stage0 seed (`bootstrap/stage0/seed.hex`): nothing. It has no generics and no contracts.
  - A generic parameter list (`routine id<T>(...)`, `unit main<T>()`), a generic argument in any type annotation (`value a: Pair<I32>`) and a `contract` declaration are parse errors: `SABRE: parse error`, exit 1. Basic `record` and `variant` declarations are accepted.
  - Type annotations are parsed and ignored (`STATUS.md`); the accepted form is a single identifier word, so `<` or `.` inside an annotation is a parse error, not an ignored type.
  - `extend` has no semantics. The top-level skip path dispatches by word length (`modules.md` §10: `use` is length 3, `expose` length 6), so some lines are skipped silently (observed: `extend I32;` exits 0) while others are parse errors (observed: `extend User { ... }`, `contract Serializable { ... }`). In no case is an implementation recorded or a member added.
  - `tests/spec` has no generic or contract case; its `README.md` lists "generic parameters and arguments, `conforms` contract lists" as rejected by stage0. It has `record` and `variant` cases (99-106, 117-121).
  - `examples/language/generics.sabre` and `examples/language/contracts.sabre` are design examples marked "not yet executable".
- Native compiler (`compiler/`): IN DEVELOPMENT for the front end (`STATUS.md`); it has no generic support. The type checker is NOT STARTED. Milestone I ("generics, contracts, meta") is NOT STARTED.
- No metadata artifact exists (`modules.md` §7 is proposed). No SIR exists, so no monomorphization output exists.

Everything in this document is specified only. There is no parse-and-ignore behavior for generics in stage0: the syntax is rejected.

## 13. Open questions

- **G1. Explicit call-site type arguments.** No grammar form exists; `<` conflicts with comparison. Options: inference only, `Type<Args>.member(...)`, or a new token such as `::`.
- **G2. Generic `extend`.** `extend` has no parameter list, so blanket implementations cannot be written. Whether to add `extend<T> Type<T>` is open.
- **G3. Naming the implementing type in a contract.** No `Self` type exists. An implicit associated type, a contract type parameter, or explicit associated types are the options.
- **G4. Supercontracts.** Not in grammar 0.1. Inheritance, conflict resolution, vtable layout and upcasting are undecided.
- **G5. Associated type projection.** `Pair<I32>.Item` is not expressible; disambiguating several contracts that declare `Item` on one type has no syntax.
- **G6. Defaults and omitted arguments.** No default type arguments exist; whether a type annotation may omit arguments and infer is open.
- **G7. Const generic parameters.** `const-eval.md` C2. Their syntax, identity, hash encoding and limits.
- **G8. Cross-package instantiation.** Which package emits an instance, how duplicate symbols are merged, and whether instances ship in metadata for inlining.
- **G9. Contract objects.** Coercion ownership, `take self`, associated types in the vtable, `Copy`/`Sendable`/`Shareable` of objects, vtable symbol names, marker contract implementability.
- **G10. Contract visibility.** Whether a contract method requires the contract's module to be imported.
- **G11. Qualified calls to defaults.** No syntax selects one contract's default routine from an override.
- **G12. Variance.** All parameters are invariant; whether any covariance is wanted.
- **G13. Specialization.** `README.md` lists whether specialization beyond monomorphization is exposed as open. 0.1 specifies monomorphization only.
- **G14. Generic metadata and reflection.** The metadata format and what `core.meta.reflect` may observe of a generic parameter.
- **G15. Instantiation hash and limits.** The 64-bit hash prefix, collision handling, and the monomorphization depth and count limits.
- **G16. `>>` and `>=` splitting.** Nested generic argument lists need the parser to split tokens the lexer produces; the grammar does not say so.
- **G17. Duplicate contract bounds.** Whether `A + A` is an error, a warning or silently a set.
- **G18. Extend targets.** Whether structural types, contract objects and primitives are valid extension targets beyond the named types the examples use.
- **G19. Regions in generic types.** A generic type that stores a borrow is parameterized by an anonymous region (`ownership.md`); how that interacts with type arguments and instantiations is part of the region open question in `README.md`.
