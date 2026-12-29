# Verify the SABRE SHA-256 library against known message digests.
# Run with powershell -File tests/unit/run_sha256_tests.ps1.
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$bundle = Join-Path ([IO.Path]::GetTempPath()) ('sabre-sha256-' + [guid]::NewGuid().ToString('N') + '.sabre')
try {
    $library = [IO.File]::ReadAllText((Join-Path $root 'stdlib/crypto/sha256.sabre'))
    $vectors = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'sha256_vectors.sabre'))
    [IO.File]::WriteAllText($bundle, "$library`n$vectors", [Text.UTF8Encoding]::new($false))
    & (Join-Path $root 'bootstrap/stage0/seed.exe') $bundle
    if ($LASTEXITCODE -ne 0) { throw "SHA-256 vector test failed with exit $LASTEXITCODE" }
    Write-Output 'PASS SABRE SHA-256 known values, overlapping input and invalid span'
} finally {
    if (Test-Path -LiteralPath $bundle -PathType Leaf) { Remove-Item -LiteralPath $bundle }
}
