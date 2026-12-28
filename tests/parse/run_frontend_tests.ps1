# Run the SABRE lexer and parser on source input through the compiler command.
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $root 'bootstrap/stage0/seed.exe'
$utf8 = [Text.UTF8Encoding]::new($false)

function Check($condition, [string]$description) {
    if (-not $condition) { throw $description }
}

function Lex([string]$source) {
    [IO.File]::WriteAllText($inputFile, $source, $utf8)
    $lines = @(& $seed $frontend --tokens $inputFile)
    Check ($LASTEXITCODE -eq 0) "lexing failed: $($lines -join ' ')"
    $lines
}

function Reject([byte[]]$source, [string]$expected, [string]$option = '--tokens') {
    [IO.File]::WriteAllBytes($inputFile, $source)
    $result = (& $seed $frontend $option $inputFile | Out-String).Trim()
    Check ($LASTEXITCODE -eq 1 -and $result -ceq $expected) "expected '$expected', got '$result'"
}

function Check-SyntaxFile([string]$file) {
    $result = & $seed $frontend --check-syntax $file
    Check ($LASTEXITCODE -eq 0 -and -not $result) "valid syntax rejected for $file ($result)"
}

$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
$scratch = Join-Path $tempRoot ('sabre-frontend-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$frontend = Join-Path $scratch 'sabrec.sabre'
$inputFile = Join-Path $scratch 'source.sabre'
try {
    & (Join-Path $root 'bootstrap/stage0/bundle_frontend.ps1') -Output $frontend

    $sample = [char]0xFEFF + "unit _ x`r`n/*a/*b*/c*/give 0x2a;`r// done`r"
    $expected = @('100 3 7', '149 8 9', '1 10 11', '104 24 28', '2 29 33', '144 33 34', '0 43 43')
    $actual = @(Lex $sample)
    Check (($actual -join '|') -ceq ($expected -join '|')) "unexpected UTF-8 spans: $($actual -join ' | ')"
    Write-Output 'PASS physical byte spans with BOM, CRLF, CR and nested comments'

    $keywordList = 'unit routine value change give select repeat until use expose record variant contract extend unsafe defer true false conforms alias private foreign check meta within parallel stop skip borrow mutate take self as attempt in unitX'
    $kinds = @((Lex $keywordList) | ForEach-Object { [int](($_ -split ' ')[0]) })
    Check (($kinds -join ',') -ceq (((100..134) + 1 + 0) -join ',')) 'keyword token ids'
    Write-Output 'PASS reserved words and longer identifiers'

    $scalar = [char]::ConvertFromUtf32(0x1F600)
    $literals = ('42 0b1_0 0o7 1.25e-9 1e+4 "a" b"\xFF" ' + "'$scalar'" + ' ''\u{10FFFF}''')
    $kinds = @((Lex $literals) | ForEach-Object { [int](($_ -split ' ')[0]) })
    Check (($kinds -join ',') -ceq '2,2,2,7,7,3,9,8,8,0') 'literal token ids'
    $operators = '( ) { } [ ] , : ; . => -> = _ + - * / % & | ^ ~ ! == != < <= > >= || && << >> += -= *= /= %= &= |= ^= <<= >>='
    $kinds = @((Lex $operators) | ForEach-Object { [int](($_ -split ' ')[0]) })
    $expected = ((136..149) + @(216,217,224,225,226,192,176,184,241,240,200,201,202,203,204,205,160,168,208,209) + (150..159) + 0)
    Check (($kinds -join ',') -ceq ($expected -join ',')) 'operator token ids or longest match'
    Write-Output 'PASS literal kinds and longest-match operators'

    Reject ([byte[]]@(47, 47, 0xF4, 0x90, 0x80, 0x80)) 'E0001: invalid UTF-8 at byte 2'
    Reject ($utf8.GetBytes($scalar)) 'E0002: unexpected source character at byte 0'
    Reject ($utf8.GetBytes(' /* a /* b */')) 'E0003: unterminated block comment at byte 1'
    foreach ($bad in @('1__2', '0x', '0b102', '3e+', '7_foo', '8_')) {
        Reject ($utf8.GetBytes($bad)) 'E0004: malformed numeric literal at byte 0'
    }
    foreach ($bad in @('''ab''', '''''', '"\u{D800}"', '"\xFF"', 'b"\xF"', '"unclosed')) {
        Reject ($utf8.GetBytes($bad)) 'E0005: malformed quoted literal at byte 0'
    }
    Check (@(Lex ('a ' * 511)).Count -eq 512) 'EOF and capacity boundary'
    Reject ($utf8.GetBytes('a ' * 512)) 'E5009: token capacity exceeded at byte 1024'
    Check (@(Lex (' ' * 8192)).Count -eq 1) '8192-byte source boundary'
    Reject ($utf8.GetBytes(' ' * 8193)) 'E5009: source exceeds 8192 bytes'
    Write-Output 'PASS invalid encodings, literals, comments and capacity diagnostics'

    [IO.File]::WriteAllText($inputFile, 'unit main() -> I32 { /* through lexer */ give 2 + (3 * 4); }', $utf8)
    Check-SyntaxFile $inputFile
    Check-SyntaxFile (Join-Path $root 'examples/stage0/native_control.sabre')
    $control = @'
unit sample.stage;
use sample.math as math;
private routine f(borrow x: I32) -> I32 { give x as I32; }
unit main() -> I32 {
    change y: I32;
    y = [1, 2][0];
    repeat item in [1, 2] { y += item; }
    repeat y < 12 { y <<= 1; }
    defer { (); }
    unsafe { (); }
    give f(y);
}
'@
    [IO.File]::WriteAllText($inputFile, $control, $utf8)
    Check-SyntaxFile $inputFile
    $declarations = @'
record Container<T conforms Display + Order> {
    data: [core.Maybe<wrap.Cell<T>>; 4];
}
variant Choice<T> { None, Some(item: borrow T), }
alias Handler<T> = routine([T], mutate T) -> T;
routine identity<T>(x: T) -> T { give x; }
check "types" { give (); }
'@
    [IO.File]::WriteAllText($inputFile, $declarations, $utf8)
    Check-SyntaxFile $inputFile
    $interfaces = @'
contract Measure<T> {
    alias Item;
    routine measure(borrow self) -> I32;
    routine base() -> I32 { give 2; }
}
extend Container<I32> conforms Measure<I32> {
    alias Item = I32;
    routine measure(borrow self) -> I32 { give 42; }
}
foreign "native" { routine touch(p: U64) -> I32; }
'@
    [IO.File]::WriteAllText($inputFile, $interfaces, $utf8)
    Check-SyntaxFile $inputFile
    $constructors = @'
record User { name: Text; age: U32; }
extend User {
    routine describe(borrow self) -> Text { give "User: " + self.name; }
}
unit main() -> I32 {
    value user = User { name: "Ada", age: 36 };
    value box = Box<I32> { item: 42 };
    console.write(user.describe());
    give read<I32>(item: box);
}
'@
    [IO.File]::WriteAllText($inputFile, $constructors, $utf8)
    Check-SyntaxFile $inputFile
    $patterns = @'
meta routine meaning() -> I32 { give 42; }
meta { (); }
unit main() -> I32 {
    within valueScope = acquire() { (); }
    parallel item in [1, 2] { (); }
    parallel { (); }
    select result {
        Result.Ok(payload: [42, _]) => { give 42; }
        Result.Err(-1) => { give 1; }
        _ => { give 0; }
    }
}
'@
    [IO.File]::WriteAllText($inputFile, $patterns, $utf8)
    Check-SyntaxFile $inputFile
    [IO.File]::WriteAllText($inputFile, 'unit main() { value nested: Box<Box<I32>>=1; }', $utf8)
    Check-SyntaxFile $inputFile
    Reject ($utf8.GetBytes('unit main() { give (1; }')) 'E1001: unexpected token at byte 21' '--check-syntax'
    Reject ($utf8.GetBytes('unit main() {} 0')) 'E1001: unexpected token at byte 15' '--check-syntax'
    foreach ($case in @(
        @{ source = 'unit main() { f() = 1; }'; marker = '=' }
        @{ source = 'unit main() { repeat {} until 1 }'; marker = '}'; last = $true }
        @{ source = 'unit main() { select 1 {} }'; marker = '}' }
        @{ source = 'routine f(x: ) {}'; marker = ')' }
        @{ source = 'record R<T> { item: [T 4]; }'; marker = '4' }
        @{ source = 'unit main() { give [1,]; }'; marker = ']' }
        @{ source = 'variant Empty<T> {}'; marker = '}' }
        @{ source = 'foreign "c" { routine f() {} }'; marker = '{'; last = $true }
    )) {
        $offset = if ($case.last) { $case.source.LastIndexOf($case.marker) } else { $case.source.IndexOf($case.marker) }
        Reject ($utf8.GetBytes($case.source)) "E1001: unexpected token at byte $offset" '--check-syntax'
    }
    Write-Output 'PASS file parser accepts control flow and type declarations and rejects malformed syntax'
} finally {
    $resolvedScratch = (Resolve-Path -LiteralPath $scratch).Path
    if ((Split-Path -Parent $resolvedScratch) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
