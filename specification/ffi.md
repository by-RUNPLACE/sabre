# Foreign function interface

Specification version 0.1.

This document defines the SABRE foreign function interface (FFI): how SABRE
code declares routines and data implemented by foreign code, how SABRE values
are passed to and returned from that code, and what neither side may assume.
It expands the Foreign calls section of [`abi.md`](abi.md), the Unsafe section
of [`ownership.md`](ownership.md) and the `foreign` declaration of
[`grammar.ebnf`](grammar.ebnf).

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in
[`README.md`](README.md).

## 0. Status annotations

Every statement about the FFI is marked with one of these tags, or is a direct
quotation of an existing normative document:

| Tag | Meaning |
| --- | --- |
| [DECIDED] | Already fixed by a normative document; restated here for the FFI. |
| [PROPOSED] | New normative text introduced by this document; not yet adopted. |
| [OPEN] | Unresolved. Implementations MUST NOT assume an answer. |

## 1. Model

A foreign call crosses from SABRE code into code compiled by another
toolchain. The two sides agree only on a calling convention, a data layout and
a symbol name. SABRE's type system, ownership rules and safety guarantees stop
at the boundary [DECIDED: `ownership.md`, Unsafe].

Three consequences are normative:

1. The compiler trusts a foreign declaration. It checks the SABRE side of the
   signature and MUST NOT assume anything about the foreign implementation
   beyond that signature [PROPOSED].
2. There are no implicit conversions at the boundary. A value crosses only in
   a type that is C-compatible, and any other value MUST be converted
   explicitly first [DECIDED: `types.md` has no implicit conversions;
   `abi.md`, Foreign calls].
3. The FFI is target-specific. A declaration that is valid on one target MAY
   be rejected on another when the type or ABI has no mapping there
   [PROPOSED].

### 1.1 Terminology

The SABRE surface keyword is `foreign`. SABRE has no `extern` keyword:
`extern "ABI"` is not SABRE syntax. The SIR grammar spells a lowered foreign
declaration `extern fn` ([`sir.md`](sir.md), 10.2), and `extern` also appears in
prose about C declarations. This document uses "foreign routine" for a routine
declared inside a `foreign` block.

## 2. Declarations

### 2.1 The `foreign` block [DECIDED]

The grammar of SABRE 0.1 contains exactly one foreign form
([`grammar.ebnf`](grammar.ebnf)):

```
foreign_decl    = "foreign", text_literal, "{", { foreign_item }, "}" ;
foreign_item    = "routine", identifier, "(", [ parameters ], ")", [ "->", type ], ";" ;
```

Consequences:

- A text literal is mandatory immediately after `foreign`. The form is
  `foreign "C" { ... }`, not `foreign C { ... }`. Its meaning is discussed in
  section 2.3.
- A `foreign` block is a top-level declaration, so the optional `visibility`
  modifier applies to it: `expose foreign "C" { ... }`.
- A foreign block MAY be empty (`{ foreign_item }` is zero or more). An empty
  block declares nothing and has no effect.
- Only routines can be declared. There is no foreign `unit`, `value`, `change`,
  `record`, `variant`, `alias` or `type` item in the grammar.
- A foreign routine has no generic parameters and no body. A `self` parameter
  is syntactically possible but ill-formed (section 2.2).
- The identifier in the declaration is the linkage name. See section 6.4.

### 2.2 Signature restrictions [DECIDED]

A foreign routine is an `extern fn` in SIR. [`sir.md`](sir.md), 3.3, states
that foreign declarations use the C ABI at the boundary and have only `take`
parameters of C-compatible types. Therefore:

- `borrow` and `mutate` parameters are ill-formed on a foreign routine. The
  parameter mode is `take`, written or omitted.
- Every parameter and the return type MUST be C-compatible (section 4.1).
- An omitted return type means `Unit`, as for a SABRE routine
  [PROPOSED: restated for foreign routines].
- A `self` parameter is ill-formed: a foreign routine has no receiver type to
  resolve `self` against [PROPOSED].

[PROPOSED] Violations are reported as E3013 `foreign-signature-invalid`
(section 9).

### 2.3 ABI strings

No normative document defines the meaning of the text literal in
`foreign_decl`: it is [OPEN]. [`abi.md`](abi.md) fixes the convention for
foreign calls (the platform C ABI, exactly), but not the string. The grammar
only requires some text literal.

[PROPOSED] The text literal names the calling convention of the block. It is
required, matched exactly (case-sensitive), and shared by every routine in the
block. An unrecognized string is an error (E6002). The supported table is:

