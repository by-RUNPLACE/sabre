# linker

SABRE source for PE and ELF image emission plus object and layout helpers.
General object loading and symbol resolution are pending.

## ELF64 image writer

`src/elf_image.sabre` wraps raw Linux entry code in a static ELF64 image.
Run it on stage0 with a target, an input file of encoded instructions and
an output path. It accepts `x86_64-linux` and `aarch64-linux`.

```
bootstrap/stage0/seed.exe linker/src/elf_image.sabre x86_64-linux entry.bin program.elf
```

The file has one read/execute load segment, a non-executable GNU stack entry
and the supplied code at file offset 176. Files smaller than 512 bytes are
padded to 512 bytes. A raw entry can contain up to 4096 bytes. AArch64 requires
a whole number of four-byte instructions.
The supplied code must implement its own Linux entry and syscall behavior.
Object sections, symbols, imports and relocations are outside this interface.

`tests/linker/run_elf_tests.ps1` runs the SABRE assembler/encoder units,
compares the generated machine instructions against known bytes and checks
that the ELF headers and entry payloads match. The bootstrap workflow runs
the assembler and compiler examples on each Linux architecture.

### Relocatable ELF64 objects

`src/elf_object.sabre` writes little-endian ELF64 objects with one
executable `.text` section and a global function symbol. The Linux targets
export `_start`. The freestanding targets export `main` as a leaf function
with its I32 result in EAX on `x86_64-none` and W0 on `aarch64-none`.
The entry command accepts up to 1280 bytes of text.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/bundle_elf_object.ps1 -Output sabre-elf-object.sabre
bootstrap/stage0/seed.exe sabrec.sabre --emit-entry x86_64-linux examples/stage0/native_entry.sabre entry.bin
bootstrap/stage0/seed.exe sabre-elf-object.sabre x86_64-linux entry.bin entry.o
bootstrap/stage0/seed.exe linker/src/elf_image.sabre --object x86_64-linux entry.o example.elf
```

The linker validates the object, resolves `_start` and sets the image entry
to that position in the loaded text. It accepts the single-section,
position-independent format produced by SABRE. General relocation,
multi-object linking and freestanding startup remain open.

`tests/linker/run_elf_object_tests.ps1` covers all four object targets,
the executable layout, a nonzero entry offset, the 1280-byte text limit
and invalid object rejection.
The Linux runners use `readelf` on the exported objects and execute the
linked programs.

## PE32+ image writer

`src/pe_main.sabre` links raw Windows entry instructions through the PE
writer in `src/pe_image.sabre` and header routines in `src/image_build.sabre`.
The stage0 bundler combines those SABRE units.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/bundle_assembler.ps1 -Output sabre-asm.sabre
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/bundle_pe_linker.ps1 -Output sabre-pe.sabre
bootstrap/stage0/seed.exe sabre-asm.sabre x86_64 examples/assembler/exit42-windows-x64.sasm entry.bin
bootstrap/stage0/seed.exe sabre-pe.sabre x86_64-windows entry.bin example.exe
```

