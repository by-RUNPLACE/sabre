# tests/spec

Specification conformance cases. Each case is a small, real SABRE program named
`NN_description.sabre`, run by the only runnable implementation today
(`bootstrap/stage0/seed.exe`), and compared with `manifest.txt`. There are no
skips and no placeholder assertions: a case is only PASS after the seed ran it.

## Run

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/spec/run_spec_tests.ps1
```

The seed must exist. Generate it once with:

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
```

The runner exits 0 only when every manifest case matches. Last recorded result
(2026-12-20): **71 passed, 0 failed, 71 manifest cases run**, exit 0.

## Layout

| Path | Contents |
| --- | --- |
| `cases/` | one `.sabre` program per case, ASCII, well under the seed's 4096-byte source buffer |
| `manifest.txt` | expected outcome and one-line reason per case |
| `run_spec_tests.ps1` | runs the seed on every case in a per-run scratch directory and diffs against the manifest |

## Manifest format

```
<case file> | <expectation> | <reason>
```

| Expectation | Meaning |
| --- | --- |
| `EXIT <code>` | the seed must exit with `<code>` |
| `EXIT <code> OUT <text>` | same, and stdout must equal `<text>` exactly |
| `PARSE-ONLY` | the seed must parse the well-formed program and exit 0; semantics are not asserted |
| `REJECT` | the program is ill-formed; the seed must exit 1 |

`REJECT` asserts the exit code only. stage0 has no diagnostic identifiers yet:
it prints `SABRE: parse error` on most paths, but some EOF paths exit 1
silently. Exact diagnostics are a compile-fail concern once the compiler and
`specification/diagnostics.md` schema exist.

`PARSE-ONLY` is used only when stage0 can parse a well-formed program but
cannot check its specified meaning; the reason says what is not asserted. It
is not a skip: the seed still runs and must exit 0.

## Adding a case

1. Write `cases/NN_description.sabre` exercising one construct.
2. Add one manifest line with the expectation and a one-line reason.
3. Run the script. The expected value must come from an actual run, never from
   guessing.

Rules: the program must terminate, stay under 4096 bytes, and be valid SABRE
(or deliberately invalid for `REJECT`). A case file that is not in the manifest
is reported as a failure, so the manifest cannot silently go stale.

## Coverage

| Area | Cases |
| --- | --- |
| unit and routine declarations, calls, parameters, recursion | 01-05, 12, 58-60 |
| value and change bindings, assignment, type annotations | 06-09 |
| give with and without an expression | 02, 10-12 |
| expressions: precedence, `%`, comparisons | 10, 54, 55 |
| select: literal arm, wildcard, arm order, fallthrough, nesting | 13-17, 65 |
| repeat: forever, condition, until, item in, skip, nested stop | 18-23, 61-64 |
| arrays: literal, index, sum, element assignment, nested, empty, Text elements | 24-30 |
| file.save / file.read: round trip, missing file | 56-57 |
| Text: literal, binding copy, empty, comment markers, equality | 30-36, 67 |
| comments: line, block, nested block, multi-line, at EOF | 37-41, 66, 68 |
| use and expose (parse only) | 42-43 |
| Text content equality | 44 |
| rejects: unknown keyword, missing expression, unclosed block, missing `;`, unclosed `(`, immutable assignment, unknown name, value without initializer, module-level change, unclosed arm block, give at module level | 45-53, 69-71 |

## Blocked by stage0

stage0 implements the Core subset listed in `bootstrap/stage0/README.md`.
Everything else in `specification/` is well-formed SABRE that stage0 rejects
with exit 1 (or, for some EOF paths, exits 1 silently). Such programs cannot
honestly be asserted as accept cases, so they are not in the suite yet. They can
be added when a compiler that parses them exists.

| Specified construct | stage0 behavior |
| --- | --- |
| `record`, `variant`, `contract`, `extend`, `alias`, `foreign`, `check`, `meta` declarations | rejected |
| module-level `value` constant | rejected (module-level `change` is covered as a reject) |
| `private` visibility | rejected; `expose` is parsed but visibility is not implemented (case 43) |
| `use` module resolution | declaration is skipped, no resolution (case 42) |
| generic parameters and arguments, `conforms` contract lists | rejected |
| type forms: `[T]`, `[T; N]`, `routine(...) -> T`, `borrow T`, `mutate T`, `()`, dotted paths | rejected |
| parameter `self`, parameter modes `borrow`/`mutate`/`take`, more than 4 parameters | rejected |
| `defer`, `within`, `unsafe`, `parallel` statements | rejected |
| compound assignment (`+=`, `-=`, ...) and `change x: T;` without initializer | rejected |
| unary `! ~ - +`, bitwise `& | ^ ~`, shifts `<< >>`, `&&`, `||`, `as` casts, `attempt`, named arguments, trailing comma in calls, empty tuple `()` | rejected |
| record/variant construction, field access, user method calls, `self` | rejected |
| literals: char, float, bytes, hex/binary/octal/underscore integers, Text escapes | rejected |
| select patterns: identifier binding, `Type.Case`, payload patterns | rejected; exhaustiveness is also not checked |
| Text operations (concatenation, slicing, mutation) | not implemented; `+` on descriptors produces garbage |
| bounds-checked indexing | no bounds check, so out-of-range results are unspecified |
| division by zero diagnostic | CPU fault |
| exit codes for `main -> Text` | stage0 exits with a descriptor address, not a meaningful code |

Where stage0 accepts more than the specification, the extra programs are also
kept out of the suite: non-exhaustive and empty `select`, duplicate routine
names, multiple units (the first one runs), trailing comma in an array literal,
and `[T]`-style unchecked indexing. Testing them as accepts would contradict the
specification; testing them as rejects would fail on stage0.

## Known stage0 defects

Found while growing the suite. They are recorded here instead of asserted: a
conforming case cannot expect the current behavior, and `REJECT` would be a lie
about a well-formed program.

| Program shape | Current stage0 behavior |
| --- | --- |
| `select` arm whose body ends in a non-`give` statement (assignment, `repeat`, `console.write`, `change`, or an empty body) and is followed by another arm | parse error, exit 1. `select 2 { 2 => { score = 30; } _ => { } }` fails; the same arm ending in `give` runs. Because of this, `stop`/`skip` inside a select arm cannot be asserted: common arm shapes do not parse, and STATUS.md documents that they take effect at the end of the loop body instead of unwinding immediately. Case 61 therefore ends its forever loop with an unconditional `stop` after a bounded inner loop. |
| routine body not closed before EOF | exits 0 silently instead of a parse error (a unit block at EOF exits 1, case 47) |
