# SABRE stage0 injector.
# This script is not part of the language or the toolchain. It is the
# operating-system mechanism that writes the hand-encoded seed bytes to disk.
# It parses no language: every token must already be a two-digit hex byte,
# or the directive "zeros N" which emits N zero bytes.
param(
    [string]$Source = (Join-Path $PSScriptRoot 'seed.hex'),
    [string]$Output,
    [switch]$Linux
)

function Read-HexBytes([string]$Path) {
    $bytes = [System.Collections.Generic.List[byte]]::new()
    $lineNo = 0
    foreach ($line in Get-Content -LiteralPath $Path) {
        $lineNo++
        $code = ($line -split ';', 2)[0].Trim()
        if ($code -eq '') { continue }
        if ($code -match '^zeros\s+(\d+)$') {
            for ($i = 0; $i -lt [int]$Matches[1]; $i++) { $bytes.Add(0) }
            continue
        }
        foreach ($token in ($code -split '\s+')) {
            if ($token -notmatch '^[0-9A-Fa-f]{2}$') {
                throw "${Path}:$lineNo : '$token' is not a hex byte"
            }
            $bytes.Add([Convert]::ToByte($token, 16))
        }
    }
    return ,$bytes.ToArray()
}

$seed = Read-HexBytes $Source
if ($Linux) {
    $hostImage = Read-HexBytes (Join-Path $PSScriptRoot 'linux_x64.hex')
    if ($seed.Length -ne 0x14200 -or $hostImage.Length -ne 0x1000 -or
        [BitConverter]::ToUInt32($seed, 0x15C) -ne 0x200 -or
        [BitConverter]::ToUInt32($seed, 0x184) -ne 0x1200 -or
        [BitConverter]::ToUInt32($seed, 0x90) -ne 0x300000 -or
        [BitConverter]::ToUInt64($hostImage, 0xA0) -ne 0x2FE000) {
        throw 'The Linux host adapter requires the documented stage0 image layout'
    }
    $image = [byte[]]::new(0x15000)
    $hostImage.CopyTo($image, 0)
    [Array]::Copy($seed, 0x200, $image, 0x1000, $seed.Length - 0x200)
    if (-not $Output) { $Output = Join-Path $PSScriptRoot 'seed-linux' }
} else {
    $image = $seed
    if (-not $Output) { $Output = Join-Path $PSScriptRoot 'seed.exe' }
}
[IO.File]::WriteAllBytes($Output, $image)
Write-Output ("wrote {0} bytes to {1}" -f $image.Length, $Output)
