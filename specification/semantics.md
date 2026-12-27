# Semantics

Specification version 0.1.

## Program structure

A program is a set of modules compiled together. Exactly one `unit main` is
required to produce an executable:

```
unit main() -> I32 {
    give 0;
}
```

`main` runs on the process's first thread. Its return value is the process exit
code when it returns `I32`; a `Unit` main exits with 0. There are no top-level
statements: only declarations. Declarations are processed at compile time; any
module initialization runs at load time before `main`.

`unit` declares an executable routine. Other units may exist in libraries and
are invoked by name.

## Declarations

- `value` at module level: a constant. Module-level `change` is an error;
  mutable state must live in a type or a local.
- `routine`: a function. Overloading by name is not allowed; a module has one
  routine per name.
- `record`, `variant`, `contract`, `extend`, `alias`, `use`, `foreign`,
  `check`: as described in types.md, ownership.md and tooling.md.

Visibility: top-level declarations are private to their module by default.
`expose` makes them public. `private` is accepted and makes the default
explicit. Record and variant fields share the visibility of their type: SABRE
records are transparent aggregates, and opaque abstraction is expressed with
contracts.

## Modules

Each `.sabre` file is a module. A package is a directory described by its
manifest. Module paths are dotted and resolved from the package root:

```
use text.utf8;
use my_package.data.hash_map as maps;
```

`use` imports a module under its last path segment, or under the alias after
`as`. It does not import individual names. A name is referenced as
`module.name`. Cycles between modules are allowed only for type references,
not for value initialization; the resolver reports initialization cycles.

## Statements

Statements execute in order inside a block. Every statement ends with `;`
except a block used as a statement (`select`, `defer`, `within`, `unsafe`,
`parallel`, and `repeat` without an `until` clause). `repeat ... until cond;`
ends with `;`.

### Bindings

```
value name: Type = expression;   // immutable
change name: Type = expression;  // mutable
change name: Type;              // uninitialized, must be assigned before use
```

The type annotation is optional when the initializer determines the type.
`value` bindings cannot be assigned, borrowed mutably, or moved out; `change`
bindings can.

### Assignment

```
place = expression;
place += expression;   // desugars to place = place + expression
```

Assignment is a statement, not an expression. A compound assignment evaluates
the place once.

### give

`give expression;` returns from the enclosing routine. `give;` returns
`Unit`. A routine with a non-`Unit` return type must `give` on every reachable
path; this is checked.

### select

```
select state {
    ConnectionState.Disconnected => { ... }
    ConnectionState.Failed(reason) => { ... }
    _ => { ... }
}
```

Arms are tried in order. Patterns:

- `_` matches anything and binds nothing.
- A literal matches by equality.
- A bare identifier binds the value.
- `Type.Case` matches a variant case.
- `Type.Case(field, other: pattern)` matches and binds payload fields by
  position or by name.

`select` must cover every possible scrutinee value. A wildcard or a bare
binding covers all values. The first matching arm runs, and control leaves
the `select` when that arm's block finishes.

### repeat and until

```
repeat { ... }              // forever; stop exits, skip continues
repeat condition { ... }    // while condition
repeat { ... } until cond;  // do until condition
repeat item in items { ... }
```

`stop;` exits the innermost loop, `skip;` starts the next iteration. The
condition must be `Bool`. Iteration requires the collection to conform to
`Iterable`.

### defer and within

`defer { ... }` registers a block that runs when the current scope exits, in
reverse order of registration. `within name = expression { ... }` acquires a
resource whose type conforms to `Releasable`; `release(mutate self)` runs at
scope exit in the same LIFO stack as `defer` and local destruction.

### unsafe

`unsafe { ... }` enables raw pointer operations and foreign calls. Safety rules
are the programmer's responsibility inside; see ownership.md.

### parallel

```
parallel {
    work();
    more();
}
parallel item in items { process(item); }
```

