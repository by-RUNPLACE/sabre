# Join the Mach-O writer and its entry command for the stage0 interpreter.
param([Parameter(Mandatory = $true)][string]$Output)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$units = @('stdlib/crypto/sha256.sabre', 'linker/src/image_build.sabre',
    'linker/src/macho_object.sabre', 'linker/src/macho_signature.sabre',
    'linker/src/macho_executable.sabre', 'linker/src/macho_link.sabre', 'linker/src/macho_entry.sabre')
$source = foreach ($unit in $units) {
    [IO.File]::ReadAllText((Join-Path $root $unit))
}
$path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
$file = [IO.File]::Open($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
try {
    $data = [Text.UTF8Encoding]::new($false).GetBytes(($source -join "`n").Replace("`r`n", "`n"))
    $file.Write($data, 0, $data.Length)
} finally {
    $file.Dispose()
}
