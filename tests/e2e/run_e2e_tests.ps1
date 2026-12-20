# End-to-end tests for the stage0 seed.
#
# Runs every complete SABRE program listed in manifest.txt through
# bootstrap/stage0/seed.exe, captures the exact stdout bytes and the exit
# code, and compares them with the manifest. Operating-system glue only: it
# never modifies seed.exe, seed.hex or the programs.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/e2e/run_e2e_tests.ps1
#   ... -ScratchDir C:\some\dir     use that directory as the working directory
#   ... -KeepScratch               keep the scratch directory for debugging
#
# Each program runs with a scratch directory as its working directory, so
# file.save/file.read cases never touch the repository. The scratch directory
# is created before the run and removed afterwards unless -KeepScratch is set.
#
# Exit code: 0 when every case passes and every KNOWN-FAIL case still shows
# its recorded result; 1 otherwise.
[CmdletBinding()]
param(
    [string]$ScratchDir,
    [switch]$KeepScratch
)

$ErrorActionPreference = 'Stop'

$here = $PSScriptRoot
$root = (Resolve-Path (Join-Path $here '..\..')).Path
$seed = Join-Path $root 'bootstrap\stage0\seed.exe'
$programsDir = Join-Path $here 'programs'
$manifestPath = Join-Path $here 'manifest.txt'
$programCopy = 'program.sabre'

if (-not (Test-Path -LiteralPath $seed)) {
    throw "seed.exe not found at $seed. Generate it with: powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1"
}
if (-not (Test-Path -LiteralPath $manifestPath)) {
    throw "manifest not found: $manifestPath"
}
if (-not (Test-Path -LiteralPath $programsDir)) {
    throw "programs directory not found: $programsDir"
}

