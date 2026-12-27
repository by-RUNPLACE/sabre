# Join the SABRE frontend units for the stage0 interpreter.
param([Parameter(Mandatory = $true)][string]$Output)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$source = foreach ($unit in @('keyword.sabre', 'lexer.sabre', 'parser.sabre', 'main.sabre')) {
    [IO.File]::ReadAllText((Join-Path $root "compiler/src/$unit"))
}
$path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
$file = [IO.File]::Open($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
try {
    $data = [Text.UTF8Encoding]::new($false).GetBytes(($source -join "`n").Replace("`r`n", "`n"))
    $file.Write($data, 0, $data.Length)
} finally {
    $file.Dispose()
}
