# Parse-check suite for SABRE source units.
# Every .sabre file under the toolchain source directories must be accepted by
# the stage0 seed (exit 0). The seed runs a unit body while parsing it, so the
# check runs in a scratch directory; no unit here writes outside it.
# Operating-system glue, not part of SABRE.
$ErrorActionPreference = 'Stop'

$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $root 'bootstrap\stage0\seed.exe'
if (-not (Test-Path $seed)) {
    throw "seed.exe not found at $seed. Generate it with: powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1"
}

$sourceRoots = @('assembler', 'linker', 'compiler', 'stdlib', 'selfhost', 'targets', 'runtime', 'packages', 'tools')
$files = @()
foreach ($name in $sourceRoots) {
    $dir = Join-Path $root $name
    if (Test-Path $dir) {
        $files += Get-ChildItem $dir -Recurse -Filter *.sabre -File |
            Where-Object { $_.FullName -notmatch '\\target\\|\\build\\|\\\.git\\' }
    }
}
if ($files.Count -eq 0) {
    throw 'no .sabre source units found'
}

$scratch = Join-Path ([IO.Path]::GetTempPath()) ('sabre-parse-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch -Force | Out-Null
$original = Get-Location
$passed = 0
$failed = 0
$parserRegressionExit = 1
try {
    Set-Location $scratch
    foreach ($file in ($files | Sort-Object FullName)) {
        $raw = (& $seed $file.FullName 2>&1 | Out-String)
        $code = $LASTEXITCODE
        $rel = $file.FullName.Substring($root.Length).TrimStart('\')
        if ($code -eq 0) {
            $passed++
            Write-Output "PASS  $rel"
        }
        else {
            $failed++
            Write-Output ("FAIL  {0}: expected exit 0, got {1}; output [{2}]" -f $rel, $code, $raw.Trim())
        }
    }
    $parserSource = [IO.File]::ReadAllText((Join-Path $root 'compiler\src\parser.sabre'))
    $parserCases = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'parser_regressions.sabre'))
    $parserProbe = Join-Path $scratch 'parser_probe.sabre'
    [IO.File]::WriteAllText($parserProbe, "$parserSource`n$parserCases", [Text.UTF8Encoding]::new($false))
    & $seed $parserProbe
    $parserRegressionExit = $LASTEXITCODE
    if ($parserRegressionExit -eq 0) {
        Write-Output 'PASS  parser token-stream regressions'
    } else {
        Write-Output "FAIL  parser token-stream regressions (exit $parserRegressionExit)"
    }
}
finally {
    Set-Location $original
    Remove-Item -Recurse -Force $scratch -ErrorAction SilentlyContinue
}

Write-Output ''
Write-Output ("{0} passed, {1} failed, {2} units checked" -f $passed, $failed, $files.Count)
if ($failed -ne 0 -or $parserRegressionExit -ne 0) { exit 1 }
