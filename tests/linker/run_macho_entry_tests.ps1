# Compile SABRE source and link Mach-O objects and signed executables.
# Run with powershell -File tests/linker/run_macho_entry_tests.ps1.
param([string]$OutputDirectory)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $root 'bootstrap/stage0/seed.exe'
$utf8 = [Text.UTF8Encoding]::new($false)

function Check($condition, [string]$description) {
    if (-not $condition) { throw $description }
}

function Read-BigWord([byte[]]$bytes, [int]$offset) {
    return ([uint64]$bytes[$offset] -shl 24) -bor ([uint64]$bytes[$offset + 1] -shl 16) -bor
        ([uint64]$bytes[$offset + 2] -shl 8) -bor [uint64]$bytes[$offset + 3]
}

function Build-Executable([string]$target, [int]$machine, [string]$name) {
    $binary = Join-Path $scratch "$target-$name.bin"
    $executable = Join-Path $scratch "$target-$name.macho"
    $message = & $seed $linker --execute $target $binary $executable
    Check ($LASTEXITCODE -eq 0 -and -not $message) "$target $name link failed: $message"
    $code = [IO.File]::ReadAllBytes($binary)
    $bytes = [IO.File]::ReadAllBytes($executable)
    Check ([BitConverter]::ToUInt32($bytes, 0) -eq 0xFEEDFACFL -and
        [BitConverter]::ToUInt32($bytes, 4) -eq $machine -and
        [BitConverter]::ToUInt32($bytes, 12) -eq 2) "$target $name executable header"
    $commands = @{}
    $offset = 32
    $segmentCount = 0
    for ($index = 0; $index -lt [BitConverter]::ToUInt32($bytes, 16); $index++) {
        $id = [BitConverter]::ToUInt32($bytes, $offset)
        $size = [BitConverter]::ToUInt32($bytes, $offset + 4)
        Check ($size -ge 8 -and $size % 8 -eq 0) "$target $name aligned command"
        $commands[$id] = $offset
        if ($id -eq 25) { $segmentCount++ }
        $offset += $size
    }
    $main = $commands[[uint32]0x80000028L]
    Check ($segmentCount -eq 3 -and $offset -eq 32 + [BitConverter]::ToUInt32($bytes, 20) -and
        $commands.ContainsKey([uint32]12) -and $commands.ContainsKey([uint32]14) -and
        $null -ne $main) "$target $name loader and entry commands"
    $entry = [BitConverter]::ToUInt64($bytes, $main + 8)
    Check ([BitConverter]::ToString($bytes, [int]$entry, $code.Length) -ceq [BitConverter]::ToString($code)) "$target $name machine code payload"
    $sign = $commands[[uint32]29]
    Check ($null -ne $sign) "$target $name signature command"
    $limit = [BitConverter]::ToUInt32($bytes, $sign + 8)
    Check ($limit + [BitConverter]::ToUInt32($bytes, $sign + 12) -eq $bytes.Length -and
        (Read-BigWord $bytes $limit) -eq 0xFADE0CC0L) "$target $name signature extent"
    $directory = $limit + (Read-BigWord $bytes ($limit + 16))
    $hashOffset = $directory + (Read-BigWord $bytes ($directory + 16))
    $pages = Read-BigWord $bytes ($directory + 28)
    Check ((Read-BigWord $bytes $directory) -eq 0xFADE0C02L -and
        (Read-BigWord $bytes ($directory + 32)) -eq $limit -and
        $pages -eq [Math]::Ceiling($limit / 4096.0)) "$target $name CodeDirectory bounds"
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        for ($page = 0; $page -lt $pages; $page++) {
            $start = $page * 4096
            $count = [Math]::Min(4096, $limit - $start)
            $expected = [BitConverter]::ToString($sha.ComputeHash($bytes, $start, $count))
            Check ([BitConverter]::ToString($bytes, $hashOffset + 32 * $page, 32) -ceq $expected) "$target $name signed page $page"
        }
    } finally {
        $sha.Dispose()
    }
    if ($OutputDirectory) {
        $destination = Join-Path $OutputDirectory (Split-Path -Leaf $executable)
        Check (-not (Test-Path -LiteralPath $destination)) 'Mach-O executable already exists'
        Copy-Item -LiteralPath $executable -Destination $destination
        $manifest = Join-Path $OutputDirectory "$target-executables.tsv"
        [IO.File]::AppendAllText($manifest, "$(Split-Path -Leaf $executable)`t42`n", $utf8)
    }
    Write-Output "PASS $target $name links as a signed Mach-O executable"
}