| ABI string | Applicable targets | Convention | Status |
| --- | --- | --- | --- |
| `"C"` | all | The target's C ABI: Microsoft x64 on `x86_64-windows`, System V AMD64 on `x86_64-linux` | Name [PROPOSED]; convention [DECIDED] by `abi.md` |
| `"system"` | all | Same as `"C"`: on every 64-bit SABRE target the system convention equals the C convention | [PROPOSED] |
| `"win64"` | x86-64 targets | Microsoft x64 calling convention | [PROPOSED] |
| `"sysv64"` | x86-64 targets | System V AMD64 calling convention | [PROPOSED] |
| `"Rust"` | none | No mapping. Rust's default ABI (`extern "Rust"`) is not stable and SABRE does not define it. Rust libraries are called through `"C"` (`extern "C"` on the Rust side) | [OPEN] |

[PROPOSED] Naming `"win64"` or `"sysv64"` on a target where the convention is
not available is E6003 `abi-target-mismatch`. The convention is a property of
the call, not of the object format: a `"win64"` call on `x86_64-linux` is
representable in machine code but will normally fail to link against a library
built for System V.

[OPEN] Whether the ABI string should instead name a library, or whether one
block should be able to mix conventions, is not settled. This document assumes
one ABI per block.

### 2.4 Foreign statics [PROPOSED, not in grammar 0.1]

There is no foreign data item in SABRE 0.1. The following extension is
illustrative only and is not accepted by `grammar.ebnf`:

```text
foreign "C" {
    routine getenv(name: Pointer<U8>) -> Pointer<U8>;
    value errno: I32;    // illustrative, not grammar 0.1
    change ticks: U64;  // illustrative, not grammar 0.1
}
```

[PROPOSED] A foreign item `( "value" | "change" ), identifier, ":", type, ";"`:
`value` is a read-only view and `change` is a mutable view of the foreign
object. Both require `unsafe` to access (section 7). The type MUST be
C-compatible. The SABRE compiler cannot enforce that a `value` static is
actually constant on the foreign side, so `value` restricts only SABRE writes.

### 2.5 Foreign types [OPEN]

There is no foreign type item. Opaque C types are represented with existing
SABRE declarations:

- an opaque handle as `Pointer<Unit>` or a raw pointer type;
- a C struct as a SABRE `record` with C-compatible fields;
- a C scalar alias as `alias Name = U32;` at module level.

[OPEN] Whether a dedicated opaque type declaration is needed, and whether C
unions, enums and bitfields get first-class SABRE declarations, is unresolved.

### 2.6 Visibility and names [DECIDED]

[`modules.md`](modules.md), 3.1, applies: a foreign block is private to its
module by default; `expose` makes its routines visible to importing modules as
`module.name`. `private` states the default.

- Foreign routines occupy the value namespace.
- Overloading is not allowed: one routine per name per module.
- Two foreign routines with the same name in one module, or two items in one
  namespace with one name, are E2015 `duplicate-definition`.
- Calling a routine of a non-exposed foreign block from another module is
  E2014 `private-item`.

## 3. Safety

### 3.1 Call sites [DECIDED]

Calling a routine declared in a `foreign` block requires `unsafe`
([`ownership.md`](ownership.md), Unsafe; [`semantics.md`](semantics.md),
`unsafe`). `unsafe` is a block statement:

```
unsafe {
    ExitProcess(0 as U32);
}
```

The four operations that require `unsafe` are listed in `ownership.md`: raw
pointer dereference, foreign call, unchecked array access, and integer-to-
pointer conversion. Declaring a foreign routine does not require `unsafe`;
only calling it (or accessing a foreign static, section 7) does.

[PROPOSED] A foreign call outside an `unsafe` block is E4011
`foreign-call-outside-unsafe`.

### 3.2 `safe` declarations

[DECIDED] There is no `safe` keyword in SABRE (`lexical.md` reserves no such
word) and no `safe` modifier on foreign declarations. The specified way to
offer a safe interface is a normal SABRE routine that wraps the foreign call
in an `unsafe` block. Illustrative skeleton (elided code marked `...`):

```
expose routine fileSize(path: borrow Text) -> Maybe<U64> {
    unsafe {
        ...
    }
}
```

`ownership.md` states that a safe routine may contain unsafe blocks and that
keeping its public behavior safe is the author's responsibility, documented in
the routine's contract.

