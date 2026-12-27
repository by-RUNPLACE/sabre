# Compile source in SABRE, assemble it and link with the SABRE PE/ELF writers.
param([string]$ElfExecutionDirectory, [string]$WindowsArmExecutionDirectory)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $root 'bootstrap/stage0/seed.exe'
$utf8 = [Text.UTF8Encoding]::new($false)

function Check($condition, [string]$description) {
    if (-not $condition) { throw $description }
}

function Export-Entry([string]$directory, [string]$target, [string]$image, [int]$expected) {
    if (-not $directory) { return }
    $destination = Join-Path $directory $target
    $manifest = Join-Path $destination 'manifest.tsv'
    $name = Split-Path -Leaf $image
    $output = Join-Path $destination $name
    Check (Test-Path -LiteralPath $manifest -PathType Leaf) "$target manifest missing"
    Check (-not (Test-Path -LiteralPath $output)) "$target entry case already exists"
    Copy-Item -LiteralPath $image -Destination $output
    [IO.File]::AppendAllText($manifest, "$name`t$expected`n", $utf8)
}

function Build-Entry([string]$target, [string]$name, [string]$source, [int]$expected) {
    $windows = $target.EndsWith('-windows')
    $binary = Join-Path $scratch "$target-$name.bin"
    $extension = if ($windows) { 'exe' } else { 'elf' }
    $image = Join-Path $scratch "compiler-$name.$extension"
    $message = & $seed $frontend --emit-entry $target $source $binary
    Check ($LASTEXITCODE -eq 0 -and -not $message) "$target compiler diagnostic: $message"
    $linker = if ($windows) { $pe } else { Join-Path $root 'linker/src/elf_image.sabre' }
    $message = & $seed $linker $target $binary $image
    Check ($LASTEXITCODE -eq 0 -and -not $message) "$target linker diagnostic: $message"
    $code = [IO.File]::ReadAllBytes($binary)
    $bytes = [IO.File]::ReadAllBytes($image)
    $offset = if ($windows) { 512 } else { 176 }
    Check ([BitConverter]::ToString($code) -ceq [BitConverter]::ToString($bytes, $offset, $code.Length)) "$target linker changed the entry code"
    if ($target -eq 'x86_64-windows') {
        $process = Start-Process -FilePath $image -WindowStyle Hidden -PassThru
        try {
            if (-not $process.WaitForExit(5000)) {
                $process.Kill()
                $process.WaitForExit()
                throw "$target $name timed out"
            }
            Check ($process.ExitCode -eq $expected) "$target $name exited $($process.ExitCode), expected $expected"
        } finally {
            $process.Dispose()
        }
    } elseif ($windows) {
        Export-Entry $WindowsArmExecutionDirectory $target $image $expected
    } else {
        Export-Entry $ElfExecutionDirectory $target $image ($expected -band 255)
    }
    Write-Output "PASS $target $name compiled and linked"
}

function Reject-Entry([string]$body, [string]$diagnostic) {
    $source = Join-Path $scratch 'rejected.sabre'
    $output = Join-Path $scratch 'rejected.bin'
    [IO.File]::WriteAllText($source, "unit main() -> I32 { $body }", $utf8)
    $message = & $seed $frontend --emit-entry x86_64-windows $source $output
    Check ($LASTEXITCODE -eq 1 -and $message -like "${diagnostic}:*") "expected $diagnostic for $body, got $message"
    Check (-not (Test-Path -LiteralPath $output)) 'rejected source produced entry code'
}

$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
$scratch = Join-Path $tempRoot ('sabre-entry-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$frontend = Join-Path $scratch 'sabrec.sabre'
$pe = Join-Path $scratch 'sabre-pe.sabre'
try {
    & (Join-Path $root 'bootstrap/stage0/bundle_frontend.ps1') -Output $frontend
    & (Join-Path $root 'bootstrap/stage0/bundle_pe_linker.ps1') -Output $pe
    $example = Join-Path $root 'examples/stage0/native_entry.sabre'
    $overflow = Join-Path $scratch 'overflow.sabre'
    $division = Join-Path $scratch 'division.sabre'
    $negative = Join-Path $scratch 'negative.sabre'
    [IO.File]::WriteAllText($overflow, 'unit main() -> I32 { value bad = -2147483648 / -1; give 42; }', $utf8)
    [IO.File]::WriteAllText($division, 'unit main() -> I32 { give 0x1234 % (5 - 5); }', $utf8)
    [IO.File]::WriteAllText($negative, 'unit main() -> I32 { give (~64 | (1 << 32)) >> 0; }', $utf8)
    foreach ($target in @('x86_64-windows', 'aarch64-windows', 'x86_64-linux', 'aarch64-linux')) {
        Build-Entry $target entry $example 42
        Build-Entry $target checked-overflow $overflow 5
        Build-Entry $target zero-divisor $division 4
        Build-Entry $target signed-result $negative -65
    }
    Reject-Entry 'give 2147483648;' 'E3001'
    Reject-Entry 'value n: U32 = 42; give n;' 'E3001'
    Reject-Entry 'give missing + (1 / 0);' 'E2001'
    Reject-Entry 'value n = 1; value n = 2; give n;' 'E2015'
    Reject-Entry 'give 1 == (1 / 0);' 'E5001'
    Reject-Entry 'value n = 1;' 'E5001'
    Write-Output 'PASS semantic and unsupported entry errors preserve the output path'
} finally {
    $resolvedScratch = (Resolve-Path -LiteralPath $scratch).Path
    if ((Split-Path -Parent $resolvedScratch) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
