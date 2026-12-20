# Debug information

Specification version 0.1.

This document specifies the debug information the SABRE compiler emits for
SABRE code, and the conventions that SABRE debuggers, profilers and crash
symbolizers consume. It extends [`abi.md`](abi.md) §Debug information and
depends on [`mangling.md`](mangling.md), [`runtime.md`](runtime.md) §9.1,
[`../targets/windows-x64/target.md`](../targets/windows-x64/target.md) §Unwind,
[`editor.md`](editor.md) §10 and [`incremental.md`](incremental.md) §8.

Implementation state: no SABRE compiler, object writer, linker, debugger or
profiler exists ([`../STATUS.md`](../STATUS.md)). Nothing in this document is
implemented. §15 records what the stage0 seed contains today.

This document does not define the Debug Adapter Protocol or the debugger's
request outline ([`editor.md`](editor.md) §10), the DWARF or CodeView formats
themselves, or the PDB container format. It defines which parts of those
formats SABRE uses, what SABRE emits into them, and the rules the output must
satisfy.

## 0. Markers

Every normative point carries one marker, with the meaning used in
[`mangling.md`](mangling.md) §0, [`runtime.md`](runtime.md) §0 and
[`editor.md`](editor.md) §1.1:

- **[DECIDED]** - normative. It is stated by an existing normative document or
  follows directly from one. The source is named. An implementation MUST
  follow it.
- **[PROPOSED]** - a concrete design recorded for review. It is not normative,
  may change, and MUST NOT be treated as a compatibility promise.
- **[OPEN]** - unresolved. The `D` numbers refer to §16. An implementation
  MUST NOT assume an answer.

`MUST`, `MUST NOT`, `SHOULD`, `SHOULD NOT` and `MAY` are used as in RFC 2119.
Inside a [PROPOSED] item they describe the proposal, not a requirement.

## 1. Scope and terms

### 1.1 Terms

| Term | Meaning |
| --- | --- |
| compile unit (CU) | One debug information unit, normally one SIR module after meta expansion and monomorphization ([`sir.md`](sir.md) §3.1). |
| DIE | Debugging information entry: one DWARF record (tag, attributes, children). |
| line table | The mapping from code addresses to source file, line, column and flags. |
| discriminator | A line-table value that distinguishes several source constructs lowered onto one source line. |
| linkage name | The mangled SABRE symbol, or the exact foreign name ([`mangling.md`](mangling.md) §1). |
| pretty name | The source-level name, for example `parse` or `Pair<I32>.map`. |
| CodeView | The Windows debug record format stored in COFF `.debug$S` and `.debug$T`. |
| PDB | Program Database: the Windows container that the linker writes for CodeView records. |
| unwind information | `.pdata`/`.xdata` on PE32+, `.eh_frame`/`.debug_frame` on ELF64: data for computing a frame's CFA and restoring registers. |
| CFA | Canonical frame address: the stack pointer value at the call site, used as the base of frame-relative locations. |
| location list | A variable's location as a function of the program counter. |
| frame | One activation record. A physical frame is on the machine stack; a logical frame is a source-level call or a suspended coroutine state. |
| suspend point | An `await` or `yield` point ([`async.md`](async.md) §5.1). |
| expansion site | The source location of the `meta` call or `meta` block that produced a declaration ([`modules.md`](modules.md) §5). |

### 1.2 Scope

[DECIDED, `abi.md`, Debug information] The compiler emits DWARF v5 line tables
and type information in a dedicated debug section. Release builds may strip
it. The format is a standard data format, not an implementation language.

[DECIDED, `tooling.md`, Debugger and profiler] `sabre-debug` consumes DWARF
line tables and type information. On Windows it uses the Debug API; on Linux,
`ptrace`. `sabre-prof` is a sampling profiler using the same symbols.

[PROPOSED] This document covers:

- the debug formats and containers per target, and what an object file
  carries;
- the debug levels and the flags that select them;
- the mapping from SABRE source spans to debug line entries;
- type, variable, function and coroutine descriptions;
- unwind records, which are not debug information but are required by
  debuggers;
- profiling and coverage requirements;
- determinism of the emitted sections.

It does not cover the DAP outline or the debugger's user interface.

## 2. Goals and non-goals

[PROPOSED] The debug information MUST support:

- breakpoints at a source file and line, and at a function;
- stepping into, over and out of source constructs, including inlined
  routines;
- inspection of parameters, locals, record fields, variant payloads, `Text`
  and slice contents, and contract objects;
- a backtrace of physical frames, inline chains and, where reconstructable,
  suspended coroutine frames;
- symbolization for the sampling profiler and line/region coverage;
- deterministic, reproducible output.

[DECIDED, `README.md`, Conformance keywords] A conforming compiler MUST NOT
silently change program semantics. Debug information is metadata: it MUST NOT
add, remove or reorder executable instructions, extend or shorten object
lifetimes, suppress moves or drops, change data layout or the ABI, or change
program behavior.

[PROPOSED] The priority rule is: never emit a wrong location or a wrong type.
Omit an item or mark it unavailable instead. A debugger that shows nothing is
correct; one that shows a stale value is not.

Non-goals for 0.1: reverse or time-travel debugging, live code patching,
expression evaluation that can run SABRE code ([OPEN, `editor.md` S12]),
defining a PDB writer, and defining the DAP schema.

## 3. Formats and containers

### 3.1 Specified formats

[DECIDED, `abi.md`] DWARF v5 line tables and type information are the
specified debug information, in a dedicated debug section. No target
exception is stated. No SABRE document specifies PDB:
[`editor.md`](editor.md) §10.6 (proposed) leaves whether the Windows toolchain
emits PDB, converts DWARF, or the adapter reads DWARF directly as [OPEN] S13,
and proposes that the adapter MUST NOT require a PDB to debug a DWARF build.

[PROPOSED] The format per target is:

| Target | Object | Debug information | Unwind | Names |
| --- | --- | --- | --- | --- |
| `x86_64-linux` | ELF64 | DWARF v5 in `.debug_*` | `.eh_frame` | `.symtab` |
| `x86_64-windows` | COFF / PE32+ | DWARF v5 (decided) or CodeView in a PDB (proposed) | `.pdata`/`.xdata` | COFF symbols, PDB |

