# Join the SABRE frontend units for the stage0 interpreter.
param([Parameter(Mandatory = $true)][string]$Output)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$units = @(
    'assembler/src/aarch64.sabre', 'assembler/src/memory.sabre', 'assembler/src/driver.sabre', 'assembler/src/wasm.sabre',
    'linker/src/image_build.sabre', 'linker/src/pe_image.sabre',
    'compiler/src/keyword.sabre', 'compiler/src/lexer.sabre', 'compiler/src/parser.sabre',
    'compiler/src/ast.sabre', 'compiler/src/hir.sabre',
    'compiler/src/entry_fold.sabre', 'compiler/src/entry_modules.sabre', 'compiler/src/entry_emit.sabre', 'compiler/src/entry_wasm.sabre',
    'compiler/src/entry_native.sabre',
    'compiler/src/main.sabre'
)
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