[OPEN] Whether a per-declaration `safe` annotation should exist is unresolved.
Adding one would require a keyword that is currently a legal identifier, so it
is a breaking lexical change.

### 3.3 What a SABRE program may assume about foreign code [PROPOSED]

A SABRE program may assume exactly the declared signature and the named ABI.
It MUST NOT assume that foreign code:

- validates its arguments, pointer alignment, initialization or bounds;
- respects SABRE aliasing (`borrow` shared, `mutate` exclusive);
- releases resources it was given, or releases them with the SABRE allocator;
- does not retain pointers after the call;
- does not call back into SABRE;
- does not block, spawn threads or take locks;
- is thread-safe.

The programmer MUST uphold the preconditions of the declaration and document
them on the SABRE wrapper, as with any `unsafe` operation.

[PROPOSED] Reentrancy and callbacks: foreign code can call back only through a
function compiled with the C ABI. A SABRE `routine` has the SABRE ABI and MUST
NOT be handed to foreign code as a C callback. [OPEN] How a SABRE-authored
C-ABI callback is declared and defined is unresolved (section 11).

[PROPOSED] A foreign routine may be called from any SABRE thread. Values
shared between threads remain governed by `Sendable`/`Shareable`
([`ownership.md`](ownership.md)); raw pointers are neither.

### 3.4 Unwinding [PROPOSED]

SABRE has no exceptions; panics abort (`abi.md`, Unwind). A foreign frame MUST
NOT unwind into a SABRE frame: C++ exceptions, structured exceptions (SEH),
`longjmp` and similar mechanisms crossing a SABRE frame are undefined
behavior. Foreign code that can throw MUST catch at its boundary and return an
error value.

A foreign routine declared with return type `Never` MUST NOT return; if it
does, behavior is undefined.

## 4. Type mapping and calling conventions

### 4.1 C-compatible types [DECIDED]

[`abi.md`](abi.md), Foreign calls, admits only: integers, floats, `Bool` (as a
1-byte integer), `Char` (as `u32`), raw pointers, `Unit`, and records of those.
`Text` MUST be converted explicitly to a pointer for C APIs.

Therefore variants, contract objects, `Bytes`, slices and function values are
not C-compatible as themselves. Records containing `Text`, `Bytes`, a slice, a
variant or a contract object are not C-compatible either.

### 4.2 Scalars [PROPOSED mapping; sizes and layouts DECIDED by `abi.md`]

| SABRE | C type | Win64 class | SysV class |
| --- | --- | --- | --- |
| `Bool` | `_Bool` (1 byte) | INTEGER | INTEGER |
| `I8`/`U8` | `int8_t`/`uint8_t` | INTEGER | INTEGER |
| `I16`/`U16` | `int16_t`/`uint16_t` | INTEGER | INTEGER |
| `I32`/`U32` | `int32_t`/`uint32_t` | INTEGER | INTEGER |
| `I64`/`U64` | `int64_t`/`uint64_t` | INTEGER | INTEGER |
| `I128`/`U128` | `__int128`/`unsigned __int128` (SysV); no MSVC type on Win64 | [OPEN] | INTEGER pair |
| `F16` | no fixed C type: `_Float16` is optional and absent from MSVC | [OPEN] | [OPEN] |
| `F32` | `float` | SSE | SSE |
| `F64` | `double` | SSE | SSE |
| `Char` | `uint32_t` | INTEGER | INTEGER |
| `Pointer<T>` | `T*` | INTEGER | INTEGER |
| `Unit` (argument) | `void` | omitted | omitted |
| `Unit` (return) | `void` | none | none |
| `Never` (return) | `void`, declared noreturn | no return | no return |

The exact extension of values narrower than a register (zero- or sign-
extension, undefined upper bits) is the platform C ABI's rule. SABRE adds no
guarantee of its own; a conforming implementation MUST follow the target ABI.

[DECIDED] `Bool` values other than 0 and 1 are invalid in SABRE (`abi.md`). A C
callee that returns any other value as `Bool` produces an invalid SABRE value.
The same applies to `Char`: an out-of-range or surrogate `u32` is not a
Unicode scalar value.

### 4.3 Text, Bytes and slices

[DECIDED] `Text` is `{ Pointer<U8> data, U64 length }` (`abi.md`) and MUST be
converted explicitly to a pointer for C APIs. Text is not NUL-terminated by
the language; the runtime appends a terminator when it hands a string to a C
API (`abi.md`).

[PROPOSED] The rules for `Text` at the boundary:

- `Text` itself MUST NOT be a parameter or return type of a foreign routine
  [DECIDED by the C-compatible list].
- To pass text to C, the SABRE side converts it to `Pointer<U8>` explicitly.
  The pointer is valid only while the `Text` owner lives, and, for a
  NUL-terminated C string, only for the duration of the call unless the
  runtime documents a longer-lived copy.
- Foreign code MUST NOT free, mutate or retain the text data. `Text` is
  immutable and shared; a copy copies pointer and length, not the bytes
  ([`types.md`](types.md)).
- The exact conversion routine and the ownership of a NUL-terminated temporary
  are [OPEN] (they belong to the runtime and standard library).

`Bytes` and `[T]` have the same 16-byte descriptor shape but are not in the
C-compatible list. [PROPOSED] To pass them to C, pass `Pointer<T>` plus a
length parameter, or a SABRE `record` with pointer and length fields. There is
no array-to-pointer decay in SABRE.

### 4.4 Fixed arrays

[PROPOSED] `[T; N]` is an aggregate of `N` elements, not a C array parameter.
A foreign parameter of type `[T; N]` means a C parameter of a struct type
containing `T[N]`, passed by value. To match a C parameter of type `T*`,
declare `Pointer<T>`; to match `T a[N]`, declare `Pointer<T>` as well because C
adjusts array parameters to pointers. `T` MUST be C-compatible.

### 4.5 Records

[DECIDED] Records are laid out in declaration order with natural alignment
and tail padding (`abi.md`, Records). For C-compatible field types this is the
C struct layout, and a SABRE record is passed as the corresponding C struct.
Records with non-C-compatible fields are rejected at the boundary.

[OPEN] Packed structs (`#pragma pack`), bitfields and C unions have no SABRE
representation and no defined mapping.

### 4.6 Variants and contract objects

[DECIDED] Variants are not in the C-compatible list: a SABRE variant has a
4-byte tag and a payload union (`abi.md`), which is not a C type. A C `enum`
maps to an integer type, not to a SABRE variant. A contract object is a fat
pointer `{data, table}` and is not C-compatible.

[OPEN] Whether SABRE will define explicit representations (for example a
record mirroring a C tagged union) is unresolved. Until then, a program must
construct such a record and reinterpret it manually in `unsafe` code.

### 4.7 Function pointers [PROPOSED]

A SABRE function type `routine(A) -> B` is a function value, not a raw
pointer. It is not in the C-compatible list. [PROPOSED] A function value is
C-compatible only when:

- every parameter and the return type is C-compatible;
- the type has no `borrow`/`mutate` modes;
- the function it refers to was compiled with the C ABI, which in SABRE means
  it is a routine declared in a `foreign` block.

It is then passed as a C function pointer (a pointer-sized INTEGER). A
SABRE `routine` MUST NOT be converted to a C function pointer: only routines
declared in a `foreign` block have the C ABI. Calling through the pointer is an
unsafe operation. [OPEN] The source syntax for obtaining the function value and
the SIR form for a C-ABI indirect call are not defined: `call.indirect` is
specified with the SABRE ABI (`sir.md`, 5.1).

### 4.8 Argument registers

[DECIDED by `abi.md` and the target documents]

| | Win64 | System V AMD64 |
| --- | --- | --- |
| Integer/pointer args | `rcx`, `rdx`, `r8`, `r9`, then stack | `rdi`, `rsi`, `rdx`, `rcx`, `r8`, `r9`, then stack |
| Float args | `xmm0`-`xmm3`, then stack | `xmm0`-`xmm7`, then stack |
| Integer return | `rax` | `rax`/`rdx` |
| Float return | `xmm0` | `xmm0`/`xmm1` |
| Shadow space | 32 bytes, caller | none |
| Stack alignment before `call` | 16 | 16 |
| Red zone | none | 128 bytes, callee |

Each class has its own register sequence: an `I32`, then an `F64`, then an
`I32` uses the first integer register, the first XMM register and the second
integer register respectively.

Hidden return pointers count as arguments: on Win64 the hidden pointer is
`rcx`; on SysV it is `rdi`. They consume the first integer slot and shift the
other integer arguments.

Stack arguments on Win64 are placed right to left above the 32-byte shadow
space; the fifth integer argument is at `[rsp+40]` on entry
([`../targets/windows-x64/target.md`](../targets/windows-x64/target.md)). On
SysV, the first stack argument is at `[rsp+8]` on entry (the return address is
at `[rsp]`).

