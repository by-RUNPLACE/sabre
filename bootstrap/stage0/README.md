# stage0

The first SABRE implementation: a hand-encoded x86-64 PE32+ executable that
evaluates a subset of SABRE and has a native compilation mode on Windows.
Every instruction is written as bytes in `seed.hex`, which is the source of
truth.

`inject.ps1` is the only non-machine-code step: it copies the hex bytes to
`seed.exe`. It is an operating-system mechanism, not part of the language.
`seed.exe` is generated and ignored by git.

## Run

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
bootstrap/stage0/seed.exe
echo $LASTEXITCODE   # 46
```

The built-in program is:

```
unit main() -> I32 {
    value a: I32 = 40;
    change b: I32 = 2;
    b = b * 3;
    give a + b;
}
```

It evaluates to 46.

## Linux x64 host

```powershell
pwsh -NoProfile -File bootstrap/stage0/inject.ps1 -Linux
```

```sh
chmod +x bootstrap/stage0/seed-linux
bootstrap/stage0/seed-linux
```

The built-in program exits 46. The ELF header and Linux entry in
`linux_x64.hex` map the unchanged machine-code sections from `seed.hex`
at their original addresses. The host entry builds the argument buffer
and fills the seven seed import slots with machine-code wrappers for
Linux system calls. The adapter translates file open, close, read and
write and passes process exit codes to the kernel.
[Linux host verification](https://github.com/by-RUNPLACE/sabre/actions/runs/52132017880/job/161201629274)

The Linux ELF is 86016 bytes with a fixed base of 0x140000000. Its
text mapping is RX, the seed data/code mapping is RWX, and the stack
is non-executable. The argument buffer is 8192 bytes and supports
space-containing arguments. Oversized command lines and arguments with
an embedded double quote exit 1. Linux reports the low byte of exit
codes. Use `x86_64-linux` explicitly when requesting Linux output from
`--native`.

## Native compilation

The same seed compiles a SABRE file containing one `unit main() -> I32`
and optional `routine` declarations into a standalone image. This command
family reserves `--native` as the first argument.

```powershell
bootstrap/stage0/seed.exe --native examples/stage0/native_control.sabre example.exe
./example.exe
echo $LASTEXITCODE
bootstrap/stage0/seed.exe --native examples/stage0/native_control.sabre example-arm64.exe aarch64-windows
bootstrap/stage0/seed.exe --native examples/stage0/variables.sabre variables-x64.elf x86_64-linux
bootstrap/stage0/seed.exe --native examples/stage0/variables.sabre variables-arm64.elf aarch64-linux
```

The Windows x64 executable returns 42. Windows x64 is the default target
and can also be selected with `x86_64-windows`. The seed runs on Windows x64
and can cross-compile a Windows ARM64 PE with `aarch64-windows`. Linux
outputs are ELF64 with a Linux process entry and exit syscall. The local
suite inspects the cross-compiled binaries. The bootstrap workflow has jobs
for their target loaders.

The compiler accepts initialized I32 locals, optional `: I32` annotations,
assignments to `change`, and `give`. A `change name: I32;` declaration
allocates a local without emitting a store. Reading that local requires an
assignment on every reaching path, including joins after `select`, `stop`
and `skip`. An uninitialized read produces E4024. It supports integer literals
in the specified bases, underscores, grouping, unary plus/minus,
checked `+ - * / %`, and bitwise `~ & ^ | << >>`. Shift counts are masked
to five bits and signed right shifts preserve the sign. It accepts pretest, posttest and unconditional
`repeat` with `stop`/`skip`. Loop conditions compare two I32
expressions. It also accepts `select` with I32 literals, wildcard patterns
and immutable identifier bindings. The compiler evaluates the scrutinee once,
checks the arms in source order and gives each arm its own scope. A wildcard
or binding must cover the remaining values. Later arms covered by a previous
pattern still undergo name and type checks. They do not contribute to the
initialization state after the `select`. Nested comments and line comments
are supported.

Routines with up to four immutable `I32` parameters and an `I32` result
can appear before or after the entry unit. The seed collects signatures
first, emits each body with a separate stack frame and patches calls after
all bodies are emitted. A routine can call itself or another routine,
including mutual recursion. Arguments evaluate left to right in temporary
stack slots and are then assigned to the target ABI registers. The separate
interpreter evaluates declarations as it encounters them and requires a routine
to be declared before its first executed call. In native compilation,
`main` and routines can return from nested blocks, and the compiler rejects
any reachable path that falls through an I32 body.

Each executable evaluates loads, stores, arithmetic and branches at
runtime. Its overflow and zero-divisor traps exit with codes 5 and 4.
The current subset covers `I32`. Array iteration, nested patterns, borrow
checking and separate modules are pending.

The mode accepts source up to 8191 bytes and paths up to 259 bytes through
Win32's ANSI interface. Up to 16 local bindings and 16 simultaneous
expression spills fit each fixed frame. The file can contain up to 16
routines besides `main` and 64 generated call sites. Parser recursion is
limited to 64 levels. There are up to 16 nested loops, 12 stop and 12 skip fixups
per loop and up to 12 select arm exits plus a final irrefutable arm. The code buffer stops before the
trap branches at entry offset 0xFD0. It opens a new output file only after
checking the source and emitting
the bytes. An existing destination is refused. A failed disk write can
leave an incomplete new file.

`tests/native/run_native_tests.ps1` compiles and runs fresh Windows x64 PE
files, checks deterministic output and no overwrite, rejects invalid input
and inspects Windows ARM64 and Linux instruction bytes and headers.

## Command line

`_start` reads the raw command line with `GetCommandLineA`, skips the program
path (quoted or not), skips spaces and tabs, and takes the next token as the
source path. If there is no token or the file cannot be opened, the built-in
program stays loaded; if `ReadFile` fails or reads zero bytes, `io_error`
exits 2.

The interpreter reads up to 1048575 bytes of source from disk and rejects
oversized files with E5009. A raw NUL in the file is a parse error. The
disk buffer occupies a read/write, non-executable PE section. The built-in
source and the native compiler still use the original 8192-byte slot.
Both file-based modes validate UTF-8 before parsing and ignore a leading
byte-order mark. Invalid UTF-8 is rejected even inside comments.

- Unquoted path: `load_source_file` (0x3620) passes the command-line pointer
  directly to `CreateFileA`.
- Quoted path: at 0x36B7 `load_source_file` jumps to `quoted_path_copy`
  (0x3BB3), which skips the opening `"`, copies at most 259 bytes into the
  scratch buffer at 0x7408 (shared with `file.save`/`file.read`), stops
  before the closing `"` or NUL, writes a NUL terminator, and points `rbx` at
  the copy before `CreateFileA`. A quoted path containing spaces therefore
  loads; one longer than 259 bytes is truncated, fails to open and runs the
  built-in program (exit 46).

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | success (or the `give` value when it is 0) |
| 1 | parse error: `SABRE: parse error` |
| 2 | Win32 I/O failure: `SABRE: io error` |
| 3 | index out of bounds: `SABRE: index out of bounds` |
| 4 | division or remainder by zero: `SABRE: division by zero` |
| 5 | integer overflow: `SABRE: integer overflow` |
| 6 | heap exhausted: `SABRE: heap exhausted` |

`give expression;` at unit level makes the low 32 bits of the value the process
exit code, so other values are possible for a successful program. The trap
codes 3-6 are checked at run time: the diagnostic is written to stdout and the
process exits immediately.