[OPEN] D1: the Windows choice. Adopting CodeView/PDB for PE would revise the
DWARF sentence of [`abi.md`](abi.md) and interact with [`editor.md`](editor.md)
S13.

### 3.2 ELF64 and DWARF

[PROPOSED] An ELF64 object carries these non-allocated sections:
`.debug_abbrev`, `.debug_info`, `.debug_line`, `.debug_str`,
`.debug_line_str`, `.debug_str_offsets`, `.debug_addr`, `.debug_rnglists` and
`.debug_loclists`. `.debug_aranges`, `.debug_names` and `.debug_frame` are
optional. `.eh_frame` is allocated. Each `.debug_*` section has ELF
relocations in the object; the linker resolves them.

[PROPOSED] SABRE emits no `.debug_macro` or `.debug_macinfo` section. SABRE has
no textual macro system; `meta` is the macro namespace and runs in the
compiler ([`modules.md`](modules.md) §5). There is also no `.debug_types`
section: DWARF 5 places type units in `.debug_info`. Split DWARF, compressed
debug sections and `.debug_names` are [OPEN] D17.

[PROPOSED] `DW_AT_language` has no assigned value for SABRE in DWARF 5. The
compiler uses a value in the DWARF user extension range; the exact value is
[OPEN] D17. It MUST NOT claim a language SABRE is not.

[PROPOSED] `DW_AT_producer` is a fixed string of the form
`SABRE sabrec <version>`, with no host name, user, path or timestamp.

### 3.3 PE32+ and CodeView/PDB

[DECIDED, `abi.md`, Executable images] The PE32+ image has `.text`,
`.rdata`, `.data`, `.pdata` (unwind, if used), `.idata` (imports), and no C
runtime.

[PROPOSED] If CodeView is adopted for Windows:

- each COFF object carries `.debug$S` (symbols, line information, file table,
  string table) and `.debug$T` (type records);
- the linker writes a PDB next to the image, named `<output stem>.pdb` by
  default;
- the PE image carries a debug directory (data directory index 6) with an
  `IMAGE_DEBUG_TYPE_CODEVIEW` entry holding an RSDS record: signature `RSDS`,
  a GUID, an age, and the NUL-terminated PDB path; and an
  `IMAGE_DEBUG_TYPE_REPRO` entry when the build is reproducible;
- the PDB path is relative, never absolute (§5.5);
- `.pdata` and `.xdata` stay in the image; they are not debug information and
  are not moved into the PDB;
- `.debug$P` (precompiled headers) is not used.

[PROPOSED] If both DWARF and CodeView are emitted, they describe the same
program and the adapter prefers DWARF, per [`editor.md`](editor.md) §10.6. The
cost (two encoders, two consumers) is why D1 is open.

### 3.4 What an object file carries

| Artifact | Contents |
| --- | --- |
| ELF64 object | `.text`, `.data`, `.rodata`, `.bss`, `.debug_*`, `.eh_frame`, `.rela.debug_*`, `.symtab` |
| ELF64 image | The same debug sections unless stripped, `.symtab` (unless stripped), `.eh_frame` |
| COFF object | `.text`, `.rdata`, `.data`, `.pdata`, `.xdata`, `.debug$S`, `.debug$T`, COFF symbol table |
| PE32+ image | `.text`, `.rdata`, `.data`, `.pdata`, `.xdata`, `.idata`, the debug directory, optionally a `.debug` section holding the RSDS record |
| PDB | Symbols, types, line information, file table; source index optional |

[PROPOSED] Final code addresses and the PDB GUID are produced by the linker,
not by the compiler; objects carry relocations and symbolic references.

### 3.5 Stripping

[PROPOSED] `--strip-debug` removes `.debug_*`, `.debug$S`, `.debug$T`, the PDB
reference (the CodeView debug directory entry) and the PDB file, but keeps
`.pdata`/`.xdata`/`.eh_frame`, the symbol table and the code. `--strip-all`
additionally removes the symbol table. Stripping is a deterministic function
of its input. A release profile with `debugInfo: false`
([`tooling.md`](tooling.md), Package manifest) emits no debug information in
the first place; stripping is not how the profile is implemented.

## 4. Debug levels and flags

### 4.1 Levels

[PROPOSED] Three levels exist:

| Level | Contents |
| --- | --- |
| `none` | No debug sections and no PDB. Unwind information and the symbol table are still emitted. |
| `line-tables` | File table, line table with discriminators and statement flags, function names and address ranges. No type DIEs, no variable locations, no inline chain, no call sites. |
| `full` | Everything in this document: line tables, type descriptions, variable locations, inline chains, call sites, coroutine descriptions and the SIR mapping if enabled. |

[PROPOSED] `line-tables` includes a minimal `.debug_info` (one CU and
`DW_TAG_subprogram` entries with names and ranges) so that a consumer can name
functions without the ELF symbol table; the exact section set is [OPEN] D2.
`none` still has COFF/ELF symbols, which are not debug information.

### 4.2 Existing manifest value

[DECIDED, `tooling.md` and `packages.md` §3.7] A profile has an `optimize`,
`debugInfo` and `overflow` setting. The manifest examples use
`"debugInfo": true` for `debug` and `false` for `release`, both booleans.

[PROPOSED] Boolean mapping: `false` means `none`, `true` means `full`.
`line-tables` is reachable only through a command-line flag in 0.1. Making
`debugInfo` a string enum would be a manifest schema change and is [OPEN] D2.

### 4.3 Proposed flags

[PROPOSED] The following options are added to `sabrec build` and
`sabre build`. None is registered in [`tooling.md`](tooling.md) yet.

| Flag | Effect |
| --- | --- |
| `-g` | `full` |
| `-gfull` | `full` |
| `-gline-tables-only` | `line-tables` |
| `-g0`, `-gnone` | `none` |
| `--debug-format=<auto\|dwarf\|codeview>` | Format selection; `auto` is the target default. An unavailable format is E5002. |
| `--remap-path-prefix=<from>=<to>` | Repeatable path remapping (§5.5). |
| `--strip-debug` | Strip at link time (§3.5). |