Each top-level statement inside a `parallel` block is one branch, executed on
its own task. There is no implicit ordering between branches; the scope joins
them all before continuing. An error or panic in one branch cancels the rest.
Captured values follow the `Sendable`/`Shareable` rules in ownership.md.

## Expressions

Evaluation order is left to right: receiver, then arguments; operands of a
binary operator left then right. `&&` and `||` short-circuit. Function calls are
by value with the parameter modes in the signature.

```
call        f(a, b)            f(name: a)
field       value.field
index       value[index]      bounds checked unless in unsafe unchecked API
construct   User { name: "x", age: 3 }
variant     ConnectionState.Failed(reason: "timeout")
cast        value as U64
attempt     attempt expression
```

`attempt e` requires `e: Result<T, E>` in a routine returning
`Result<U, E>`; it evaluates to `T` or returns `Err(error)` immediately.

`len(value)` is a core routine: for a `Text` it returns the length in bytes,
and for an array it returns the number of elements. It is not a keyword, so a
binding named `len` shadows it. Other value types do not define `len`.

## Error handling

Errors are values. The core library defines:

```
variant Result<T, E> { Ok(value: T), Err(error: E) }
variant Maybe<T> { None, Some(value: T) }
```

There are no exceptions. Panics abort the process (or the task) and are for
programming errors, not recoverable conditions. `?`-style propagation is
spelled `attempt`.

## Operators

Built-in operators are defined for primitive types only. User types may
implement the core contracts `Add`, `Subtract`, `Multiply`, `Divide`,
`Remainder`, `Negate`, `Equal`, `Order`, `BitAnd`, `BitOr`, `BitXor`, `Shift`,
`Not`, `Index`. The desugaring is fixed:

```
a + b   ->  Add.add(a, b)     a[i]  ->  Index.at(a, i)
```

Precedence and associativity never change. A type cannot overload an operator
for a primitive operand pair, and the compiler rejects an implementation if
both operands are not the implementing type (except `Index`, whose index type
is an associated type).

For two `Text` operands, `+` produces immutable `Text` containing the bytes
of the left operand followed by the bytes of the right operand. Both operands
retain their contents. Empty operands and embedded NUL bytes are valid.
There is no implicit conversion between `Text` and numeric types.

## Compile-time system

SABRE has a bounded, safe meta system. It never silently changes program
semantics.

- Top-level `value` declarations with constant initializers are evaluated at
  compile time. Constant expressions contain literals, arithmetic and
  comparison operators, other constants, and calls to `meta` routines.
- `meta routine` declares a routine executed by the compiler. Meta routines
  may inspect types through the reflection API and return types, `Text`,
  `Bool`, integers, or `Declarations`.
- A top-level `meta { ... }` block runs at compile time. `emit(declaration)`
  adds a declaration to the enclosing module.
- Reflection (`core.meta.reflect(Type) -> TypeInfo`) exposes fields,
  variant cases, size, alignment, implemented contracts, and generic arguments.
  It never exposes private source text.
- Every meta result is type-checked and name-resolved after expansion like
  hand-written code. Expansion is deterministic and has a documented
  evaluation limit; exceeding it is a compile error, never a hang.
- Infinite expansion is rejected by the compiler's expansion-depth check.

The exact meta API is versioned with the standard library.

## Tests

```
check "addition" {
    expect(1 + 1 == 2);
}
```

`check` blocks are compiled only by `sabre test` (`sabre-test`). Each
block is one test case; `expect` comes from `testing.expect` and fails the
test with its source location.

## Execution model

SABRE code runs natively. The runtime provides process start, the heap,
threads, file and console I/O, and the platform interface. There is no virtual
machine and no bytecode in the final pipeline; the bootstrap interpreter is a
temporary stage documented in bootstrap/README.md.

Evaluation is strict; there are no lazily evaluated expressions except the
explicit lazy combinators in the standard library. Tasks are cooperative at
`await`-like suspension points defined by the async library; threads are
preemptive and managed by the OS.
