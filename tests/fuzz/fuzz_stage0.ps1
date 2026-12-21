# Fuzz harness for the stage0 SABRE Core parser and interpreter.
#
# Generates random .sabre inputs and runs bootstrap\stage0\seed.exe on each one
# with a timeout. Two generators share the same seeded System.Random:
#   soup        weighted token alphabet, deep nesting, long streams, skeletons
#   structured  grammar-aware, mostly valid programs from the stage0 subset
# The modes are soup, structured and mixed (default: half soup, half structured).
# Outputs are classified against the documented exit codes and messages:
#   0            accepted program that exited 0
#   1            parse error, message must contain "SABRE: parse error"
#   2..6         runtime diagnostic with the documented message
#   46           accepted program that exited 46 (the built-in program code)
#   anything else, or a documented code without its message, or a timeout,
#   is a CRASH and makes the harness exit non-zero.
#
# Usage (from anywhere):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1 -Seed 7 -Iterations 300 -Minimize
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1 -Mode structured -Seed 11 -Iterations 400
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/fuzz/fuzz_stage0.ps1 -Replay tests/fuzz/crashes
#
# Parameters:
#   -Seed        RNG seed (default 1)
#   -Iterations  number of inputs to run (default 100)
#   -TimeoutMs   per-input timeout in milliseconds (default 3000)
#   -Mode        soup, structured or mixed (default mixed)
#   -Minimize    shrink each crashing input before saving it
#   -KeepTemp    keep the per-run temp directory for inspection
#   -Replay      run every *.sabre input in a directory through the same
#                classification instead of generating new inputs; nothing is
#                saved or deleted

[CmdletBinding()]
param(
    [int]$Seed = 1,
    [int]$Iterations = 100,
    [int]$TimeoutMs = 3000,
    [ValidateSet('soup', 'structured', 'mixed')]
    [string]$Mode = 'mixed',
    [string]$Replay = '',
    [switch]$Minimize,
    [switch]$KeepTemp
)

$ErrorActionPreference = 'Stop'

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seedExe = Join-Path $repoRoot 'bootstrap\stage0\seed.exe'
if (-not (Test-Path -LiteralPath $seedExe -PathType Leaf)) {
    Write-Host "FAIL  seed not found: $seedExe"
    Write-Host "      Generate it with: powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1"
    exit 2
}

$crashDir = Join-Path $PSScriptRoot 'crashes'
$tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("sabre_fuzz_{0}" -f $PID)
New-Item -ItemType Directory -Force -Path $tempDir | Out-Null

$rng = New-Object System.Random($Seed)

# Weighted token alphabet. A token listed twice is selected twice as often.
$starters = @(
    'unit', 'routine', 'value', 'change', 'give', 'select', 'repeat', 'until',
    'stop', 'skip', 'defer', 'unsafe', 'true', 'false', 'expose', 'use',
    'record', 'variant', 'contract', 'extend', 'within', 'parallel', 'return',
    'if', 'else', 'async', 'await'
)
$identifiers = @('a', 'x', 'main', 'len', 'f', 'items', 'n', '_', 'x1', 'give1', 'main2')
$numbers = @(
    '0', '1', '2', '7', '42', '255',
    '9223372036854775807', '9223372036854775808', '18446744073709551616',
    '999999999999999999999999999999', '-9223372036854775808', '0x1F', '1e10',
    '007', '1_000'
)
$texts = @(
    '"abc"', '"hello world"', '""', '"nowhere"', '""""', '"a b c"',
    '"line1 line2"', '"/path/to/file.txt"', '"SABRE: parse error"',
    '"text with // and /* markers"', '"unterminated', '"tab	inside"',
    '"back\slash"', '"quote\"inside"', '"brace {} inside"', '"	tab"'
)
$symbols = @(
    '(', ')', '{', '}', ';', ',', ':', '[', ']', '->', '=>', '=', '==',
    '!=', '<', '<=', '>', '>=', '+', '-', '*', '/', '%', '&', '|', '^',
    '<<', '>>', '&&', '||', '!', '~', '.', '..', '...', '@', '#', '$', '?',
    '// comment', '/* comment */', '/*', '*/'
)
$unicode = @([string][char]0x00E9, [string][char]0x2192, [char]::ConvertFromUtf32(0x1F600), [string][char]0x0000)

$tokens = New-Object System.Collections.Generic.List[string]
foreach ($t in $starters) { $tokens.Add($t); $tokens.Add($t) }
foreach ($t in $identifiers) { $tokens.Add($t); $tokens.Add($t); $tokens.Add($t) }
foreach ($t in $numbers) { $tokens.Add($t); $tokens.Add($t) }
foreach ($t in $texts) { $tokens.Add($t); $tokens.Add($t) }
foreach ($t in $symbols) { $tokens.Add($t) }
foreach ($t in $unicode) { $tokens.Add($t) }

function Get-RandomToken {
    return $tokens[$rng.Next(0, $tokens.Count)]
}