## Entry model

The seed runs the body of a `unit` declaration while it parses it, in source
order. The executable form is the unit with a block:

```
unit main() { console.write("ABC"); }
unit main() -> I32 { console.write("ABC"); give 0; }
```

A `routine main` declared in the file is not an entry point: it runs only when
something calls it. `unit name;` without a parameter list or block is accepted
as a bodyless unit declaration (the module-path form) and runs nothing. The
first `give` at unit level exits the process with that value. The specification
requires exactly one `unit main`; stage0 does not enforce the name or the count.

## Supported subset

Statements and declarations:

- `unit <name>()` or `unit <name>() -> <type>` followed by a block.
  The unit name is not required to be `main` yet.
- `record Name { field: Type; ... }` declarations before the unit; up to 4
  record types and 16 fields total. Field types are skipped with balanced
  brackets and parentheses, not checked. A generic parameter list
  `record Name<T, ...>` (up to 4 parameters) is parsed and ignored.
- `variant Name<T, ...>` and `routine name<T, ...>` generic parameter lists
  (up to 4) are parsed and ignored; a generic parameter is a placeholder for
  any type. Explicit generic arguments at use sites (`f<I64>(x)`,
  `Box<I64> { ... }`, `Option<I64>.Some(1)`) are parsed and ignored too; a
  `<...>` that is not a balanced list followed by `{`, `.` or `(` stays an
  ordinary comparison.
- `use` declarations and `expose`/`private` visibility prefixes are parsed and
  ignored; there is no module resolution or visibility enforcement.
- `value name[: Type] = expression;`
- `change name[: Type] = expression;`
- `name = expression;` (only `change` bindings may be assigned)
- `give expression;` and `give;` (the value becomes the process exit code)
- `repeat condition { ... }`, `repeat { ... } until condition;`,
  `repeat { ... }` (forever) and `repeat item in array { ... }`, with
  `stop;` (leave the loop) and `skip;` (next iteration); the body is re-parsed
  on every iteration. A `stop`/`skip` inside a `select` arm (or any nested
  block) unwinds at once: `parse_block` checks the loop flag after every
  statement and skips the rest of the block, so statements after the `select`
  in the same body do not run. The innermost loop consumes the flag. The same
  unwinding happens at a routine call: a `stop`/`skip` inside a called routine
  takes effect when the call returns, so the rest of the calling statement is
  abandoned (`x = f() + 10;` leaves `x` unchanged) and the calling block
  returns to its loop at once. A `stop` in a routine called from a loop
  condition abandons the loop and the enclosing block: there is no loop
  context to resume.
- `defer { ... }`: the block is registered and skipped; it runs when its
  scope exits (block end, loop body end, routine return, `give`), most recent
  first (LIFO). A deferred block runs with the scope's bindings still visible.
  The table holds 95 pending blocks; a 96th is a parse error. A `give` inside a
  deferred block replaces the returned value.
- `unsafe { ... }`: parses and runs the block. Stage0 has no raw pointer or
  foreign operation, so `unsafe` currently grants nothing beyond an ordinary
  block; it does not bypass any check.
- `select expression { pattern => { ... } }` with wildcard `_`, literal and
  identifier binding, variant path and payload patterns; the first matching arm runs and every later arm
  is skipped (including arms after a matched `_`). Array literal patterns match
  element-wise by length and content (`values_equal_ext` 0x8A70), recursively
  for nested arrays and by content for Text elements. A bare identifier (not
  `true`/`false`, which are literals, and not `_`) is an irrefutable binding: it
  matches any value, is immutable, shadows enclosing names and is removed when
  the arm block ends, including after `stop`/`skip`. No record or
  patterns and no exhaustiveness check. The grammar's rule that a
  select has at least one arm is enforced: an empty select is a parse error.
- `routine name(params) [-> Type] { ... }` declarations before the unit, and
  calls `name(args)`; up to 4 comma-separated parameters written `name: Type`
  (the type is parsed and ignored), arguments by value; recursion works;
  `give` returns to the caller, and a routine that falls off its end returns 0.
  Up to 512 routines may be declared. The 513th is a parse error.

Expressions:

- decimal integer literals up to I64::MAX (9223372036854775807); a larger
  literal is a parse error (the value is not wrapped)
- `true` and `false` (pre-bound `Bool` constants, 1 and 0)
- `Text` literals in double quotes with escapes `\n \r \t \\ \' \" \0 \u{HEX}`.
  `\u` takes 1-6 hex digits, at most 0x10FFFF, and rejects surrogates
  D800..DFFF; `Text` encodes the scalar as UTF-8. A literal without escapes
  points into the source; an escaped literal is decoded into the array heap.
- `Char` literals allow one raw Unicode scalar or one escape. The loader validates
  UTF-8 before parsing. ASCII controls and DEL require escapes, and quote or
  backslash must be escaped when they would change the literal syntax. The
  interpreter represents the scalar as a 64-bit integer (`'A'` is 65).
- record construction `Name { field: expression, ... }`, postfix field reads
  `value.field` and field assignment `value.field... = expression` on a
  mutable record binding, through any number of nested record fields. Every
  declared field is required exactly once, in any
  order; values are heap arrays tagged with the record type. There is no
  record pattern, structural equality or nominal
  type checking.
- `variant Name { Case1, Case2 }` declarations before the unit (after an
  optional `expose`/`private`): up to 4 variant types and 16 cases total, a
  trailing comma allowed. A case may carry payload fields `Case(field: Type)`
  (types skipped, up to 32 fields in total). `Name.Case` constructs a value:
  a tagged heap array `[tag][case index]` with tag `0x20000000 + type index`
  and a case index local to its type, so it supports `len`, indexing and array
  pattern equality; `Name.Case(...)` takes positional, named or mixed field
  arguments in any order, each field exactly once. `select` matches it with the
  path pattern `Name.Case => { ... }`; a bare `Name` stays a binding. Payload
  patterns `Name.Case(field)` bind a field and `Name.Case(field: pattern)`
  match a literal, binding or `_`; bound fields are arm-scoped immutable
  bindings. Nested variant or record patterns inside a payload field are not
  supported yet.
- `contract Name { ... }` declarations before the unit with required routine
  signatures, default routine bodies and associated types (`alias Item;` /
  `alias Item = T;`), up to 4 contracts and 16 members. `extend Type
  [conforms A + B] { ... }` requires the type (record or variant) and every
  contract to be declared and checks that every required member is provided.
  Methods dispatch as `value.method(args)` per receiver type, including
  contract defaults; `self` is bound to the receiver in the method body.
  Top-level `alias Name = Type;` parses. Member types are skipped, not checked.
- Text indexing `text[i]` checks the descriptor length and returns the UTF-8
  byte as an integer (`index_apply_ext` at 0xB660). Text concatenation uses
  `+` with two Text operands and copies their bytes into one immutable
  result. An allocation can exactly fill the heap. Mixed addition, text
  slicing and Text element assignment are rejected.
- `argc()` and `argv(i)`: the program arguments after the source path (`seed.exe [source] [arg ...]`), up to 16; `argv` returns a Text value and is bounds-checked. Both are shadowable builtins like `len`.
- identifiers
- `( ... )` grouping and `()` unit (stage0 represents unit as 0)
- `+ - * / %` with standard precedence and left associativity
- unary `- + ! ~` (prefix, right associative, binds tighter than `* /`)
- `== != < <= > >=` returning 0 or 1; `==` and `!=` compare `Text`
  descriptors by content (length and bytes) and every other value by its
  64-bit integer value. `< <= > >=` order two `Text` descriptors
  lexicographically by content (shorter prefix first) and every other pair as
  signed 64-bit integers; a `Text` compared with a non-`Text` compares as an
  integer, like equality.
