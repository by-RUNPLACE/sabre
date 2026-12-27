# Run with: powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_wasm_tests.ps1
# Execute the actual SABRE module writer and check one-byte and multi-byte LEB sizes.
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $root 'bootstrap\stage0\seed.exe'
if (-not (Test-Path -LiteralPath $seed -PathType Leaf)) {
    throw 'Generate the seed with bootstrap/stage0/inject.ps1 first.'
}
$writer = [IO.File]::ReadAllText((Join-Path $root 'assembler\src\wasm.sabre'))

function Test-Module([byte[]]$instructions, [byte[]]$codePrefix, [int]$result) {
    $header = [byte[]](
        0, 97, 115, 109, 1, 0, 0, 0, # magic and version
        1, 5, 1, 96, 0, 1, 127, # one () -> i32 type
        3, 2, 1, 0, # one function of type 0
        7, 8, 1, 4, 109, 97, 105, 110, 0, 0 # export main, function index 0
    )
    $expected = $header + $codePrefix + $instructions + [byte]11
    $sourcePath = Join-Path $scratch "build-$result.sabre"
    $output = "main-$result.wasm"
    $slots = ('0,' * ($expected.Length - 1)) + '0'
    $fixture = @"
unit main() -> I32 {
    value code = [$($instructions -join ',')];
    select wasmI32Module([], code) != -1 {
        true => { give 1; }
    }
    change image = [$slots];
    select wasmI32Module(image, code) != $($expected.Length) {
        true => { give 2; }
    }
    file.save("$output", image);
    give 0;
}
"@
    [IO.File]::WriteAllText($sourcePath, "$writer`n$fixture", [Text.UTF8Encoding]::new($false))
    & $seed $sourcePath
    if ($LASTEXITCODE -ne 0) { throw "WASM writer failed for expected result $result" }
    $data = [IO.File]::ReadAllBytes((Join-Path $scratch $output))
    if ([BitConverter]::ToString($data) -cne [BitConverter]::ToString([byte[]]$expected)) {
        throw "WASM bytes differ for expected result $result"
    }
    Write-Output "PASS WASM bytes for main returning $result"
}

$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
$scratch = Join-Path $tempRoot ('sabre-wasm-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
Push-Location -LiteralPath $scratch
try {
    # i32.const 19, i32.const 23, i32.add.
    Test-Module ([byte[]](65, 19, 65, 23, 106)) ([byte[]](10, 9, 1, 7, 0)) 42
    # 128 nop instructions, then i32.const -65 (SLEB128 BF 7F).
    Test-Module ([byte[]](@(1) * 128 + (65, 191, 127))) ([byte[]](10, 136, 1, 1, 133, 1, 0)) -65
} finally {
    Pop-Location
    $resolvedScratch = (Resolve-Path -LiteralPath $scratch).Path
    if ((Split-Path -Parent $resolvedScratch) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
