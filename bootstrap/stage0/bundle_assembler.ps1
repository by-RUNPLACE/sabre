# Concatenate the SABRE modules for the stage0 interpreter. Parsing,
# assembly and output writing are performed by the bundled SABRE program.
param([Parameter(Mandatory = $true)][string]$Output)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$units = @('aarch64.sabre', 'memory.sabre', 'driver.sabre', 'text.sabre', 'main.sabre')
$source = foreach ($unit in $units) {
    [IO.File]::ReadAllText((Join-Path $root "assembler/src/$unit"))
}
$path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
$file = [IO.File]::Open($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
try {
    $data = [Text.UTF8Encoding]::new($false).GetBytes(($source -join "`n").Replace("`r`n", "`n"))
    $file.Write($data, 0, $data.Length)
} finally {
    $file.Dispose()
}
