# Compare loader outcomes with small changes to the two SABRE PE emitters.
# Only copies in a fresh temp directory are patched and executed.
param([Parameter(Mandatory = $true)][string]$ArtifactDirectory)

$ErrorActionPreference = 'Stop'
if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'Arm64') {
    throw 'Expected an ARM64 Windows runner'
}

function Set-U32([byte[]]$bytes, [int]$offset, [uint32]$value) {
    [BitConverter]::GetBytes($value).CopyTo($bytes, $offset)
}

function Clear-Directory([byte[]]$bytes, [int]$index) {
    [Array]::Clear($bytes, 0xC8 + 8 * $index, 8)
}

function Update-Checksum([byte[]]$bytes) {
    Set-U32 $bytes 0x98 0
    $sum = 0
    for ($i = 0; $i -lt $bytes.Length; $i += 2) {
        $sum += [BitConverter]::ToUInt16($bytes, $i)
        $sum = ($sum -band 65535) + ($sum -shr 16)
    }
    Set-U32 $bytes 0x98 ((($sum -band 65535) + ($sum -shr 16)) + $bytes.Length)
}

function Probe([string]$name, [byte[]]$bytes) {
    Update-Checksum $bytes
    $file = Join-Path $scratch "$name.exe"
    [IO.File]::WriteAllBytes($file, $bytes)
    $start = [Diagnostics.ProcessStartInfo]::new($file)
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $process = $null
    try {
        $process = [Diagnostics.Process]::Start($start)
        if (-not $process.WaitForExit(5000)) {
            $process.Kill()
            $process.WaitForExit()
            throw 'timed out'
        }
        Write-Output ('{0}: exit {1} (0x{1:X8})' -f $name, $process.ExitCode)
    } catch {
        Write-Output "${name}: $_"
    } finally {
        if ($null -ne $process) { $process.Dispose() }
    }
}

$knownGood = [IO.File]::ReadAllBytes((Join-Path $ArtifactDirectory 'assembler-exit42.exe'))
$native = [IO.File]::ReadAllBytes((Join-Path $ArtifactDirectory 'precedence.exe'))
$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
$scratch = Join-Path $tempRoot ('sabre-arm-loader-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
    Probe 'assembled-leaf' $knownGood
    Probe 'compiler-output' $native

    $grown = [byte[]]::new(5120)
    [Array]::Copy($knownGood, 0, $grown, 0, 1024)
    [Array]::Copy($knownGood, 1024, $grown, 4608, 512)
    Set-U32 $grown 0x5C 4096
    Set-U32 $grown 0x150 4096
    Set-U32 $grown 0x158 4096
    Set-U32 $grown 0x184 4608
    Probe 'assembled-leaf-with-compiler-sized-text' $grown

    $version = [byte[]]$grown.Clone()
    Set-U32 $version 0x80 10
    Set-U32 $version 0x88 10
    Probe 'assembled-leaf-with-compiler-sized-text-and-version' $version

    $noUnwind = [byte[]]$native.Clone()
    Clear-Directory $noUnwind 3
    Probe 'compiler-output-without-exception-directory' $noUnwind

    $nativeLeaf = [byte[]]$noUnwind.Clone()
    [Array]::Copy($knownGood, 512, $nativeLeaf, 512, 8)
    Probe 'compiler-container-with-leaf-entry' $nativeLeaf

    Clear-Directory $nativeLeaf 1
    Clear-Directory $nativeLeaf 12
    Probe 'compiler-container-with-leaf-and-no-imports' $nativeLeaf

    $separate = [byte[]]$nativeLeaf.Clone()
    [Array]::Copy($version, 0x170, $separate, 0x170, 40)
    [Array]::Copy($version, 4608, $separate, 4608, 512)
    [Array]::Copy($knownGood, 520, $separate, 520, 8)
    Set-U32 $separate 0xF0 0x2000
    Probe 'compiler-container-with-leaf-and-discrete-relocations' $separate

    $returns = [byte[]]$noUnwind.Clone()
    Clear-Directory $returns 1
    Clear-Directory $returns 12
    # LDP X29, X30, [SP], #176; RET. The compiler body still computes W0.
    Set-U32 $returns 0x11F0 0xA8CB7BFDu
    Set-U32 $returns 0x11F4 0xD65F03C0u
    Probe 'compiler-body-returning-without-imports' $returns
} finally {
    $resolvedScratch = (Resolve-Path -LiteralPath $scratch).Path
    if ((Split-Path -Parent $resolvedScratch) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