[PROPOSED] An explicit flag overrides the profile. The last `-g*` flag wins.
The debug level is part of the environment key ([`incremental.md`](incremental.md)
§7.1), so two levels never share cache entries.

[PROPOSED] The debug level does not change code, data layout, unwind tables or
the symbol table. See §8.6 for frame pointers, which are a separate flag.

## 5. Source location mapping

### 5.1 Spans

[DECIDED, `diagnostics.md`, Spans] A span is `{start, end}`; a position is
`{byte: <zero-based byte offset>, line: <one-based>, column: <one-based>}`.
Line and column count Unicode scalar values.

[PROPOSED] Debug line entries use the same source positions:

- file paths are UTF-8 with `/` separators;
- line is one-based;
- column is one-based and counts Unicode scalar values, matching
  `diagnostics.md`;
- DWARF does not mandate a column unit, so this document fixes it for SABRE;
- CodeView's column unit is [OPEN] D3.

### 5.2 Attributing instructions

[PROPOSED] At `full` level every instruction has a source location, possibly a
reserved generated location (§5.6). The location is the innermost user
construct whose lowering produced the instruction:

- the prologue is attributed to the function declaration line, the epilogue to
  the closing brace, marked with `prologue_end` and `epilogue_begin`;
- a call instruction is attributed to the call expression;
- `select` dispatch is attributed to the `select` expression with `is_stmt`
  false; an arm body to the arm;
- a bounds check, overflow check or null check is attributed to the expression
  that can trap, with `is_stmt` false and a discriminator;
- drop glue is attributed to the declaration of the dropped binding, with
  `is_stmt` false;
- a panic path is attributed to the operation that can panic, with `is_stmt`
  false;
- coroutine resume dispatch is attributed to the `await`/`yield` source line.

### 5.3 Inlining chains

[PROPOSED] An inlined call is described by `DW_TAG_inlined_subroutine` with
`DW_AT_abstract_origin` (or `DW_AT_specification`) pointing at the callee,
`DW_AT_call_file`, `DW_AT_call_line`, `DW_AT_call_column` and address ranges.
The line table inside the inlined body names the inlined source position. The
debugger reconstructs the outer frames from the chain.

[PROPOSED] A stack trace lists the innermost frame first and the outermost
last. `stepIn` may enter an inline frame; `stepOut` returns to the call site.
A breakpoint at the call site and a breakpoint inside the inlined routine are
distinct.

### 5.4 Meta expansion

[DECIDED, `modules.md` §5] SABRE has no textual macro system. `meta` is the
macro namespace; meta routines run in the compiler; `meta { ... }` blocks are
anonymous.

[PROPOSED] A declaration produced by meta expansion is attributed to the
expansion site: the span of the `meta` call or `meta` block in user source,
not the `emit` call inside the meta routine. The debugger therefore shows the
user's call site. An optional origin record points at the meta routine and the
`emit` call; its encoding is [OPEN] D4. There is no runtime frame for the meta
routine and no `.debug_macro` section.

### 5.5 Paths and reproducible builds

[DECIDED, `incremental.md` §8.3] Absolute paths in debug information are a
source of non-determinism and MUST be eliminated. [PROPOSED, `incremental.md`
§5.4] Debug information that would embed absolute paths is remapped to
package-relative paths.

[PROPOSED] Path rules for every debug format:

- UTF-8, `/` separators, no drive letters, no backslashes, no `..` segment that
  escapes the logical root;
- `DW_AT_comp_dir` is the fixed string `.`;
- root-package sources are relative to the package root, for example
  `src/main.sabre`;
- standard library sources use the logical root `stdlib/`, for example
  `stdlib/core/prelude.sabre`;
- dependency sources use a stable logical root, for example
  `packages/<name>-<version>/`, not the registry cache path;
- `--remap-path-prefix` applies longest prefix first, before the logical-root
  rules, and the result is used in DWARF, CodeView, the PDB and the producer
  string;
- no user name, host name, temporary directory or build directory appears;
- the file table is deduplicated by final path.

[OPEN] D5: the exact dependency root and whether symbolic links are resolved
before remapping.

### 5.6 Generated code

[PROPOSED] The file table may contain the reserved entries `<generated>` and
`<runtime>`, with line 0 where a location is required but no source exists.
`__sabre_start`, `_start`, the `__sabre_main` adapter and compiler-inserted
shims use them. A breakpoint never binds to a reserved entry.

### 5.7 SIR-level mapping

[PROPOSED, `editor.md` §10.4] `full` debug information may carry a
SABRE-specific mapping from code address ranges to SIR function, block label
and instruction index. SIR spans are metadata ([`sir.md`](sir.md) §10.4,
proposed). The mapping is not required for source-level debugging; it enables
`sabre/sirBacktrace` and SIR-level stepping. The container is [OPEN] D6: a
custom section such as `.debug_sabre_sir`, a DWARF vendor extension, or a
sidecar artifact.

## 6. Line tables and discriminators

### 6.1 DWARF line table

[PROPOSED] The line program has one sequence per contiguous function range,
starting with `DW_LNE_set_address` and ending with `DW_LNE_end_sequence`.
Rows are sorted by address. The file table lists every referenced file. The
flags are:

- `is_stmt` is 1 only for user statements and declarations, 0 for
  compiler-generated code;
- `basic_block` is 1 on the first row of every basic block;
- `prologue_end` is set on the first row after the prologue;
- `epilogue_begin` is set on the first row of the epilogue;
- `discriminator` follows §6.2.

[PROPOSED] There is no row at address 0 except in a relocatable object where 0
is a legitimate section offset.

### 6.2 Discriminators

[PROPOSED]

- Discriminator 0 is ordinary source code.
- `select`: the dispatch rows have discriminator 0 and `is_stmt` false. Each
  arm body gets a distinct positive discriminator, assigned in source order
  within the function.