function New-SoupSource {
    $kind = $rng.Next(0, 100)
    $sb = New-Object System.Text.StringBuilder

    if ($kind -lt 6) {
        # Deep brace nesting, sometimes unbalanced.
        $depth = $rng.Next(8, 60)
        $open = if ($rng.Next(0, 2) -eq 0) { '{' } else { '(' }
        $close = if ($open -eq '{') { '}' } else { ')' }
        $null = $sb.Append('unit main() { ')
        for ($d = 0; $d -lt $depth; $d++) { $null = $sb.Append($open); $null = $sb.Append(' ') }
        $null = $sb.Append('give 0; ')
        $bal = $depth
        if ($rng.Next(0, 3) -eq 0) { $bal = $depth - $rng.Next(1, 5) }
        for ($d = 0; $d -lt $bal; $d++) { $null = $sb.Append($close); $null = $sb.Append(' ') }
        return $sb.ToString()
    }

    if ($kind -lt 12) {
        # Long token stream that may exceed the 4096-byte source buffer.
        $count = $rng.Next(400, 1200)
        for ($i = 0; $i -lt $count; $i++) {
            $null = $sb.Append((Get-RandomToken))
            if ($rng.Next(0, 8) -eq 0) { $null = $sb.Append("`n") } else { $null = $sb.Append(' ') }
        }
        return $sb.ToString()
    }

    if ($kind -lt 20) {
        # Mostly valid-looking program skeleton with random holes.
        $names = @('a', 'b', 'main', 'f', 'len', 'x')
        $null = $sb.Append('unit main() -> I64 {')
        $stmt = $rng.Next(1, 9)
        for ($i = 0; $i -lt $stmt; $i++) {
            switch ($rng.Next(0, 7)) {
                0 { $null = $sb.Append(" change $($names[$rng.Next(0,$names.Count)]) = $($numbers[$rng.Next(0,$numbers.Count)]);") }
                1 { $null = $sb.Append(" give $($names[$rng.Next(0,$names.Count)]);") }
                2 { $null = $sb.Append(" select $($names[$rng.Next(0,$names.Count)]) { 1 => { give 1; } }") }
                3 { $null = $sb.Append(" repeat $($names[$rng.Next(0,$names.Count)]) < 3 { stop; }") }
                4 { $null = $sb.Append(" $($identifiers[$rng.Next(0,$identifiers.Count)])($($numbers[$rng.Next(0,$numbers.Count)]));") }
                5 { $null = $sb.Append(" defer { give 0; }") }
                6 { $null = $sb.Append(" $($texts[$rng.Next(0,$texts.Count)])") }
            }
        }
        $null = $sb.Append(' }')
        return $sb.ToString()
    }

    # General token soup: 1..14 tokens, weighted to start with a keyword.
    $count = $rng.Next(1, 15)
    $null = $sb.Append((Get-RandomToken))
    for ($i = 1; $i -lt $count; $i++) {
        $sep = if ($rng.Next(0, 6) -eq 0) { "`n" } else { ' ' }
        $null = $sb.Append($sep)
        $null = $sb.Append((Get-RandomToken))
    }
    return $sb.ToString()
}

# ---- structured generator ----
#
# Grammar-aware programs built from the stage0 subset documented in
# bootstrap/stage0/README.md: a unit header, optional record and routine
# declarations, value/change bindings, assignments, select with literal,
# binding and array arms, bounded repeat loops, defer, unsafe, routine calls,
# array literals and indexing, Text/Char literals with escapes, and arithmetic.
# Every choice comes from the seeded $rng, so a seed reproduces the corpus.
#
# Loops are always bounded: the counter is incremented before the body and is
# protected from assignment inside it. Routines only call routines declared
# before them, so there is no recursion. `give` is generated as `0 * (expr)`
# or `46 + 0 * (expr)` so a successful program exits 0 or 46 instead of being
# misclassified as a crash; a trap inside expr is still a documented runtime
# diagnostic. About one input in eight gets one random corruption.

$script:intTypes = @('I8', 'I16', 'I32', 'I64', 'U8', 'U16', 'U32', 'U64')
$script:typeNames = @('I8', 'I16', 'I32', 'I64', 'U8', 'U16', 'U32', 'U64', 'Text', 'Bool')

function Pick-Item {
    param([object[]]$Items)
    return $Items[$rng.Next(0, $Items.Count)]
}

function New-Name {
    param([hashtable]$Ctx, [string]$Prefix)
    $Ctx.Counter = $Ctx.Counter + 1
    return ('{0}{1}' -f $Prefix, $Ctx.Counter)
}

function Add-Var {
    param([hashtable]$Ctx, [string]$Name, [bool]$Mutable, [string]$Kind, $Record = $null)
    $Ctx.Vars.Add(@{ Name = $Name; Mutable = $Mutable; Kind = $Kind; Record = $Record })
}