For Windows ARM64, use `aarch64`, `examples/assembler/exit42-windows-arm64.sasm`
and `aarch64-windows`. The linker accepts up to 4088 bytes of code for a
position-independent leaf entry. The entry returns a process status in
EAX on x64 or W0 on ARM64. The minimum 1536-byte image uses an executable,
read-only `.text` section, a read-only `.reloc` section, an exact checksum,
and ASLR and NX flags. The relocation covers an aligned preferred entry
address slot after the code. The compiler's `--emit-pe` command also uses this
writer with function offsets from the assembler. For those images the writer
checks prologues and epilogues, fills `.pdata` and `.xdata`, and includes their
exception directory. It emits `UWOP_ALLOC_SMALL` for the x64 stack allocation
and describes the ARM64 frame record and its mirrored epilogue. General object
relocations and imports remain pending in this interface.
[Microsoft x64 unwind format](https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64),
[Microsoft ARM64 unwind format](https://learn.microsoft.com/en-us/cpp/build/arm64-exception-handling)

`tests/linker/run_pe_image_tests.ps1` assembles both example programs,
checks the images and runs the x64 programs locally. CI runs the ARM64
programs on a Windows ARM64 runner. The large fixtures branch to code near
the end of the text section.

## Mach-O object writer

`src/macho_object.sabre` writes relocatable 64-bit objects with one
`__TEXT,__text` section for x64 and ARM64. It accepts instruction bytes,
ordered external symbol definitions and undefined symbols, and external
PC-relative branch relocations. It emits `LC_SEGMENT_64`,
`LC_BUILD_VERSION`, `LC_SYMTAB` and `LC_DYSYMTAB`.
[Apple Mach-O format definitions](https://github.com/apple-oss-distributions/xnu/blob/main/EXTERNAL_HEADERS/mach-o/loader.h)

`writeObject` returns the number of bytes it wrote. Invalid input or an
undersized destination returns `-1` before the buffer is modified. Symbol
names use their final Mach-O spelling. Relocation sites are descending and
non-overlapping, and each branch references a symbol-table index. The
caller supplies a zero displacement in the encoded instruction.

`tests/linker/run_macho_tests.ps1` checks both architectures, including
section layout, defined and undefined symbols, and branch relocations. Its
optional export feeds the macOS CI inspection with `otool` and `nm`.
Executable image writing and general object linking are pending.

The entry command packages raw code from the compiler or assembler as a
single `_main` symbol. It accepts 1 through 1280 bytes, with four-byte
instruction alignment on ARM64.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/bundle_frontend.ps1 -Output sabrec.sabre
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/bundle_macho_linker.ps1 -Output sabre-macho.sabre
bootstrap/stage0/seed.exe sabrec.sabre --emit-entry aarch64-macos examples/stage0/native_entry.sabre entry.bin
bootstrap/stage0/seed.exe sabre-macho.sabre aarch64-macos entry.bin example.o
```

### Mach-O executables

`--execute` links the same position-independent entry bytes as `MH_EXECUTE`,
with `LC_MAIN`, a `_main` export and the macOS system loader and library.
Use either `x86_64-macos` or `aarch64-macos` consistently at both steps.

```powershell
bootstrap/stage0/seed.exe sabrec.sabre --emit-entry aarch64-macos examples/stage0/entry_recursive_routines.sabre entry.bin
bootstrap/stage0/seed.exe sabre-macho.sabre --execute aarch64-macos entry.bin fibonacci
```

The writer emits an ad-hoc CodeDirectory with SHA-256 page hashes computed
by the SABRE library. The linker tests compare every hash with an independent
implementation. The macOS jobs verify the signature and execute the generated
images with their respective CPU architectures. `--link` also combines
multiple SABRE text objects, resolves `_main` and external PC-relative branch
relocations, and signs the combined image. The linker rejects duplicate and
unresolved symbols and unsupported relocation records. General Mach-O section
and relocation support remains pending.
[Apple Mach-O loader definitions](https://github.com/apple-oss-distributions/xnu/blob/main/EXTERNAL_HEADERS/mach-o/loader.h),
[Apple code signing blob definitions](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/cs_blobs.h)

```powershell
bootstrap/stage0/seed.exe sabre-macho.sabre --link aarch64-macos example main.o support.o
```

`tests/linker/run_macho_entry_tests.ps1` checks both target machines, the
symbol, exact text bytes and rejection paths. CI runs `otool` and `nm`
on the resulting return and trap objects.

## Emitter: `src/emit.sabre`

`emit.sabre` runs directly on the stage0 seed (source size 4073 bytes, under
the 4096-byte source limit; parse exit 0). Running it in a working directory:

```
bootstrap/stage0/seed.exe linker/src/emit.sabre
```

writes `sabre_min.exe` (1536 bytes) and leaves `emit.tmp` (the 1536-byte
carrier) in the working directory. The emitter's `main` returns 0.

The emitted program calls `GetStdHandle(STD_OUTPUT_HANDLE)`, then
`WriteFile(handle, msg, 9, &written, NULL)` with the message `SABRE OK\n`,
then `ExitProcess(42)`. Observed: stdout `SABRE OK` plus LF, exit code 42.

### Image layout

- PE32+ console executable (subsystem 3), `ImageBase` 0x140000000,
  `SectionAlignment` 0x1000, `FileAlignment` 0x200, `SizeOfImage` 0x3000,
  `SizeOfHeaders` 0x200, COFF characteristics 0x22, `DllCharacteristics`
  0x140 (`DYNAMIC_BASE | NX_COMPAT`), 16 data directories.
- Headers occupy file 0x000-0x1FF with a trimmed DOS header (`MZ`,
  `e_lfanew` 0x40), followed by the PE/COFF headers and two section headers.
- `.text`: RVA 0x1000, raw 0x200, raw size 0x200, characteristics
  0x60000020. Entry at RVA 0x1000: 64 bytes of code (0x1000-0x103F), `int3`
  at 0x1040, message at RVA 0x1041.
- `.idata`: RVA 0x2000, raw 0x400, raw size 0x200, characteristics
  0xC0000040 (read/write data; the loader patches the IAT there).

`.idata` contents (RVAs):

| RVA | Bytes | Meaning |
| --- | --- | --- |
| 0x2000 | 20 | import descriptor: ILT 0x2028, name 0x2092, IAT 0x2048 |
| 0x2014 | 20 | null import descriptor (import directory size 0x28) |
| 0x2028 | 32 | ILT: 0x2068, 0x2078, 0x2084, 0 (OriginalFirstThunk) |
| 0x2048 | 32 | IAT: same four entries; data directory [12] RVA 0x2048 size 0x20 |
| 0x2068 | 16 | hint 0 + `GetStdHandle` + NUL + pad |
| 0x2078 | 12 | hint 0 + `WriteFile` + NUL |
| 0x2084 | 14 | hint 0 + `ExitProcess` + NUL |
| 0x2092 | 13 | `KERNEL32.dll` + NUL |
| 0x20A0 | 8 | writable `lpNumberOfBytesWritten` slot (zero) |
| 0x20A8 | 8 | absolute message pointer 0x140001041, relocated by DIR64 |
| 0x20B0 | 12 | `RUNTIME_FUNCTION`: begin 0x1000, end 0x1040, unwind 0x20C0 |
| 0x20C0 | 8 | `UNWIND_INFO`: version 1, prolog 4, 1 code, frame 0; `UWOP_ALLOC_SMALL` 0x28 at offset 4, 2 pad bytes |
| 0x20D0 | 12 | base relocation block: page 0x2000, size 12, entry 0xA0A8 (`IMAGE_REL_BASED_DIR64`, offset 0xA8), 2 pad bytes |
| 0x20DC | 292 | zero |

Data directories: import [1] RVA 0x2000 size 0x28, exception [3] RVA 0x20B0
size 12, base relocation [5] RVA 0x20D0 size 12, IAT [12] RVA 0x2048 size
0x20.

`AddressOfEntryPoint` 0x1000, `BaseOfCode` 0x1000, `CheckSum` at file 0x98
(optional header offset 0x40). The checksum is computed in SABRE over the
finished 1536-byte image with the checksum field zero (folded 16-bit sum plus
file length); for this image it is 0x7730 (30512).

### How the SABRE source emits bytes

- The carrier is a 1536-character `Text` literal (`'A'` repeated), saved to
  `emit.tmp` with `file.save`.
- `guard = [500]` allocates 16 bytes on the array heap (length word plus one
  element holding 500). `t = file.read("emit.tmp")` loads the 1536 bytes at
  the heap cursor after it. `b = guard + 8` points at the loaded bytes while
  the length word in front of `b` is the guard element 500, so `b` is a
  500-element (4000-byte) array over the buffer.
- The first loop zeroes 192 eight-byte words (`b[z] = 0`). Two helpers patch
  the image: `p3` ORs a 32-bit value into the aligned word at byte offset `o`
  (`(o % 8) * 8` shift), `p6` stores a 64-bit value as two `p3` calls. All
  header fields, strings and code bytes are written as decimal constants
  through 61 `p3`/`p6` calls (stage0 has no hex literals and no routine calls
  inside loop bodies).
- The second loop folds the 768 16-bit words of the image into `s`, adds the
  image length, and `p3` stores the checksum at file 0x98. `file.save` writes
  the patched buffer as `sabre_min.exe`.

### Verification

- `powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_emit_test.ps1`
  runs the emitter on the seed, checks sizes, SHA-256, PE fields, relocation
  and unwind bytes, recomputes the checksum independently, and runs the
  emitted executable (stdout `SABRE OK\n`, exit 42).
- SHA-256 of the emitted `sabre_min.exe`:
  `939BB7CADB1A36BCB838ECB2F778BC30E27447443649AF21F85CF4853A546160`.
- Disassembly (`objdump -D -M intel -j .text`) shows the expected sequence:
  `sub rsp,0x28`, `mov ecx,0xfffffff5`, `call [rip+0x1039]` (IAT 0x2048),
  `mov rcx,rax`, `mov rdx,[rip+0x108f]` (pointer slot 0x20A8),
  `mov r8d,9`, `lea r9,[rip+0x107a]` (written slot 0x20A0),
  `mov qword [rsp+0x20],0`, `call [rip+0x101b]` (IAT 0x2050),
  `mov ecx,0x2a`, `call [rip+0x1018]` (IAT 0x2058), `int3`, message bytes.
- Relocation check: a copy of the emitted executable with the entry patched
  to an infinite loop (`jmp $`) was launched three times; the loader placed
  it at base 0x7FF69B270000 (not 0x140000000), so ASLR relocation was active
  and the DIR64 entry was applied. The unpatched executable still prints
  `SABRE OK\n` and exits 42, so the relocated message pointer resolves.
- `objdump -p` reports CheckSum 0x7730, DllCharacteristics DYNAMIC_BASE and
  NX_COMPAT, import directory 0x2000/0x28, exception directory 0x20B0/0x0C,
  base relocation directory 0x20D0/0x0C, IAT 0x2048/0x20, and KERNEL32.dll
  imports `GetStdHandle`, `WriteFile`, `ExitProcess`.

### Limits

- Fixed single input: no object writer, symbol table, section merging, COFF
  input, or configurable output.
- The image carries one function's unwind info and one base relocation; the
  checksum is for this image only.
- The relocation, unwind and import data share the `.idata` section; there
  are no separate `.pdata`/`.reloc` sections.
- `emit.tmp` is left behind.

## Other units (parse-checked only)

`src/layout.sabre` (alignment and RVA helpers), `src/imports.sabre` (import
descriptor offsets and sizes), `src/image.sabre` / `src/image_header.sabre`
(section layout arithmetic as arrays), `src/pe.sabre`, and the self-check
programs `src/header_check.sabre` / `src/layout_check.sabre` are stage0
parse-checked source units. Stage0 has no module linking, so they are not
called by `emit.sabre` and are not a build path.