### 4.9 Aggregate passing and return

`abi.md`'s SABRE aggregate rules apply to SABRE-internal calls only. Foreign
calls use the C ABI "exactly" (`abi.md`), and the two differ. In particular,
the SABRE rule "aggregates larger than 16 bytes are passed by pointer" does
not hold on System V, where such aggregates are passed on the stack by value.

**Microsoft x64 (Win64)** [DECIDED by the platform ABI]:

1. An aggregate of 1, 2, 4 or 8 bytes is passed as an integer of that size in
   the next integer register, regardless of its field types. A record of two
   `F32` fields is passed in an integer register, not in `xmm0`.
2. Any other aggregate is copied to caller-allocated storage and its address
   is passed in the next integer register. The callee receives its own copy.
3. An aggregate of 1, 2, 4 or 8 bytes is returned in `rax`. Any other
   aggregate is returned through a hidden first argument; the callee returns
   that pointer in `rax`.
4. A scalar `F32`/`F64` uses an XMM register; an aggregate never does (there
   are no SABRE vector types).

**System V AMD64** [DECIDED by the platform ABI]:

1. An aggregate is classified eightbyte by eightbyte. Each eightbyte is
   INTEGER (integers, pointers), SSE (floats) or MEMORY.
2. An aggregate larger than 16 bytes, or with an unaligned field, or with any
   MEMORY eightbyte, is passed in memory: on the stack, by value.
3. Otherwise each eightbyte takes the next register of its class: up to two
   INTEGER or SSE registers. After the merge rules, INTEGER wins over SSE
   within an eightbyte.
4. Return: up to two eightbytes in `rax`/`rdx` or `xmm0`/`xmm1`; a MEMORY
   return uses a hidden pointer in `rdi`, returned in `rax`.

Examples:

| SABRE value | Win64 | SysV |
| --- | --- | --- |
| `record F32Pair { a: F32; b: F32; }` (8 bytes) | INTEGER register | `xmm` |
| `record D { d: F64; }` (8 bytes) | INTEGER register | `xmm` |
| `record Pair64 { a: U64; b: U64; }` (16 bytes) | pointer to copy | two INTEGER registers |
| `record Mixed { d: F64; i: U64; }` (16 bytes) | pointer to copy | `xmm` + INTEGER register |
| `[U64; 3]` (24 bytes) | pointer to copy | stack, by value |
| `record Descriptor { p: Pointer<U8>; n: U64; }` (16 bytes) | pointer to copy | two INTEGER registers |

The last row is why `Text` is not passed as its descriptor: on Win64 a
16-byte descriptor is passed by pointer, while on SysV it is passed in two
registers.

### 4.10 Variadic argument promotions

[PROPOSED] Variadic arguments follow the C ABI's default argument promotions:
`F32` is promoted to `F64`, and integer types narrower than `I32` to `I32`
(or `U32`). SABRE has no implicit conversions, so the source MUST write the
promoted type (for example `x as F64`) or the compiler rejects the call
(section 5).

## 5. C variadic functions

### 5.1 Declaration [PROPOSED, not in grammar 0.1]

`...` is not a SABRE token (`lexical.md`, Punctuation) and the `foreign_item`
production has no variadic form. A proposal is:

```text
// Illustrative only: not accepted by grammar 0.1.
foreign "C" {
    routine printf(format: Pointer<U8>, ...) -> I32;
}
```

This requires changes to `grammar.ebnf`, `lexical.md` and this document. The
rules, if adopted:

- `...` appears only as the last parameter of a foreign routine, after at
  least one fixed parameter.
- The fixed parameters follow section 4.
- Only scalar types that are valid after C default promotions are allowed in
  the variadic tail: `I32`, `U32`, `I64`, `U64`, `F64`, `Pointer<T>`. `F32`,
  `Bool`, `I8`, `I16`, `U8`, `U16`, `Text`, records and variants are rejected
  until a promotion rule is specified for them.
- The callee is responsible for reading the correct types with its `va_arg`
  or equivalent; SABRE cannot check this.

### 5.2 Calls [PROPOSED]

A call to a variadic foreign routine MUST:

- set `%al` to the number of vector registers used, on System V AMD64;
- duplicate each floating-point argument in the corresponding integer
  register, on Win64 (Microsoft x64 varargs rule);
- reserve shadow space and align the stack as for any Win64 call;
- apply the promotions of section 4.10.

The first three are platform ABI rules, not SABRE choices.

### 5.3 Definitions [OPEN]

