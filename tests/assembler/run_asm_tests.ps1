# Run with: powershell -NoProfile -ExecutionPolicy Bypass -File tests/assembler/run_asm_tests.ps1
# Assemble textual x64 and ARM64 programs with SABRE, link ELF and check bytes.
param([string]$ExecutionDirectory)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $root 'bootstrap/stage0/seed.exe'
$bundle = Join-Path $root 'bootstrap/stage0/bundle_assembler.ps1'
$linker = Join-Path $root 'linker/src/elf_image.sabre'
$utf8 = [Text.UTF8Encoding]::new($false)

function Check($condition, [string]$description) {
    if (-not $condition) { throw $description }
}

function Check-Bytes([string]$architecture, [string]$source, [string]$expected) {
    $binary = Join-Path $scratch "$architecture.bin"
    & $seed $assembler $architecture $source $binary
    Check ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $binary)) "$architecture assembly failed"
    $bytes = [IO.File]::ReadAllBytes($binary)
    Check ([BitConverter]::ToString($bytes).Replace('-', '') -ceq $expected) "$architecture instruction bytes differ"
    return ,$bytes
}

function Check-Executable([string]$architecture, [int]$machine, [string]$example, [string]$expected) {
    $target = "$architecture-linux"
    $code = Check-Bytes $architecture (Join-Path $root "examples/assembler/$example") $expected
    $image = Join-Path $scratch "$target.elf"
    & $seed $linker $target (Join-Path $scratch "$architecture.bin") $image
    Check ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $image)) "$target link failed"
    $bytes = [IO.File]::ReadAllBytes($image)
    Check ([BitConverter]::ToUInt16($bytes, 18) -eq $machine) "$target wrong ELF machine"
    Check ([BitConverter]::ToUInt64($bytes, 24) -eq 0x4000B0) "$target wrong ELF entry"
    Check ([BitConverter]::ToUInt64($bytes, 96) -eq 176 + $code.Length) "$target load segment has the wrong extent"
    Check ([BitConverter]::ToString($bytes, 176, $code.Length).Replace('-', '') -ceq $expected) "$target linker changed the machine code"

    if ($ExecutionDirectory) {
        $destination = Join-Path $ExecutionDirectory $target
        $manifest = Join-Path $destination 'manifest.tsv'
        Check (Test-Path -LiteralPath $manifest -PathType Leaf) "$target execution manifest missing"
        $name = 'assembler-exit42.elf'
        $output = Join-Path $destination $name
        Check (-not (Test-Path -LiteralPath $output)) "$target assembly fixture already exists"
        Copy-Item -LiteralPath $image -Destination $output
        [IO.File]::AppendAllText($manifest, "$name`t42`n", $utf8)
    }
    Write-Output "PASS $target assemble and link an ELF from source text"
}

function Check-Rejection([string]$name, [string]$target, [string]$source, [string]$diagnostic) {
    $inputFile = Join-Path $scratch "$name.sasm"
    $output = Join-Path $scratch "$name.bin"
    [IO.File]::WriteAllText($inputFile, $source, $utf8)
    $message = (& $seed $assembler $target $inputFile $output | Out-String).Trim()
    Check ($LASTEXITCODE -eq 1 -and $message.StartsWith($diagnostic + ':')) "$name diagnostic was '$message'"
    Check (-not (Test-Path -LiteralPath $output)) "$name left an output file"
    Write-Output "PASS $name rejected with $diagnostic"
}

$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
$scratch = Join-Path $tempRoot ('sabre-asm-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$assembler = Join-Path $scratch 'sabre-asm.sabre'
try {
    & $bundle -Output $assembler
    Check-Executable 'x86_64' 62 'exit42-x64.sasm' 'E90B00000048B82A00000000000000C3E8F0FFFFFF4889C748B83C000000000000000F05'
    Check-Executable 'aarch64' 183 'exit42-arm64.sasm' '03000014400580D2C0035FD6FEFFFF97A80B80D2010000D4'

    $numbers = Join-Path $scratch 'numbers.sasm'
    $numericSource = "mov r14, -9223372036854775808`r`nmov r15, 0x7fff_ffff_ffff_ffff`rmov r8, 0b10_10`nmov r9, 0o52`nret // final comment"
    [IO.File]::WriteAllText($numbers, $numericSource, $utf8)
    Remove-Item -LiteralPath (Join-Path $scratch 'x86_64.bin')
    $null = Check-Bytes 'x86_64' $numbers '49BE000000000000008049BFFFFFFFFFFFFFFF7F49B80A0000000000000049B92A00000000000000C3'
    Write-Output 'PASS x86_64 signed literals, all bases, comments and mixed line endings'

    Check-Rejection 'unknown-instruction' 'x86_64' 'bogus' 'E5001'
    Check-Rejection 'duplicate-label' 'x86_64' "again:`nnop`nagain:`nret" 'E6003'
    Check-Rejection 'undefined-label' 'aarch64' 'bl target' 'E6001'
    Check-Rejection 'short-branch-range' 'x86_64' ("jmp8 far`n" + ('mov rax, 0' + "`n") * 13 + "far:`nret") 'E6002'
    Check-Rejection 'register-range' 'aarch64' 'movz x32, #0' 'E5003'
    Check-Rejection 'immediate-range' 'aarch64' 'svc #65536' 'E5003'
    Check-Rejection 'integer-overflow' 'x86_64' 'mov rax, 9223372036854775808' 'E5003'
    Check-Rejection 'binary-digit-range' 'x86_64' 'mov rax, 0b12' 'E5003'
    Check-Rejection 'underscore-position' 'x86_64' 'mov rax, 0x2_' 'E5003'
    Check-Rejection 'excess-operand' 'aarch64' 'ret x1' 'E1001'
    Check-Rejection 'record-capacity' 'aarch64' ("nop`n" * 33) 'E5009'
    Check-Rejection 'source-capacity' 'x86_64' ('//' + ('a' * 1023)) 'E5009'
} finally {
    $resolvedScratch = (Resolve-Path -LiteralPath $scratch).Path
    if ((Split-Path -Parent $resolvedScratch) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
