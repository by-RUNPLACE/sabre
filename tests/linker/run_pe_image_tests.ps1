# Run SABRE assembler and PE linker, inspect the images and execute the x64 entry.
param([string]$WindowsArmExecutionDirectory)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $root 'bootstrap/stage0/seed.exe'
$utf8 = [Text.UTF8Encoding]::new($false)

function Check($condition, [string]$description) {
    if (-not $condition) { throw $description }
}

function Check-Pe([string]$architecture, [int]$machine, [string]$example, [string]$expected, [int]$extent = 0) {
    $binary = Join-Path $scratch "$architecture.bin"
    $image = Join-Path $scratch "$architecture.exe"
    & $seed $assembler $architecture (Join-Path $root "examples/assembler/$example") $binary
    Check ($LASTEXITCODE -eq 0) "$architecture assembly failed"
    $code = [IO.File]::ReadAllBytes($binary)
    Check ([BitConverter]::ToString($code).Replace('-', '') -ceq $expected) "$architecture instruction bytes"
    if ($extent) {
        $tail = $extent - $code.Length
        $padded = [byte[]]::new($extent)
        if ($architecture -eq 'aarch64') {
            [BitConverter]::GetBytes([uint32](0x14000000 -bor ($tail -shr 2))).CopyTo($padded, 0)
        } else {
            $padded[0] = 0xE9
            [BitConverter]::GetBytes([int]($tail - 5)).CopyTo($padded, 1)
        }
        $code.CopyTo($padded, $tail)
        $code = $padded
        [IO.File]::WriteAllBytes($binary, $code)
    }
    & $seed $linker "$architecture-windows" $binary $image
    Check ($LASTEXITCODE -eq 0) "$architecture link failed"
    $bytes = [IO.File]::ReadAllBytes($image)
    $slot = [int]([Math]::Ceiling($code.Length / 8.0) * 8)
    $textSize = [int]([Math]::Ceiling(($slot + 8) / 512.0) * 512)
    $relocOffset = 512 + $textSize
    Check ($bytes.Length -eq $relocOffset + 512) "$architecture image length"
    Check ([BitConverter]::ToUInt16($bytes, 0) -eq 0x5A4D) 'DOS signature'
    Check ([BitConverter]::ToUInt32($bytes, 60) -eq 64) 'e_lfanew'
    Check ([BitConverter]::ToUInt32($bytes, 64) -eq 0x4550) 'PE signature'
    Check ([BitConverter]::ToUInt16($bytes, 68) -eq $machine) 'COFF machine'
    Check ([BitConverter]::ToUInt16($bytes, 70) -eq 2) 'COFF section count'
    Check ([BitConverter]::ToUInt16($bytes, 88) -eq 0x20B) 'optional header magic'
    Check ([BitConverter]::ToUInt32($bytes, 92) -eq $textSize) 'optional header code size'
    Check ([BitConverter]::ToUInt32($bytes, 104) -eq 0x1000) 'entry RVA'
    Check ([BitConverter]::ToUInt32($bytes, 144) -eq 0x3000) 'mapped image size'
    Check ([BitConverter]::ToUInt16($bytes, 158) -eq 0x0160) 'ASLR and NX flags'
    Check ([BitConverter]::ToUInt32($bytes, 208) -eq 0) 'no import directory'
    Check ([BitConverter]::ToUInt32($bytes, 224) -eq 0) 'no exception directory on a leaf program'
    Check ([BitConverter]::ToUInt32($bytes, 240) -eq 0x2000 -and [BitConverter]::ToUInt32($bytes, 244) -eq 12) 'relocation directory'
    Check ([Text.Encoding]::ASCII.GetString($bytes, 328, 5) -ceq '.text') '.text name'
    Check ([BitConverter]::ToUInt32($bytes, 336) -eq $slot + 8 -and
        [BitConverter]::ToUInt32($bytes, 344) -eq $textSize) '.text sizes'
    Check ([BitConverter]::ToUInt32($bytes, 348) -eq 512 -and [BitConverter]::ToUInt32($bytes, 364) -eq 0x60000020) '.text offset and permissions'
    Check ([Text.Encoding]::ASCII.GetString($bytes, 368, 6) -ceq '.reloc') '.reloc name'
    Check ([BitConverter]::ToUInt32($bytes, 388) -eq $relocOffset -and [BitConverter]::ToUInt32($bytes, 404) -eq 0x42000040) '.reloc offset and permissions'
    Check ([BitConverter]::ToString($bytes, 512, $code.Length) -ceq [BitConverter]::ToString($code)) "$architecture entry bytes"
    Check ([BitConverter]::ToUInt64($bytes, 512 + $slot) -eq 0x140001000) 'entry address slot'
    Check ([BitConverter]::ToUInt32($bytes, $relocOffset) -eq 0x1000 -and [BitConverter]::ToUInt32($bytes, $relocOffset + 4) -eq 12) 'base relocation block'
    Check ([BitConverter]::ToUInt16($bytes, $relocOffset + 8) -eq (0xA000 + $slot) -and [BitConverter]::ToUInt16($bytes, $relocOffset + 10) -eq 0) 'DIR64 fixup and padding'

    $checksum = [BitConverter]::ToUInt32($bytes, 152)
    [Array]::Clear($bytes, 152, 4)
    $sum = 0
    for ($i = 0; $i -lt $bytes.Length; $i += 2) {
        $sum += [BitConverter]::ToUInt16($bytes, $i)
        $sum = ($sum -band 65535) + ($sum -shr 16)
    }
    $sum = ($sum -band 65535) + ($sum -shr 16)
    Check ($checksum -eq $sum + $bytes.Length) 'PE checksum'

    if ($architecture -eq 'x86_64') {
        $start = [Diagnostics.ProcessStartInfo]::new($image)
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $process = [Diagnostics.Process]::Start($start)
        try {
            if (-not $process.WaitForExit(5000)) {
                $process.Kill()
                $process.WaitForExit()
                throw "$architecture sample timed out"
            }
            Check ($process.ExitCode -eq 42) "$architecture exit code $($process.ExitCode), expected 42"
        } finally {
            $process.Dispose()
        }
        Write-Output "PASS Windows x64 $($code.Length)-byte entry links and exits 42"
    } else {
        if ($WindowsArmExecutionDirectory) {
            $destination = Join-Path $WindowsArmExecutionDirectory 'aarch64-windows'
            $manifest = Join-Path $destination 'manifest.tsv'
            Check (Test-Path -LiteralPath $manifest -PathType Leaf) 'Windows ARM64 execution manifest missing'
            $name = if ($extent) { "assembler-exit42-$extent.exe" } else { 'assembler-exit42.exe' }
            $output = Join-Path $destination $name
            Check (-not (Test-Path -LiteralPath $output)) 'Windows ARM64 assembly fixture already exists'
            Copy-Item -LiteralPath $image -Destination $output
            [IO.File]::AppendAllText($manifest, "$name`t42`n", $utf8)
        }
        Write-Output "PASS Windows ARM64 $($code.Length)-byte entry PE structure, relocation and checksum"
    }
}

