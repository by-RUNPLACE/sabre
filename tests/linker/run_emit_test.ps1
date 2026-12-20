# Regression test for the SABRE PE32+ emitter (linker/src/emit.sabre).
#
# Runs the emitter with the stage0 seed in a scratch working directory,
# inspects the emitted sabre_min.exe (sizes, SHA-256, PE fields, relocation
# and unwind bytes, independently recomputed checksum) and executes it,
# asserting exact stdout and exit code.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_emit_test.ps1
#   ... -ScratchDir C:\some\dir     use that directory as the working directory
#   ... -KeepScratch                keep the scratch directory for debugging
#
# The stage0 seed does not accept quoted source paths, so this test requires
# that the repository path contains no whitespace.
#
# Exit code: 0 when every check passes, 1 otherwise.
[CmdletBinding()]
param(
    [string]$ScratchDir,
    [switch]$KeepScratch
)

$ErrorActionPreference = 'Stop'

$here = $PSScriptRoot
$root = (Resolve-Path (Join-Path $here '..\..')).Path
$seed = Join-Path $root 'bootstrap\stage0\seed.exe'
$emitter = Join-Path $root 'linker\src\emit.sabre'
$expectedSha256 = '939BB7CADB1A36BCB838ECB2F778BC30E27447443649AF21F85CF4853A546160'
$expectedSize = 1536

if (-not (Test-Path -LiteralPath $seed)) {
    throw "seed.exe not found at $seed. Generate it with: powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1"
}
if (-not (Test-Path -LiteralPath $emitter)) {
    throw "emitter not found: $emitter"
}
if ($emitter -match '\s') {
    throw "repository path contains whitespace; the stage0 seed ignores quoted source paths"
}

$createdScratch = $false
if (-not $ScratchDir) {
    $ScratchDir = Join-Path ([IO.Path]::GetTempPath()) ('sabre_emit_test_' + [Guid]::NewGuid().ToString('N'))
}
if (-not (Test-Path -LiteralPath $ScratchDir)) {
    New-Item -ItemType Directory -Path $ScratchDir | Out-Null
    $createdScratch = $true
}
$work = (Resolve-Path -LiteralPath $ScratchDir).Path
foreach ($name in @('emit.tmp', 'sabre_min.exe')) {
    $stale = Join-Path $work $name
    if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Force }
}

$script:passed = 0
$script:failed = 0

function Check([string]$name, [bool]$ok, [string]$detail) {
    if ($ok) {
        $script:passed++
        Write-Output ("PASS  {0}" -f $name)
    } else {
        $script:failed++
        Write-Output ("FAIL  {0}: {1}" -f $name, $detail)
    }
}

function Invoke-Child([string]$fileName, [string]$arguments, [string]$workDir) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $fileName
    if ($arguments) { $psi.Arguments = $arguments }
    $psi.WorkingDirectory = $workDir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    $null = $p.Start()
    $stdout = $p.StandardOutput.ReadToEnd()
    $stderr = $p.StandardError.ReadToEnd()
    if (-not $p.WaitForExit(60000)) {
        try { $p.Kill() } catch {}
        return @{ TimedOut = $true; ExitCode = $null; Stdout = $stdout; Stderr = $stderr }
    }
    return @{ TimedOut = $false; ExitCode = $p.ExitCode; Stdout = $stdout; Stderr = $stderr }
}

function Get-PeChecksum([byte[]]$bytes) {
    [uint32]$sum = 0
    for ($i = 0; $i -lt $bytes.Length; $i += 2) {
        [uint32]$w = 0
        if ($i -ne 0x98) {
            $w = [uint32]$bytes[$i] -bor ([uint32]$bytes[$i + 1] -shl 8)
        }
        $sum = [uint32](($sum + $w) -band 0xFFFFFFFF)
        $sum = [uint32](($sum -band 0xFFFF) + ($sum -shr 16))
    }
    $sum = [uint32]((($sum -band 0xFFFF) + ($sum -shr 16)) -band 0xFFFF)
    return [uint32]($sum + $bytes.Length)
}