function New-ArrayLiteral {
    param([hashtable]$Ctx, [int]$Depth)
    $count = $rng.Next(0, 5)
    $parts = @()
    for ($i = 0; $i -lt $count; $i++) {
        if ($Depth -le 0) { $parts += [string]$rng.Next(0, 10) }
        else { $parts += (New-StructuredExpr -Ctx $Ctx -Depth ($Depth - 1)) }
    }
    return ('[{0}]' -f ($parts -join ', '))
}

function New-SimpleExpr {
    param([hashtable]$Ctx)
    $names = @($Ctx.Vars | ForEach-Object { $_.Name })
    $k = $rng.Next(0, 100)
    if ($k -lt 30) { return [string]$rng.Next(0, 100) }
    if ($k -lt 38) { return (Pick-Item @('true', 'false')) }
    if ($k -lt 52 -and $names.Count -gt 0) { return (Pick-Item $names) }
    if ($k -lt 63) { return (Pick-Item @('"abc"', '"a\nb"', '"\u{41}"', '"quote\"inside"', '"tab\there"', '""', '"// not a comment"')) }
    if ($k -lt 71) { return (Pick-Item @("'A'", "' '", "'\n'", "'\u{7A}'", "'\\'")) }
    if ($k -lt 80) { return (New-ArrayLiteral -Ctx $Ctx -Depth 0) }
    if ($k -lt 86) { return '()' }
    return (Pick-Item @('0', '1', '2', '7', '255', '9223372036854775807'))
}

function New-CallExpr {
    param([hashtable]$Ctx)
    if ($Ctx.Routines.Count -eq 0) { return $null }
    $r = Pick-Item $Ctx.Routines.ToArray()
    $argTexts = @()
    for ($i = 0; $i -lt $r.Arity; $i++) {
        $argTexts += (New-SimpleExpr -Ctx $Ctx)
    }
    return ('{0}({1})' -f $r.Name, ($argTexts -join ', '))
}

function New-StructuredExpr {
    param([hashtable]$Ctx, [int]$Depth)
    if ($Depth -le 0) { return (New-SimpleExpr -Ctx $Ctx) }
    $k = $rng.Next(0, 100)
    if ($k -lt 28) { return (New-SimpleExpr -Ctx $Ctx) }
    if ($k -lt 52) {
        $op = Pick-Item @('+', '-', '*', '/', '%', '&', '|', '^', '<<', '>>')
        return ('({0} {1} {2})' -f (New-StructuredExpr -Ctx $Ctx -Depth ($Depth - 1)), $op, (New-StructuredExpr -Ctx $Ctx -Depth ($Depth - 1)))
    }
    if ($k -lt 66) {
        $op = Pick-Item @('==', '!=', '<', '<=', '>', '>=')
        return ('({0} {1} {2})' -f (New-StructuredExpr -Ctx $Ctx -Depth ($Depth - 1)), $op, (New-StructuredExpr -Ctx $Ctx -Depth ($Depth - 1)))
    }
    if ($k -lt 74) {
        $op = Pick-Item @('&&', '||')
        return ('({0} {1} {2})' -f (New-StructuredExpr -Ctx $Ctx -Depth ($Depth - 1)), $op, (New-StructuredExpr -Ctx $Ctx -Depth ($Depth - 1)))
    }
    if ($k -lt 82) {
        $op = Pick-Item @('-', '+', '!', '~')
        return ('{0}({1})' -f $op, (New-StructuredExpr -Ctx $Ctx -Depth ($Depth - 1)))
    }
    if ($k -lt 88) {
        return ('({0} as {1})' -f (New-StructuredExpr -Ctx $Ctx -Depth ($Depth - 1)), (Pick-Item $script:intTypes))
    }
    if ($k -lt 94) {
        return ('{0}[{1}]' -f (New-ArrayLiteral -Ctx $Ctx -Depth 1), $rng.Next(0, 4))
    }
    $call = New-CallExpr -Ctx $Ctx
    if ($null -ne $call) { return $call }
    return ('({0})' -f (New-StructuredExpr -Ctx $Ctx -Depth ($Depth - 1)))
}

function New-GiveStatement {
    param([hashtable]$Ctx)
    $expr = New-StructuredExpr -Ctx $Ctx -Depth 1
    $k = $rng.Next(0, 100)
    if ($k -lt 60) { return ('give 0 * ({0});' -f $expr) }
    if ($k -lt 80) { return ('give 46 + 0 * ({0});' -f $expr) }
    if ($k -lt 90) { return 'give 0;' }
    return 'give 46;'
}

