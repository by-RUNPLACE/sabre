# Compile-fail (diagnostics) suite for the stage0 seed.
# Operating-system glue, not part of SABRE.
#
# Every cases/*.sabre program must be rejected by bootstrap/stage0/seed.exe
# with a non-zero exit code. The captured stdout+stderr must match
# expected/<case>.out byte for byte after normalizing CRLF to LF.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/compile_fail/run_compile_fail_tests.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/compile_fail/run_compile_fail_tests.ps1 -Bless
#
# -Bless rewrites expected/<case>.out from a real run, but only for cases that
# still exit non-zero. It prints the old/new diff for every file it rewrites.
# Blessing never turns a case that exits 0 into a passing case.
#
# Each case is copied into a per-run scratch directory and run as
# `seed.exe <case name>`: the seed's command-line handling does not accept
# quoted paths containing spaces, and a scratch working directory keeps file
# builtins from touching the repository. Captured output is stdout followed by
# stderr; the seed writes diagnostics to stdout.
param(
    [switch]$Bless
)

$ErrorActionPreference = 'Stop'

$root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$seed = Join-Path $root 'bootstrap\stage0\seed.exe'
$casesDir = Join-Path $PSScriptRoot 'cases'
$expectedDir = Join-Path $PSScriptRoot 'expected'

if (-not (Test-Path $seed)) {
    throw "seed.exe not found at $seed. Generate it with: powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1"
}
if (-not (Test-Path $casesDir)) { throw "cases directory not found: $casesDir" }
if (-not (Test-Path $expectedDir)) { throw "expected directory not found: $expectedDir" }

$latin1 = [System.Text.Encoding]::GetEncoding(28591)

function ConvertTo-NormalizedText([byte[]]$Bytes) {
    # Latin-1 maps bytes 0-255 to code points 0-255 one to one, so string
    # comparison after this is still byte comparison.
    return $latin1.GetString($Bytes).Replace("`r`n", "`n")
}

function ConvertTo-NormalizedBytes([string]$Text) {
    # Unary comma keeps an empty array from collapsing to $null in the pipeline.
    return ,$latin1.GetBytes($Text)
}

function Format-Output([string]$Text) {
    if ($Text -eq '') { return '<empty>' }
    return $Text.Replace('\', '\\').Replace("`r", '\r').Replace("`n", '\n').Replace("`t", '\t')
}

function Write-OutputDiff([string]$Expected, [string]$Actual) {
    $e = $Expected -split "`n"
    $a = $Actual -split "`n"
    $max = [Math]::Max($e.Count, $a.Count)
    for ($i = 0; $i -lt $max; $i++) {
        $el = if ($i -lt $e.Count) { $e[$i] } else { $null }
        $al = if ($i -lt $a.Count) { $a[$i] } else { $null }
        if ($el -ceq $al) {
            Write-Output ("    " + (Format-Output $el))
        }
        else {
            if ($null -ne $el) { Write-Output ("  - " + (Format-Output $el)) }
            if ($null -ne $al) { Write-Output ("  + " + (Format-Output $al)) }
        }
    }
}

$scratchDir = Join-Path ([System.IO.Path]::GetTempPath()) ("sabre-compile-fail-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratchDir -Force | Out-Null

$passed = 0
$failed = 0
$blessed = 0
$total = 0

function Report-Fail([string]$name, [string]$message) {
    Write-Output "FAIL  $name`: $message"
    $script:failed++
}

try {
    $caseFiles = Get-ChildItem $casesDir -Filter '*.sabre' | Sort-Object Name
    if ($caseFiles.Count -eq 0) { throw "no cases found in $casesDir" }

    foreach ($case in $caseFiles) {
        $name = $case.BaseName
        $expectedPath = Join-Path $expectedDir ($name + '.out')
        $runName = $name + '.sabre'
        $runPath = Join-Path $scratchDir $runName
        Copy-Item $case.FullName $runPath -Force

        $outPath = Join-Path $scratchDir 'stdout.bin'
        $errPath = Join-Path $scratchDir 'stderr.bin'
        Remove-Item $outPath, $errPath -ErrorAction SilentlyContinue

        $proc = Start-Process -FilePath $seed -ArgumentList $runName -WorkingDirectory $scratchDir `
            -RedirectStandardOutput $outPath -RedirectStandardError $errPath -NoNewWindow -Wait -PassThru
        $exitCode = $proc.ExitCode

        $stdout = [System.IO.File]::ReadAllBytes($outPath)
        $stderr = [System.IO.File]::ReadAllBytes($errPath)
        $actual = ConvertTo-NormalizedText ([byte[]]($stdout + $stderr))

        $total++

        if ($exitCode -eq 0) {
            Report-Fail $name 'exited 0; a compile-fail case must be rejected'
            continue
        }
        # The seed silently runs its built-in program (exit 46, no output) when
        # it cannot open the source file. Never let that look like a rejection.
        if ($exitCode -eq 46 -and $actual -eq '') {
            Report-Fail $name 'exited 46 with no output: the seed ran its built-in program because the case file was not loaded'
            continue
        }

        $expected = $null
        if (Test-Path $expectedPath) {
            $expected = ConvertTo-NormalizedText ([System.IO.File]::ReadAllBytes($expectedPath))
        }

        if ($null -ne $expected -and $actual -ceq $expected) {
            Write-Output "PASS  $name"
            $passed++
            continue
        }

        if ($Bless) {
            Write-Output "BLESS $name (exit $exitCode)"
            if ($null -eq $expected) {
                Write-Output '  expected file missing; diff:'
                Write-OutputDiff '' $actual
            }
            else {
                Write-Output '  diff (- expected, + actual):'
                Write-OutputDiff $expected $actual
            }
            [System.IO.File]::WriteAllBytes($expectedPath, (ConvertTo-NormalizedBytes $actual))
            $blessed++
            continue
        }

        if ($null -eq $expected) {
            Report-Fail $name "no expected file at $expectedPath (run with -Bless to create it)"
        }
        else {
            Report-Fail $name 'output mismatch (- expected, + actual):'
            Write-OutputDiff $expected $actual
        }
    }

    # An expected file without a case would silently stop being tested.
    foreach ($exp in Get-ChildItem $expectedDir -Filter '*.out' | Sort-Object Name) {
        $casePath = Join-Path $casesDir ($exp.BaseName + '.sabre')
        if (-not (Test-Path $casePath)) {
            Report-Fail $exp.Name 'expected file has no matching case'
        }
    }
}
finally {
    Remove-Item -Recurse -Force $scratchDir -ErrorAction SilentlyContinue
}

Write-Output ''
if ($Bless) {
    Write-Output ("$passed passed, $failed failed, $blessed blessed, $total cases run")
}
else {
    Write-Output ("$passed passed, $failed failed, $total cases run")
}
if ($failed -ne 0) { exit 1 }
exit 0