A SABRE `routine` cannot be the target of a C variadic call: SABRE routines use
the SABRE ABI (`abi.md`). Defining a C-ABI variadic function in SABRE would
require a C-ABI entry declaration, a `va_list` type and `va_arg` support. None
is specified.

### 5.4 `va_list` [OPEN]

Constructing or consuming a `va_list` in SABRE is not specified. The
representations differ:

- Win64: `va_list` is `char*` (one pointer).
- System V AMD64: `va_list` is an array of one 24-byte structure
  (`gp_offset`, `fp_offset`, `overflow_arg_area`, `reg_save_area`).

Calling a variadic function such as `printf` needs only the call-side rules of
section 5.2. Calling `vprintf`-style functions, or writing a variadic
function, needs `va_start`/`va_arg` intrinsics that spill the argument
registers exactly as the ABI requires. Until such intrinsics are specified,
the FFI cannot support them.

## 6. Linking

### 6.1 Native libraries [OPEN]

There is no syntax in SABRE 0.1 that names a native library. The `foreign`
block's text literal is proposed to name the ABI (section 2.3), not a library,
and the package manifest schema 1 has no field for native libraries
([`tooling.md`](tooling.md)); unknown manifest fields are an error. How a
program causes a library to be linked is unresolved. Options, none adopted:

1. a manifest field (requires a schema change);
2. a command-line option to `sabre build`;
3. the ABI string doubles as a library name (conflicts with section 2.3);
4. a per-target default set of system libraries.

### 6.2 Link names [OPEN]

A `link_name` override for a symbol is not specified. The declared identifier
is the only name available. Because SABRE identifiers are ASCII letters,
digits and `_` (`lexical.md`), C symbols containing `$`, `.` or `@` cannot be
declared directly. On x86-64 Windows, C functions are undecorated (no leading
underscore, no `@n` suffix), so most system functions are spellable; on
Linux x86-64, C symbols are also undecorated. A library whose export is not a
valid SABRE identifier needs a link-name mechanism that does not exist yet.

### 6.3 Attributes

SABRE has no attribute syntax, so there is no `#[link(...)]` equivalent
[DECIDED by `grammar.ebnf`]. Any link metadata must come from outside the
source text (section 6.1).

### 6.4 Symbol names and mangling [DECIDED]

[`abi.md`](abi.md), Symbol names: SABRE symbols are mangled as
`sbr$<package>$<module path>$<name>[ $<instantiation hash> ]`; foreign symbols
are not mangled.

- The identifier in a foreign declaration is the exact linkage name. A
  foreign routine named `ExitProcess` references the symbol `ExitProcess`,
  byte for byte.
- `expose` changes only SABRE-level visibility (`module.name`). It MUST NOT
  mangle the foreign linkage name.
- SABRE names and foreign names live in separate spelling spaces: a SABRE
  routine is always `sbr$...`, so it never collides with an ordinary C name.
- The linker resolves foreign symbols by exact name, case-sensitively
  [PROPOSED]. Two declarations of one name with different signatures in the
  linked program are a programmer error that the linker cannot detect; only
  the name is visible to it.

### 6.5 How the linker gets these names

[PROPOSED] The object file records each foreign routine as an undefined
external symbol with its exact name. The ABI string selects how the call is
generated; it does not change the symbol name. The linker resolves it against:

- import libraries or DLL exports on PE32+ (`abi.md`, Executable images;
  `KERNEL32.dll` and others through the IAT);
- shared objects selected by the link configuration on ELF64 (dynamic linking
  is a linker option; static is the default);
- static libraries, in the usual archive order.

An unresolved symbol is E6001 `unresolved-symbol` (existing). The PE import
descriptor, ILT, IAT and hint/name entries are the mechanism the stage0 seed
already contains by hand (section 10); a SABRE linker must generate them
(`linker/src/imports.sabre` defines their layout constants).

## 7. Statics and thread-locals

### 7.1 Statics [PROPOSED]

If foreign statics are adopted (section 2.4):

- Reading or writing one requires `unsafe`, like a foreign call.
- `value s: T;` permits reads only in SABRE; `change s: T;` permits reads and
  writes. Foreign code can change either at any time, so a `value` read is a
  snapshot, not a stable constant.
- On PE32+, a data import is reached through an import address table slot; the
  address is not a link-time constant and depends on the loaded module
  [PROPOSED].
- On ELF64, the address comes from the GOT for dynamically linked symbols and
  is a link-time constant only for a static executable [PROPOSED].
