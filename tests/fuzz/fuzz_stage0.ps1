# Fuzz harness for the stage0 SABRE Core parser and interpreter.
#
# Generates random token-soup .sabre inputs from a weighted alphabet and runs
# bootstrap\stage0\seed.exe on each one with a timeout. Outputs are classified
# against the documented exit codes and messages:
#   0            accepted program that exited 0
#   1            parse error, message must contain "SABRE: parse error"
#   2..6         runtime diagnostic with the documented message
#   46           accepted program that exited 46 (the built-in program code)
#   anything else, or a documented code without its message, or a timeout,
#   is a CRASH and makes the harness exit non-zero.
#
# Usage (from anywhere):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1 -Seed 7 -Iterations 300 -Minimize
#
# Parameters:
#   -Seed        RNG seed (default 1)
#   -Iterations  number of inputs to run (default 100)
#   -TimeoutMs   per-input timeout in milliseconds (default 3000)
#   -Minimize    shrink each crashing input before saving it
#   -KeepTemp    keep the per-run temp directory for inspection

[CmdletBinding()]
param(
    [int]$Seed = 1,
    [int]$Iterations = 100,
    [int]$TimeoutMs = 3000,
    [switch]$Minimize,
    [switch]$KeepTemp
)

$ErrorActionPreference = 'Stop'

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seedExe = Join-Path $repoRoot 'bootstrap\stage0\seed.exe'
if (-not (Test-Path -LiteralPath $seedExe -PathType Leaf)) {
    Write-Host "FAIL  seed not found: $seedExe"
    Write-Host "      Generate it with: powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1"
    exit 2
}

$crashDir = Join-Path $PSScriptRoot 'crashes'
$tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("sabre_fuzz_{0}" -f $PID)
New-Item -ItemType Directory -Force -Path $tempDir | Out-Null

$rng = New-Object System.Random($Seed)

# Weighted token alphabet. A token listed twice is selected twice as often.
$starters = @(
    'unit', 'routine', 'value', 'change', 'give', 'select', 'repeat', 'until',
    'stop', 'skip', 'defer', 'unsafe', 'true', 'false', 'expose', 'use',
    'record', 'variant', 'contract', 'extend', 'within', 'parallel', 'return',
    'if', 'else', 'async', 'await'
)
$identifiers = @('a', 'x', 'main', 'len', 'f', 'items', 'n', '_', 'x1', 'give1', 'main2')
$numbers = @(
    '0', '1', '2', '7', '42', '255',
    '9223372036854775807', '9223372036854775808', '18446744073709551616',
    '999999999999999999999999999999', '-9223372036854775808', '0x1F', '1e10',
    '007', '1_000'
)
$texts = @(
    '"abc"', '"hello world"', '""', '"nowhere"', '""""', '"a b c"',
    '"line1 line2"', '"/path/to/file.txt"', '"SABRE: parse error"',
    '"text with // and /* markers"', '"unterminated', '"tab	inside"',
    '"back\slash"', '"quote\"inside"', '"brace {} inside"', '"	tab"'
)
$symbols = @(
    '(', ')', '{', '}', ';', ',', ':', '[', ']', '->', '=>', '=', '==',
    '!=', '<', '<=', '>', '>=', '+', '-', '*', '/', '%', '&', '|', '^',
    '<<', '>>', '&&', '||', '!', '~', '.', '..', '...', '@', '#', '$', '?',
    '// comment', '/* comment */', '/*', '*/'
)
$unicode = @([string][char]0x00E9, [string][char]0x2192, [char]::ConvertFromUtf32(0x1F600), [string][char]0x0000)

$tokens = New-Object System.Collections.Generic.List[string]
foreach ($t in $starters) { $tokens.Add($t); $tokens.Add($t) }
foreach ($t in $identifiers) { $tokens.Add($t); $tokens.Add($t); $tokens.Add($t) }
foreach ($t in $numbers) { $tokens.Add($t); $tokens.Add($t) }
foreach ($t in $texts) { $tokens.Add($t); $tokens.Add($t) }
foreach ($t in $symbols) { $tokens.Add($t) }
foreach ($t in $unicode) { $tokens.Add($t) }

function Get-RandomToken {
    return $tokens[$rng.Next(0, $tokens.Count)]
}

