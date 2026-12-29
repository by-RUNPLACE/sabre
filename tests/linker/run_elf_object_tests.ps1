# Build ELF64 relocatable objects from SABRE-compiled entry code.
# Run with powershell -File tests/linker/run_elf_object_tests.ps1.
param([string]$ExecutionDirectory)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $root 'bootstrap/stage0/seed.exe'
$utf8 = [Text.UTF8Encoding]::new($false)

function Check($condition, [string]$description) {
    if (-not $condition) { throw $description }
}

function Export-Executable([string]$target, [string]$image) {
    if (-not $ExecutionDirectory) { return }
    $folder = Join-Path $ExecutionDirectory $target
    $manifest = Join-Path $folder 'manifest.tsv'
    $name = Split-Path -Leaf $image
    Check (Test-Path -LiteralPath $manifest -PathType Leaf) "$target manifest missing"
    Check (-not (Test-Path -LiteralPath (Join-Path $folder $name))) "$target ELF entry already exported"
    Copy-Item -LiteralPath $image -Destination $folder
    [IO.File]::AppendAllText($manifest, "$name`t42`n", $utf8)
}

function Build-BareHarness([string]$target, [string]$name, [byte[]]$functionCode) {
    $isa = $target.Split('-')[0]
    $arm = $isa -eq 'aarch64'
    if ($arm) {
        $words = for ($i = 0; $i -lt $functionCode.Length; $i += 4) { [BitConverter]::ToInt32($functionCode, $i) }
        Check ($words -contains 0xD65F03C0 -and -not ($words -contains 0xD4000001)) 'AArch64 callable entry must return and omit SVC'
        $shim = "bl body`nmovz x8, #93`nsvc #0`nbody:`n"
    } else {
        Check ($functionCode -contains 0xC3 -and [BitConverter]::ToString($functionCode) -cnotmatch '0F-05') 'x64 callable entry must return and omit SYSCALL'
        $shim = "call body`nmov rdi, rax`nmov rax, 60`nsyscall`nbody:`n"
    }
    $folder = Join-Path $scratch "$isa-$name"
    New-Item -ItemType Directory -Path $folder | Out-Null
    $source = Join-Path $folder 'entry.sasm'
    $prefix = Join-Path $folder 'entry.bin'
    $joined = Join-Path $folder 'linked.bin'
    $image = Join-Path $folder "$name.elf"
    [IO.File]::WriteAllText($source, $shim, $utf8)
    $message = & $seed $assembler $isa $source $prefix
    Check ($LASTEXITCODE -eq 0 -and -not $message) "$target call shim assembly: $message"
    [IO.File]::WriteAllBytes($joined, [byte[]]([IO.File]::ReadAllBytes($prefix) + $functionCode))
    $message = & $seed $imageWriter $target $joined $image
    Check ($LASTEXITCODE -eq 0 -and -not $message) "$target call shim link: $message"
    Export-Executable $target $image
}