try {
    $emit = Invoke-Child $seed $emitter $work
    Check 'emit exit 0' ((-not $emit.TimedOut) -and ($emit.ExitCode -eq 0)) ("exit={0} timedout={1} stderr=[{2}]" -f $emit.ExitCode, $emit.TimedOut, $emit.Stderr)
    Check 'emit no diagnostics' (($emit.Stdout.Length -eq 0) -and ($emit.Stderr.Length -eq 0)) ("stdout=[{0}] stderr=[{1}]" -f $emit.Stdout, $emit.Stderr)

    $tmp = Join-Path $work 'emit.tmp'
    $exe = Join-Path $work 'sabre_min.exe'
    $tmpOk = Test-Path -LiteralPath $tmp
    $exeOk = Test-Path -LiteralPath $exe
    Check 'emit.tmp written' $tmpOk "missing $tmp"
    Check 'sabre_min.exe written' $exeOk "missing $exe"

    if ($tmpOk -and $exeOk) {
        $tmpBytes = [IO.File]::ReadAllBytes($tmp)
        $bytes = [IO.File]::ReadAllBytes($exe)
        Check 'carrier size 1536' ($tmpBytes.Length -eq $expectedSize) ("size={0}" -f $tmpBytes.Length)
        $allA = $true
        foreach ($v in $tmpBytes) { if ($v -ne 0x41) { $allA = $false; break } }
        Check 'carrier is 1536 A bytes' $allA 'carrier contains non-A byte'
        Check 'exe size 1536' ($bytes.Length -eq $expectedSize) ("size={0}" -f $bytes.Length)
        $sha = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
        Check 'exe SHA-256' ($sha -eq $expectedSha256) ("got $sha")

        if ($bytes.Length -eq $expectedSize) {
            function U16([int]$off) { return [BitConverter]::ToUInt16($bytes, $off) }
            function U32([int]$off) { return [BitConverter]::ToUInt32($bytes, $off) }
            function U64([int]$off) { return [BitConverter]::ToUInt64($bytes, $off) }

            Check 'DOS magic' ((U16 0) -eq 0x5A4D) ("0x{0:X}" -f (U16 0))
            Check 'e_lfanew 0x40' ((U32 0x3C) -eq 0x40) ("0x{0:X}" -f (U32 0x3C))
            Check 'PE signature' ((U32 0x40) -eq 0x4550) ("0x{0:X}" -f (U32 0x40))
            Check 'machine AMD64' ((U16 0x44) -eq 0x8664) ("0x{0:X}" -f (U16 0x44))
            Check 'two sections' ((U16 0x46) -eq 2) ("{0}" -f (U16 0x46))
            Check 'COFF characteristics 0x22' ((U16 0x56) -eq 0x22) ("0x{0:X}" -f (U16 0x56))
            Check 'PE32+ magic' ((U16 0x58) -eq 0x20B) ("0x{0:X}" -f (U16 0x58))
            Check 'entry RVA 0x1000' ((U32 0x68) -eq 0x1000) ("0x{0:X}" -f (U32 0x68))
            Check 'image base 0x140000000' ((U64 0x70) -eq 0x140000000) ("0x{0:X}" -f (U64 0x70))
            Check 'section alignment 0x1000' ((U32 0x78) -eq 0x1000) ("0x{0:X}" -f (U32 0x78))
            Check 'file alignment 0x200' ((U32 0x7C) -eq 0x200) ("0x{0:X}" -f (U32 0x7C))
            Check 'size of image 0x3000' ((U32 0x90) -eq 0x3000) ("0x{0:X}" -f (U32 0x90))
            Check 'size of headers 0x200' ((U32 0x94) -eq 0x200) ("0x{0:X}" -f (U32 0x94))
            Check 'subsystem console' ((U16 0x9C) -eq 3) ("{0}" -f (U16 0x9C))
            Check 'DllCharacteristics DYNAMIC_BASE|NX_COMPAT' ((U16 0x9E) -eq 0x140) ("0x{0:X}" -f (U16 0x9E))
            Check 'import directory 0x2000/0x28' (((U32 0xD0) -eq 0x2000) -and ((U32 0xD4) -eq 0x28)) ("0x{0:X}/0x{1:X}" -f (U32 0xD0), (U32 0xD4))
            Check 'exception directory 0x20B0/12' (((U32 0xE0) -eq 0x20B0) -and ((U32 0xE4) -eq 12)) ("0x{0:X}/{1}" -f (U32 0xE0), (U32 0xE4))
            Check 'relocation directory 0x20D0/12' (((U32 0xF0) -eq 0x20D0) -and ((U32 0xF4) -eq 12)) ("0x{0:X}/{1}" -f (U32 0xF0), (U32 0xF4))
            Check 'IAT directory 0x2048/0x20' (((U32 0x128) -eq 0x2048) -and ((U32 0x12C) -eq 0x20)) ("0x{0:X}/0x{1:X}" -f (U32 0x128), (U32 0x12C))

            $stored = U32 0x98
            $recomputed = Get-PeChecksum $bytes
            Check 'checksum stored 0x7730' ($stored -eq 0x7730) ("0x{0:X}" -f $stored)
            Check 'checksum recomputed matches' ($stored -eq $recomputed) ("stored=0x{0:X} recomputed=0x{1:X}" -f $stored, $recomputed)

            $pdata = ($bytes[0x4B0..0x4BF] | ForEach-Object { '{0:X2}' -f $_ }) -join ' '
            Check 'RUNTIME_FUNCTION bytes' ($pdata -eq '00 10 00 00 40 10 00 00 C0 20 00 00 00 00 00 00') $pdata
            $unwind = ($bytes[0x4C0..0x4C7] | ForEach-Object { '{0:X2}' -f $_ }) -join ' '
            Check 'UNWIND_INFO bytes' ($unwind -eq '01 04 01 00 04 42 00 00') $unwind
            $reloc = ($bytes[0x4D0..0x4DB] | ForEach-Object { '{0:X2}' -f $_ }) -join ' '
            Check 'base relocation block bytes' ($reloc -eq '00 20 00 00 0C 00 00 00 A8 A0 00 00') $reloc
            $ptrText = ($bytes[0x4A8..0x4AF] | ForEach-Object { '{0:X2}' -f $_ }) -join ' '
            Check 'message pointer slot 0x140001041' ($ptrText -eq '41 10 00 40 01 00 00 00') $ptrText
        }

        $run = Invoke-Child $exe '' $work
        Check 'emitted exe exit 42' ((-not $run.TimedOut) -and ($run.ExitCode -eq 42)) ("exit={0} timedout={1}" -f $run.ExitCode, $run.TimedOut)
        Check 'emitted exe stdout SABRE OK\n' ($run.Stdout -ceq "SABRE OK`n") ("stdout=[{0}]" -f ($run.Stdout -replace "`n", '\n'))
        Check 'emitted exe stderr empty' ($run.Stderr.Length -eq 0) ("stderr=[{0}]" -f $run.Stderr)
    }
}
finally {
    if ($createdScratch -and (-not $KeepScratch)) {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Output ("{0} passed, {1} failed" -f $script:passed, $script:failed)
if ($script:failed -ne 0) { exit 1 }
exit 0