function New-RandomSource {
    $kind = $rng.Next(0, 100)
    $sb = New-Object System.Text.StringBuilder

    if ($kind -lt 6) {
        # Deep brace nesting, sometimes unbalanced.
        $depth = $rng.Next(8, 60)
        $open = if ($rng.Next(0, 2) -eq 0) { '{' } else { '(' }
        $close = if ($open -eq '{') { '}' } else { ')' }
        $null = $sb.Append('unit main() { ')
        for ($d = 0; $d -lt $depth; $d++) { $null = $sb.Append($open); $null = $sb.Append(' ') }
        $null = $sb.Append('give 0; ')
        $bal = $depth
        if ($rng.Next(0, 3) -eq 0) { $bal = $depth - $rng.Next(1, 5) }
        for ($d = 0; $d -lt $bal; $d++) { $null = $sb.Append($close); $null = $sb.Append(' ') }
        return $sb.ToString()
    }

    if ($kind -lt 12) {
        # Long token stream that may exceed the 4096-byte source buffer.
        $count = $rng.Next(400, 1200)
        for ($i = 0; $i -lt $count; $i++) {
            $null = $sb.Append((Get-RandomToken))
            if ($rng.Next(0, 8) -eq 0) { $null = $sb.Append("`n") } else { $null = $sb.Append(' ') }
        }
        return $sb.ToString()
    }

    if ($kind -lt 20) {
        # Mostly valid-looking program skeleton with random holes.
        $names = @('a', 'b', 'main', 'f', 'len', 'x')
        $null = $sb.Append('unit main() -> I64 {')
        $stmt = $rng.Next(1, 9)
        for ($i = 0; $i -lt $stmt; $i++) {
            switch ($rng.Next(0, 7)) {
                0 { $null = $sb.Append(" change $($names[$rng.Next(0,$names.Count)]) = $($numbers[$rng.Next(0,$numbers.Count)]);") }
                1 { $null = $sb.Append(" give $($names[$rng.Next(0,$names.Count)]);") }
                2 { $null = $sb.Append(" select $($names[$rng.Next(0,$names.Count)]) { 1 => { give 1; } }") }
                3 { $null = $sb.Append(" repeat $($names[$rng.Next(0,$names.Count)]) < 3 { stop; }") }
                4 { $null = $sb.Append(" $($identifiers[$rng.Next(0,$identifiers.Count)])($($numbers[$rng.Next(0,$numbers.Count)]));") }
                5 { $null = $sb.Append(" defer { give 0; }") }
                6 { $null = $sb.Append(" $($texts[$rng.Next(0,$texts.Count)])") }
            }
        }
        $null = $sb.Append(' }')
        return $sb.ToString()
    }

    # General token soup: 1..14 tokens, weighted to start with a keyword.
    $count = $rng.Next(1, 15)
    $null = $sb.Append((Get-RandomToken))
    for ($i = 1; $i -lt $count; $i++) {
        $sep = if ($rng.Next(0, 6) -eq 0) { "`n" } else { ' ' }
        $null = $sb.Append($sep)
        $null = $sb.Append((Get-RandomToken))
    }
    return $sb.ToString()
}

function Invoke-SeedOnce {
    param([string]$Source, [int]$Timeout)
    $inFile = Join-Path $tempDir 'input.sabre'
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($inFile, $Source, $utf8)

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $seedExe
    # argv[1] is passed quoted, as a shell does for a path containing spaces;
    # the seed strips the quotes (quoted_path_copy 0x3BB3).
    $psi.Arguments = '"' + $inFile + '"'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    $null = $proc.Start()
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $finished = $proc.WaitForExit($Timeout)
    if (-not $finished) {
        try { $proc.Kill() } catch { }
        try { $proc.WaitForExit(2000) | Out-Null } catch { }
        return [pscustomobject]@{ TimedOut = $true; ExitCode = $null; Output = '' }
    }
    # WaitForExit() without a timeout also drains the redirected streams.
    $proc.WaitForExit()
    $stdout = $outTask.Result
    $stderr = $errTask.Result
    return [pscustomobject]@{ TimedOut = $false; ExitCode = $proc.ExitCode; Output = ($stdout + $stderr) }
}

function Get-ExitText {
    param($Result)
    if ($Result.TimedOut) { return 'timeout' }
    return ('{0} (0x{1:X8})' -f $Result.ExitCode, $Result.ExitCode)
}

$documentedMessages = @{
    1 = 'SABRE: parse error'
    2 = 'SABRE: io error'
    3 = 'SABRE: index out of bounds'
    4 = 'SABRE: division by zero'
    5 = 'SABRE: integer overflow'
    6 = 'SABRE: heap exhausted'
}

function Get-Class {
    param($Result)
    if ($Result.TimedOut) { return 'timeout' }
    $code = $Result.ExitCode
    if ($code -eq 0) { return 'accepted' }
    if ($code -eq 46) { return 'accepted' }
    if ($documentedMessages.ContainsKey($code)) {
        if ($Result.Output -match [regex]::Escape($documentedMessages[$code])) {
            if ($code -eq 1) { return 'rejected' }
            return 'runtime'
        }
        return 'crash'
    }
    return 'crash'
}