function New-BindingStatement {
    param([hashtable]$Ctx)
    $mutable = ($rng.Next(0, 2) -eq 0)
    $keyword = if ($mutable) { 'change' } else { 'value' }
    $name = New-Name -Ctx $Ctx -Prefix 'v'
    $typeText = ''
    if ($rng.Next(0, 100) -lt 40) { $typeText = ': ' + (Pick-Item $script:typeNames) }
    $kind = $rng.Next(0, 100)
    if ($kind -lt 20 -and $Ctx.Records.Count -gt 0) {
        $rec = Pick-Item $Ctx.Records.ToArray()
        $fieldTexts = @()
        foreach ($field in $rec.Fields) { $fieldTexts += ('{0}: {1}' -f $field, (New-SimpleExpr -Ctx $Ctx)) }
        Add-Var -Ctx $Ctx -Name $name -Mutable $mutable -Kind 'record' -Record $rec
        return ('{0} {1}{2} = {3} {{ {4} }};' -f $keyword, $name, $typeText, $rec.Name, ($fieldTexts -join ', '))
    }
    if ($kind -lt 40) {
        # The initializer is generated before the new name is in scope, so a
        # binding never references itself.
        $initializer = New-ArrayLiteral -Ctx $Ctx -Depth 1
        Add-Var -Ctx $Ctx -Name $name -Mutable $mutable -Kind 'array'
        return ('{0} {1}{2} = {3};' -f $keyword, $name, $typeText, $initializer)
    }
    $initializer = New-StructuredExpr -Ctx $Ctx -Depth 1
    Add-Var -Ctx $Ctx -Name $name -Mutable $mutable -Kind 'scalar'
    return ('{0} {1}{2} = {3};' -f $keyword, $name, $typeText, $initializer)
}

function New-ConsoleStatement {
    param([hashtable]$Ctx)
    return ('console.write({0});' -f (New-StructuredExpr -Ctx $Ctx -Depth 1))
}

function New-CallStatement {
    param([hashtable]$Ctx)
    $call = New-CallExpr -Ctx $Ctx
    if ($null -eq $call) { return (New-ConsoleStatement -Ctx $Ctx) }
    return ('{0};' -f $call)
}

function New-AssignmentStatement {
    param([hashtable]$Ctx)
    $targets = @($Ctx.Vars | Where-Object { $_.Mutable -and ($Ctx.Protected -notcontains $_.Name) })
    if ($targets.Count -eq 0) { return (New-ConsoleStatement -Ctx $Ctx) }
    $target = Pick-Item $targets
    if ($target.Kind -eq 'array' -and $rng.Next(0, 2) -eq 0) {
        return ('{0}[{1}] = {2};' -f $target.Name, $rng.Next(0, 4), (New-StructuredExpr -Ctx $Ctx -Depth 1))
    }
    if ($target.Kind -eq 'record' -and $target.Record.Fields.Count -gt 0 -and $rng.Next(0, 2) -eq 0) {
        $field = Pick-Item @($target.Record.Fields)
        return ('{0}.{1} = {2};' -f $target.Name, $field, (New-StructuredExpr -Ctx $Ctx -Depth 1))
    }
    return ('{0} = {1};' -f $target.Name, (New-StructuredExpr -Ctx $Ctx -Depth 1))
}

function New-SelectStatement {
    param([hashtable]$Ctx, [int]$Depth)
    $scrutinee = New-SimpleExpr -Ctx $Ctx
    $armCount = $rng.Next(1, 4)
    $arms = @()
    for ($i = 0; $i -lt $armCount; $i++) {
        $pattern = ''
        $bound = $false
        $k = $rng.Next(0, 100)
        if ($k -lt 30) {
            $pattern = [string]$rng.Next(0, 5)
        } elseif ($k -lt 45) {
            $pattern = Pick-Item @('"abc"', '""', "'A'", 'true', 'false')
        } elseif ($k -lt 58) {
            $count = $rng.Next(0, 4)
            $elems = @()
            for ($n = 0; $n -lt $count; $n++) { $elems += [string]$rng.Next(0, 5) }
            $pattern = '[' + ($elems -join ', ') + ']'
        } else {
            $pattern = New-Name -Ctx $Ctx -Prefix 'p'
            Add-Var -Ctx $Ctx -Name $pattern -Mutable $false -Kind 'scalar'
            $bound = $true
        }
        $content = New-BlockContent -Ctx $Ctx -Depth ($Depth - 1) -MaxStatements 2
        if ($rng.Next(0, 100) -lt 40) {
            $content = ($content + ' ' + (New-GiveStatement -Ctx $Ctx)).Trim()
        }
        if ($bound) { $Ctx.Vars.RemoveAt($Ctx.Vars.Count - 1) }
        $arms += ('{0} => {{ {1} }}' -f $pattern, $content)
    }
    if ($rng.Next(0, 2) -eq 0) {
        $content = New-BlockContent -Ctx $Ctx -Depth ($Depth - 1) -MaxStatements 2
        $arms += ('_ => {{ {0} }}' -f $content)
    }
    return ('select {0} {{ {1} }}' -f $scrutinee, ($arms -join ' '))
}

