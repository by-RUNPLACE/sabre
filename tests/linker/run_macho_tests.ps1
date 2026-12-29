# Run with: powershell -NoProfile -ExecutionPolicy Bypass -File tests/linker/run_macho_tests.ps1
# Serialize Mach-O objects and resolve cross-object branches with the SABRE linker.
param([string]$OutputDirectory)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $root 'bootstrap\stage0\seed.exe'
$writer = [IO.File]::ReadAllText((Join-Path $root 'linker\src\macho_object.sabre'))
$utf8 = [Text.UTF8Encoding]::new($false)

function Assert-MachO($condition, [string]$description) {
    if (-not $condition) { throw $description }
}

function Test-LinkedObject($case, [string]$mainObject) {
    $name = $case.Target
    $providerCode = Join-Path $scratch "$name-probe.bin"
    $providerObject = Join-Path $scratch "$name-probe.o"
    $providerSource = Join-Path $scratch 'write-provider.sabre'
    $exe = Join-Path $scratch "$name-linked-objects.macho"
    $guard = Join-Path $scratch 'link-guard.macho'
    $payload = [byte[]]$case.Code[$case.Second..($case.Code.Count - 1)]
    [IO.File]::WriteAllBytes($providerCode, $payload)
    $zeros = @(0) * 128 -join ','
    $body = @"
unit main() -> I32 {
    value bytes = file.read(argv(0));
    value image = [$zeros];
    value symbols = MachSymbols { names: ["_sabre_probe"], offsets: [0], branches: [] };
    value size = writePackedObject(image, bytes, $($case.Machine), symbols);
    select size < 0 { true => { give 1; } }
    file.saveWords(argv(1), image, size);
    give 0;
}
"@
    [IO.File]::WriteAllText($providerSource, "$writer`n$body", $utf8)
    & $seed $providerSource $providerCode $providerObject
    Assert-MachO ($LASTEXITCODE -eq 0) "$name external definition object"
    $message = & $seed $linker --link $name $exe $providerObject $mainObject
    Assert-MachO ($LASTEXITCODE -eq 0 -and -not $message) "$name separate object linkage: $message"
    $bytes = [IO.File]::ReadAllBytes($exe)
    Assert-MachO ([BitConverter]::ToUInt32($bytes, 12) -eq 2 -and
        [BitConverter]::ToUInt64($bytes, 568) -eq 1040) "$name linked entry is in the second object"
    Assert-MachO ([BitConverter]::ToString($bytes, 1024, $payload.Length) -ceq [BitConverter]::ToString($payload)) "$name linked provider text"
    if ($case.Machine -eq 16777223) {
        Assert-MachO ([BitConverter]::ToInt32($bytes, 1040 + $case.Branch) -eq -25) "$name x64 negative rel32 call"
    } else {
        Assert-MachO ([BitConverter]::ToUInt32($bytes, 1040 + $case.Branch) -eq 0x97FFFFFAL) "$name ARM64 negative BL relocation"
    }
    if ($OutputDirectory) {
        Copy-Item -LiteralPath $exe -Destination $OutputDirectory
        [IO.File]::AppendAllText((Join-Path $OutputDirectory "$name-executables.tsv"),
            "$(Split-Path -Leaf $exe)`t42`n", $utf8)
    }
    Write-Output "PASS $name separate Mach-O objects link with a backward call"

    [IO.File]::WriteAllText($guard, 'keep', $utf8)
    $message = & $seed $linker --link $name $guard $mainObject
    Assert-MachO ($LASTEXITCODE -eq 1 -and $message -like 'E6001:*') "$name unresolved object symbol"
    $message = & $seed $linker --link $name $guard $providerObject $providerObject $mainObject
    Assert-MachO ($LASTEXITCODE -eq 1 -and $message -like 'E6002:*') "$name duplicate object symbol"
    $corrupt = Join-Path $scratch "$name-bad-branch.o"
    $objectBytes = [IO.File]::ReadAllBytes($mainObject)
    $objectBytes[$case.Relocation + 7] = 0
    [IO.File]::WriteAllBytes($corrupt, $objectBytes)
    $message = & $seed $linker --link $name $guard $providerObject $corrupt
    Assert-MachO ($LASTEXITCODE -eq 1 -and $message -like 'E6008:*') "$name malformed relocation"
    Assert-MachO ([IO.File]::ReadAllText($guard) -ceq 'keep') "$name failed link preserved the destination"
    Write-Output "PASS $name unresolved, duplicate and malformed object links reject input"
}

