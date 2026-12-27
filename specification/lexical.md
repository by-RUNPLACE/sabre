# Lexical structure

Specification version 0.1.

## Source files

- Extension: `.sabre`.
- Encoding: UTF-8. A leading byte-order mark is accepted and ignored.
- Line endings: LF, CRLF and CR are all line terminators.
- A file is a sequence of Unicode scalar values. Identifiers and punctuation
  are currently restricted to ASCII; text and char literals may contain any
  Unicode scalar value.

## Trivia

Whitespace (space, tab, vertical tab, form feed, line terminators) separates
tokens and is otherwise ignored.

Comments:

```
// line comment, ends at a line terminator
/* block comment, nests */
```

Block comments nest: `/* a /* b */ c */` is one comment. An unterminated block
comment is a lexical error.

## Identifiers

```
identifier = ( letter | "_" ), { letter | digit | "_" } ;
letter     = "A" .. "Z" | "a" .. "z" ;
digit      = "0" .. "9" ;
```

`_` alone is not an identifier: it is the wildcard pattern token.

## Reserved words

Every word below is reserved and cannot be used as an identifier.

| Group | Words |
| --- | --- |
| Declarations | `unit routine value change record variant contract extend conforms alias use expose private foreign check meta` |
| Control | `give select repeat until defer within unsafe parallel stop skip` |
| Modes and receiver | `borrow mutate take self` |
| Other | `as attempt in true false` |

Library type names (`I32`, `Text`, `Maybe`, ...) are ordinary identifiers
exported by the core modules, not reserved words.

## Literals

### Integer

```
42      1_000_000
0xFF    0b1010_0011    0o755
```

Decimal, hexadecimal (`0x`), binary (`0b`) and octal (`0o`) forms. `_` may
separate digits but may not start or end the literal. Integer literals have no
type suffix; they take their type from context. Without context they default to
`I32`. A literal that does not fit its required type is a compile-time error.

### Float

```
3.5     0.25    1e9    2.5e-3
```

A float literal contains `.` or an exponent. Default type is `F64`.
The bootstrap lexer recognizes a decimal point as part of the literal
when it precedes a digit. A leading sign is an operator.

### Bool

`true`, `false`.

### Char

Single Unicode scalar value in single quotes: `'a'`, `'\n'`, `'\u{1F600}'`.

Escapes: `\n \r \t \\ \' \" \0 \u{HEX}`.

### Text

UTF-8 string in double quotes: `"hello"`. Same escapes as char.
Text literals are immutable and interned by the compiler; equality is by
content.

### Bytes

`b"..."` with the same escapes plus `\xHH`. The `b` is a literal prefix, not
an identifier. The literal type is `Bytes`.

The bootstrap lexer treats line terminators inside quoted literals as
errors and records their source spans for later decoding. An unescaped
Unicode scalar in a Bytes literal contributes its UTF-8 bytes.

### Array

`[1, 2, 3]` is an array literal. Its type is `[T; N]` where `N` is the number
of elements.

## Punctuation and operators

```
( ) { } [ ] < > , : ; . _ => ->
= == != < <= > >= + - * / % && || ! & | ^ ~ << >>
+= -= *= /= %= &= |= ^= <<= >>=
```

`->` is the return arrow. `=>` separates a `select` pattern from its arm.
`:` introduces a type or a named argument. `;` terminates declarations and
statements. Record and variant fields use `;` and `,` respectively, as shown in
the grammar.

## Naming conventions

The formatter enforces these; the compiler warns on violations.

| Entity | Convention | Example |
| --- | --- | --- |
| Record, variant, contract types | PascalCase | `ConnectionState` |
| Generic parameter | PascalCase, usually one letter | `T`, `Key` |
| Routine, method, field | camelCase | `parseExpression` |
| Local binding | camelCase | `itemCount` |
| Constant (`value` at module level) | SCREAMING_SNAKE_CASE | `MAX_BUFFER` |
| Module | lowercase, file stem | `hash_map` |
| Package | kebab-case | `sabre-json` |
| Generic parameter in docs | PascalCase | `Element` |
| File | snake_case | `type_checker.sabre` |
| Directory | snake_case | `stdlib/core` |

Variant cases are PascalCase (`Connected`, `Failed`). Acronyms are treated as
words: `HttpClient`, not `HTTPClient`; `parseUtf8`, not `parseUTF8`.