- `& | ^ << >>` at the grammar's precedence (`<< >>` tighter than `&`, then
  `^`, then `|`, all looser than `+ -` and tighter than comparisons). `&` and
  `|` are single characters only: `&&` and `||` stay logical. `>>` is
  arithmetic; x86 masks the shift amount modulo 64, which matches the
  specification's "mask to the bit width".
- `value as Type` casts between integer types, tighter than `* / %`: `Type` is
  one of `I8 I16 I32 I64 U8 U16 U32 U64`. The value is truncated to the target
  width and reinterpreted in two's complement, so signed targets sign-extend
  (`200 as I8` is -56) and unsigned targets zero-extend (`(0 - 1) as U8` is
  255). `I128`/`U128` and non-integer targets are parse errors because a stage0
  value is one 64-bit word.
- `&&` and `||` at the grammar's precedence (`&&` tighter than `||`, both
  looser than comparisons) with short-circuit evaluation: the right operand of
  `0 && rhs` and of `1 || rhs` is skipped without being evaluated. Stage0 has no
  `Bool` type, so any non-zero value is true; `&&` and `||` always yield 0 or 1.
  The skipped operand is scanned, not parsed, so a syntax error inside it is
  not diagnosed.
- `len(value)`: byte length of a `Text` (a text descriptor), or element count
  of an array (a pointer into the array heap); any other value is a parse
  error. A binding named `len` still shadows the builtin.
- `console.write(value)` where `value` is a `Text` value or a signed integer
  (`true`/`false` print as 1/0)
- `file.save(path, content[, byteCount])` and `file.read(path)`: file I/O through the
  KERNEL32 imports. `save` creates or truncates `path` and writes Text bytes
  or an array of octets. Array elements are checked to be in 0..255
  before opening the destination. The optional count writes a byte prefix
  and is checked against the content length. `read` returns the raw file bytes through
  a Text descriptor. Paths are
  copied to a NUL-terminated scratch buffer and are limited to 259 bytes.
  `read` loads into the array heap and takes at most the remaining heap, so a
  larger file is truncated without a diagnostic; the result is registered in
  the 56-entry text descriptor table. A Win32 failure writes
  `SABRE: io error` and exits the process with code 2. A path that is not
  Text or content that is neither Text nor an octet array is a parse error.
  `file.saveWords(path, words, byteCount)` writes a prefix of the raw
  little-endian I64 words in an array. The count is required and may include
  part of a word. The packed array extent and count are checked before
  opening the destination. This builtin is used by the stage0 PE linker.
  The module name is not validated: the method
  name (`write`, `save`, `read`) selects the builtin, so `file.write` and
  `console.read` are also accepted.
- line comments `//`, nested block comments `/* */` and line endings: a
  pre-pass before parsing blanks them to spaces (inside text literals they
  are kept, and quotes or backslashes inside a comment are ordinary
  characters).
- array literals `[a, b, c]`, indexing `value[index]` and element assignment
  `value[index] = expression` (including chained indexes); an array value is a
  pointer to its elements and the length is stored one word before them.
  Arrays are allocated by a bump allocator on a 1048576-byte heap at RVA 0x200000
  (heap cursor at 0xBD00). An allocation (length word plus elements) that would
  pass the heap end prints `SABRE: heap exhausted` and exits with code 6
  (`heap_prepare` 0x7D7D); an array that exactly fills the heap is allowed.
  Every index read and write is bounds checked
  (`bounds_check` 0x7BE0): the base must be inside the array heap, the index
  must be unsigned-below the stored length (so negative and huge indexes fail)
  and the element address must stay inside the heap. A violation prints
  `SABRE: index out of bounds` and exits with code 3. Nested literals are
  supported.

Not supported yet: nested routine declarations, record patterns,
`within`, `parallel`, the `Bool` type,
pointers, multi-file module resolution, meta, Text slicing/mutation, file
append/delete and directory operations, and 128-bit integers (a stage0 value
is 64 bits; `as I128`/`as U128` are parse errors).

Integer semantics are 64-bit machine arithmetic with checked `+ - *` and
unary minus: an overflow prints `SABRE: integer overflow` and exits with code
5, matching `specification/types.md` (overflow traps by default). Division and
remainder by zero print `SABRE: division by zero` and exit 4.
`MIN / -1` prints `SABRE: integer overflow` and exits 5. Remainder by `-1`
returns zero, including `MIN % -1`. Type annotations are parsed and ignored:
every value is a 64-bit integer. Up to 512 bindings live at once in one flat
table; lookup scans newest first, so parameters and later bindings shadow
earlier ones. Every block saves the binding count on entry and restores it on
exit (`block_init_ext`/`block_exit_ext`), so block bindings are lexically
scoped; a select arm binding is restored the same way. Duplicate names are not
rejected. A 513th simultaneous binding is a parse error (`add_var_checked`
0x8A50), not silent table corruption.