function New-RepeatStatement {
    param([hashtable]$Ctx, [int]$Depth)
    $which = $rng.Next(0, 3)
    if ($which -eq 0) {
        $name = New-Name -Ctx $Ctx -Prefix 'i'
        Add-Var -Ctx $Ctx -Name $name -Mutable $true -Kind 'scalar'
        $Ctx.Protected.Add($name)
        $limit = $rng.Next(2, 6)
        $content = New-BlockContent -Ctx $Ctx -Depth ($Depth - 1) -MaxStatements 2
        if ($rng.Next(0, 100) -lt 25) { $content = ($content + ' ' + (Pick-Item @('stop;', 'skip;'))).Trim() }
        $null = $Ctx.Protected.Remove($name)
        $Ctx.Vars.RemoveAt($Ctx.Vars.Count - 1)
        return ('change {0} = 0; repeat {0} < {1} {{ {0} = {0} + 1; {2} }}' -f $name, $limit, $content)
    }
    if ($which -eq 1) {
        $name = New-Name -Ctx $Ctx -Prefix 'j'
        Add-Var -Ctx $Ctx -Name $name -Mutable $true -Kind 'scalar'
        $Ctx.Protected.Add($name)
        $limit = $rng.Next(2, 5)
        $content = New-BlockContent -Ctx $Ctx -Depth ($Depth - 1) -MaxStatements 2
        if ($rng.Next(0, 100) -lt 25) { $content = ($content + ' ' + (Pick-Item @('stop;', 'skip;'))).Trim() }
        $null = $Ctx.Protected.Remove($name)
        $Ctx.Vars.RemoveAt($Ctx.Vars.Count - 1)
        return ('change {0} = 0; repeat {{ {0} = {0} + 1; {1} }} until {0} >= {2};' -f $name, $content, $limit)
    }
    $item = New-Name -Ctx $Ctx -Prefix 'e'
    $array = New-ArrayLiteral -Ctx $Ctx -Depth 1
    Add-Var -Ctx $Ctx -Name $item -Mutable $false -Kind 'scalar'
    $content = New-BlockContent -Ctx $Ctx -Depth ($Depth - 1) -MaxStatements 2
    $Ctx.Vars.RemoveAt($Ctx.Vars.Count - 1)
    return ('repeat {0} in {1} {{ {2} }}' -f $item, $array, $content)
}

function New-DeferStatement {
    param([hashtable]$Ctx, [int]$Depth)
    $content = New-BlockContent -Ctx $Ctx -Depth ($Depth - 1) -MaxStatements 2
    return ('defer {{ {0} }}' -f $content)
}

function New-UnsafeStatement {
    param([hashtable]$Ctx, [int]$Depth)
    $content = New-BlockContent -Ctx $Ctx -Depth ($Depth - 1) -MaxStatements 2
    return ('unsafe {{ {0} }}' -f $content)
}

function New-StructuredStmt {
    param([hashtable]$Ctx, [int]$Depth)
    $k = $rng.Next(0, 100)
    if ($Depth -le 0) {
        if ($k -lt 35) { return (New-BindingStatement -Ctx $Ctx) }
        if ($k -lt 60) { return (New-AssignmentStatement -Ctx $Ctx) }
        if ($k -lt 80) { return (New-CallStatement -Ctx $Ctx) }
        if ($k -lt 90) { return (New-ConsoleStatement -Ctx $Ctx) }
        $names = @($Ctx.Vars | ForEach-Object { $_.Name })
        $head = if ($names.Count -gt 0) { Pick-Item $names } else { Pick-Item @('true', 'false') }
        return ('{0};' -f $head)
    }
    if ($k -lt 16) { return (New-BindingStatement -Ctx $Ctx) }
    if ($k -lt 34) { return (New-AssignmentStatement -Ctx $Ctx) }
    if ($k -lt 50) { return (New-SelectStatement -Ctx $Ctx -Depth $Depth) }
    if ($k -lt 66) { return (New-RepeatStatement -Ctx $Ctx -Depth $Depth) }
    if ($k -lt 74) { return (New-DeferStatement -Ctx $Ctx -Depth $Depth) }
    if ($k -lt 79) { return (New-UnsafeStatement -Ctx $Ctx -Depth $Depth) }
    if ($k -lt 87) { return (New-CallStatement -Ctx $Ctx) }
    if ($k -lt 94) { return (New-ConsoleStatement -Ctx $Ctx) }
    # stage0 only accepts an expression statement that starts with a word, so
    # the expression begins with an in-scope name (or true/false).
    $names = @($Ctx.Vars | ForEach-Object { $_.Name })
    $head = if ($names.Count -gt 0) { Pick-Item $names } else { Pick-Item @('true', 'false') }
    $op = Pick-Item @('+', '-', '*', '/', '%', '&', '|', '^', '<<', '>>', '!=', '<', '<=', '>', '>=', '&&', '||')
    return ('{0} {1} {2};' -f $head, $op, (New-StructuredExpr -Ctx $Ctx -Depth 1))
}