- Desugared code gets a nonzero discriminator: drop glue, bounds and overflow
  checks, panic paths, coroutine poll dispatch.
- Values are small integers assigned deterministically and stably across
  builds. The exact assignment is [OPEN] D7.
- The debugger treats a nonzero discriminator as "not user code" by default
  and offers an option to stop in it.
- DWARF uses `DW_LNS_set_discriminator` (DWARF 5).

[PROPOSED] CodeView has no discriminator field. The Windows encoding uses
`isStatement = false`, distinct line records and column ranges; how arm-level
breakpoints work there is [OPEN] D7.

### 6.3 Breakpoint resolution

[PROPOSED]

- A source breakpoint at `(file, line)` resolves to every line-table row for
  that file and line with `is_stmt` true.
- It is verified if at least one row maps to an address. If several
  discriminators match, it has several locations.
- A breakpoint on a line with no statement row is unverified unless the
  client asks for the nearest statement.
- A function breakpoint on the declaration line binds to the first row after
  `prologue_end`, so locals are live.
- A breakpoint requested on compiler-generated code (nonzero discriminator)
  binds to it only when the client opts in.

## 7. Type descriptions

[PROPOSED] Type DIEs describe the SABRE source type of every variable,
parameter, field, return value and aggregate. Type identity is the normalized
type ([`generics.md`](generics.md) §7.3); aliases are expanded. There is one
DIE per distinct type per CU. The debugger reads the DIEs, never the SABRE
compiler.

### 7.1 Primitives

| SABRE | DWARF | Encoding | Byte size |
| --- | --- | --- | --- |
| `Bool` | `DW_TAG_base_type` | `DW_ATE_boolean` | 1 |
| `I8`, `I16`, `I32`, `I64`, `I128` | `DW_TAG_base_type` | `DW_ATE_signed` | 1, 2, 4, 8, 16 |
| `U8`, `U16`, `U32`, `U64`, `U128` | `DW_TAG_base_type` | `DW_ATE_unsigned` | 1, 2, 4, 8, 16 |
| `F16`, `F32`, `F64` | `DW_TAG_base_type` | `DW_ATE_float` | 2, 4, 8 |
| `Char` | `DW_TAG_base_type` | `DW_ATE_UTF` | 4 |
| `Unit` | `DW_TAG_structure_type` | no members | 0 |
| `Never` | `DW_TAG_unspecified_type` | - | - |

[PROPOSED] The `Unit` DIE has no members and byte size 0. `Never` is an
unspecified type named `Never`. Names are the SABRE spellings, never C names.

### 7.2 `Text`, `Bytes` and slices

[PROPOSED] `Text` is a structure named `Text`, byte size 16, alignment 8, with
`data: Pointer<U8>` at offset 0 and `length: U64` at offset 8. `Bytes` has the
same layout with the same field names ([`abi.md`](abi.md), Data
representation). `[T]` is a structure with `data: Pointer<T>` at offset 0 and
`length: U64` at offset 8.

[PROPOSED] A debugger renders `Text` using its length, never by scanning for a
NUL terminator ([`abi.md`](abi.md): Text is not NUL-terminated). If a `Text`
value holds invalid UTF-8, possible only through `unsafe` or foreign memory,
the debugger shows an escaped byte form rather than failing.

### 7.3 Arrays

[PROPOSED] `[T; N]` is `DW_TAG_array_type` of `T` with one subrange of count
`N`; byte size is `N * size(T)`. `[T; 0]` is legal. A slice `[T]` is not an
array type; it is the fat pointer of §7.2.

### 7.4 Records

[PROPOSED] A record is `DW_TAG_structure_type` with `DW_AT_name`,
`DW_AT_byte_size`, `DW_AT_alignment` and one `DW_TAG_member` per field in
declaration order. `DW_AT_data_member_location` is the ABI offset, so padding
is part of the enclosing size but is not a member
([`abi.md`](abi.md), Records). SABRE has no inheritance and no base classes.
`extend` methods are separate subprograms whose first parameter is the
receiver; they are not fields.

### 7.5 Variants

[PROPOSED] A variant's tag is a `U32` at offset 0 and its payload union starts
at the maximum payload alignment ([`abi.md`](abi.md), Variants). In DWARF 5 it
is described as a structure with a `tag` member and a payload union, wrapped
in `DW_TAG_variant_part` with `DW_AT_discr` referencing `tag`; one
`DW_TAG_variant` per case has `DW_AT_discr_value` equal to the case tag. Each
variant contains a structure for the case payload with its fields at the
payload offsets. Case tags are declaration order from 0. CodeView describes
the tag member and a union, with no variant part.

[PROPOSED] A debugger shows the case name by matching the tag. An out-of-range
tag, possible only through `unsafe` or foreign memory, is shown as an invalid
tag, not as a guessed case. `Maybe<T>` is an ordinary variant of this layout;
niche optimization does not exist in ABI v1 ([`abi.md`](abi.md)).

### 7.6 Contracts and contract objects

[DECIDED, `abi.md`, Contract objects] A contract type is a fat pointer
`{ data: Pointer<Unit>, table: Pointer<VTable> }`. The vtable starts with the
concrete type's size, alignment and release routine, followed by one pointer
per contract routine in declaration order. Associated types are not stored.

[PROPOSED] The object is a structure named after the contract, byte size 16,
alignment 8, with `data: Pointer<Unit>` at 0 and `table: Pointer<VTable>` at 8.
A synthetic vtable type has `size: U64`, `align: U64`, `release: function
pointer`, then one function-pointer member per contract routine.

[OPEN] D8: the concrete type behind a contract object is not recorded in the
vtable, so a debugger can show the contract view but cannot discover the
concrete type's fields without runtime type information. Adding a pointer
would change the ABI and is forbidden by §2. Options are a debug-only side
table keyed by vtable symbol, or accepting the contract view.

### 7.7 Generics and monomorphized names

[DECIDED, `generics.md` §7.1 and `sir.md` §3.2] Each instantiation is a
separate function or type with its own symbol; SIR contains no generic
parameters or type variables.

[PROPOSED]