- The type MUST be C-compatible.

### 7.2 Thread-locals [OPEN]

[PROPOSED] No SABRE declaration can express a foreign thread-local
(`_Thread_local`, `__declspec(thread)`). A thread-local MUST NOT be declared as
an ordinary foreign static: the linker name resolves to a TLS symbol, and a
plain load would read the wrong address. [OPEN] Supporting TLS requires a
target TLS model (initial-exec or general-dynamic on ELF, the Windows TLS
index), which is not specified. The runtime's own thread support is not
implemented either (`runtime/README.md`).

[OPEN] Workaround until then: call a foreign function that returns the value,
rather than reading the TLS variable.

SABRE itself has no thread-local or module-level mutable state: `semantics.md`
makes module-level `change` an error. Only foreign TLS is in question.

## 8. Ownership and memory

### 8.1 Rule [PROPOSED]

Memory allocated on one side is released on the same side, with the same
allocator. Ownership crosses the boundary only when both sides agree on the
allocator in the declaration's contract.

| Memory | Allocated by | Released by | Rule |
| --- | --- | --- | --- |
| Borrowed SABRE storage | SABRE owner | SABRE owner after the borrow ends | Foreign code MUST NOT free or retain it beyond the call unless the owner is kept alive. |
| SABRE heap (`allocate`) | SABRE runtime | `release(ptr, size, alignment)` | Foreign code MUST NOT call the C allocator's `free` on it. |
| C heap (`malloc`, `HeapAlloc`) | Foreign code | the matching C deallocator | SABRE MUST NOT call `release` on it. |
| Foreign static or TLS | Foreign module | Nobody | Not owned by SABRE. |

The SABRE runtime allocates with `VirtualAlloc`/`VirtualFree` on Windows and
`mmap`/`munmap` on Linux (`abi.md`, Runtime interface), not with the C heap.
Mixing allocators is undefined behavior.

### 8.2 Text passing

Text is a primitive and therefore `Copy` ([`ownership.md`](ownership.md)):
passing it copies the descriptor and never transfers the bytes.

- Borrowed, NUL-terminated pointer: valid for the call; C code that keeps it MUST copy it.
- Length-delimited pointer plus length: valid while the `Text` owner lives.
- Foreign code MUST NOT mutate the bytes (they are immutable) or free them.
- A `Text` returned from foreign code is not possible directly: `Text` is not
  C-compatible. Constructing a `Text` from foreign memory is [OPEN] and
  requires a runtime constructor with a defined release policy. Until then,
  do not wrap `malloc` memory in `Text`.

### 8.3 No automatic conversion

[PROPOSED] The FFI performs no conversions. In particular there is no
implicit `Text` to `char*`, array decay, `Bytes` to pointer, slice to
pointer+length, or function name to function pointer. Integer-to-pointer
conversion is `unsafe` and explicit (`ownership.md`).

### 8.4 `take` parameters

A foreign parameter is `take` (section 2.2). For a non-`Copy` type the value
moves into the call and the foreign callee becomes its owner. The callee MUST
release it with the SABRE allocator if it was SABRE-allocated. A foreign
callee that simply drops it leaks; one that calls the C deallocator on it is
undefined.

## 9. Diagnostics

Existing identifiers are named in [`diagnostics.md`](diagnostics.md) or in
another normative document. Proposed identifiers must be added to the catalog
before use.

| ID | Name | Meaning | Status |
| --- | --- | --- | --- |
| E1001 | `unexpected-token` | Malformed `foreign` block or item; a `foreign` item that is not `routine` in 0.1. | existing |
| E2014 | `private-item` | A foreign routine of a non-exposed block referenced from another module. | existing (`modules.md`) |
| E2015 | `duplicate-definition` | Two foreign routines, or two items, with one name in one namespace and module. | existing (`modules.md`) |
| E3001 | `type-mismatch` | An argument or result does not match the declared foreign signature. | existing |
| E4001-E4004 | ownership | Moved or borrowed value used incorrectly at a call. | existing |
| E6001 | `unresolved-symbol` | The linker cannot resolve a foreign symbol. | existing |
| E8003 | `const-eval-unsupported` | A foreign call appears in a constant expression. | existing (`const-eval.md`) |
| E3013 | `foreign-signature-invalid` | A foreign parameter or return type is not C-compatible, a parameter is `borrow`/`mutate`, or a parameter is `self`. | proposed |
| E4011 | `foreign-call-outside-unsafe` | A foreign call (or foreign static access) occurs outside `unsafe`. | proposed |
| E6002 | `unknown-abi` | The ABI string is not in the supported table. | proposed |
| E6003 | `abi-target-mismatch` | The ABI is not available on this target. | proposed |
| E6004 | `native-library-not-found` | A native library named by the build configuration cannot be found. | proposed |