$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
$scratch = Join-Path $tempRoot ('sabre-pe-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$assembler = Join-Path $scratch 'assembler.sabre'
$linker = Join-Path $scratch 'linker.sabre'
try {
    & (Join-Path $root 'bootstrap/stage0/bundle_assembler.ps1') -Output $assembler
    & (Join-Path $root 'bootstrap/stage0/bundle_pe_linker.ps1') -Output $linker
    Check-Pe 'x86_64' 0x8664 'exit42-windows-x64.sasm' '48B82A00000000000000C3'
    Check-Pe 'aarch64' 0xAA64 'exit42-windows-arm64.sasm' '400580D2C0035FD6'
    Check-Pe 'x86_64' 0x8664 'exit42-windows-x64.sasm' '48B82A00000000000000C3' 505
    Check-Pe 'aarch64' 0xAA64 'exit42-windows-arm64.sasm' '400580D2C0035FD6' 508
    Check-Pe 'x86_64' 0x8664 'exit42-windows-x64.sasm' '48B82A00000000000000C3' 4088
    Check-Pe 'aarch64' 0xAA64 'exit42-windows-arm64.sasm' '400580D2C0035FD6' 4088

    $inputFile = Join-Path $scratch 'invalid.bin'
    $output = Join-Path $scratch 'unchanged.exe'
    [IO.File]::WriteAllText($output, 'keep', $utf8)
    foreach ($length in @(0, 3, 4092)) {
        [IO.File]::WriteAllBytes($inputFile, [byte[]]::new($length))
        $message = & $seed $linker aarch64-windows $inputFile $output
        Check ($LASTEXITCODE -eq 1 -and $message -like 'sabre-pe:*') "invalid entry length $length accepted"
        Check ([IO.File]::ReadAllText($output) -ceq 'keep') 'invalid entry overwrote destination'
    }
    Write-Output 'PASS empty, partial ARM64 instruction and oversized input rejected before writing'
} finally {
    $resolvedScratch = (Resolve-Path -LiteralPath $scratch).Path
    if ((Split-Path -Parent $resolvedScratch) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