- The pretty name includes the normalized arguments: `Pair<I32>`,
  `map<I32, [Text; 4]>`.
- `DW_AT_linkage_name` is the mangled symbol with its 16-hex-digit hash
  ([`mangling.md`](mangling.md) §3.1).
- `DW_TAG_template_type_parameter` children record the argument types in
  order, for consumers that display them.
- The hash is opaque; a demangler recovers the path but not the argument list
  ([`mangling.md`](mangling.md) §4.6). Exposing a hash-to-arguments table for
  debuggers is [OPEN] D9 and relates to [`mangling.md`](mangling.md) M13.

### 7.8 Field lookup

[PROPOSED] The debugger finds a field by name through the member DIEs of the
enclosing structure, using `DW_AT_data_member_location` for the offset. There
is no SABRE inheritance, no embedded base object and no virtual field. For a
variant, the active case is selected by the tag and the payload member is at
the union offset. For a contract object, only `data` and `table` are known
statically.

### 7.9 Reference and parameter modes

[PROPOSED] `borrow T` is a reference to a const `T`; `mutate T` is a reference
to `T`. DWARF uses `DW_TAG_reference_type`, wrapped in `DW_TAG_const_type` for
`borrow`. Regions are erased and do not appear ([`sir.md`](sir.md) §3.2). The
mode is part of the parameter type spelling; a local's type has no mode.

## 8. Variable locations

### 8.1 The semantics rule

[DECIDED, `README.md`] Debug information MUST NOT change program semantics:
no debug-only execution, no observable side effects, no change to the ABI or
data layout.

[PROPOSED] It also MUST NOT change the emitted machine code or the unwind
tables. A build with and without debug information differs only in debug
sections, the PDB and the debug directory. A flag that intentionally changes
code, such as forcing frame pointers, is a separate option and is not implied
by `-g` (§8.6).

[PROPOSED] Acceptance test: compile one program at `full` and at `none`, and
compare `.text`, `.rdata`, `.data`, `.pdata`, `.xdata` and `.eh_frame`. They
MUST be identical.

### 8.2 Stack slots and registers

[PROPOSED]

- A stack slot is `DW_OP_fbreg <offset>` relative to
  `DW_AT_frame_base = DW_OP_call_frame_cfa`.
- A register is `DW_OP_reg<N>`. The x86-64 DWARF register numbers are the
  psABI ones: 0-15 for `rax`, `rdx`, `rcx`, `rbx`, `rsi`, `rdi`, `rbp`, `rsp`,
  `r8`-`r15`; 16 is the return address column; 17-32 are `xmm0`-`xmm15`. The
  target description is authoritative.
- A 16-byte value in two registers uses `DW_OP_piece`, for example
  `DW_OP_reg2 DW_OP_piece 8 DW_OP_reg1 DW_OP_piece 8` for a `Text` in
  `rcx:rdx` (DWARF numbers 2 and 1).
- A value with no address uses `DW_OP_stack_value`.
- An aggregate passed by pointer is located by the register or slot that holds
  the address; the expression yields that address.
- A hidden sret pointer is an artificial parameter named `$return` at its ABI
  location; the subprogram's `DW_AT_type` describes the returned value.

### 8.3 Location lists

[PROPOSED]

- Every range in which a variable is live has an entry. A gap means the
  variable is unavailable.
- Ranges are half-open `[start, end)`, sorted and non-overlapping, relative to
  the function's base address.
- The location at a PC is the entry with `start <= pc < end`.
- A variable has no location outside its lexical scope.
- An empty list means never available.
- A parameter in a register at entry and in a home slot after the prologue has
  two entries.
- DWARF 5 stores them in `.debug_loclists`. CodeView uses `S_LOCAL` plus
  `S_DEFRANGE_REGISTER`, `S_DEFRANGE_FRAMEPOINTER_REL`,
  `S_DEFRANGE_REGISTER_REL` and `S_DEFRANGE_SUBFIELD_REGISTER` records.

### 8.4 Moves, drops and initialization

[PROPOSED]

- Before initialization, the variable has no location. `change x: I32;` gains
  a location at the first assignment.
- After a move, the source binding's location range ends before the move. No
  stale location is emitted for it. The destination has its own location.
- A `take` parameter ends the caller's binding at the call.
- Before a drop, the binding's range ends. Drop glue has its own location
  attributed to the declaration (§5.2).
- Two variables that reuse one stack slot have disjoint ranges; a PC never
  sees both.
- Reassignment of `change` starts a new range. The old value is dead.
- Partial moves of aggregate fields are [OPEN] D11.

### 8.5 Optimized-out variables

[PROPOSED]

- A variable with no storage (constant folded, eliminated) is either omitted or
  emitted with no `DW_AT_location`; a known constant uses `DW_AT_const_value`.
- A debugger reports a DIE with no location as optimized out; it is not
  hidden ([`editor.md`](editor.md) §10.5).
- Never emit a location that reads a dead slot or a value that the program no
  longer keeps.
- At `full` level the compiler SHOULD keep the DIE with name and type even when
  the location is gone, so the debugger can say what was optimized out. The
  size cost is [OPEN] D12.

### 8.6 Frame pointers

[PROPOSED] A debug build does not force a frame pointer.
Unwind information (§9) suffices for stack walking. If a user requests frame
pointers, that is a separate flag and may change code; whether the compiler
guarantees a frame pointer on x86-64 is [OPEN], also [`runtime.md`](runtime.md)
R10 and D10.

## 9. Function and symbol records

### 9.1 Subprogram records

[PROPOSED] Every emitted function has one `DW_TAG_subprogram`:

- `DW_AT_name`: the pretty name.
- `DW_AT_linkage_name`: the mangled SABRE symbol, or the exact foreign name.
- `DW_AT_decl_file`, `DW_AT_decl_line`, optional `DW_AT_decl_column`.
- `DW_AT_low_pc` and `DW_AT_high_pc`, or `DW_AT_ranges` when the function is
  split.