[OPEN] The exact identifier for a duplicate linkage name across modules and
for a foreign declaration whose symbol cannot be spelled as a SABRE
identifier.

## 10. Implementation status

State at specification version 0.1, from [`../STATUS.md`](../STATUS.md) and the
repository.

| Feature | State | Evidence |
| --- | --- | --- |
| stage0 PE imports | TESTED | 7 KERNEL32 functions imported through the hand-built IAT |
| SABRE `foreign` declarations | NOT IMPLEMENTED | stage0 rejects `foreign`; no compiler exists |
| `unsafe` blocks | PARTIAL | stage0 parses and runs the block; no unsafe-only operation exists yet |
| Foreign call codegen | NOT IMPLEMENTED | no compiler |
| Linker import generation | PARTIAL | `linker/src/emit.sabre` writes a fixed import table (GetStdHandle, WriteFile, ExitProcess); the helper units are layout constants only |
| Runtime C support | NOT IMPLEMENTED | `runtime/README.md` |

### 10.1 The stage0 seed

The hand-encoded PE32+ seed (`bootstrap/stage0/seed.hex`) imports exactly seven
functions from `KERNEL32.dll`, through its own import table at RVA 0x2000 (ILT
0x3C00, IAT 0x3C40):

| IAT RVA | Function |
| --- | --- |
| 0x3C40 | `GetStdHandle` |
| 0x3C48 | `WriteFile` |
| 0x3C50 | `ExitProcess` |
| 0x3C58 | `GetCommandLineA` |
| 0x3C60 | `CreateFileA` |
| 0x3C68 | `ReadFile` |
| 0x3C70 | `CloseHandle` |

These imports are used by the seed's machine code for console and file I/O.
They are not declared in SABRE source and are not a SABRE FFI: the seed is a
hand-built executable, not a compiler, and its import directory is edited by
hand. `bootstrap/stage0/README.md` documents the layout.

### 10.2 SABRE-level `foreign`

stage0 does not parse `foreign` declarations; they are rejected
(`tests/spec/README.md`, "Blocked by stage0"). No `.sabre` file in the
repository contains a `foreign` block. `STATUS.md` records that stage0 has no
pointers (its `unsafe` blocks parse and run but grant no unsafe-only
operation), and `modules.md` records that it has no module resolution. What exists is specified only: the
`foreign` grammar production, the C-ABI rule (`abi.md`), the unsafe-call rule
(`ownership.md`), block visibility (`modules.md`), the SIR `extern fn`/`call.foreign`
forms, and the const-eval rejection (E8003).

## 11. Open questions

1. **ABI string meaning.** Is the text literal an ABI name, a library name, or
   both? This document proposes an ABI name.
2. **ABI table membership.** Are `"system"`, `"win64"`, `"sysv64"` and any
   `"Rust"` mapping adopted? What is the error for an unknown string?
3. **Native library declaration.** Manifest field, command-line option,
   source syntax, or target defaults? None exists today.
4. **Link names.** How is a symbol that is not a valid SABRE identifier
   declared?
5. **Foreign statics.** Is the proposed `value`/`change` item adopted? How is
   the address lowered on PE and ELF?
6. **Thread-locals.** Is foreign TLS support required, and with which TLS
   model per target?
7. **Variadics.** Grammar for `...`, allowed tail types, and the promotion
   rule.
8. **`va_list`.** Which intrinsics expose `va_start`/`va_arg`/`va_end`?
9. **C-ABI callbacks.** How does SABRE declare and define a function with the
   C ABI that foreign code may call, and how is it called indirectly?
10. **`safe` foreign declarations.** Is a `safe` annotation added, given that
    `safe` is currently a legal identifier?
11. **`I128`/`U128` and `F16`.** What are their C mappings on each target?
    Win64 has no MSVC 128-bit integer type and no standard half type.
12. **C unions, enums and bitfields.** Are explicit SABRE representations
    added, or is manual `unsafe` reinterpretation the only route?
13. **`Text` construction from foreign memory.** Which runtime constructor,
    and which release policy?
14. **Duplicate foreign declarations.** Should two declarations of one
    linkage name with different signatures be diagnosed before linking?
