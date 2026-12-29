# Run with: powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_elf_tests.ps1
# Assemble x86-64 and AArch64 entry code with SABRE, then write ELF files.
# Inspect the serialized headers and entry bytes without requiring a Linux host.
param([string]$ExecutionDirectory)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $root 'bootstrap\stage0\seed.exe'
$writer = Join-Path $root 'linker\src\elf_image.sabre'
if (-not (Test-Path -LiteralPath $seed -PathType Leaf)) {
    throw 'Generate the seed with bootstrap/stage0/inject.ps1 first.'
}

function Assert-Elf($ok, [string]$description) {
    if (-not $ok) { throw $description }
}

function Test-Image([string]$target, [int]$machine, [byte[]]$entry, [string]$assemblerUnit) {
    $inputFile = Join-Path $scratch 'entry.bin'
    $outputFile = Join-Path $scratch "$target.elf"
    $assembler = [IO.File]::ReadAllText((Join-Path $root "assembler\src\$assemblerUnit.sabre"))
    $fixture = [IO.File]::ReadAllText((Join-Path $PSScriptRoot "entries\$target.sabre"))
    $sourcePath = Join-Path $scratch "assemble-$target.sabre"
    $source = "$assembler`n$fixture".Replace("`r`n", "`n")
    $utf8 = [Text.UTF8Encoding]::new($false)
    Assert-Elf ($utf8.GetByteCount($source) -lt 65536) "$target assembler fixture exceeds the stage0 source buffer"
    [IO.File]::WriteAllText($sourcePath, $source, $utf8)
    Push-Location -LiteralPath $scratch
    try {
        & $seed $sourcePath
        Assert-Elf ($LASTEXITCODE -eq 0) "$target assembler fixture failed (exit $LASTEXITCODE)"
    } finally {
        Pop-Location
    }
    $assembled = [IO.File]::ReadAllBytes($inputFile)
    Assert-Elf ([BitConverter]::ToString($assembled) -ceq [BitConverter]::ToString($entry)) "$target instruction bytes differ"
    & $seed $writer $target $inputFile $outputFile
    Assert-Elf ($LASTEXITCODE -eq 0) "$target emitter failed"

    $elf = [IO.File]::ReadAllBytes($outputFile)
    $imageLength = 176 + $entry.Length
    Assert-Elf ($elf.Length -eq 512) "$target wrong file length"
    Assert-Elf ([BitConverter]::ToString($elf, 0, 8) -ceq '7F-45-4C-46-02-01-01-00') "$target wrong ELF identification"
    Assert-Elf ([BitConverter]::ToUInt16($elf, 16) -eq 2) "$target wrong executable type"
    Assert-Elf ([BitConverter]::ToUInt16($elf, 18) -eq $machine) "$target wrong machine"
    Assert-Elf ([BitConverter]::ToUInt32($elf, 20) -eq 1) "$target wrong ELF version"
    Assert-Elf ([BitConverter]::ToUInt64($elf, 24) -eq 0x4000B0) "$target wrong entry address"
    Assert-Elf ([BitConverter]::ToUInt64($elf, 32) -eq 64) "$target wrong program header offset"
    Assert-Elf ([BitConverter]::ToUInt64($elf, 40) -eq 0) "$target unexpected section table"
    Assert-Elf ([BitConverter]::ToUInt16($elf, 52) -eq 64) "$target wrong ELF header size"
    Assert-Elf ([BitConverter]::ToUInt16($elf, 54) -eq 56) "$target wrong program header size"
    Assert-Elf ([BitConverter]::ToUInt16($elf, 56) -eq 2) "$target wrong program header count"
    Assert-Elf ([BitConverter]::ToUInt32($elf, 64) -eq 1) "$target missing PT_LOAD"
    Assert-Elf ([BitConverter]::ToUInt32($elf, 68) -eq 5) "$target wrong segment permissions"
    Assert-Elf ([BitConverter]::ToUInt64($elf, 72) -eq 0) "$target wrong segment offset"
    Assert-Elf ([BitConverter]::ToUInt64($elf, 80) -eq 0x400000) "$target wrong virtual address"
    Assert-Elf ([BitConverter]::ToUInt64($elf, 88) -eq 0x400000) "$target wrong physical address"
    Assert-Elf ([BitConverter]::ToUInt64($elf, 96) -eq $imageLength) "$target wrong segment file size"
    Assert-Elf ([BitConverter]::ToUInt64($elf, 104) -eq $imageLength) "$target wrong segment memory size"
    Assert-Elf ([BitConverter]::ToUInt64($elf, 112) -eq 65536) "$target wrong segment alignment"
    Assert-Elf ([BitConverter]::ToUInt32($elf, 120) -eq 0x6474E551) "$target missing PT_GNU_STACK"
    Assert-Elf ([BitConverter]::ToUInt32($elf, 124) -eq 6) "$target stack must be writable and non-executable"
    Assert-Elf ([BitConverter]::ToString($elf, 176, $entry.Length) -ceq [BitConverter]::ToString($entry)) "$target changed the entry bytes"
    Assert-Elf (-not ($elf[$imageLength..511] | Where-Object { $_ -ne 0 })) "$target nonzero padding"
    Write-Output "PASS $target ELF headers and entry bytes"
}