- `DW_AT_frame_base`: `DW_OP_call_frame_cfa`.
- `DW_AT_type`: the return type, omitted for `Unit`.
- `DW_AT_external` when the symbol has external linkage. Visibility is not
  part of the mangled name ([`mangling.md`](mangling.md) §2.3), so `expose`
  does not change this flag's meaning.

[PROPOSED] Parameters are `DW_TAG_formal_parameter` children with name, type
and location. A method or `extend` routine has its receiver as the first
parameter, named `self` or the source name. Locals are `DW_TAG_variable`
children of `DW_TAG_lexical_block` entries that mirror SABRE scopes; each block
has address ranges. Inlined routines are nested `DW_TAG_inlined_subroutine`
entries.

[OPEN, `mangling.md` §9] Whether the source name is `DW_AT_name` and the
mangled name `DW_AT_linkage_name`, or the reverse. [PROPOSED] The conventional
assignment above. `mangling.md` M13 also asks whether metadata provides a
hash-to-arguments table.

### 9.2 Prologue, epilogue and tail calls

[PROPOSED] `prologue_end` and `epilogue_begin` in the line table mark the
boundaries used by stepping and function breakpoints. A tail call is recorded
as `DW_TAG_call_site` with `DW_AT_call_origin`, `DW_AT_call_return_pc` and
`DW_AT_call_tail_call`. Without call-site records a tail-called frame's caller
is unrecoverable from the stack. Call-site records are emitted for every call
at `full` level, not only tail calls. Whether tail calls are emitted at all is
an optimization decision; D13 covers the record set.

### 9.3 Async and coroutine frames

[PROPOSED, `async.md` §5.1] A coroutine has a state value: state 0 is the
entry, the k-th suspend point is state k, and the final state is completion.
The resume function switches on the state.

[PROPOSED] The coroutine frame is a structure named after the coroutine, with
a `state: U32` field and a `DW_TAG_variant_part` keyed by `state`. Each
`DW_TAG_variant` holds the locals live in that state at their frame offsets.
This follows the state-machine description of `async.md` §5.1 and §5.5. The
resume function is a subprogram with an artificial frame parameter; its line
table maps each resume block to the `await`/`yield` source line. The frame is
data, not an unwind frame: the resume function has an ordinary prologue and
unwind entry.

[PROPOSED] A suspended coroutine is not on the machine stack. A debugger can
show its locals only after finding the frame address and decoding the state
variant. Reconstructing a logical backtrace across `await` requires following
the child-future chain stored in the frame ([`async.md`](async.md) §5.2).
[OPEN] D14: the exact DWARF representation, whether debuggers can consume it,
and whether logical async frames are reconstructed at all.

### 9.4 Foreign and runtime routines

[PROPOSED] A `foreign` declaration is a `DW_TAG_subprogram` declaration with
`DW_AT_external`, the exact linkage name (not mangled; [`abi.md`](abi.md)),
parameter types and no `low_pc`. The FFI boundary types are the C-compatible
ones ([`abi.md`](abi.md), Foreign calls). `__sabre_start`, `_start` and
`__sabre_main` are described with their exact names and the `<runtime>`
source entry. Imported KERNEL32 functions appear only as declarations.

## 10. Unwind information

### 10.1 Status of unwind data

[DECIDED, `abi.md`, Unwind] SABRE has no exceptions; panics abort. PE images
need no `.pdata` unwind tables for language semantics; they may be emitted for
debugger interoperability.

[PROPOSED] Unwind information is not debug information: it is needed for
stack walking at run time and by debuggers. It is emitted at every debug
level, including `none`, and `--strip-debug` does not remove it. It is not
stored in the PDB.

### 10.2 Windows x64

[DECIDED, `../targets/windows-x64/target.md` and `runtime.md` §9.1] PE32+
stack walking uses `.pdata` (`RUNTIME_FUNCTION`: function start, end,
unwind-info RVA) and `.xdata` (`UNWIND_INFO`: prolog size, unwind codes, frame
register). Every function with a prologue, stack allocation or nonvolatile
register saves needs an entry; leaf functions may omit it. The linker emits
them for OS and debugger unwinding; foreign frames use the same tables.

[PROPOSED] Details:

- `.pdata` entries are 12 bytes, 4-byte aligned, sorted by `BeginAddress`, and
  cover non-overlapping half-open ranges.
- `.xdata` uses `UNWIND_INFO` version 1; version 2 only when epilog codes are
  emitted. Flags are `UNW_FLAG_CHAININFO` when chained; no `EHANDLER` or
  `UHANDLER` is used because SABRE has no exceptions.
- The codes SABRE uses describe the prologue in reverse order:
  `UWOP_PUSH_NONVOL`, `UWOP_ALLOC_LARGE`, `UWOP_ALLOC_SMALL`, `UWOP_SET_FPREG`,
  `UWOP_SAVE_NONVOL`, `UWOP_SAVE_NONVOL_FAR`, `UWOP_SAVE_XMM128`,
  `UWOP_SAVE_XMM128_FAR`, and `UWOP_EPILOG` only on version 2.
- A chained `UNWIND_INFO` is used when the prologue does not fit one record or
  when a function has several fragments.
- The exception directory (data directory index 3) points at `.pdata`; its
  size is a multiple of 12.
- `__sabre_start`, every runtime routine and every generated function carries
  an entry.
- A tail call ends the unwind range at the jump; the callee's frame replaces
  the caller's.

The stage0 seed has prologues and no `.pdata` ([`runtime.md`](runtime.md)
§11.1). It is a hand-written image, not the output of the specified backend;
the requirement applies to generated images (§15).

### 10.3 ELF64

[PROPOSED]

- `.eh_frame` has a CIE and one FDE per function; the CFI is enough to compute
  the CFA and restore registers at every PC.
- No LSDA or personality routine is emitted: SABRE has no exceptions.
- Every function with a prologue has an FDE.
- `.eh_frame` is allocated and kept at run time; `.debug_frame` is optional,
  non-allocated and stripped.
- The runtime backtrace may use the unwind tables or frame pointers; whether
  frame pointers are guaranteed is [OPEN], [`runtime.md`](runtime.md) R10.