function Test-Object($case) {
    $sourceFile = Join-Path $scratch 'write-object.sabre'
    $codeFile = Join-Path $scratch 'object-text.bin'
    $objectFile = Join-Path $scratch ($case.Target + '.o')
    $zeros = (0..($case.Extent - 1) | ForEach-Object { '0' }) -join ','
    $body = @"
unit main() -> I32 {
    value code = file.read(argv(0));
    change image = [$zeros];
    value symbols = MachSymbols { names: ["_main", "_fallback", "_sabre_probe"], offsets: [0, $($case.Second), -1], branches: [$($case.Branch), 2] };
    value size = writeObject(image, code, $($case.Machine), symbols);
    select size != $($case.Extent) { true => { give 1; } }
    file.save(argv(1), image);
    give 0;
}
"@
    [IO.File]::WriteAllBytes($codeFile, [byte[]]$case.Code)
    $text = "$writer`n$body".Replace("`r`n", "`n")
    Assert-MachO ($utf8.GetByteCount($text) -le 262143) 'Mach-O test exceeds the stage0 disk source buffer'
    [IO.File]::WriteAllText($sourceFile, $text, $utf8)
    & $seed $sourceFile $codeFile $objectFile
    Assert-MachO ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $objectFile)) "Mach-O emitter failed for $($case.Target)"

    $bytes = [IO.File]::ReadAllBytes($objectFile)
    $name = $case.Target
    Assert-MachO ($bytes.Length -eq $case.Extent) "$name file length"
    Assert-MachO ([BitConverter]::ToUInt32($bytes, 0) -eq 4277009103) "$name magic"
    Assert-MachO ([BitConverter]::ToUInt32($bytes, 4) -eq $case.Machine -and [BitConverter]::ToUInt32($bytes, 8) -eq $case.Subtype) "$name CPU type and subtype"
    Assert-MachO ([BitConverter]::ToUInt32($bytes, 12) -eq 1) "$name MH_OBJECT file type"
    Assert-MachO ([BitConverter]::ToUInt32($bytes, 16) -eq 4 -and [BitConverter]::ToUInt32($bytes, 20) -eq 280) "$name load command extent"
    Assert-MachO ([BitConverter]::ToUInt32($bytes, 32) -eq 25 -and [BitConverter]::ToUInt32($bytes, 96) -eq 1) "$name segment and section count"
    Assert-MachO ([Text.Encoding]::ASCII.GetString($bytes, 104, 6) -ceq '__text' -and [Text.Encoding]::ASCII.GetString($bytes, 120, 6) -ceq '__TEXT') "$name section names"
    Assert-MachO ([BitConverter]::ToUInt64($bytes, 72) -eq 320 -and [BitConverter]::ToUInt32($bytes, 152) -eq 320 -and [BitConverter]::ToUInt32($bytes, 156) -eq 4) "$name file offsets and section alignment"
    Assert-MachO ([BitConverter]::ToUInt64($bytes, 144) -eq $case.Code.Length -and [BitConverter]::ToString($bytes, 320, $case.Code.Length) -ceq [BitConverter]::ToString([byte[]]$case.Code)) "$name section bytes"
    $reloc = [BitConverter]::ToUInt32($bytes, 160)
    Assert-MachO ($reloc -eq $case.Relocation -and [BitConverter]::ToUInt32($bytes, 164) -eq 1) "$name relocation table"
    Assert-MachO ([BitConverter]::ToUInt32($bytes, $reloc) -eq $case.Branch -and [BitConverter]::ToUInt32($bytes, $reloc + 4) -eq 0x2D000002) "$name external PC-relative branch at the expected site"
    Assert-MachO ([BitConverter]::ToUInt32($bytes, 184) -eq 50 -and [BitConverter]::ToUInt32($bytes, 192) -eq 1 -and [BitConverter]::ToUInt32($bytes, 196) -eq 0xB0000) "$name platform and minimum OS"
    $symbols = [BitConverter]::ToUInt32($bytes, 216)
    $strings = [BitConverter]::ToUInt32($bytes, 224)
    Assert-MachO ($symbols -eq $case.Symbols -and $strings -eq $symbols + 48 -and [BitConverter]::ToUInt32($bytes, 220) -eq 3 -and [BitConverter]::ToUInt32($bytes, 228) -eq 32) "$name symbol and string tables"
    Assert-MachO ([BitConverter]::ToUInt32($bytes, 232) -eq 11 -and [BitConverter]::ToUInt32($bytes, 252) -eq 2 -and [BitConverter]::ToUInt32($bytes, 256) -eq 2 -and [BitConverter]::ToUInt32($bytes, 260) -eq 1) "$name external symbol groups"
    Assert-MachO ([BitConverter]::ToUInt16($bytes, $symbols + 4) -eq 0x10F -and [BitConverter]::ToUInt64($bytes, $symbols + 8) -eq 0) "$name external entry symbol"
    Assert-MachO ([BitConverter]::ToUInt64($bytes, $symbols + 24) -eq $case.Second -and [BitConverter]::ToUInt16($bytes, $symbols + 36) -eq 1) "$name second definition and undefined symbol"
    $names = [Text.Encoding]::ASCII.GetString($bytes, $strings, 30)
    Assert-MachO ($names -ceq "`0_main`0_fallback`0_sabre_probe`0" -and [BitConverter]::ToUInt32($bytes, $symbols) -eq 1 -and [BitConverter]::ToUInt32($bytes, $symbols + 16) -eq 7 -and [BitConverter]::ToUInt32($bytes, $symbols + 32) -eq 17) "$name string offsets"

    if ($OutputDirectory) { Copy-Item -LiteralPath $objectFile -Destination $OutputDirectory }
    Write-Output "PASS $name Mach-O object, symbols and branch relocation"
    Test-LinkedObject $case $objectFile
}