function Build-Object([string]$target, [int]$machine, [string]$name, [string]$source, [string]$expected, [string[]]$Modules) {
    $binary = Join-Path $scratch "$target-$name.bin"
    $object = Join-Path $scratch "$target-$name.o"
    $message = & $seed $frontend --emit-entry $target $source $binary @Modules
    Check ($LASTEXITCODE -eq 0 -and -not $message) "$target $name compile failed: $message"
    $message = & $seed $linker $target $binary $object
    Check ($LASTEXITCODE -eq 0 -and -not $message) "$target $name object failed: $message"
    $code = [IO.File]::ReadAllBytes($binary)
    $bytes = [IO.File]::ReadAllBytes($object)
    $hex = [BitConverter]::ToString($code).Replace('-', '')
    if ($expected) {
        Check ($hex -ceq $expected) "$target $name instructions"
    } elseif ($name -eq 'unsigned') {
        if ($machine -eq 16777223) {
            Check ($hex -cmatch '41D3E8.*0F82.*0F0B') "$target expected SHR, carry branch and UD2"
        } else {
            $words = for ($i = 0; $i -lt $code.Length; $i += 4) { [BitConverter]::ToUInt32($code, $i) }
            Check (($words -contains 0x1AC02529) -and
                ($words | Where-Object { ($_ -band 0xFF00001F) -eq 0x54000003 }) -and
                ($words -contains 0xD4200000L)) "$target expected LSRV, borrow branch and BRK"
        }
    } elseif ($name -eq 'large') {
        Check ($code.Length -gt 511) "$target compiler output must exceed the former native limit"
    } elseif ($name -eq 'narrow') {
        if ($machine -eq 16777223) {
            Check ($hex -cmatch '4083E007.*41D3E8') "$target expected an 8-bit shift-count mask"
        } else {
            $words = for ($i = 0; $i -lt $code.Length; $i += 4) { [BitConverter]::ToUInt32($code, $i) }
            Check (($words -contains 0x53000800) -and ($words -contains 0x1AC02529)) "$target expected an 8-bit shift-count mask"
        }
    } elseif ($name -eq 'wide') {
        if ($machine -eq 16777223) {
            Check ($hex -cmatch '48B800000000000000A8.*49D3E8') "$target expected a 64-bit literal and SHR"
        } else {
            $words = for ($i = 0; $i -lt $code.Length; $i += 4) { [BitConverter]::ToUInt32($code, $i) }
            Check ($words -contains 0x9AC02529L) "$target expected a 64-bit LSRV"
        }
    } elseif ($name -eq 'recursive-routine') {
        if ($machine -eq 16777223) {
            Check ($hex -cmatch '^488D6424A8.*E8[0-9A-F]{8}.*488D642458C3') "$target expected a call and balanced x64 stack frame"
        } else {
            $words = for ($i = 0; $i -lt $code.Length; $i += 4) { [BitConverter]::ToUInt32($code, $i) }
            Check ($words[0] -eq 0xD10143FFL -and ($words -contains 0xF90027FEL) -and
                ($words -contains 0xF94027FEL) -and ($words -contains 0x910143FFL) -and
                ($words | Where-Object { ($_ -band 0xFC000000L) -eq 0x94000000L })) "$target expected BL and an AArch64 frame preserving the link register"
        }
    } elseif ($name -in @('routines', 'tail-routine', 'module-reexports')) {
        if ($machine -eq 16777223) {
            $branch = if ($name -eq 'tail-routine') { 'E9[0-9A-F]{6}FF' } else { 'E9[0-9A-F]{8}' }
            Check ($hex -cmatch "$branch.*C3") "$target $name expected a routine branch and entry RET"
        } else {
            $words = for ($i = 0; $i -lt $code.Length; $i += 4) { [BitConverter]::ToUInt32($code, $i) }
            $mask = if ($name -eq 'tail-routine') { 0xFE000000 } else { 0xFC000000 }
            $branch = if ($name -eq 'tail-routine') { 0x16000000 } else { 0x14000000 }
            Check (($words | Where-Object { ($_ -band $mask) -eq $branch }) -and
                ($words -contains 0xD65F03C0L)) "$target $name expected a routine branch and entry RET"
        }
    } elseif ($machine -eq 16777223) {
        Check ($hex -cmatch '0F8E' -and $hex -cmatch 'E9[0-9A-F]{6}FF') "$target loop guards and backward jump"
    } else {
        $words = for ($i = 0; $i -lt $code.Length; $i += 4) { [BitConverter]::ToInt32($code, $i) }
        Check (($words | Where-Object { ($_ -band 0xFF00001F) -eq 0x5400000D }) -and ($words | Where-Object { ($_ -band 0xFE000000) -eq 0x16000000 })) "$target loop guards and backward jump"
    }
    Check ([BitConverter]::ToString($bytes, 320, $code.Length).Replace('-', '') -ceq $hex) "$target $name text payload"
    Check ([BitConverter]::ToUInt32($bytes, 0) -eq 4277009103 -and [BitConverter]::ToUInt32($bytes, 4) -eq $machine) 'Mach-O magic and machine'
    Check ([BitConverter]::ToUInt32($bytes, 12) -eq 1) 'Mach-O relocatable type'
    Check ([BitConverter]::ToUInt32($bytes, 164) -eq 0 -and [BitConverter]::ToUInt32($bytes, 220) -eq 1) 'no relocations and one symbol'
    $symbol = [BitConverter]::ToUInt32($bytes, 216)
    $strings = [BitConverter]::ToUInt32($bytes, 224)
    Check ([BitConverter]::ToUInt16($bytes, $symbol + 4) -eq 0x010F -and [BitConverter]::ToUInt64($bytes, $symbol + 8) -eq 0) 'external text symbol at zero'
    Check ([Text.Encoding]::ASCII.GetString($bytes, $strings + 1, 5) -ceq '_main') 'entry symbol spelling'
    Check ($bytes.Length -eq $strings + 8) 'exact file extent'
    if ($OutputDirectory) {
        $destination = Join-Path $OutputDirectory (Split-Path -Leaf $object)
        Check (-not (Test-Path -LiteralPath $destination)) 'Mach-O entry output already exists'
        Copy-Item -LiteralPath $object -Destination $destination
    }
    Write-Output "PASS $target $name source compiled to a Mach-O object"
}

