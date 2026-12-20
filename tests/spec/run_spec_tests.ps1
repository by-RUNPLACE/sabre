# Specification conformance suite for the stage0 seed.
# Operating-system glue, not part of SABRE. Runs bootstrap/stage0/seed.exe on
# every case listed in manifest.txt and compares the real result with the
# manifest. It never modifies seed.exe, seed.hex or the cases.
#
# Manifest expectations:
#   EXIT <code> [OUT <text>]  process exit code, optionally exact stdout
#   PARSE-ONLY                stage0 must parse the well-formed program and
#                             exit 0; semantics are not asserted
#   REJECT                    the program is ill-formed; stage0 must exit 1
#
# Every case runs with a fresh per-run scratch directory as the working
# directory, so relative file paths in file.save/file.read cases land there.
# The scratch directory is removed when the run ends.
$ErrorActionPreference = 'Stop'

$root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$seed = Join-Path $root 'bootstrap\stage0\seed.exe'
$casesDir = Join-Path $PSScriptRoot 'cases'
$manifestPath = Join-Path $PSScriptRoot 'manifest.txt'

if (-not (Test-Path $seed)) {
    throw "seed.exe not found at $seed. Generate it with: powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1"
}
if (-not (Test-Path $manifestPath)) {
    throw "manifest not found: $manifestPath"
}
if (-not (Test-Path $casesDir)) {
    throw "cases directory not found: $casesDir"
}

$scratchDir = Join-Path ([System.IO.Path]::GetTempPath()) ("sabre-spec-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratchDir -Force | Out-Null
$originalLocation = Get-Location

$passed = 0
$failed = 0
$total = 0
$seen = @{}

function Report-Fail([string]$name, [string]$message) {
    Write-Output "FAIL  $name`: $message"
    $script:failed++
}

try {
    Set-Location $scratchDir

    foreach ($line in Get-Content $manifestPath) {
        $trimmed = $line.Trim()
        if ($trimmed -eq '' -or $trimmed.StartsWith('#')) { continue }

        $parts = $trimmed -split '\|', 3
        if ($parts.Count -lt 3) {
            Report-Fail $trimmed 'malformed manifest line (expected: case | expectation | reason)'
            continue
        }
        $caseFile = $parts[0].Trim()
        $expected = $parts[1].Trim()
        $reason = $parts[2].Trim()

        $casePath = Join-Path $casesDir $caseFile
        if (-not (Test-Path $casePath)) {
            Report-Fail $caseFile 'case file is listed in the manifest but missing'
            continue
        }
        $seen[$caseFile] = $true

        $expectExit = $null
        $expectedOut = $null
        $checkOut = $false
        if ($expected -eq 'REJECT') {
            $expectExit = 1
        }
        elseif ($expected -eq 'PARSE-ONLY') {
            $expectExit = 0
        }
        elseif ($expected -match '^EXIT\s+(-?\d+)(?:\s+OUT(?:\s(.*))?)?$') {
            $expectExit = [int]$Matches[1]
            if ($Matches.ContainsKey(2) -and $Matches[2] -ne '') {
                $expectedOut = $Matches[2]
                $checkOut = $true
            }
        }
        else {
            Report-Fail $caseFile "unknown expectation '$expected'"
            continue
        }

        $total++
        $raw = (& $seed $casePath 2>&1 | Out-String)
        $code = $LASTEXITCODE
        $out = $raw.TrimEnd("`r", "`n")

        $ok = ($code -eq $expectExit)
        if ($checkOut) { $ok = $ok -and ($out -ceq $expectedOut) }

        if ($ok) {
            $passed++
            Write-Output "PASS  $caseFile"
        }
        else {
            $detail = "expected exit $expectExit"
            if ($checkOut) { $detail += " and output [$expectedOut]" }
            $got = "got exit $code"
            if ($out -ne '') { $got += " and output [$out]" }
            Report-Fail $caseFile "$detail, $got ($reason)"
        }
    }

    # A case on disk that is not in the manifest would silently stop being tested.
    foreach ($file in Get-ChildItem $casesDir -Filter '*.sabre' | Sort-Object Name) {
        if (-not $seen.ContainsKey($file.Name)) {
            Report-Fail $file.Name 'case file is not listed in the manifest'
        }
    }
}
finally {
    Set-Location $originalLocation
    Remove-Item -Recurse -Force $scratchDir -ErrorAction SilentlyContinue
}

Write-Output ''
Write-Output ("$passed passed, $failed failed, $total manifest cases run")
if ($failed -ne 0) { exit 1 }
exit 0
