# Type system

Specification version 0.1.

SABRE is statically typed. Every expression has exactly one type, checked
before code generation. There are no implicit conversions between types.

## Primitive types

| Type | Size | Meaning |
| --- | --- | --- |
| `Bool` | 1 | `true` or `false` |
| `I8` `I16` `I32` `I64` `I128` | 1, 2, 4, 8, 16 | signed two's complement integer |
| `U8` `U16` `U32` `U64` `U128` | 1, 2, 4, 8, 16 | unsigned integer |
| `F16` `F32` `F64` | 2, 4, 8 | IEEE-754 binary floating point |
| `Char` | 4 | Unicode scalar value |
| `Text` | 16 | immutable UTF-8 string: pointer and byte length |
| `Bytes` | 16 | immutable byte sequence: pointer and length |
| `Unit` | 0 | the single value `()` |
| `Never` | - | uninhabited; result of a diverging expression |

`Never` is a subtype of every type. `Unit` is a normal type with one value.

`Text` and `Bytes` are immutable. Their data is shared safely; a copy copies
the pointer and length, not the bytes. Mutable text and byte storage is
provided by `TextBuffer` and `ByteBuffer` in the standard library.

## Composite types

- Record: `record Name<T> { field: Type; }` - a product type.
- Variant: `variant Name { Case, Case(field: Type) }` - a tagged sum type.
- Array: `[T; N]` - fixed length, `N` is a compile-time constant.
- Slice: `[T]` - a borrowed view, always used behind `borrow` or `mutate`.
- Function: `routine(A, B) -> C`.
- Borrowed: `borrow T`, `mutate T`.
- Contract object: a contract name used as a type, for dynamic dispatch.
- Named type path: `module.Name<Args>`.

Records and variants are nominal: two declarations with identical fields are
different types. Type aliases are transparent.

## Inference

Type inference is local and bidirectional.

- Routine parameter and return types are always written explicitly.
- A `value` or `change` binding may omit its type when the initializer
  determines it.
- An integer literal with no constraint defaults to `I32`; a float literal
  defaults to `F64`.
- An empty array literal or a unit variant with no context is an error:
  `cannot infer type`.
- Inference never looks at later statements or other functions. There is no
  whole-program inference.

Generic arguments are inferred at call sites from argument types and the
expected return type. When inference would be ambiguous the compiler reports
an error instead of choosing.

## Generics

Generic declarations are checked once, abstractly, against their constraints.
Each use is monomorphized: a separate native instantiation is generated for
each distinct set of type arguments. Recursive generic instantiations must
terminate; the compiler reports infinite monomorphization.

Constraints are written on the parameter:

```
routine sort<T conforms Order>(mutate items: [T]) { ... }
```

A type argument must conform to every listed contract. Contracts may use
associated types:

```
contract Iterator {
    alias Item;
    routine next(mutate self) -> Maybe<Item>;
}
```

## Contracts

A contract declares required routines, default routines and associated types.
A type gains a contract implementation through `extend Type conforms Contract`.
A type may conform to any number of contracts. Two default methods with the
same name from different contracts are a conflict at the use site unless the
type's `extend` block overrides the name.

Dispatch:

- If the receiver's static type is a concrete type, calls are statically
  dispatched.
- If the receiver's static type is a contract type, calls go through a vtable
  (dynamic dispatch).

The `Copy` marker contract is special: it has no routines, and the compiler
derives it for primitives and for records/variants all of whose fields
conform. Values of a `Copy` type are copied on assignment and by-value pass;
all other values move.

`Sendable` and `Shareable` are compiler-understood marker contracts used by
the concurrency checks (see ownership.md).

## Conversions

There are no implicit numeric conversions. `as` performs an explicit
conversion:

| From | To | Rule |
| --- | --- | --- |
| integer | integer | truncate to the target width, then reinterpret in two's complement |
| integer | float | nearest representable value |
| float | integer | truncate toward zero; trap if NaN or out of range |
| `Char` | `U32` | scalar value |
| `U32` | `Char` | trap if not a valid Unicode scalar |

An integer cast to a wider type extends the source with its sign bit if it is
signed, or with zero if it is unsigned. A cast to a narrower type discards the
upper bits. The target type determines the interpretation of the result.

Widths are part of the numeric type. There is no implicit conversion between
typed values: an `I32` value is not accepted where `U8` is expected. An integer
literal takes its type from context, so `1` is `U8` where `U8` is expected;
`1 as U8` is an explicit conversion.

## Numeric semantics

Integers are two's complement.

- Overflow traps by default: `+ - *` and negation check for overflow.
  A build profile may select wrapping (`overflow = "wrap"`), and the standard
  library provides explicit wrapping and saturating routines.
- Division by zero traps. `MIN / -1` traps on overflow.
- `/` truncates toward zero. A nonzero remainder has the sign of the
  dividend. `MIN % -1` gives zero without overflow.
- Shifts mask the shift amount to the bit width and are defined for all
  amounts; right shift of a signed value is arithmetic.

Floating point follows IEEE-754: round to nearest, ties to even, NaN compares
false with everything including itself, and infinities are produced by
overflow. Fast-math transformations are never applied unless the source uses
an explicitly marked standard-library routine.

## Truth and equality

Conditions require `Bool`; there is no truthiness. `==` and `!=` require the
operand types to conform to `Equal`. `Order` is required for `< <= > >=`.
The core library derives both for primitives and provides explicit
implementations for aggregates; there is no implicit structural equality.
For `Bool`, the order is `false < true`.
For `Char`, ordering compares the Unicode scalar values.