$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
$scratch = Join-Path $tempRoot ('sabre-macho-entry-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$frontend = Join-Path $scratch 'sabrec.sabre'
$linker = Join-Path $scratch 'sabre-macho.sabre'
try {
    & (Join-Path $root 'bootstrap/stage0/bundle_frontend.ps1') -Output $frontend
    & (Join-Path $root 'bootstrap/stage0/bundle_macho_linker.ps1') -Output $linker
    $sample = Join-Path $root 'examples/stage0/native_entry.sabre'
    $loop = Join-Path $root 'examples/stage0/native_entry_loop.sabre'
    $unsigned = Join-Path $root 'examples/stage0/native_entry_unsigned.sabre'
    $narrow = Join-Path $root 'examples/stage0/native_entry_narrow.sabre'
    $wide = Join-Path $root 'examples/stage0/native_entry_wide.sabre'
    $calls = Join-Path $root 'examples/stage0/check_routines.sabre'
    $tailCall = Join-Path $root 'examples/stage0/native_entry_tail_call.sabre'
    $recursion = Join-Path $root 'examples/stage0/entry_recursive_routines.sabre'
    $large = Join-Path $scratch 'large.sabre'
    [IO.File]::WriteAllText($large, ('unit main() -> I32 { change n = -34;' + (' n += 2;' * 38) + ' give n; }'), $utf8)
    $trap = Join-Path $scratch 'trap.sabre'
    [IO.File]::WriteAllText($trap, 'unit main() -> I32 { give 2147483647 + 1; }', $utf8)
    Build-Object 'x86_64-macos' 16777223 'return' $sample '48B82A00000000000000C3'
    Build-Object 'aarch64-macos' 16777228 'return' $sample '400580D20100A0D20000018BC0035FD6'
    Build-Object 'x86_64-macos' 16777223 'trap' $trap '0F0B'
    Build-Object 'aarch64-macos' 16777228 'trap' $trap '000020D4'
    Build-Object 'x86_64-macos' 16777223 'loop' $loop ''
    Build-Object 'aarch64-macos' 16777228 'loop' $loop ''
    Build-Object 'x86_64-macos' 16777223 'unsigned' $unsigned ''
    Build-Object 'aarch64-macos' 16777228 'unsigned' $unsigned ''
    Build-Object 'x86_64-macos' 16777223 'large' $large ''
    Build-Object 'aarch64-macos' 16777228 'large' $large ''
    Build-Object 'x86_64-macos' 16777223 'narrow' $narrow ''
    Build-Object 'aarch64-macos' 16777228 'narrow' $narrow ''
    Build-Object 'x86_64-macos' 16777223 'wide' $wide ''
    Build-Object 'aarch64-macos' 16777228 'wide' $wide ''
    Build-Object 'x86_64-macos' 16777223 'routines' $calls ''
    Build-Object 'aarch64-macos' 16777228 'routines' $calls ''
    Build-Object 'x86_64-macos' 16777223 'tail-routine' $tailCall ''
    Build-Object 'aarch64-macos' 16777228 'tail-routine' $tailCall ''
    Build-Object 'x86_64-macos' 16777223 'recursive-routine' $recursion ''
    Build-Object 'aarch64-macos' 16777228 'recursive-routine' $recursion ''
    $modules = Join-Path $root 'examples/stage0/modules'
    $mainModule = Join-Path $modules 'main.sabre'
    $libraries = @((Join-Path $modules 'facade.sabre'), (Join-Path $modules 'math.sabre'))
    Build-Object 'x86_64-macos' 16777223 'module-reexports' $mainModule '' -Modules $libraries
    Build-Object 'aarch64-macos' 16777228 'module-reexports' $mainModule '' -Modules $libraries
    foreach ($name in @('return', 'loop', 'wide', 'recursive-routine', 'module-reexports')) {
        Build-Executable 'x86_64-macos' 16777223 $name
        Build-Executable 'aarch64-macos' 16777228 $name
    }

    $inputFile = Join-Path $scratch 'bad.bin'
    $output = Join-Path $scratch 'keep.o'
    $maximum = [byte[]]::new(1280)
    [BitConverter]::GetBytes([uint32]0xD65F03C0L).CopyTo($maximum, 0)
    [IO.File]::WriteAllBytes($inputFile, $maximum)
    $message = & $seed $linker aarch64-macos $inputFile $output
    Check ($LASTEXITCODE -eq 0 -and -not $message) 'Mach-O failed at 1280 code bytes'
    $file = [IO.File]::ReadAllBytes($output)
    Check ($file.Length -eq 1624 -and [BitConverter]::ToUInt32($file, 216) -eq 1600) 'Mach-O maximum size and symbol offset'
    Check ([BitConverter]::ToString($file, 320, 1280) -ceq [BitConverter]::ToString($maximum)) 'Mach-O maximum-size text was changed'
    Write-Output 'PASS Mach-O 1280-byte limit preserves text and relocates the symbol table'
    [IO.File]::WriteAllText($output, 'keep', $utf8)
    foreach ($length in @(0, 3, 1281)) {
        [IO.File]::WriteAllBytes($inputFile, [byte[]]::new($length))
        $message = & $seed $linker aarch64-macos $inputFile $output
        Check ($LASTEXITCODE -eq 1 -and $message -match '^E50(01|09):') "invalid Mach-O code size $length accepted"
        Check ([IO.File]::ReadAllText($output) -ceq 'keep') 'invalid Mach-O entry replaced the destination'
    }
    Write-Output 'PASS invalid Mach-O entry sizes preserve the destination'
} finally {
    $resolvedScratch = (Resolve-Path -LiteralPath $scratch).Path
    if ((Split-Path -Parent $resolvedScratch) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