function New-BlockContent {
    param([hashtable]$Ctx, [int]$Depth, [int]$MaxStatements)
    $savedVars = $Ctx.Vars.Count
    $savedProtected = $Ctx.Protected.Count
    $count = $rng.Next(0, $MaxStatements + 1)
    $statements = @()
    for ($i = 0; $i -lt $count; $i++) {
        $statements += (New-StructuredStmt -Ctx $Ctx -Depth $Depth)
    }
    while ($Ctx.Vars.Count -gt $savedVars) { $Ctx.Vars.RemoveAt($Ctx.Vars.Count - 1) }
    while ($Ctx.Protected.Count -gt $savedProtected) { $Ctx.Protected.RemoveAt($Ctx.Protected.Count - 1) }
    return ($statements -join ' ')
}

function New-RoutineDecl {
    param([hashtable]$Ctx)
    $name = New-Name -Ctx $Ctx -Prefix 'fn'
    $arity = $rng.Next(0, 4)
    $paramTexts = @()
    $paramNames = @()
    for ($i = 0; $i -lt $arity; $i++) {
        $pn = 'p' + $i
        $paramNames += $pn
        $paramTexts += ('{0}: {1}' -f $pn, (Pick-Item $script:typeNames))
    }
    $savedVars = $Ctx.Vars.Count
    foreach ($pn in $paramNames) { Add-Var -Ctx $Ctx -Name $pn -Mutable $false -Kind 'scalar' }
    $content = New-BlockContent -Ctx $Ctx -Depth 1 -MaxStatements 4
    if ($rng.Next(0, 100) -lt 75) {
        $content = ($content + ' ' + (New-GiveStatement -Ctx $Ctx)).Trim()
    }
    while ($Ctx.Vars.Count -gt $savedVars) { $Ctx.Vars.RemoveAt($Ctx.Vars.Count - 1) }
    $Ctx.Routines.Add(@{ Name = $name; Arity = $arity })
    return ('routine {0}({1}) -> I32 {{ {2} }}' -f $name, ($paramTexts -join ', '), $content)
}

function Get-CorruptedSource {
    param([string]$Source)
    $kind = $rng.Next(0, 4)
    if ($kind -eq 0) {
        $start = $rng.Next(0, $Source.Length)
        $pos = $Source.IndexOf(';', $start)
        if ($pos -ge 0) { return $Source.Remove($pos, 1) }
        return $Source
    }
    if ($kind -eq 1) {
        $low = [int]($Source.Length * 0.6)
        $high = [int]($Source.Length * 0.95)
        if ($high -le $low) { return $Source }
        return $Source.Substring(0, $rng.Next($low, $high + 1))
    }
    if ($kind -eq 2) {
        $extra = @('give', 'value', 'select', '=>', '_', 'repeat', 'defer', '(', ')', '{', '}', '[', ']', 'stop', 'skip', 'until')
        $token = $extra[$rng.Next(0, $extra.Count)]
        return $Source.Insert($rng.Next(0, $Source.Length + 1), (' ' + $token + ' '))
    }
    $chars = '(){}[];,=+-*/%<>&|^!~.'
    $idx = $rng.Next(0, $Source.Length)
    $c = [string]$chars[$rng.Next(0, $chars.Length)]
    return $Source.Remove($idx, 1).Insert($idx, $c)
}

function New-StructuredSource {
    $ctx = @{
        Vars = New-Object System.Collections.Generic.List[object]
        Routines = New-Object System.Collections.Generic.List[object]
        Records = New-Object System.Collections.Generic.List[object]
        Counter = 0
        Protected = New-Object System.Collections.Generic.List[string]
    }
    $parts = @()
    if ($rng.Next(0, 100) -lt 15) { $parts += 'use std.core;' }
    $recordCount = $rng.Next(0, 3)
    for ($i = 0; $i -lt $recordCount; $i++) {
        $recordName = New-Name -Ctx $ctx -Prefix 'Rec'
        $fieldCount = $rng.Next(0, 4)
        $fields = @()
        for ($j = 0; $j -lt $fieldCount; $j++) { $fields += ('f' + $j) }
        $fieldDecls = @()
        foreach ($field in $fields) { $fieldDecls += ('{0}: {1};' -f $field, (Pick-Item $script:typeNames)) }
        $ctx.Records.Add(@{ Name = $recordName; Fields = $fields })
        $visibility = if ($rng.Next(0, 100) -lt 10) { 'private ' } else { '' }
        $parts += ('{0}record {1} {{ {2} }}' -f $visibility, $recordName, ($fieldDecls -join ' '))
    }
    if ($rng.Next(0, 100) -lt 5) {
        # Variants are not in the stage0 subset; this is a deliberate hole and
        # must be reported as the documented parse error, never a crash.
        $parts += 'variant V1 { A, B(I32) }'
    }
    $routineCount = $rng.Next(0, 3)
    for ($i = 0; $i -lt $routineCount; $i++) { $parts += (New-RoutineDecl -Ctx $ctx) }
    $body = New-BlockContent -Ctx $ctx -Depth 2 -MaxStatements 7
    $body = ($body + ' ' + (New-GiveStatement -Ctx $ctx)).Trim()
    $unitName = if ($rng.Next(0, 100) -lt 80) { 'main' } else { 'app' }
    $returnType = if ($rng.Next(0, 100) -lt 70) { ' -> I32' } else { '' }
    $parts += ('unit {0}(){1} {{ {2} }}' -f $unitName, $returnType, $body)
    $source = $parts -join "`n"
    if ($rng.Next(0, 100) -lt 12) { $source = Get-CorruptedSource -Source $source }
    return $source
}