## Tests

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/stage0/run_tests.ps1
```

Last recorded result: 657 passed, 0 failed. The harness patches a copy of
`seed.exe`'s source string (8192 bytes at file offset 0x2F00); it never changes
the seed. The quoted-path cases run the real seed with a quoted argv[1]: a
path containing spaces (exit 37), a quoted path without spaces (exit 38) and
a quoted missing path falling back to the built-in program (exit 46). The
file cases use a per-run scratch directory under `%TEMP%`:
round trip, empty content, content copied from `file.read`, missing file,
invalid path, and non-`Text` content. The comment cases cover a line comment
with a quote and a backslash, an unmatched quote in a line comment, a block
comment with a quote, a `Text` literal containing `//` and `/*`, and the
`dos_magic` example from the bug report. The entry cases assert exact stdout
for the unit body and record that `routine main` is not an entry point. The
equality cases compare literals, bindings, array elements and `file.read`
results by content. The `len` cases cover text, arrays, whitespace before the
parenthesis, a binding named `len` and a non-text argument. The unary and logic
cases cover precedence, `&&`/`||` short-circuit (division and `console.write`
side effects), truthiness normalization and `!`. The assignment cases store a
routine-call result and `len` into a binding and use a routine call as an
element index, which keeps `r15` intact. The bitwise cases cover each operator,
the grammar's precedence, `&`/`|` disambiguation from `&&`/`||`, arithmetic
`>>`, masked shift amounts and a negative modulo operand. The Text ordering
cases cover content order, prefixes, array elements and a `file.read` result.
The Text escape and Char cases cover every escape, UTF-8 lengths, NUL
content and malformed escapes; the `unsafe` cases run empty and non-empty
blocks, a deferred block inside `unsafe`, keep `unsafe` usable as a binding
name, and reject a missing or unclosed block. The comment case with an escaped
quote checks the `strip_comments` text handler. The record cases cover
declarations, literals with fields in any order, Text fields, records in arrays,
a record-valued field expression, empty records, two record types, a skipped
complex field type, parenthesized literals, binding reassignment, field
assignment and chained field assignment through two and three nested records
(including a Text field and an expression statement), and rejected capacity
overflow, unknown types, duplicate/missing/
unknown fields, an immutable field store and a trailing comma.
The visibility cases parse `private` before a routine, a record and the unit.
The unit-literal cases check that `()` parses as a value while `(expr)` is
unchanged.
The cast cases cover truncation, sign extension, chained casts, precedence and
rejected targets. The select cases cover a matched arm with a non-`give` body
followed by more arms, wildcard continuation and skipped later arms, an empty
select (with and without whitespace) rejected as the grammar requires;
identifier
bindings (matching, shadowing and restoring the outer name, `_x` as a name,
later binding arms skipped, no leak after the arm, immutability, restoration
after `stop` and `skip`, nested selects, visibility to `defer`, Text values);
array literal patterns (match, miss, length mismatch, nested arrays, Text
elements, the empty array);
the variant cases cover declarations (including `private`, a trailing comma and
rejected empty/malformed/over-capacity ones), construction `Name.Case`,
first/second/third case matching, tag distinction between two variant types,
case indexes local to a type, a miss falling through or to a wildcard, values in
arrays, an arm that continues after a match, nested selects, the `[tag][case]`
layout (`v[0] == 0x20000000`, `len` 2), `Name` alone still a binding,
`variant` still usable as a binding name, and rejected unknown cases/types;
the payload cases cover declarations with several field types, positional,
named and mixed construction, every coverage error (missing, duplicate,
unknown field), a bare payload case in a pattern ignoring the payload,
positional bindings, named literal and binding subpatterns, `_` in named form,
a literal mismatch falling through, arm-scoped field bindings (including nested
blocks and `defer`), and the 32-field cap;
the contract cases cover declarations (required signatures, defaults, associated types, duplicates, capacity), `extend` with and without `conforms`, missing required members, top-level `alias`, and method dispatch per receiver type including defaults, `self` fields, variants and expression positions; the routine cases cover an unclosed body at EOF. The bounds cases assert the
stable diagnostic and exit 3 for index equal to the length, a negative index,
a huge index, an empty array, a nested read, a plain element store, a negative
store index and a chained store descent, and exit 30 for the valid last
element. The heap cases assert exit 6 and `SABRE: heap exhausted` for a
large literal, a second allocation after an exact fill and an allocation
after `file.read` leaves insufficient space. The suite checks that 131071 elements
fill the heap exactly and support indexing. The division cases assert exit 4
for `/ 0`, `% 0` and a zero divisor
from a binding, plus truncation toward zero and the dividend sign of `%`. The
overflow cases assert exit 5 for `MAX + 1`, `0 - MIN`, a big product,
`MIN / -1`, `MIN * -1` and `-MIN`, and that non-overflowing operations
still run, including `MIN % -1`. The literal cases assert that I64::MAX is accepted and
that one above it, a 30-digit literal and the 2^64 literal (which used to wrap
to 0) are parse errors, in an expression and as an array element. The loop-flag cases assert that `stop`/`skip` in a
`select` arm (including nested selects and `repeat item in array`) skip the
rest of the body at once, and that an inner loop consumes its own `stop`. The
scope cases assert that a loop body binding does not leak, that a loop that
declares a binding on every iteration runs 40 times, and that a shadowed
binding is visible again after the block. The
routine-stop cases assert that a `stop`/`skip` in a called routine abandons the
rest of the calling statement (assignment, element store), exits only the
innermost loop, propagates through nested routine calls, and still stops the
loop from a select arm or an array repeat. The defer cases assert LIFO order at
block end, per-iteration loop bodies, routine give and fall off, nested blocks,
recursion and nested deferred blocks; that a deferred block sees the scope's
bindings and runs on `stop`/`skip`; that `defer` still works as a binding name;
and that a missing block, an unclosed block, top-level `defer`, a 96th pending
block are parse errors while 95 pending blocks run.

## File layout

| File offset | Size | Content |
| --- | --- | --- |
| 0x0000 | 0x40 | DOS header, `e_lfanew = 0x40` |
| 0x0040 | 0x18 | PE signature and COFF header |
| 0x0058 | 0xF0 | PE32+ optional header, 16 data directories |
| 0x0148 | 0x78 | section headers (`.text`, `.idata`, `.source`) |
| 0x01C0 | 0x40 | zero padding to `SizeOfHeaders = 0x200` |
| 0x0200 | 0x1000 | `.text`, RVA 0x1000 |
| 0x1200 | 0x13000 | `.idata`, RVA 0x2000: imports, interpreter, heap, native compiler and target image buffers |

Image base `0x140000000`. `.text` loads at `0x140001000`, `.idata` at
`0x140002000`. The zero-filled `.source` section starts at RVA `0x15000`
and occupies `0x2EB000` mapped bytes. It holds `0x8000` bytes of routine
tables and `0x4000` bytes of binding tables. The disk source buffer starts at
RVA `0x80000` and has `0x100000` bytes, including the source terminator.
The interpreter heap occupies one MiB at RVA `0x200000`. Windows reserves
8 MiB of stack so the parser can stage the elements of a full-heap literal.
Section alignment is 0x1000, file alignment is 0x200, and
`SizeOfImage` is 0x300000. The file remains 0x14200
bytes. The seed has a fixed image base.

## Imports

| IAT RVA | Function |
| --- | --- |
| 0x3C40 | `GetStdHandle` |
| 0x3C48 | `WriteFile` |
| 0x3C50 | `ExitProcess` |
| 0x3C58 | `GetCommandLineA` |
| 0x3C60 | `CreateFileA` |
| 0x3C68 | `ReadFile` |
| 0x3C70 | `CloseHandle` |

All from `KERNEL32.dll`. Descriptor at RVA 0x2000, ILT 0x3C00, IAT 0x3C40, DLL
name 0x2068.

## Runtime tables

The seed uses a fixed symbol table in the writable `.idata` section. These
addresses are the ones the generated code actually references:

| RVA | Size | Purpose |
| --- | --- | --- |
| 0x210C | 8 | binding count |
| 0x5D000 | 4096 | binding name pointers (512 x 8) |
| 0x5E000 | 4096 | binding name lengths (512 x 8) |
| 0x5F000 | 4096 | binding values (512 x 8) |
| 0x60000 | 4096 | binding mutable flags (512 x 8) |
| 0x2518 | 0x188 | retired routine table (was 16 x 8 name/length/body; live table at 0x6000) |
| 0x26A0 | 8 | call stack top |
| 0x26A8 | 8 | last return value |
| 0x26B0 | 8 | text descriptor count |
| 0x26B8 | 896 | text descriptors (ptr + length, 56 x 16, cap 56; registering a 57th is a parse error) |
| 0xBD00 | 8 | heap cursor (starts at address 0x140200000) |
| 0xC000 | 2048 | import alias and path tables (64 entries in each of four arrays) |
| 0xBD08 | 8 | loop flag (0 none, 1 skip, 2 stop) |
| 0x2940 | 0x100 | retired routine parameter tables (live at 0x58000) |
| 0x2A40 | grows | stage0 code cave, executable; routines and spare gaps up to 0x3C00 |
| 0x3C00 | 128 | ILT 0x3C00 and IAT 0x3C40 (KERNEL32, 7 entries each) |
| 0x3C80 | 64 | hint/name strings for the added imports |
| 0x3D00 | 8192 | source text (writable; the test harness patches it) |
| 0x5D10 | up to 0x6000 | packed file output code cave after the legacy source terminator |
| 0xBA00 | 8 | defer count |
| 0xBA08 | 760 | defer block pointers (95 x 8; a 96th is a parse error) |
| 0x80000 | 1048576 | disk source buffer with a terminating byte |
| 0x200000 | 1048576 | interpreter heap (bump allocator, grows upward) |
| 0x6000 | 8 | routine count (capacity 512) |
| 0x6008 | 102 | native x64 and ARM64 remainder emitters and quotient detours |
| 0x55000 | 4096 | routine name pointers (512 x 8) |
| 0x56000 | 4096 | routine name lengths (512 x 8) |
| 0x57000 | 4096 | routine body pointers (512 x 8) |
| 0x58000 | 4096 | routine parameter text pointers (512 x 8) |
| 0x59000 | 4096 | routine parameter counts (512 x 8) |
| 0x5A000 | 4096 | routine visibility flags (512 x 8) |
| 0x5B000 | 4096 | routine generic counts (512 x 8) |
| 0x5C000 | 4096 | routine generic parameter spans (512 x 8) |
| 0x7408 | 260 | file path scratch (NUL-terminated copy for `file.save`/`file.read`) |
| 0x750C | 0x284 | stage0 code spill, executable: `values_equal`, `parse_unary`, `parse_logic`, `parse_logic_and`, `skip_expression`, `len_hook`, `parse_logic_keep_r15` (used to 0x7790) |
| 0x7790 | 0x396 | stage0 code spill 2, executable: `parse_select2`, `values_order`, `parse_bit_or`, `parse_bit_xor`, `parse_bit_and`, `parse_shift`, `parse_cast`, `apply_cast` (used to 0x7B26) |
| 0x7B26 | 0x257 | stage0 code spill 3, executable: `error_write`, `bounds_error`, `div_zero_error`, `overflow_error`, diagnostic text, `bounds_check`, `index_apply`, `bounds_descend`, `bounds_store`, `add_store`, `sub_store`, `mul_store`, `div_store`, `mod_store`, `neg_check`, `unwind_check` (used to 0x7D7D) |
| 0x7D7D | 0x283 | stage0 code spill 4, executable: `heap_prepare`, `heap_error`, `SABRE: heap exhausted`, `parse_number2`, `unwind_to_block`, `give_return`, `falloff_epilogue`, `routine_body_entry`, `block_init`, `block_loop`, `block_exit`, `run_defers`, `defer_statement`, `statement_dispatch`, `give_statement2`, keyword bytes at 0x7FEC (`defer`) and 0x7FF1 (`unsafe`) (used to 0x7FF7) |
| 0x8000 | 0x4000 | extended stage0 code space, executable and writable: record tables at 0x8000..0x8190 (`record_count`, 4 name pointers/lengths, 4 field starts/counts, `field_total`, 16 field name pointers/lengths), `record` keyword at 0x8190, `private` keyword at 0x8196, record/visibility/unit support code at 0x8200..0x8706, `parse_select3` at 0x8730..0x88CB, `record_store_chain_ext` at 0x88D0..0x8994, chain dispatch at 0x89A0..0x89CB, `block_init_ext` at 0x8A00..0x8A28, `block_exit_ext` at 0x8A30..0x8A48, `add_var_checked` at 0x8A50..0x8A67, `values_equal_ext` at 0x8A70..0x8AF3, variant tables at 0x8B00..0x8C90, variant code at 0x8D00..0x90C0, variant payload tables at 0x90C0..0x97C8, payload code at 0x9800..0x9ED0, contract code at 0x9EF0..0xAB66, contract tables at 0xB000..0xB660, spare after |

The binding tables start at 0x210C rather than 0x2100 because of a 12-byte
displacement introduced when the parser grew. The table is internally
consistent; the gap is unused. This is recorded technical debt in STATUS.md.
The routine and parameter tables moved to 0x6000 when `.idata` grew a second
time; the old 16-entry slots at 0x2518 and 0x2940 are retired and unused.
`add_routine` compares the routine count with 512 before storing and reports a
parse error on overflow.

`.idata` is marked executable so the cave can extend the code without moving
existing `.text` addresses. New logic goes into the cave; `.text` stays frozen
except for call-site displacements.

## Machine code map

The seed is position-independent within its fixed image base. All calls and
data references are RIP-relative. Internal routines use this convention:

- `rbx`: source cursor; `r12`: stdout handle; `r13`/`r14`: last word pointer
  and length; `r15`: one-call scratch; `rax`/`rdx`: results.
- `rbp` frames with `leave`; `rsp` is 16-byte aligned before every call.
- `parse_error` exits the process; it never returns. Error jumps go through
  `error_thunk` so its stack is always aligned.

