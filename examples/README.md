# examples

SABRE programs.

- `language/` - worked examples of one language topic each. The twelve
  examples in the table below run on stage0. `records.sabre`, `variants.sabre`,
  `contracts.sabre`, `generics.sabre` and `ownership.sabre` are design examples
  for the full language: they are specifications of intent and do not run until
  the compiler exists.
- `stage0/` - short programs in the subset the machine-code seed runs. The
  first five are one-line expression examples; the four feature examples carry
  a header comment.

`stage0/native_control.sabre` exercises a posttest loop, integer pattern
dispatch, nested `give` and a call with I32 parameters. On Windows, run
from the repo root with the following commands.

```powershell
bootstrap/stage0/seed.exe --native examples/stage0/native_control.sabre example.exe
./example.exe
echo $LASTEXITCODE
```

The executable returns 42. Passing the source path alone to the seed runs
the same source in the interpreter.

Every file is valid SABRE according to `../specification/`. If an example and
the specification disagree, the specification wins and the example is fixed.

## Running

Generate the seed once, then pass the example path:

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
bootstrap\stage0\seed.exe examples\language\hello.sabre
echo $LASTEXITCODE
```

`console.write` does not append a newline, so the output column below is the
exact stdout with no trailing line ending. A `give` value at unit level is the
process exit code.

## language examples

Recorded 2026-12-21 by running each program with the seed injected from
`bootstrap/stage0/seed.hex`.

| File | Topic | Exit | Output |
| --- | --- | --- | --- |
| `hello.sabre` | `console.write` with Text | 0 | `Hello, SABRE!` |
| `arithmetic.sabre` | precedence, casts, bitwise | 0 | `prec=14 parens=20 div=3 rem=-1 u8=44 wrap=255 i8=-56 bits=3 shift=-4` |
| `control_flow.sabre` | `select`, the four `repeat` forms, `stop`/`skip` | 0 | `total=347` |
| `arrays.sabre` | literals, indexing, element stores, `len`, sort/search | 0 | `len=5 sort=5 data=1 3 5 7 9 sum=25 find9=4 find4=-1 grid10=30 gridlen=2` |
| `routines.sabre` | recursion and mutual recursion | 0 | `fact(5)=120 fib(10)=55 is_even(10)=1 is_odd(7)=1` |
| `text_and_files.sabre` | Text equality, `len`, concatenation and file I/O | 0 | `eq=1 ne=1 len=5 stage0 file round trip same=1` |
| `select_patterns.sabre` | select patterns: literals, wildcard, binding arms, array literals | 0 | `total=97 points=74 char=A label=warn outer=misc` |
| `record_inventory.sabre` | records: literals, field reads, direct and chained field assignment | 0 | `before=10 after=25 cap=10 fit=1` |
| `defer_scopes.sabre` | `defer` LIFO, per-iteration defers, block and arm scoping | 0 | `sum=(iter 0) (iter 1) (iter 2) [body] [defer 10] 3 value=3 inner=101 inner=101 outer=1 arm=8 back=1` |
| `variant_eval.sabre` | variants with payloads: recursive tree evaluator, literal, binding and bare-case patterns | 0 | `eval=40 shortcut=0 shape=2 len=4` |
| `variant_machine.sabre` | variants with unit and payload cases: state machine stepped in a loop | 0 | `Closed Opening(2) Opening(1) Opening(0) Open(90) Closing(1) Closing(0) Closed Jammed(7) ` |
| `variant_tokens.sabre` | variants with payloads: token classification with keyword, binding and payload-ignoring arms | 0 | `kinds=0/42 1/3 3/61 2/2 0/0 4/0 total=118` |

`text_and_files.sabre` creates `sabre_roundtrip.txt` in the working directory.

The five design examples in `language/` (`records.sabre`, `variants.sabre`,
`contracts.sabre`, `generics.sabre`, `ownership.sabre`) are not runnable yet:
they use full-language features stage0 does not implement, such as
`console.error`, contracts, generics, `extend` and ownership checking, so each
prints `SABRE: parse error` and exits 1. They document the intended
full-language form and are expected to run once the compiler exists.

## stage0 examples

Each is a one-line `unit main() -> I32` whose `give` value is the exit code.
They write nothing.

| File | Exit | Expression |
| --- | --- | --- |
| `arithmetic.sabre` | 9 | `(10 + 2) * 3 / 4` |
| `division.sabre` | 14 | `100 / 7` |
| `parentheses.sabre` | 21 | `(1 + 2) * (3 + 4)` |
| `precedence.sabre` | 3 | `1 + 2 * 3 - 4` |
| `variables.sabre` | 46 | `40 + 2 * 3` through `value`/`change` and assignment |

## stage0 feature examples

Recorded 2026-12-23 by running each program with the seed injected from
`bootstrap/stage0/seed.hex`. Each is a small complete program, not a feature
demo, and writes one line with `console.write`.

| File | Topic | Exit | Output |
| --- | --- | --- | --- |
| `shape_contract.sabre` | contracts, `extend ... conforms`, default method, dispatch per receiver type | 0 | `circle=12 circle=48 shape=15 shape=12 tri=21 total=108` |
| `module_inventory.sabre` | dotted unit header, `use ... as`, `expose`/`private` through the alias | 0 | `value=84 low=0 reorder=29` |
| `color_bits.sabre` | hex and binary literals, bitwise and/shift, channel packing | 0 | `rgb=192,128,64 dim=6307872 visible=0 blink=1` |
| `defer_resource.sabre` | `defer` guards, LIFO on `give`, per-iteration defers | 0 | `ok=[lock 2] [open 2] [close 2] [unlock 2] 20 early=[lock 5] [open 5] [abort] [close 5] [unlock 5] -1 [work 0] [tick 0] [work 1] [tick 1] done` |

`module_inventory.sabre` declares `unit shop.inventory;` and calls its own
routines through `use shop.inventory as inv;`. The private `reorderPoint` is
reachable through the alias because the alias names the file's own module.

## stage0 limits these examples illustrate

The supported subset is listed in `../bootstrap/stage0/README.md`. The examples
stay inside it:

- The unit body is the entry point. Every runnable example is
  `unit main() -> I32 { ... }` and ends with `give 0` (or a computed value in
  `stage0/`), which is the recorded exit code. `unit main;` would be bodyless
  and would run nothing.
- `use` aliases resolve routine calls and `expose`/`private` visibility is
  checked through them, but there is no file loading or separate compilation,
  so `arrays.sabre` copies its `sum`, `find` and `sort` routines into the file
  instead of loading them from `stdlib/core`.
- Text supports concatenation and escapes. Slicing is pending. The examples
  also use successive `console.write` calls to print numbers alongside Text.
- Every value is one 64-bit word. `arithmetic.sabre` casts with `as I8`/`as U8`;
  `I128`/`U128` and non-integer cast targets are parse errors.
- There is no `Bool` type: comparisons yield 0 or 1, and `select` arms match
  those integer literals.
- Arrays live on an 8192-byte heap, so the examples use short arrays
  (the sort is quadratic in the element count but allocation is per literal).
- A routine takes at most four parameters; `find` takes three.
- Parameters are immutable. `sort` sorts through `change b = a`, an alias of
  the same elements, because `a[i] = ...` on the parameter itself is rejected.
- `file.save` and `file.read` take Text paths of at most 259 bytes. The path in
  `text_and_files.sabre` is relative to the working directory.
- `select` matches variant path patterns and payload fields, but has no record
  patterns and no nested variant or record patterns inside a payload field; a
  bare identifier arm binds the whole scrutinee and array patterns match
  literal elements only.
- Variants are limited to 4 types, 16 cases and 32 payload fields, with no
  exhaustiveness check: a select that matches nothing falls through.
- Records are limited to 4 types and 16 fields, with no record patterns and no
  structural equality.