function New-RandomSource {
    if ($Mode -eq 'structured') { return (New-StructuredSource) }
    if ($Mode -eq 'mixed' -and $rng.Next(0, 2) -eq 0) { return (New-StructuredSource) }
    return (New-SoupSource)
}

function Invoke-SeedOnce {
    param([string]$Source, [int]$Timeout)
    $inFile = Join-Path $tempDir 'input.sabre'
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($inFile, $Source, $utf8)

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $seedExe
    # argv[1] is passed quoted, as a shell does for a path containing spaces;
    # the seed strips the quotes (quoted_path_copy 0x3BB3).
    $psi.Arguments = '"' + $inFile + '"'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    $null = $proc.Start()
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $finished = $proc.WaitForExit($Timeout)
    if (-not $finished) {
        try { $proc.Kill() } catch { }
        try { $proc.WaitForExit(2000) | Out-Null } catch { }
        return [pscustomobject]@{ TimedOut = $true; ExitCode = $null; Output = '' }
    }
    # WaitForExit() without a timeout also drains the redirected streams.
    $proc.WaitForExit()
    $stdout = $outTask.Result
    $stderr = $errTask.Result
    return [pscustomobject]@{ TimedOut = $false; ExitCode = $proc.ExitCode; Output = ($stdout + $stderr) }
}

function Get-ExitText {
    param($Result)
    if ($Result.TimedOut) { return 'timeout' }
    return ('{0} (0x{1:X8})' -f $Result.ExitCode, $Result.ExitCode)
}

$documentedMessages = @{
    1 = 'SABRE: parse error'
    2 = 'SABRE: io error'
    3 = 'SABRE: index out of bounds'
    4 = 'SABRE: division by zero'
    5 = 'SABRE: integer overflow'
    6 = 'SABRE: heap exhausted'
}

function Get-Class {
    param($Result)
    if ($Result.TimedOut) { return 'timeout' }
    $code = $Result.ExitCode
    if ($code -eq 0) { return 'accepted' }
    if ($code -eq 46) { return 'accepted' }
    if ($documentedMessages.ContainsKey($code)) {
        if ($Result.Output -match [regex]::Escape($documentedMessages[$code])) {
            if ($code -eq 1) { return 'rejected' }
            return 'runtime'
        }
        return 'crash'
    }
    return 'crash'
}

function Test-IsCrashClass {
    param([string]$Class)
    return ($Class -eq 'crash' -or $Class -eq 'timeout')
}

function Minimize-CrashSource {
    param([string]$Source, [string]$OriginalClass)
    $current = $Source
    $improved = $true
    $round = 0
    while ($improved -and $round -lt 6) {
        $improved = $false
        $round++
        # Try removing whole lines.
        $lines = $current -split "`n"
        if ($lines.Count -gt 1) {
            for ($i = 0; $i -lt $lines.Count; $i++) {
                $candidate = (($lines | Where-Object { $_ -ne $lines[$i] }) -join "`n")
                if ($candidate.Length -eq 0) { continue }
                $r = Invoke-SeedOnce -Source $candidate -Timeout $TimeoutMs
                if ((Get-Class $r) -eq $OriginalClass -and $candidate.Length -lt $current.Length) {
                    $current = $candidate
                    $lines = $current -split "`n"
                    $improved = $true
                    break
                }
            }
        }
        if ($improved) { continue }
        # Try removing chunks of characters (halving).
        $chunk = [Math]::Max(1, [int]($current.Length / 2))
        while ($chunk -ge 1) {
            $pos = 0
            while ($pos -lt $current.Length) {
                $len = [Math]::Min($chunk, $current.Length - $pos)
                $candidate = $current.Substring(0, $pos) + $current.Substring($pos + $len)
                if ($candidate.Length -gt 0) {
                    $r = Invoke-SeedOnce -Source $candidate -Timeout $TimeoutMs
                    if ((Get-Class $r) -eq $OriginalClass) {
                        $current = $candidate
                        $improved = $true
                        break
                    }
                }
                $pos += $len
            }
            if ($improved) { break }
            $chunk = [int]($chunk / 2)
        }
    }
    return $current
}

# ---- replay mode ----
#
# Runs every saved *.sabre input in a directory through the same
# Invoke-SeedOnce/Get-Class classification as a fuzz run, prints one line per
# file (class and exit code, plus the output for crash-class outcomes) and a
# summary. It never saves or deletes inputs. Exit 1 if any input is still
# crash-class (crash or timeout), 0 otherwise.