| RVA | Routine | Role |
| --- | --- | --- |
| 0x1000 | `_start` | entry, gets stdout, calls `runtime_init3` (loads the source, then `parse_top`), exits |
| 0x102A | `parse_program` | `unit` header, optional return type, block |
| 0x108C | `parse_block` | statements until `}`; entry jumps to `block_init_ext` (0x8A00), the end to `block_exit_ext` (0x8A30) |
| 0x10AD | `parse_statement` | keyword dispatch, binding, assignment, `give` |
| 0x114D | `parse_binding` | name, optional type, `=`, value, store |
| 0x11AC | `parse_assignment` (superseded) | dead copy; statements use the cave version |
| 0x11FA | `read_word` | identifier token into rax/rdx |
| 0x125E | `word_eq` | compare a word with a literal |
| 0x1297 | `expect_char` | skip spaces, require one character |
| 0x12AD | `skip_ws` | spaces and tabs |
| 0x12CC | `find_var` | linear name lookup |
| 0x1337 | `add_var` | append to the symbol table |
| 0x1374 | `parse_expr` | `+ -` |
| 0x13D5 | `parse_term` (superseded) | dead copy; `parse_expr` calls the cave version |
| 0x143C | `parse_primary` | number, text, Char, identifier (record literal or `resolve_name`), parentheses |
| 0x14B4 | `parse_number` (superseded) | dead copy; callers call `parse_number2` at 0x7DE0 |
| 0x14DF | `parse_error` | write `SABRE: parse error`, exit 1 |
| 0x1516 | data | source text, keywords, error text |
| 0x1600 | `parse_compare` | `== != < <= > >=` over `parse_bit_or`; `==`/`!=` call `values_equal`, ordering calls `values_order` |
| 0x1740 | `repeat_or_assignment` | dispatch `repeat` and `select` |
| 0x17A0 | `parse_repeat` (superseded) | dead copy; repeat_or_assignment calls the cave version |
| 0x1830 | `skip_block` | brace matching; a NUL before the matching `}` is a parse error |
| 0x1860 | `parse_select` (superseded) | dead copy; `repeat_or_assignment` calls `parse_select3` at 0x8730 |
| 0x1900 | `parse_top` | declarations before the unit; `top_dispatch_ext` handles routine/record/unit |
| 0x1980 | `parse_routine_decl` (superseded) | dead copy; parse_top calls the cave version |
| 0x19F0 | `add_routine` | append to the routine table |
| 0x1A40 | `find_routine` | linear routine lookup |
| 0x1AC0 | `resolve_name` (superseded) | dead copy; callers jump to the cave version |
| 0x1B80 | `give_statement` (superseded) | dead copy; `parse_statement` jumps to `give_statement2` at 0x7F6F |
| 0x1C00 | `console_write` | dotted call; `console.write` |
| 0x1C7B | `emit_utf8_ext` | encode one Unicode scalar at `[rdi]` as UTF-8 and advance `rdi` |
| 0x1D00 | `parse_ident_or_text` (superseded) | entry now jumps to `primary_dispatch`; the old text body at 0x1D0E is dead |
| 0x1D6D | `esc_u_ext` | decode `\u{HEX}` after `u`; `eax` = scalar, `rsi` after `}` |
| 0x1DDA | `primary_dispatch` | `"` to `text_literal_ext`, `'` to `char_literal_ext`, else `read_word` |
| 0x1E00 | `assignment_or_expr` (superseded) | dead copy; repeat_or_assignment calls the cave version |
| 0x1E2A | `char_literal_ext` | Char literal to a Unicode scalar integer |
| 0x1EE7 | `text_literal_ext` | Text scan/decode head; registers the descriptor through 0x3B3C |
| 0x1FE0 | `read_name` | read a word into r13/r14 |
| 0x1FF1 | `error_thunk` | aligned call into `parse_error` |
| 0x2A40 | `parse_routine_decl` | parameters, routine table, body skip |
| 0x2B10 | `resolve_name` | variable load, `len` builtin or routine call with arguments |
| 0x2CB0 | `index_apply` | zero or more `[expr]` postfixes on a value in rax; now jumps to `index_apply_ext` at 0xB660 |
| 0x2D00 | `parse_term` | `parse_cast` (array literal, unary, primary), indexing, `* / %` |
| 0x2DFD | `runtime_init` (superseded) | dead copy; `_start` calls runtime_init3 at 0x331C |
| 0x2E10 | `parse_array_literal` | elements on the stack, then copied to the heap |
| 0x2EA0 | `assignment_or_expr2` | `=` or `[` dispatch to assignment, else expression |
| 0x2EE0 | `parse_assignment2` | mutability check, plain or chained element store; `.field` is dispatched to `record_store_chain_ext` |
| 0x2FB0 | `statement_fallback` | `stop`/`skip` keywords, else assignment or expression |
| 0x3031 | `parse_repeat2` | repeat loop honouring the loop flag and `until` |
| 0x3140 | `runtime_init2` (superseded) | strips comments, sets the heap cursor, parses; no callers, runtime_init3 is live |
| 0x3158 | `strip_comments` (superseded) | blanks `//` comments and line endings in place; no callers, strip_comments2 is live |
| 0x3200 | `parse_repeat3` | detects `repeat item in ...`, else defers to parse_repeat2 |
| 0x3300 | `maybe_read_word` | `read_word` only when the next character starts a word |
| 0x331C | `runtime_init3` | comments, heap cursor, `true`/`false`, parses |
| 0x3380 | `parse_compare_save` | `parse_compare` preserving `r13`/`r14` |
| 0x33A0 | `strip_comments2` | blanks `//` and nested `/* */` comments and line endings; text mode calls `strip_text_handler` (0x37C2); detour at 0x33E5 to `strip_char_quote` (0xFE85) skips char literals so a double quote inside one does not enter text mode |
| 0x3531 | `console_write_value` | writes a Text descriptor or a signed integer |
| 0x35EE | `term_op_extend` | handles `%` (modulo); the operand is `parse_cast` |
| 0x3620 | `load_source_file` | loads a `.sabre` file from argv (quoted or bare) or keeps built-in |
| 0x3760 | `module_call_ext` | parses `module.method(args)` into a stack argument array |
| 0x3800 | `module_skip_top` | `use` skips to `;`; `expose` returns to the top loop; any other word is a parse error |
| 0x3860 | `handle_unit_ext` | accepts `unit dotted.name;` (module header) or the normal `unit(...)` form |
| 0x37C2 | `strip_text_handler` | `strip_comments` text mode: keep a quoted span across `\"` and `\\` |
| 0x37DA | `text_err_stub` | text literal parse error |
| 0x37DF | `text_heap_stub` | escaped Text heap exhaustion |
| 0x38A0 | `dispatch_ext` | method-name dispatch: `save`, `read`, else parse error |
| 0x3910 | `file_path_copy` | Text descriptor to NUL-terminated path at 0x7408 |
| 0x3950 | `file_save` | `file.save`: CreateFileA/WriteFile/CloseHandle |
| 0x5D10 | `isSaveWords`, `dispatchSaveWords`, `file_save_words` | validate and dispatch packed output to the shared file writer at 0x398C |
| 0x5DC0 | `nativeArmChecksum` | set the linker version and compute the Windows ARM64 PE checksum after all image patches |
| 0x3A20 | `file_read` | `file.read`: CreateFileA/ReadFile into heap/CloseHandle |
| 0x3B0A | `unsafe_dispatch` | dispatch `unsafe` before `repeat_or_assignment`; run its block |
| 0x3B3C | `text_create_desc` | register a Text descriptor from `r10`/`rax`; `rbx = r9+1` |
| 0x3B6E | `check_text_capacity` | parse error when the 56-entry Text descriptor table is full |
| 0x3B80 | `io_error` | write `SABRE: io error`, ExitProcess(2) |
| 0x3BB3 | `quoted_path_copy` | copy a quoted argv[1] to 0x7408 without quotes (max 259 bytes) |
| 0xB6D0 | `argv_stub` / `argv_capture` | capture up to 16 program arguments at startup (0xB6DA..0xB840) |
| 0xB841 | `builtin_hook` | resolve `argc`/`argv` before ordinary names (0xB841..0xB894) |
| 0xB8B0 | `skip_expression_ext` | short-circuit scan that stops at a block `{` unless it is a record literal (0xB8B0..0xB9B6) |
| 0x3D00 | source | program text read from `_start` |
| 0x750C | `values_equal` | content equality for `Text` descriptors, else integer equality |
| 0x7578 | `parse_unary` | prefix `- + ! ~`, then postfix indexing |
| 0x75E4 | `parse_logic` | `||` with short-circuit |
| 0x7639 | `parse_logic_and` | `&&` with short-circuit |
| 0x768E | `skip_expression` (superseded) | dead copy; the short-circuit scan is `skip_expression_ext` at 0xB8B0 |
| 0x7701 | `len_hook` | `len(value)` builtin, reached from `resolve_name` |
| 0x7785 | `parse_logic_keep_r15` | `parse_logic` preserving `r15` across an assignment RHS or index |
| 0x7790 | `parse_select2` (superseded) | dead copy; `repeat_or_assignment` calls `parse_select3` at 0x8730 |
| 0x7848 | `values_order` | Text content ordering, else signed integer; `eax` = -1/0/1 |
| 0x78D5 | `parse_bit_or` | `|` over `parse_bit_xor`, excluding `||` |
| 0x791C | `parse_bit_xor` | `^` over `parse_bit_and` |
| 0x7959 | `parse_bit_and` | `&` over `parse_shift`, excluding `&&` |
| 0x79A0 | `parse_shift` | `<<`/`>>` over `parse_expr`; `>>` is arithmetic |
| 0x7A04 | `parse_cast` | `as` casts after a unary expression |
| 0x7A7A | `apply_cast` | truncate to the integer type width, sign- or zero-extend |
| 0x7B26 | `error_write` | write a diagnostic (rdx message, r8d length), exit (r15d code) |
| 0x7B4D | `bounds_error` | `SABRE: index out of bounds`, exit 3 |
| 0x7B65 | `div_zero_error` | `SABRE: division by zero`, exit 4 |
| 0x7B7D | `overflow_error` | `SABRE: integer overflow`, exit 5 |
| 0x7B95 | messages | the three stable diagnostic strings |
| 0x7BE0 | `bounds_check` | array base in heap, 0 <= index < length, element in heap |
| 0x7C38 | `index_apply` body (superseded) | dead copy; `index_apply_ext` at 0xB660 handles arrays and Text |
| 0x7C7E | `bounds_descend` | chained assignment: check then descend |
| 0x7C94 | `bounds_store` | element assignment: check then store |
| 0x7CA9 | `add_store` | checked `+`, trap on overflow |
| 0x7CB7 | `sub_store` | checked `-`, trap on overflow |
| 0x7CC5 | `mul_store` | checked `*`, trap on overflow |
| 0x7CD4 | `div_store` | checked `/`: zero divisor and `MIN / -1` |
| 0x7D0B | `mod_store` | checked `%`: reject a zero divisor and return zero for `-1` |
| 0x7D42 | `neg_check` | checked unary minus |
| 0x7D4C | `unwind_check` | after each statement: skip the block if stop/skip is pending |
| 0x7D7D | `heap_prepare` | array literal allocation: trap unless it fits the heap |
| 0x7DA7 | `heap_error` | `SABRE: heap exhausted`, exit 6 |
| 0x7DE0 | `parse_number2` | decimal literal, rejects a value above I64::MAX |
| 0x7E1C | `unwind_to_block` | stop/skip from a routine: leave the calling block at the call |
| 0x7E40 | `give_return` | give return site: leave the block when stop/skip is pending |
| 0x7E58 | `falloff_epilogue` | routine falls off its end: same pending-flag check |
| 0x7E70 | `routine_body_entry` | store the defer count in the call record, then parse the body |
| 0x7E87 | `block_init` (superseded) | dead copy; `parse_block` jumps to `block_init_ext` at 0x8A00 |
| 0x7EA3 | `block_loop` | statement loop after a statement (whitespace, then 0x1095) |
| 0x7EAD | `block_exit` (superseded) | dead copy; `parse_block` jumps to `block_exit_ext` at 0x8A30 |
| 0x7EBB | `run_defers` | run pending deferred blocks LIFO down to a target count |
| 0x7F01 | `defer_statement` | register `defer { ... }` and skip the block |
| 0x7F4B | `statement_dispatch` | `defer`, `unsafe`, else `repeat_or_assignment` |
| 0x7F6F | `give_statement2` | give: run the routine's defers, restore the call record, return |
| 0x8200 | `record_find` | record type name lookup |
| 0x8251 | `field_find` | field name lookup within a record type |
| 0x82C2 | `skip_type_to_semicolon` | skip a field type with bracket/parenthesis depth |
| 0x8301 | `parse_record_decl` | `record Name { field: Type; ... }` |
| 0x83E5 | `top_dispatch_ext` | routine/record/unit dispatch from `parse_top` |
| 0x841B | `record_or_resolve` (superseded) | dead code; primary dispatch is `record_variant_or_resolve` at 0x8EEE |
| 0x8453 | `record_literal_ext` | allocate a tagged record on the heap and fill its fields |
| 0x8566 | `postfix_ext` | `.field` postfix or plain return from the index body |
| 0x85DC | `assignment_dispatch_ext` | allow `.` as well as `[` after an assignment target |
| 0x85FE | `record_store_ext` (superseded) | dead copy; direct `.field = expression` store, replaced by `record_store_chain_ext` |
| 0x86C0 | `private_check_ext` | parse and ignore a `private` visibility prefix |
| 0x86F0 | `unit_paren_ext` | `()` evaluates to 0; otherwise call `parse_logic` for `(expr)` |
| 0x8710 | `match_literal_ext` (superseded) | compare select scrutinee and pattern with `values_equal`; reached only from the dead `parse_select2` |
| 0x8730 | `parse_select3` | select: `_`, literal, `true`/`false` and identifier binding patterns; the first arm is mandatory; an arm binding is scoped to its block and restored after it |
| 0x88D0 | `record_store_chain_ext` | field assignment through nested records (`a.b.c = v`): validate each record, store the last field |
| 0x89A0 | chain dispatch | after `name.field`, scans to `=`, `;`, `{`, `}`, `(` or NUL to pick assignment or expression |
| 0x8A00 | `block_init_ext` | save the scope's defer base and binding count, enter the statement loop |
| 0x8A30 | `block_exit_ext` | run the scope's deferred blocks, restore its binding count, consume `}`, return |
| 0x8A50 | `add_var_checked` | parse error when the 512-entry binding table is full, else `add_var` |
| 0x8A70 | `values_equal_ext` | pattern equality: two array-heap values compare by length and elements recursively, else `values_equal` |
| 0x8B00 | variant tables | variant count, 4 name pointers/lengths, 4 case starts/counts, case total, 16 case name pointers/lengths |
| 0x8D00 | `variant_or_private_ext` | top-level `variant` keyword dispatch, else visibility/unit |
| 0x8D2A | `parse_variant_decl` | `variant Name { Case, ... }` declaration |
| 0x8E0F | `variant_find` | variant type name lookup |
| 0x8E68 | `case_find` | case name lookup within a variant |
| 0x8EEE | `record_variant_or_resolve` | primary-position dispatch: record literal, variant path or name |
| 0x8F38 | `variant_construct_ext` | `Name.Case` tagged heap construction |
| 0x8FCD | `pattern_word_ext` | word pattern: `_`, `true`/`false`, binding or `Name.Case` path |
| 0x9046 | `variant_match_ext` | arm test: compares the scrutinee tag and case |
| 0x90AC | data | `"variant"` keyword bytes |
| 0x90B4 | data | record-literal stack trampoline |
| 0x90C0 | variant payload tables | 16 case field starts, 16 case field counts, field total, 32 field name pointers/lengths, 32 pattern entries (0x93C8..0x97C8) |
| 0x9800 | `parse_case_fields_ext` | payload field list in a variant declaration |
| 0x98C5 | `skip_variant_type` | skip a field type with balanced `()[]<>` |
| 0x9917 | `variant_field_find` | field name lookup within a case |
| 0x9999 | `parse_pattern_fields_ext` | payload fields in a pattern |
| 0x9B3D | `parse_subpattern` | literal, binding or `_` subpattern |
| 0x9C18 | `variant_construct_fields_ext` | `Name.Case(args)` heap construction |
| 0x9DB8 | `variant_payload_match_ext` | payload field matching and binding |
| 0x9EA7 | `arm_end_ext` | restore the arm's bindings after its block |
| 0x9ED0 | data | keyword bytes for `contract`, `extend`, `conforms`, `alias`, `self` |
| 0x9EF0 | `decl_dispatch_ext` | top-level declaration dispatch: contract, extend, alias, else visibility/unit |
| 0x9F70 | `skip_generic_params` | skip `<...>` generic parameters |
| 0x9FB2 | `skip_to_close_paren` | skip a parameter list with balanced brackets |
| 0xA033 | `skip_type_brace_semicolon` | skip a member type up to `;` or a block |
| 0xA0AA | `contract_member_store` | record one contract member |
| 0xA144 | `contract_find` | contract name lookup |
| 0xA1A4 | `parse_contract_decl` | `contract Name { ... }` |
| 0xA425 | `parse_alias_decl` | `alias Name = Type;` |
| 0xA459 | `parse_extend_decl` | `extend Type [conforms ...] { ... }` |
| 0xA73D | `check_conformance` | every required contract member is provided |
| 0xA85E | `method_or_field` | `.name` postfix: method dispatch or field read |
| 0xB000 | contract tables | contract names, member lists, conformance pairs, extend methods (to 0xB660) |
| 0xF343 | generics tables | routine/record/variant generic parameter counts and list spans (to 0xFB8F) |
| 0xFB90 | `scan_generic_args` | count and balance a `<...>` argument list |
| 0xFCB4 | `routine_generic_head` | routine generic parameters, then `(` |
| 0xFD24 | `record_generic_head` | record generic parameters, then `{` |
| 0xFD88 | `variant_generic_head` | variant generic parameters, then `{` |
| 0xFE17 | `skip_type_args_then_ws` | call-site `<...>` arguments before `(`, restored when not a call |
| 0xFE44 | `skip_use_type_args` | record/variant `<...>` at use sites before `{` or `.` |
| 0xFE85 | `strip_char_quote` | detour target for `strip_comments2`: skips char literals (with backslash escapes) until the closing quote or end of source |
| 0xFEE0 | `paren_enter`/`paren_exit_*` | nesting guard: detours at 0x148A, 0x86F5 and 0x14A1; depth cell at 0xFFF8, limit 512, deeper groups jump to `error_thunk` (0x1FF1) |
| 0xFF26 | `bind_colon_skip` | detour at 0x115E: allows optional whitespace before `:` in `value`/`change` binding type annotations |
| 0xFF3C | `dot_len_hook` | detour at 0x8582 (postfix_ext): `.len` on Text descriptors returns `[desc+8]`; non-Text falls through to record field lookup |
| 0xAEBF | `text_op_guards` | `check_no_text` for subtraction, multiplication, division and remainder |
| 0xAF70 | `text_concat` | checks descriptor and heap capacity, copies both inputs into the heap, registers result and updates the parser's additive accumulator |
| 0xAFDE | `is_active_text` | sets carry when `rdx` refers to a registered, aligned descriptor in the table specified by `r8`/`r9` |
| 0xFFAF | `add_dispatch` | selects integer addition, mixed-operand parse error or Text concatenation |
| 0x10000 | `file_save_content` | detour at 0x3966. Existing Text path at 0x3985, checked octet packing at 0x1006F, shared file writer at 0x398C. |
| 0x10100 | `save_bytes_scratch` | 1024 writable bytes outside the array heap, reused for each octet-array save |
| 0x10500 | `native_mode` | detour from 0x36B7 for `--native`, invokes the same argument capture as the interpreter, reads source and emits an image |
| 0x106B8 | `nativeSkip` | skips whitespace, line comments and nested block comments, diagnosing an unclosed block comment |
| 0x107BA | `nativeProgram` | checks the root unit, names, declaration mutability and final return expression |
| 0x109B9 | `nativeExpr` | precedence parser and native emission through fixed local and spill slots |
| 0x10CC8 | `nativeEmit` | copies encoded bytes, checking the end of the code region |
| 0x11000 | `nativeTargetArgs` | recognizes four native target names and records ARM64 platform selection at 0x10FF9 |
| 0x1151E | `decodeRawChar` | decodes one validated two- to four-byte UTF-8 scalar and returns to the closing quote check |
| 0x11800 | native call and flow state | entry metadata, 64 call fixups, 16 routine addresses, the initialization and reachability state at 0x11CA0, and the entry return fixup head at 0x11CB0 |
| 0x11E00 | ELF header template | copied over the PE headers for Linux, with the machine and segment alignment adjusted for AArch64 |
| 0x12000 | `nativeStatements` | compiles scoped `repeat` and `select`, restores binding counts on scope exit and patches the x64/AArch64 branch offsets |
| 0x1267B | `nativeCompileAll` | collects file-level declarations, emits the entry unit and routine bodies, resolves relative calls and builds Win64 unwind ranges |
| 0x12BE9 | `nativeBitOperator` | recognizes I32 bitwise syntax and selects x64 or AArch64 machine encodings |
| 0x12D14 | `readDiskSource` | reads into `.source` at RVA 0x15000, validates the byte count, rejects raw NUL bytes and sets the comment scan boundaries |
| 0x12DF9 | source encoding checks | shared UTF-8 validation for interpreter and native files, plus leading BOM handling |
| 0x12F50 | `moduleSaveCount` | parses the optional prefix count for `file.save` and required count for `file.saveWords` before closing the builtin argument list |
| 0x13000 | native output image | 5120-byte PE template, with a 4 KiB code section at 0x13200 and traps at 0x141D0 and 0x141E0. The ARM64 PE exit thunk is at 0x141F0. ELF emission uses the first 4608 bytes. |
| 0x14400 | `nativeRegisterParams` | recognizes `I32` parameters, evaluates call arguments and encodes register moves for Win64, System V and AArch64 |
| 0x1471F | `nativeInitRoot` | starts initialization dataflow; nearby routines update local assignment state and merge reaching paths |
| 0x14A4E | `nativeRootGiveResult` | links early entry returns to one platform exit shim; shared scope logic rejects I32 bodies with reachable fallthrough |
| 0x14B06 | `nativeSelectBegin` | tracks I32 pattern coverage and initializes arm-local bindings from the scrutinee spill |
| 0x14CDF | Windows ARM64 image support | selects Windows stack frames and output size, emits shared epilogues and sets up the PE import thunk and exception table |