function Test-Object([string]$target, [int]$machine, [string]$symbol, [string]$exportTarget, [string]$exportName, [string]$source, [string[]]$Modules) {
    $name = [IO.Path]::GetFileNameWithoutExtension($exportName)
    $bin = Join-Path $scratch "$target-$name.bin"
    $object = Join-Path $scratch "$target-$name.o"
    & $seed $compiler --emit-entry $target $source $bin @Modules
    Check ($LASTEXITCODE -eq 0) "$target failed to compile source"
    & $seed $linker $target $bin $object
    Check ($LASTEXITCODE -eq 0) "$target failed to write an ELF object"
    $code = [IO.File]::ReadAllBytes($bin)
    $data = [IO.File]::ReadAllBytes($object)
    Check ([BitConverter]::ToUInt32($data, 0) -eq 0x464C457F) 'ELF magic'
    Check ([BitConverter]::ToUInt16($data, 16) -eq 1 -and [BitConverter]::ToUInt16($data, 18) -eq $machine) 'ELF object type and machine'
    Check ([BitConverter]::ToUInt64($data, 24) -eq 0 -and [BitConverter]::ToUInt64($data, 32) -eq 0) 'no process entry or program table'
    $sections = [int][BitConverter]::ToUInt64($data, 40)
    Check ([BitConverter]::ToUInt16($data, 58) -eq 64 -and [BitConverter]::ToUInt16($data, 60) -eq 5 -and [BitConverter]::ToUInt16($data, 62) -eq 4) 'ELF section header metadata'
    Check ($data.Length -eq $sections + 320) 'ELF section table extent'
    $text = $sections + 64
    Check ([BitConverter]::ToUInt32($data, $text + 4) -eq 1 -and [BitConverter]::ToUInt64($data, $text + 8) -eq 6) 'allocatable executable PROGBITS'
    $offset = [int][BitConverter]::ToUInt64($data, $text + 24)
    Check ($offset -eq 64 -and [BitConverter]::ToUInt64($data, $text + 32) -eq $code.Length) 'ELF text offset and size'
    Check ([BitConverter]::ToString($data, $offset, $code.Length) -ceq [BitConverter]::ToString($code)) 'object preserves code bytes'
    $symtab = $sections + 128
    Check ([BitConverter]::ToUInt32($data, $symtab + 4) -eq 2 -and [BitConverter]::ToUInt32($data, $symtab + 40) -eq 3) 'ELF symbol table linked to strtab'
    $entry = [int][BitConverter]::ToUInt64($data, $symtab + 24) + 24
    Check ([BitConverter]::ToUInt32($data, $entry) -eq 1 -and $data[$entry + 4] -eq 0x12 -and [BitConverter]::ToUInt16($data, $entry + 6) -eq 1) 'global function in .text'
    Check ([BitConverter]::ToUInt64($data, $entry + 8) -eq 0 -and [BitConverter]::ToUInt64($data, $entry + 16) -eq $code.Length) 'function value and size'
    $strings = [int][BitConverter]::ToUInt64($data, $sections + 192 + 24)
    Check ([Text.Encoding]::ASCII.GetString($data, $strings + 1, $symbol.Length) -ceq $symbol) 'ELF symbol name'

    if ($ExecutionDirectory) {
        $destination = Join-Path (Join-Path $ExecutionDirectory $exportTarget) $exportName
        Check (-not (Test-Path -LiteralPath $destination)) 'ELF object export already exists'
        Copy-Item -LiteralPath $object -Destination $destination
    }
    Write-Output "PASS $target relocatable ELF with $symbol"
    if ($symbol -eq '_start') {
        $folder = Join-Path $scratch "$target-$name"
        New-Item -ItemType Directory -Path $folder | Out-Null
        $image = Join-Path $folder "$name-linked.elf"
        & $seed $imageWriter --object $target $object $image
        Check ($LASTEXITCODE -eq 0) "$target object link failed"
        $executable = [IO.File]::ReadAllBytes($image)
        Check ([BitConverter]::ToUInt16($executable, 16) -eq 2 -and [BitConverter]::ToUInt64($executable, 24) -eq 0x4000B0) "$target linked entry"
        Check ([BitConverter]::ToString($executable, 176, $code.Length) -ceq [BitConverter]::ToString($code)) "$target linked text"
        Export-Executable $target $image
        Write-Output "PASS $target resolved _start while linking an executable"
    } else {
        Build-BareHarness $exportTarget "$name-harness" ([byte[]]$data[$offset..($offset + $code.Length - 1)])
        Write-Output "PASS $target $name packaged as a callable entry"
    }
}