function Test-IsCrashClass {
    param([string]$Class)
    return ($Class -eq 'crash' -or $Class -eq 'timeout')
}

function Minimize-CrashSource {
    param([string]$Source, [string]$OriginalClass)
    $current = $Source
    $improved = $true
    $round = 0
    while ($improved -and $round -lt 6) {
        $improved = $false
        $round++
        # Try removing whole lines.
        $lines = $current -split "`n"
        if ($lines.Count -gt 1) {
            for ($i = 0; $i -lt $lines.Count; $i++) {
                $candidate = (($lines | Where-Object { $_ -ne $lines[$i] }) -join "`n")
                if ($candidate.Length -eq 0) { continue }
                $r = Invoke-SeedOnce -Source $candidate -Timeout $TimeoutMs
                if ((Get-Class $r) -eq $OriginalClass -and $candidate.Length -lt $current.Length) {
                    $current = $candidate
                    $lines = $current -split "`n"
                    $improved = $true
                    break
                }
            }
        }
        if ($improved) { continue }
        # Try removing chunks of characters (halving).
        $chunk = [Math]::Max(1, [int]($current.Length / 2))
        while ($chunk -ge 1) {
            $pos = 0
            while ($pos -lt $current.Length) {
                $len = [Math]::Min($chunk, $current.Length - $pos)
                $candidate = $current.Substring(0, $pos) + $current.Substring($pos + $len)
                if ($candidate.Length -gt 0) {
                    $r = Invoke-SeedOnce -Source $candidate -Timeout $TimeoutMs
                    if ((Get-Class $r) -eq $OriginalClass) {
                        $current = $candidate
                        $improved = $true
                        break
                    }
                }
                $pos += $len
            }
            if ($improved) { break }
            $chunk = [int]($chunk / 2)
        }
    }
    return $current
}

$counts = @{ accepted = 0; rejected = 0; runtime = 0; crash = 0; timeout = 0 }
$crashes = New-Object System.Collections.Generic.List[object]
$byExit = @{}

Write-Host ("fuzz stage0: seed={0} iterations={1} timeout_ms={2}" -f $Seed, $Iterations, $TimeoutMs)

try {
    for ($i = 0; $i -lt $Iterations; $i++) {
        $source = New-RandomSource
        $result = Invoke-SeedOnce -Source $source -Timeout $TimeoutMs
        $class = Get-Class $result
        $counts[$class]++
        $exitText = Get-ExitText $result
        if (-not $byExit.ContainsKey($exitText)) { $byExit[$exitText] = 0 }
        $byExit[$exitText]++

        if (Test-IsCrashClass $class) {
            $saved = $source
            $suffix = ''
            if ($Minimize) {
                $minimized = Minimize-CrashSource -Source $source -OriginalClass $class
                if ($minimized.Length -lt $source.Length) {
                    $saved = $minimized
                    $suffix = '.min'
                }
            }
            $baseName = "crash_{0}_{1}{2}.sabre" -f $Seed, $i, $suffix
            New-Item -ItemType Directory -Force -Path $crashDir | Out-Null
            $savedPath = Join-Path $crashDir $baseName
            $utf8 = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($savedPath, $saved, $utf8)
            $entry = [pscustomobject]@{ Iteration = $i; Class = $class; Exit = $exitText; Path = $savedPath; InputBytes = $source.Length; SavedBytes = $saved.Length }
            $crashes.Add($entry)
            Write-Host ("CRASH  iter={0} class={1} exit={2} saved={3} bytes={4}" -f $i, $class, $exitText, $savedPath, $saved.Length)
            Write-Host ("       repro: bootstrap\stage0\seed.exe tests\fuzz\crashes\{0}" -f $baseName)
        }
    }
}
finally {
    if (-not $KeepTemp) {
        try { Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    }
}

Write-Host ""
Write-Host ("iterations: {0}" -f $Iterations)
Write-Host ("accepted:   {0}" -f $counts['accepted'])
Write-Host ("rejected:   {0}" -f $counts['rejected'])
Write-Host ("runtime:    {0}" -f $counts['runtime'])
Write-Host ("timeout:    {0}" -f $counts['timeout'])
Write-Host ("crashes:    {0}" -f $counts['crash'])

if ($crashes.Count -gt 0) {
    Write-Host "crash list:"
    foreach ($c in $crashes) {
        Write-Host ("  iter={0} class={1} exit={2} file={3}" -f $c.Iteration, $c.Class, $c.Exit, $c.Path)
    }
    exit 1
}
exit 0