The new compiler uses `rbx` as the source cursor, `r13` as the generated
code cursor, and `r14d`/`r15d` for parse recursion and spill depth. The
emitted program uses a fixed stack frame. Windows x64 frames reserve 32 bytes
of shadow space. Windows ARM64 frames link X29 and X30 and use one epilogue
per routine. ARM64 `.pdata` starts at RVA `0x2080` with 8-byte records.
ARM64 `.xdata` starts at RVA `0x2110` and describes the frame chain and
out-of-line trap code. Windows ARM64 requires ASLR. The image's base
relocation directory at RVA `0x21D0` relocates the IAT pointer used by the
exit thunk. Both PE variants import only `ExitProcess`. The ELF headers describe a single read/execute load
segment and a non-executable stack. ARM64 conditional branch offsets are
relative to the branch instruction. [Arm A64 reference](https://support.arm.com/documentation/ddi0602/2023-12/Base-Instructions/B-cond--Branch-conditionally-)

[Windows ARM64 unwind format](https://learn.microsoft.com/en-us/cpp/build/arm64-exception-handling)

Per-instruction addresses and mnemonics are in `seed.hex` itself. Function
starts are stable; addresses inside a function move when it grows.

## Extending

- Add bytes to the code cave in `.idata` (0x2A40 onward) or to the code
  spills at 0x750C, 0x7790 and 0x7B26 and wire call sites by updating their
  `rel32` displacement. Keep every instruction documented with its address.
  The `.text` section size is fixed; its remaining padding is fragmented, and
  the Text/Char/`unsafe` routines in the map already reuse some of it. Prefer
  the cave, and update the map when a documented padding gap is reused.
- When an address moves, recompute every displacement that crosses it. There
  is no assembler to do this; that is the main technical risk and the reason
  the SABRE-owned assembler is a required project deliverable.
- Keep the stack 16-byte aligned before each call and reserve 32 bytes of
  shadow space for Windows calls.
- New imports require a coherent edit of `.idata`: descriptor, ILT, IAT,
  hint/name strings and data directories.
- Update this file, STATUS.md and CHANGELOG.md in the same change.
