# examples

SABRE programs.

- `language/` - worked examples of one language topic each. The six Core
  examples in the table below run on stage0. `records.sabre`, `variants.sabre`,
  `contracts.sabre`, `generics.sabre` and `ownership.sabre` are design examples
  for the full language: they are specifications of intent and do not run until
  the compiler exists.
- `stage0/` - short programs in the subset the machine-code seed runs. They
  contain no comments.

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
exact stdout with no trailing line ending.

## Examples

Recorded 2026-12-20 by running each program with the seed injected from
`bootstrap/stage0/seed.hex`.

| File | Topic | Command | Exit | Output |
| --- | --- | --- | --- | --- |
| `hello.sabre` | `console.write` with Text | `bootstrap\stage0\seed.exe examples\language\hello.sabre` | 0 | `Hello, SABRE!` |
| `arithmetic.sabre` | precedence, casts, bitwise | `bootstrap\stage0\seed.exe examples\language\arithmetic.sabre` | 0 | `prec=14 parens=20 div=3 rem=-1 u8=44 wrap=255 i8=-56 bits=3 shift=-4` |
| `control_flow.sabre` | `select`, the four `repeat` forms, `stop`/`skip` | `bootstrap\stage0\seed.exe examples\language\control_flow.sabre` | 0 | `total=347` |
| `arrays.sabre` | literals, indexing, element stores, `len`, sort/search | `bootstrap\stage0\seed.exe examples\language\arrays.sabre` | 0 | `len=5 sort=5 data=1 3 5 7 9 sum=25 find9=4 find4=-1 grid10=30 gridlen=2` |
| `routines.sabre` | recursion and mutual recursion | `bootstrap\stage0\seed.exe examples\language\routines.sabre` | 0 | `fact(5)=120 fib(10)=55 is_even(10)=1 is_odd(7)=1` |
| `text_and_files.sabre` | Text equality/`len`, `file.save` + `file.read` | `bootstrap\stage0\seed.exe examples\language\text_and_files.sabre` | 0 | `eq=1 ne=1 len=5 stage0 file round trip same=1` |

`text_and_files.sabre` creates `sabre_roundtrip.txt` in the working directory.

## stage0 limits these examples illustrate

The supported subset is listed in `../bootstrap/stage0/README.md`. The examples
stay inside it:

- The unit body is the entry point. Every example is `unit main() -> I32 { ... }`
  and ends with `give 0`, which is the recorded exit code. `unit main;` would be
  bodyless and would run nothing.
- There are no imports or modules yet, so `arrays.sabre` copies its `sum`,
  `find` and `sort` routines into the file instead of loading them from
  `stdlib/core`.
- Text has no concatenation, slicing or escape sequences, so output is built
  from several `console.write` calls and each program writes one line.
- Every value is one 64-bit word. `arithmetic.sabre` casts with `as I8`/`as U8`;
  `I128`/`U128` and non-integer cast targets are parse errors.
- There is no `Bool` type: comparisons yield 0 or 1, and `select` arms match
  those integer literals.
- Arrays live on a 4096-byte heap, so the examples use at most five elements
  (the sort is quadratic in the element count but allocation is per literal).
- A routine takes at most four parameters; `find` takes three.
- Parameters are immutable. `sort` sorts through `change b = a`, an alias of
  the same elements, because `a[i] = ...` on the parameter itself is rejected.
- `file.save` and `file.read` take Text paths of at most 259 bytes. The path in
  `text_and_files.sabre` is relative to the working directory.
