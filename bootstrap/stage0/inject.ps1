# SABRE stage0 injector.
# This script is not part of the language or the toolchain. It is the
# operating-system mechanism that writes the hand-encoded seed bytes to disk.
# It parses no language: every token must already be a two-digit hex byte,
# or the directive "zeros N" which emits N zero bytes.
param(
    [string]$Source = (Join-Path $PSScriptRoot 'seed.hex'),
    [string]$Output = (Join-Path $PSScriptRoot 'seed.exe')
)

$bytes = [System.Collections.Generic.List[byte]]::new()
$lineNo = 0
foreach ($line in Get-Content -LiteralPath $Source) {
    $lineNo++
    $code = ($line -split ';', 2)[0].Trim()
    if ($code -eq '') { continue }
    if ($code -match '^zeros\s+(\d+)$') {
        for ($i = 0; $i -lt [int]$Matches[1]; $i++) { $bytes.Add(0) }
        continue
    }
    foreach ($token in ($code -split '\s+')) {
        if ($token -notmatch '^[0-9A-Fa-f]{2}$') {
            throw "seed.hex:$lineNo : '$token' is not a hex byte"
        }
        $bytes.Add([Convert]::ToByte($token, 16))
    }
}
[IO.File]::WriteAllBytes($Output, $bytes.ToArray())
Write-Output ("wrote {0} bytes to {1}" -f $bytes.Count, $Output)