## 11. Debugger adapter interface

[DECIDED, `tooling.md`] `sabre-debug` consumes DWARF line tables and type
information, uses the Windows Debug API on Windows and `ptrace` on Linux, is a
separate executable with stable machine-readable output, and its protocol is
versioned with the compiler.

The DAP outline is owned by [`editor.md`](editor.md) §10 (proposed): adapter
and transport (§10.1), launch and attach (§10.2), breakpoints (§10.3),
stepping over SIR and MIR (§10.4), variable inspection (§10.5), source mapping
between DWARF and PDB (§10.6), and custom requests (§10.7). This document does
not repeat it.

[PROPOSED] The compiler-side obligations that `editor.md` relies on are the
formats and levels of this document, the SIR mapping of §5.7 for
`sabre/sirBacktrace`, package-relative paths resolved against the launch source
root, and inline chains in the line and DIE data. If CodeView is adopted,
`editor.md` S13 is resolved by recording it there.

[PROPOSED] The debug information carries a SABRE debug ABI version, separate
from the language and runtime ABI versions, so `sabre-debug` can reject
incompatible output. Its encoding is [OPEN] D15.

## 12. Profiling and coverage

[PROPOSED]

- The sampling profiler ([`tooling.md`](tooling.md), `sabre-prof`) uses the
  image's symbol table and unwind information to walk samples, and line tables
  to attribute them to source. Type information is not required.
- No separate profiling format exists. `line-tables` output is sufficient for
  function and line attribution; `full` adds inline and variable context.
- Complete unwind information removes the need for a frame pointer.
- Mangled names are demangled for display; the instantiation hash stays
  opaque.
- Foreign frames are symbolized only if the foreign toolchain supplied its own
  symbols and unwind data. SABRE does not invent them.
- Sample reports are not deterministic, but the report schema and the
  symbolization of one address are.

Coverage:

- Line coverage marks a line covered when any instruction attributed to it
  executed. Region coverage needs basic-block boundaries, which the line table
  marks with `basic_block` or a separate block table.
- Two mechanisms are possible: instrumented counters (exact, changes code, and
  needs a runtime hook) or sampling/post-mortem reconstruction (approximate,
  no code change). Which one 0.1 adopts, its flags and its output format are
  [OPEN] D16.
- Instrumentation MUST NOT change program semantics (§8.1). A profiling or
  coverage build is a separate profile, not `debug` or `release`.

## 13. Determinism

[DECIDED, `incremental.md` §8.1, §8.3] For the same inputs every work product
byte MUST be identical regardless of machine, working directory, absolute
paths, mtimes, locale, hash seeds or parallelism. Timestamps in PE headers,
DWARF or archives, temporary file names and absolute paths in debug
information are sources of non-determinism that MUST be eliminated. If a
timestamp is embedded, it comes from a declared input or a fixed constant.

[PROPOSED] Concrete rules:

- DWARF: no timestamps; CU order follows the deterministic module order;
  abbreviation, string and file tables use a fixed deterministic order (first
  use or sorted, but one rule); location and range lists are sorted by PC;
  line rows are sorted by address; discriminators are assigned by a stable
  source-order rule; no pointer values, hash-map order or global counters whose
  value depends on scheduling enter any debug section.
- `DW_AT_producer` is fixed (§3.2).
- COFF/PE: the header `TimeDateStamp` and the debug directory timestamp are a
  fixed constant, normally 0, or a content hash. They are never the current
  time.
- PDB: the RSDS GUID is derived from a hash of the PDB content or the object
  content, not a random value; the age is a fixed value, normally 1; stream
  order and contents are deterministic. The exact derivation is [OPEN] D18.
- Paths are remapped as in §5.5 and use `/`.
- Section order and padding are fixed; padding bytes are zero.
- Stripping is a deterministic function of its input.
- The debug level is part of the environment key ([`incremental.md`](incremental.md)
  §7.1), so a cache hit never mixes levels.

[PROPOSED] Acceptance: two builds from different directories, user names and
temporary paths produce byte-identical debug sections and PDBs. The
self-hosting gate ([`incremental.md`](incremental.md) §8.2) covers the rest.

## 14. Diagnostics

Identifiers follow [`diagnostics.md`](diagnostics.md). Family 5 is IR,
optimization and code generation; family 6 is object file and linker; family 7
is package and build.

Existing identifiers that a debug-info implementation may encounter:

| ID | Name | Severity | Meaning | Status |
| --- | --- | --- | --- | --- |
| E5001 | `unsupported-instruction` | error | the backend cannot encode an instruction | existing example; not debug-specific |
| E6001 | `unresolved-symbol` | error | the linker cannot resolve a symbol | existing example |
| E6005 | `duplicate-symbol` | error | two unmerged definitions of one symbol | proposed in `mangling.md`; not debug-specific |
| E6006 | `invalid-symbol-name` | error | a linkage or export name cannot be represented | proposed in `mangling.md` |
| E7008 | `manifest-invalid` | error | an invalid manifest field or value | proposed in `packages.md`; an invalid `debugInfo` value |

The same number is proposed for different meanings in different documents:
`runtime.md` §10.1 proposes E6005 for a runtime ABI mismatch and E6006 for an
unavailable runtime feature. No number is reserved until it is registered in
the compiler's diagnostic catalog ([`diagnostics.md`](diagnostics.md)).

New identifiers proposed by this document, all unregistered placeholders:

| ID | Name | Severity | Meaning |
| --- | --- | --- | --- |
| E5002 | `debug-info-unsupported` | error | the requested debug level or format is not available for the target |
| E5003 | `debug-info-invalid` | error | a debug record cannot be encoded consistently (bad range, type or location) |
| W5001 | `debug-info-incomplete` | warning | an item was omitted from debug information or a path could not be remapped; the build continues |

[PROPOSED] Rules:

- E5002 covers, for example, `--debug-format=codeview` on ELF or a level the target cannot express.
- E5003 is an internal consistency failure; it never means "the source is bad".
- W5001 does not fail the build. A missing type or optimized-out variable is normally not W5001; it is expected output. W5001 is for a request that was accepted and then silently degraded, such as an unmappable path.
- A malformed debug section in an input object is a linker error (family 6); no number is assigned yet.
- Debugger protocol failures are DAP errors, not SABRE diagnostics
  ([`editor.md`](editor.md) §7.5).

No debug-specific identifier is registered or implemented.

## 15. Implementation status

### 15.1 stage0 today

The stage0 seed is a hand-encoded 29184-byte (0x7200) PE32+ console
executable for Windows x64 with a fixed image base and no relocations
([`bootstrap/stage0/README.md`](../bootstrap/stage0/README.md), `STATUS.md`,
[`mangling.md`](mangling.md) §11, [`runtime.md`](runtime.md) §11.1). It is an
interpreter for a SABRE subset, not a compiler.

Checked in `bootstrap/stage0/seed.hex`:

- The optional header declares 16 data directories. The import directory
  (index 1, RVA 0x2000, size 0x28) and the IAT directory (index 12, RVA
  0x3C40, size 0x40) are populated. The debug directory (index 6), the
  exception/unwind directory (index 3) and the base relocation directory
  (index 5) are zero.
- The COFF header's `PointerToSymbolTable` and `NumberOfSymbols` are zero.
- There are exactly two sections, `.text` and `.idata`. There is no `.debug`,
  `.debug$S`, `.debug$T`, `.pdata` or `.xdata` section.
- There is no PDB path, no CodeView record, no DWARF section, no line table,
  no type information and no variable information.
- The only external names are the seven KERNEL32 imports reached through the
  hand-built IAT. Internal routines are known by hardcoded addresses; the
  entry point is the numeric RVA 0x1000.
- The binding table at RVA 0x210C is the interpreter's runtime variable table,
  not debug information.
- Many routines establish `rbp` frames, but the image has no unwind data.
  `_start` has no frame pointer. Stack walking therefore depends on the `rbp`
  chain where it exists and cannot continue past `_start`.

The seed's lack of `.pdata` is a recorded gap ([`runtime.md`](runtime.md)
§11.3), not a precedent for generated images. The seed is not produced by the
specified backend and does not meet the debug information contract; the
compiler and linker specified here must.

### 15.2 Specified only

| Capability | State |
| --- | --- |
| DWARF v5 line tables | NOT IMPLEMENTED |
| DWARF v5 type information | NOT IMPLEMENTED |
| CodeView/PDB | NOT IMPLEMENTED; format [OPEN] D1 |
| Variable locations and location lists | NOT IMPLEMENTED |
| Inline chains and call sites | NOT IMPLEMENTED |
| Coroutine frame description | NOT IMPLEMENTED |
| `.pdata`/`.xdata` emission | NOT IMPLEMENTED; stage0 has none |
| ELF `.eh_frame` | NOT IMPLEMENTED |
| Debug levels and flags | NOT IMPLEMENTED; only the manifest `debugInfo` boolean exists as a schema value |
| Path remapping | NOT IMPLEMENTED; the no-absolute-paths rule is decided in `incremental.md`, the remapping scheme is proposed |
| SIR-level mapping | NOT IMPLEMENTED |
| Coverage instrumentation | NOT IMPLEMENTED |
| `sabre-debug`, `sabre-prof` | NOT STARTED ([`STATUS.md`](../STATUS.md)) |

The existing normative points are the `abi.md` sentence that DWARF v5 line
tables and type information are emitted (and may be stripped), the
`tooling.md` consumer statement, the `incremental.md` determinism and path
rules, and the Windows unwind requirement of
`../targets/windows-x64/target.md`. `editor.md`'s DAP outline is proposed.
Everything else in this document is proposed or open.

## 16. Open questions

- **D1. Windows debug format.** DWARF only (current `abi.md`), CodeView/PDB only, or both? Relates to `editor.md` S13. Adopting CodeView revises `abi.md`.
- **D2. Debug levels and flags.** Does `debugInfo` stay a boolean or become an enum? What exactly does `line-tables` include, and what are the final flag spellings?
- **D3. Column unit.** Unicode scalar values (matching `diagnostics.md`) or UTF-8 bytes in DWARF, and what CodeView columns count.
- **D4. Meta expansion attribution.** Expansion site only, or also the meta routine and `emit` origin? What encoding names the origin chain?
- **D5. Path remapping.** The dependency logical root, symlink resolution, and whether the remap option is a compiler flag, a manifest field or both.
- **D6. SIR-level mapping.** A custom section, a DWARF vendor extension or a sidecar, and its schema for `editor.md` §10.4 stepping.
- **D7. Discriminators.** The assignment scheme, its stability across optimization, and the CodeView equivalent for arm-level breakpoints.
- **D8. Contract object concrete type.** Without runtime type information in the vtable, can a debugger ever show the concrete type's fields? A debug-only side table is the only option seen so far.
- **D9. Generic arguments.** Whether template parameter DIEs are emitted, and whether hash-to-arguments metadata is exposed to debuggers (`mangling.md` M13).
- **D10. Frame pointers.** Whether `-g` ever forces a frame pointer, and what `runtime.md` R10 guarantees. Current proposal: no.
- **D11. Partial moves.** How a moved field of an aggregate is marked unavailable while its siblings remain inspectable.
- **D12. Optimized-out variables.** Always keep the DIE with no location, or omit it above some optimization level? Size against debuggability.
- **D13. Tail calls.** Whether call-site records are mandatory for tail calls, and how a backtrace treats a tail-called frame.
- **D14. Coroutine frames.** Variant-part-per-state versus flat fields, whether debuggers can consume it, and whether logical frames across `await` are reconstructed.
- **D15. Debug info versioning.** How the SABRE debug ABI version is encoded and how `sabre-debug` negotiates features.
- **D16. Coverage.** Instrumented counters or sampling, the flags, and the report format.
- **D17. DWARF packaging.** `.debug_names`, split DWARF, compressed sections, type units, and the `DW_AT_language` value.
- **D18. PDB determinism.** The GUID and age derivation, the debug directory timestamp, and whether 0.1 produces a PDB at all.
