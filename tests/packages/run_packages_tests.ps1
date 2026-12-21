# Runs every SABRE package manager unit test program with the stage0 seed and
# reports PASS/FAIL per program. A program passes only when it exits 0; its
# exit code is the number of failed checks inside the program.
#
# Usage (from anywhere):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/packages/run_packages_tests.ps1
#
# The seed must exist: bootstrap/stage0/seed.exe. Generate it once with
#   powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $repoRoot 'bootstrap\stage0\seed.exe'
$programsDir = Join-Path $PSScriptRoot 'programs'

if (-not (Test-Path -LiteralPath $seed -PathType Leaf)) {
    Write-Host "FAIL  seed not found: $seed"
    Write-Host "      Generate it with: powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1"
    exit 2
}

$programs = @(Get-ChildItem -LiteralPath $programsDir -Filter '*.sabre' -File | Sort-Object Name)
if ($programs.Count -eq 0) {
    Write-Host "FAIL  no .sabre programs in $programsDir"
    exit 2
}

$passed = 0
$failed = 0

Push-Location $repoRoot
try {
    foreach ($program in $programs) {
        & $seed $program.FullName
        $code = $LASTEXITCODE
        if ($code -eq 0) {
            Write-Host ("PASS  {0}" -f $program.Name)
            $passed++
        }
        else {
            Write-Host ("FAIL  {0}  exit {1} ({2} failed checks)" -f $program.Name, $code, $code)
            $failed++
        }
    }
}
finally {
    Pop-Location
}

Write-Host ""
Write-Host ("{0} passed, {1} failed, {2} programs run" -f $passed, $failed, $programs.Count)

if ($failed -gt 0) {
    exit 1
}
exit 0