$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
$scratch = Join-Path $tempRoot ('sabre-elf-object-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$compiler = Join-Path $scratch 'sabrec.sabre'
$linker = Join-Path $scratch 'sabre-elf-object.sabre'
$assembler = Join-Path $scratch 'sabre-asm.sabre'
$imageWriter = Join-Path $root 'linker/src/elf_image.sabre'
try {
    & (Join-Path $root 'bootstrap/stage0/bundle_frontend.ps1') -Output $compiler
    & (Join-Path $root 'bootstrap/stage0/bundle_elf_object.ps1') -Output $linker
    & (Join-Path $root 'bootstrap/stage0/bundle_assembler.ps1') -Output $assembler
    $examples = Join-Path $root 'examples/stage0'
    $entry = Join-Path $examples 'native_entry.sabre'
    $loop = Join-Path $examples 'native_entry_loop.sabre'
    $unsigned = Join-Path $examples 'native_entry_unsigned.sabre'
    $narrow = Join-Path $examples 'native_entry_narrow.sabre'
    $wide = Join-Path $examples 'native_entry_wide.sabre'
    $calls = Join-Path $examples 'check_routines.sabre'
    $tailCall = Join-Path $examples 'native_entry_tail_call.sabre'
    $recursion = Join-Path $examples 'entry_recursive_routines.sabre'
    $large = Join-Path $scratch 'large.sabre'
    [IO.File]::WriteAllText($large, ('unit main() -> I32 { change n = -34;' + (' n += 2;' * 38) + ' give n; }'), $utf8)
    Test-Object 'x86_64-linux' 62 '_start' 'x86_64-linux' 'linux-entry.o' $entry
    Test-Object 'aarch64-linux' 183 '_start' 'aarch64-linux' 'linux-entry.o' $entry
    Test-Object 'x86_64-none' 62 'main' 'x86_64-linux' 'bare-entry.o' $loop
    Test-Object 'aarch64-none' 183 'main' 'aarch64-linux' 'bare-entry.o' $loop
    Test-Object 'x86_64-none' 62 'main' 'x86_64-linux' 'bare-unsigned.o' $unsigned
    Test-Object 'aarch64-none' 183 'main' 'aarch64-linux' 'bare-unsigned.o' $unsigned
    Test-Object 'x86_64-linux' 62 '_start' 'x86_64-linux' 'linux-large.o' $large
    Test-Object 'aarch64-linux' 183 '_start' 'aarch64-linux' 'linux-large.o' $large
    Test-Object 'x86_64-none' 62 'main' 'x86_64-linux' 'bare-large.o' $large
    Test-Object 'aarch64-none' 183 'main' 'aarch64-linux' 'bare-large.o' $large
    Test-Object 'x86_64-none' 62 'main' 'x86_64-linux' 'bare-narrow.o' $narrow
    Test-Object 'aarch64-none' 183 'main' 'aarch64-linux' 'bare-narrow.o' $narrow
    Test-Object 'x86_64-none' 62 'main' 'x86_64-linux' 'bare-wide.o' $wide
    Test-Object 'aarch64-none' 183 'main' 'aarch64-linux' 'bare-wide.o' $wide
    Test-Object 'x86_64-none' 62 'main' 'x86_64-linux' 'bare-routines.o' $calls
    Test-Object 'aarch64-none' 183 'main' 'aarch64-linux' 'bare-routines.o' $calls
    Test-Object 'x86_64-none' 62 'main' 'x86_64-linux' 'bare-tail-routine.o' $tailCall
    Test-Object 'aarch64-none' 183 'main' 'aarch64-linux' 'bare-tail-routine.o' $tailCall
    Test-Object 'x86_64-none' 62 'main' 'x86_64-linux' 'bare-recursive-routine.o' $recursion
    Test-Object 'aarch64-none' 183 'main' 'aarch64-linux' 'bare-recursive-routine.o' $recursion
    $modules = Join-Path $examples 'modules'
    $mainModule = Join-Path $modules 'main.sabre'
    $libraries = @((Join-Path $modules 'facade.sabre'), (Join-Path $modules 'math.sabre'))
    Test-Object 'x86_64-none' 62 'main' 'x86_64-linux' 'bare-module-reexports.o' $mainModule -Modules $libraries
    Test-Object 'aarch64-none' 183 'main' 'aarch64-linux' 'bare-module-reexports.o' $mainModule -Modules $libraries

    foreach ($target in @('x86_64-linux', 'aarch64-linux')) {
        $code = [byte[]]::new(1280)
        [IO.File]::ReadAllBytes((Join-Path $scratch "$target-linux-entry.bin")).CopyTo($code, 0)
        $raw = Join-Path $scratch "$target-max.bin"
        $maximum = Join-Path $scratch "$target-max.o"
        $image = Join-Path $scratch "$target-object-1280.elf"
        [IO.File]::WriteAllBytes($raw, $code)
        $message = & $seed $linker $target $raw $maximum
        Check ($LASTEXITCODE -eq 0 -and -not $message -and (Get-Item -LiteralPath $maximum).Length -eq 1760) "$target object at capacity"
        $message = & $seed $imageWriter --object $target $maximum $image
        Check ($LASTEXITCODE -eq 0 -and -not $message) "${target} link object at capacity: $message"
        Check ([BitConverter]::ToString([IO.File]::ReadAllBytes($image), 176, 1280) -ceq [BitConverter]::ToString($code)) "$target exact object entry bytes"
        Export-Executable $target $image
        Write-Output "PASS $target links the exact 1280-byte object entry limit"
    }

    $prefixed = Join-Path $scratch 'prefixed.bin'
    $object = Join-Path $scratch 'prefixed.o'
    $executable = Join-Path $scratch 'prefixed-entry.elf'
    $code = [IO.File]::ReadAllBytes((Join-Path $scratch 'x86_64-linux-linux-entry.bin'))
    [IO.File]::WriteAllBytes($prefixed, [byte[]](@(0xCC) + $code))
    & $seed $linker x86_64-linux $prefixed $object
    Check ($LASTEXITCODE -eq 0) 'nonzero _start fixture'
    $bytes = [IO.File]::ReadAllBytes($object)
    $headers = [int][BitConverter]::ToUInt64($bytes, 40)
    $entry = [int][BitConverter]::ToUInt64($bytes, $headers + 152) + 24
    [BitConverter]::GetBytes([uint64]1).CopyTo($bytes, $entry + 8)
    [BitConverter]::GetBytes([uint64]$code.Length).CopyTo($bytes, $entry + 16)
    [IO.File]::WriteAllBytes($object, $bytes)
    & $seed $imageWriter --object x86_64-linux $object $executable
    Check ($LASTEXITCODE -eq 0) 'linking a nonzero _start offset'
    Check ([BitConverter]::ToUInt64([IO.File]::ReadAllBytes($executable), 24) -eq 0x4000B1) 'nonzero entry offset'
    Export-Executable 'x86_64-linux' $executable
    Write-Output 'PASS ELF linker uses a nonzero _start symbol offset'

    $bin = Join-Path $scratch 'invalid.bin'
    $destination = Join-Path $scratch 'guard.o'
    [IO.File]::WriteAllText($destination, 'keep', $utf8)
    foreach ($length in @(0, 3, 1281)) {
        [IO.File]::WriteAllBytes($bin, [byte[]]::new($length))
        $message = & $seed $linker aarch64-linux $bin $destination
        Check ($LASTEXITCODE -eq 1 -and $message -match '^E50(01|09):') "invalid ELF object of size $length accepted"
        Check ([IO.File]::ReadAllText($destination) -ceq 'keep') 'invalid ELF object changed the destination'
    }
    Write-Output 'PASS invalid ELF object input preserves the destination'

    foreach ($isa in @('x86_64', 'aarch64')) {
        $bare = Join-Path $scratch "$isa-none-bare-entry.o"
        $message = & $seed $imageWriter --object "$isa-linux" $bare $destination
        Check ($LASTEXITCODE -eq 1 -and $message -match '^E6001:') "$isa main accepted as a Linux process entry"
    }
    $bytes[40] = 255
    $bytes[41] = 255
    [IO.File]::WriteAllBytes($object, $bytes)
    $message = & $seed $imageWriter --object x86_64-linux $object $destination
    Check ($LASTEXITCODE -eq 1 -and $message -match '^E6008:') 'invalid section table accepted'
    Check ([IO.File]::ReadAllText($destination) -ceq 'keep') 'rejected link changed the destination'
    Write-Output 'PASS missing _start and invalid ELF section table rejected'
} finally {
    $resolvedScratch = (Resolve-Path -LiteralPath $scratch).Path
    if ((Split-Path -Parent $resolvedScratch) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