$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
$scratch = Join-Path $tempRoot ('sabre-macho-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
    if ($OutputDirectory) {
        Assert-MachO (-not (Test-Path -LiteralPath $OutputDirectory)) 'The Mach-O output directory already exists'
        New-Item -ItemType Directory -Path $OutputDirectory | Out-Null
    }
    $linker = Join-Path $scratch 'macho-link.sabre'
    & (Join-Path $root 'bootstrap/stage0/bundle_macho_linker.ps1') -Output $linker
    Test-Object @{
        Target = 'x86_64-macos'; Machine = 16777223; Subtype = 3
        Code = @(0x48, 0x83, 0xEC, 8, 0xE8, 0, 0, 0, 0, 0x48, 0x83, 0xC4, 8, 0xC3, 0xB8, 42, 0, 0, 0, 0xC3)
        Branch = 5; Second = 14; Extent = 432; Relocation = 340; Symbols = 352
    }
    Test-Object @{
        Target = 'aarch64-macos'; Machine = 16777228; Subtype = 0
        Code = @(0xFD, 0x7B, 0xBF, 0xA9, 0xFD, 3, 0, 0x91, 0, 0, 0, 0x94, 0xFD, 0x7B, 0xC1, 0xA8, 0xC0, 3, 0x5F, 0xD6, 0x40, 5, 0x80, 0x52, 0xC0, 3, 0x5F, 0xD6)
        Branch = 8; Second = 20; Extent = 440; Relocation = 348; Symbols = 360
    }

    $invalid = @'
unit main() -> I32 {
    change image = [77];
    value code = "abcdefgh";
    value symbols = MachSymbols { names: ["_a"], offsets: [0], branches: [] };
    select writeObject(image, code, 16777223, symbols) != -1 { true => { give 1; } }
    select countDefinitions(["_a", "_a"], [0, 4], 8, 1) != -1 { true => { give 2; } }
    select countDefinitions(["_u", "_a"], [-1, 0], 8, 1) != -1 { true => { give 3; } }
    select countBranches([1, 0], 8, 1, 4) != -1 { true => { give 4; } }
    select countBranches([4, 0, 3, 0], 8, 1, 1) != -1 { true => { give 5; } }
    select countBranches([0, 1], 8, 1, 1) != -1 { true => { give 6; } }
    give 77 - image[0];
}
'@
    $sourceFile = Join-Path $scratch 'reject-object.sabre'
    [IO.File]::WriteAllText($sourceFile, "$writer`n$invalid".Replace("`r`n", "`n"), $utf8)
    & $seed $sourceFile
    Assert-MachO ($LASTEXITCODE -eq 0) "Mach-O rejection or buffer preservation failed (exit $LASTEXITCODE)"
    Write-Output 'PASS Mach-O capacity, symbol and branch validation'
} finally {
    $resolvedScratch = (Resolve-Path -LiteralPath $scratch).Path
    if ((Split-Path -Parent $resolvedScratch) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