function Test-LargeImage([string]$target, [byte[]]$entry, [int]$extent) {
    $inputFile = Join-Path $scratch "$target-large.bin"
    $outputFile = Join-Path $scratch "$target-large.elf"
    $code = [byte[]]::new($extent)
    $tail = $extent - $entry.Length
    if ($target -eq 'aarch64-linux') {
        [BitConverter]::GetBytes([uint32](0x14000000 -bor ($tail -shr 2))).CopyTo($code, 0)
    } else {
        $code[0] = 0xE9
        [BitConverter]::GetBytes([int]($tail - 5)).CopyTo($code, 1)
    }
    $entry.CopyTo($code, $tail)
    [IO.File]::WriteAllBytes($inputFile, $code)
    & $seed $writer $target $inputFile $outputFile
    Assert-Elf ($LASTEXITCODE -eq 0) "$target ELF raw entry with $extent bytes failed"
    $elf = [IO.File]::ReadAllBytes($outputFile)
    Assert-Elf ($elf.Length -eq 176 + $extent -and [BitConverter]::ToUInt64($elf, 96) -eq $elf.Length) "$target large ELF extent"
    Assert-Elf ([BitConverter]::ToString($elf, 176, $extent) -ceq [BitConverter]::ToString($code)) "$target large ELF entry bytes"
    if ($ExecutionDirectory) {
        $directory = Join-Path $ExecutionDirectory $target
        $name = "elf-entry-$extent.elf"
        $destination = Join-Path $directory $name
        $manifest = Join-Path $directory 'manifest.tsv'
        Assert-Elf ((Test-Path -LiteralPath $manifest -PathType Leaf) -and
            -not (Test-Path -LiteralPath $destination)) "$target execution manifest or output path"
        Copy-Item -LiteralPath $outputFile -Destination $destination
        [IO.File]::AppendAllText($manifest, "$name`t42`n", [Text.UTF8Encoding]::new($false))
    }
    Write-Output "PASS $target links $extent entry bytes with the exit code after the former size limit"
}

$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
$scratch = Join-Path $tempRoot ('sabre-elf-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
    # Linux exit(42), using the respective syscall ABI.
    $x64Entry = [byte[]](
        0x48, 0xBF, 41, 0, 0, 0, 0, 0, 0, 0,
        0x48, 0xB8, 3, 0, 0, 0, 0, 0, 0, 0,
        0x48, 0x31, 0xC7, 0x48, 0x39, 0xC7,
        0x48, 0xB8, 60, 0, 0, 0, 0, 0, 0, 0,
        0x0F, 5
    )
    Test-Image 'x86_64-linux' 62 $x64Entry 'driver'
    $armEntry = [byte[]](0x40, 0x05, 0x80, 0xD2, 0xA8, 0x0B, 0x80, 0xD2, 1, 0, 0, 0xD4)
    Test-Image 'aarch64-linux' 183 $armEntry 'aarch64'

    Test-LargeImage 'x86_64-linux' $x64Entry 4095
    Test-LargeImage 'x86_64-linux' $x64Entry 4096
    Test-LargeImage 'aarch64-linux' $armEntry 4096

    $largeInput = Join-Path $scratch 'oversized.bin'
    $largeOutput = Join-Path $scratch 'x86_64-linux-large.elf'
    $elf = [IO.File]::ReadAllBytes($largeOutput)
    [IO.File]::WriteAllBytes($largeInput, [byte[]]::new(4097))
    $message = & $seed $writer 'x86_64-linux' $largeInput $largeOutput
    Assert-Elf ($LASTEXITCODE -eq 1 -and $message -like 'E5009:*') 'The 4097-byte entry must be rejected'
    Assert-Elf ([BitConverter]::ToString([IO.File]::ReadAllBytes($largeOutput)) -ceq [BitConverter]::ToString($elf)) 'A rejected entry changed the prior ELF image'
    Write-Output 'PASS exact ELF entry capacity and destination preservation'

    $invalidEntry = Join-Path $scratch 'invalid.bin'
    $rejectedImage = Join-Path $scratch 'invalid.elf'
    [IO.File]::WriteAllBytes($invalidEntry, [byte[]](0xC3))
    & $seed $writer 'aarch64-linux' $invalidEntry $rejectedImage
    Assert-Elf ($LASTEXITCODE -eq 1) 'Misaligned AArch64 entry was accepted'
    Assert-Elf (-not (Test-Path -LiteralPath $rejectedImage)) 'Rejected entry created an executable'
    Write-Output 'PASS misaligned AArch64 entry rejected'
} finally {
    $resolvedScratch = (Resolve-Path -LiteralPath $scratch).Path
    if ((Split-Path -Parent $resolvedScratch) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