# Decode the OUT field of the manifest: \\ \0 \n \r \t are escapes, any other
# character is literal.
function ConvertFrom-Escaped([string]$Text) {
    $sb = New-Object System.Text.StringBuilder
    $i = 0
    while ($i -lt $Text.Length) {
        $c = [string]$Text[$i]
        if ($c -eq '\' -and ($i + 1) -lt $Text.Length) {
            $n = [string]$Text[$i + 1]
            if ($n -eq '\') { [void]$sb.Append('\'); $i += 2 }
            elseif ($n -eq '0') { [void]$sb.Append([char]0); $i += 2 }
            elseif ($n -eq 'n') { [void]$sb.Append("`n"); $i += 2 }
            elseif ($n -eq 'r') { [void]$sb.Append("`r"); $i += 2 }
            elseif ($n -eq 't') { [void]$sb.Append("`t"); $i += 2 }
            else { [void]$sb.Append($c); $i += 1 }
        }
        else {
            [void]$sb.Append($c)
            $i += 1
        }
    }
    return $sb.ToString()
}

# Render captured output for a failure message with the manifest escapes.
function ConvertTo-Escaped([string]$Text) {
    return $Text.Replace('\', '\\').Replace([string][char]0, '\0').Replace("`n", '\n').Replace("`r", '\r').Replace("`t", '\t')
}

# Run the seed on one program in the scratch directory. Output bytes are
# decoded as ISO-8859-1 so the comparison is byte-exact for ASCII output.
function Invoke-Seed([string]$ProgramPath, [string]$WorkingDir, [string]$SeedPath, [string]$CopyName) {
    Copy-Item -LiteralPath $ProgramPath -Destination (Join-Path $WorkingDir $CopyName) -Force
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $SeedPath
    $psi.Arguments = $CopyName
    $psi.WorkingDirectory = $WorkingDir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $bytes = New-Object System.Collections.Generic.List[byte]
    $buffer = New-Object byte[] 4096
    $stream = $proc.StandardOutput.BaseStream
    while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
        for ($k = 0; $k -lt $read; $k++) { $bytes.Add($buffer[$k]) }
    }
    $proc.WaitForExit()
    return [pscustomobject]@{
        ExitCode = $proc.ExitCode
        Output = [System.Text.Encoding]::GetEncoding(28591).GetString($bytes.ToArray())
    }
}

$ownsScratch = -not $PSBoundParameters.ContainsKey('ScratchDir')
if ($ownsScratch) {
    $scratch = Join-Path ([System.IO.Path]::GetTempPath()) ("sabre-e2e-" + [guid]::NewGuid().ToString('N'))
}
else {
    $scratch = [System.IO.Path]::GetFullPath($ScratchDir)
}
New-Item -ItemType Directory -Path $scratch -Force | Out-Null

$passed = 0
$failed = 0
$knownFailures = 0
$total = 0
$seen = @{}

try {
    foreach ($line in Get-Content -LiteralPath $manifestPath) {
        $trimmed = $line.Trim()
        if ($trimmed -eq '' -or $trimmed.StartsWith('#')) { continue }

        $parts = $line -split '\|', 3
        if ($parts.Count -lt 2) {
            Write-Output "FAIL  malformed manifest line: $trimmed"
            $failed++
            continue
        }
        $programFile = $parts[0].Trim()
        $expectation = $parts[1].Trim()
        $expectedOut = ''
        if ($parts.Count -ge 3) {
            # Trim only the separator padding: trailing spaces are payload.
            $outField = $parts[2].TrimStart()
            if ($outField -notmatch '^OUT(?: (.*))?$') {
                Write-Output "FAIL  $programFile : malformed OUT field"
                $failed++
                continue
            }
            $payload = ''
            if ($Matches.ContainsKey(1)) { $payload = $Matches[1] }
            $expectedOut = ConvertFrom-Escaped $payload
        }

        $knownFail = $false
        if ($expectation -match '^KNOWN-FAIL\s+(.+)$') {
            $knownFail = $true
            $expectation = $Matches[1].Trim()
        }
        if ($expectation -notmatch '^EXIT\s+(-?\d+)$') {
            Write-Output "FAIL  $programFile : unknown expectation '$expectation'"
            $failed++
            continue
        }
        $expectedExit = [int]$Matches[1]

        $programPath = Join-Path $programsDir $programFile
        if (-not (Test-Path -LiteralPath $programPath)) {
            Write-Output "FAIL  $programFile : listed in the manifest but missing"
            $failed++
            continue
        }
        $seen[$programFile] = $true
        $total++

        $actual = Invoke-Seed $programPath $scratch $seed $programCopy
        $exitOk = ($actual.ExitCode -eq $expectedExit)
        $outOk = ($actual.Output -ceq $expectedOut)
        $ok = $exitOk -and $outOk

        if ($knownFail) {
            if ($ok) {
                $knownFailures++
                Write-Output "KNOWN-FAIL  $programFile (recorded stage0 defect still reproduces)"
            }
            else {
                $failed++
                Write-Output "FAIL  $programFile : documented known failure changed; expected EXIT $expectedExit OUT [$((ConvertTo-Escaped $expectedOut))], got EXIT $($actual.ExitCode) OUT [$((ConvertTo-Escaped $actual.Output))]. Update the manifest and README."
            }
        }
        elseif ($ok) {
            $passed++
            Write-Output "PASS  $programFile"
        }
        else {
            $failed++
            $detail = "expected EXIT $expectedExit"
            if (-not $outOk) { $detail += " OUT [$((ConvertTo-Escaped $expectedOut))]" }
            $got = "got EXIT $($actual.ExitCode)"
            if (-not $outOk) { $got += " OUT [$((ConvertTo-Escaped $actual.Output))]" }
            Write-Output "FAIL  $programFile : $detail, $got"
        }

        if (-not $KeepScratch) {
            Get-ChildItem -LiteralPath $scratch -Force |
                Where-Object { $_.Name -ne $programCopy } |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    # A program on disk that is not in the manifest would silently stop being tested.
    foreach ($file in Get-ChildItem -LiteralPath $programsDir -Filter '*.sabre' | Sort-Object Name) {
        if (-not $seen.ContainsKey($file.Name)) {
            Write-Output "FAIL  $($file.Name) : program is not listed in the manifest"
            $failed++
        }
    }
}
finally {
    if (-not $KeepScratch) {
        Remove-Item -Recurse -Force $scratch -ErrorAction SilentlyContinue
    }
    else {
        Write-Output "scratch kept at: $scratch"
    }
}

Write-Output ''
$knownLabel = if ($knownFailures -eq 1) { 'known failure' } else { 'known failures' }
Write-Output "$passed passed, $failed failed, $knownFailures $knownLabel, $total programs run"
if ($failed -ne 0 -or $total -eq 0) { exit 1 }
exit 0