if ($Replay -ne '') {
    if (-not (Test-Path -LiteralPath $Replay -PathType Container)) {
        Write-Host "FAIL  replay directory not found: $Replay"
        exit 2
    }
    $replayDir = (Resolve-Path -LiteralPath $Replay).Path
    $replayFiles = @(Get-ChildItem -LiteralPath $replayDir -File -Filter '*.sabre' | Sort-Object Name)
    $counts = @{ accepted = 0; rejected = 0; runtime = 0; crash = 0; timeout = 0 }
    $failing = New-Object System.Collections.Generic.List[object]

    Write-Host ("fuzz stage0 replay: dir={0} files={1} timeout_ms={2}" -f $replayDir, $replayFiles.Count, $TimeoutMs)
    try {
        foreach ($file in $replayFiles) {
            $source = [System.IO.File]::ReadAllText($file.FullName)
            $result = Invoke-SeedOnce -Source $source -Timeout $TimeoutMs
            $class = Get-Class $result
            $counts[$class]++
            $exitText = Get-ExitText $result
            Write-Host ("{0,-9} {1}  {2}" -f $class, $file.Name, $exitText)
            if (Test-IsCrashClass $class) {
                $failing.Add([pscustomobject]@{ Name = $file.Name; Class = $class; Exit = $exitText })
                if ($null -eq $result.Output -or $result.Output -eq '') {
                    Write-Host "          output: (none)"
                } else {
                    foreach ($line in ($result.Output -split "`r?`n")) {
                        if ($line -ne '') { Write-Host ("          | {0}" -f $line) }
                    }
                }
            }
        }
    }
    finally {
        if (-not $KeepTemp) {
            try { Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
        }
    }

    Write-Host ""
    Write-Host ("files:      {0}" -f $replayFiles.Count)
    Write-Host ("accepted:   {0}" -f $counts['accepted'])
    Write-Host ("rejected:   {0}" -f $counts['rejected'])
    Write-Host ("runtime:    {0}" -f $counts['runtime'])
    Write-Host ("timeout:    {0}" -f $counts['timeout'])
    Write-Host ("crashes:    {0}" -f $counts['crash'])

    if ($failing.Count -gt 0) {
        Write-Host "still failing:"
        foreach ($f in $failing) {
            Write-Host ("  {0} class={1} exit={2}" -f $f.Name, $f.Class, $f.Exit)
        }
        exit 1
    }
    exit 0
}

$counts = @{ accepted = 0; rejected = 0; runtime = 0; crash = 0; timeout = 0 }
$crashes = New-Object System.Collections.Generic.List[object]
$byExit = @{}

Write-Host ("fuzz stage0: seed={0} iterations={1} timeout_ms={2} mode={3}" -f $Seed, $Iterations, $TimeoutMs, $Mode)

try {
    for ($i = 0; $i -lt $Iterations; $i++) {
        $source = New-RandomSource
        $result = Invoke-SeedOnce -Source $source -Timeout $TimeoutMs
        $class = Get-Class $result
        $counts[$class]++
        $exitText = Get-ExitText $result
        if (-not $byExit.ContainsKey($exitText)) { $byExit[$exitText] = 0 }
        $byExit[$exitText]++

        if (Test-IsCrashClass $class) {
            $saved = $source
            $suffix = ''
            if ($Minimize) {
                $minimized = Minimize-CrashSource -Source $source -OriginalClass $class
                if ($minimized.Length -lt $source.Length) {
                    $saved = $minimized
                    $suffix = '.min'
                }
            }
            $baseName = "crash_{0}_{1}_{2}{3}.sabre" -f $Mode, $Seed, $i, $suffix
            New-Item -ItemType Directory -Force -Path $crashDir | Out-Null
            $savedPath = Join-Path $crashDir $baseName
            $utf8 = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($savedPath, $saved, $utf8)
            $entry = [pscustomobject]@{ Iteration = $i; Class = $class; Exit = $exitText; Path = $savedPath; InputBytes = $source.Length; SavedBytes = $saved.Length }
            $crashes.Add($entry)
            Write-Host ("CRASH  iter={0} class={1} exit={2} saved={3} bytes={4}" -f $i, $class, $exitText, $savedPath, $saved.Length)
            Write-Host ("       repro: bootstrap\stage0\seed.exe tests\fuzz\crashes\{0}" -f $baseName)
        }
    }
}
finally {
    if (-not $KeepTemp) {
        try { Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    }
}

Write-Host ""
Write-Host ("iterations: {0}" -f $Iterations)
Write-Host ("accepted:   {0}" -f $counts['accepted'])
Write-Host ("rejected:   {0}" -f $counts['rejected'])
Write-Host ("runtime:    {0}" -f $counts['runtime'])
Write-Host ("timeout:    {0}" -f $counts['timeout'])
Write-Host ("crashes:    {0}" -f $counts['crash'])

if ($crashes.Count -gt 0) {
    Write-Host "crash list:"
    foreach ($c in $crashes) {
        Write-Host ("  iter={0} class={1} exit={2} file={3}" -f $c.Iteration, $c.Class, $c.Exit, $c.Path)
    }
    exit 1
}
exit 0
