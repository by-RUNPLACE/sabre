# Bootstrap-only test harness for the stage0 seed.
# This script is operating-system glue, not part of SABRE. It is replaced by
# sabretest once the toolchain exists. It never modifies seed.exe or seed.hex:
# each case runs against a copy with the built-in source string replaced.
$ErrorActionPreference = 'Stop'

$root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$seed = Join-Path $root 'bootstrap\stage0\seed.exe'
$injector = Join-Path $root 'bootstrap\stage0\inject.ps1'

# Layout from bootstrap/stage0/seed.hex: source at RVA 0x3D00 (capacity 8192 bytes in image).
$sourceOffset = 0x2F00
$sourceCapacity = 8192

# Scratch files for the file.save / file.read cases. Paths are embedded in the
# SABRE source as text literals; stage0 text has no escape sequences, so the
# Windows backslashes are passed through verbatim.
$ioDir = Join-Path $env:TEMP ("sabre-stage0-io-" + $PID)
if (Test-Path $ioDir) { Remove-Item $ioDir -Recurse -Force }
New-Item -ItemType Directory -Path $ioDir | Out-Null
$ioRound = Join-Path $ioDir 'round.txt'
$ioEmpty = Join-Path $ioDir 'empty.txt'
$ioMissing = Join-Path $ioDir 'missing.txt'
$ioBad = Join-Path $ioDir 'no-such-dir\out.txt'
$ioCopyA = Join-Path $ioDir 'copy-a.txt'
$ioCopyB = Join-Path $ioDir 'copy-b.txt'
$ioNestA = Join-Path $ioDir 'nest-a.txt'
$ioNestB = Join-Path $ioDir 'nest-b.txt'
$ioZero = Join-Path $ioDir 'zero.txt'
$ioBig = Join-Path $ioDir 'big.txt'
$ioHeapPrefix = Join-Path $ioDir 'heap-prefix.txt'
$ioDesc = Join-Path $ioDir 'desc.txt'
$heapBytes = 1048576
[IO.File]::WriteAllText($ioBig, ('x' * ($heapBytes - 12)))
[IO.File]::WriteAllText($ioHeapPrefix, ('x' * ($heapBytes - 8192)))
[IO.File]::WriteAllText($ioDesc, 'D')
# SABRE Text literals use backslash escapes, so Windows paths embedded in
# source programs must double every separator.
$ioRoundT = $ioRound.Replace('\', '\\')
$ioEmptyT = $ioEmpty.Replace('\', '\\')
$ioMissingT = $ioMissing.Replace('\', '\\')
$ioBadT = $ioBad.Replace('\', '\\')
$ioCopyAT = $ioCopyA.Replace('\', '\\')
$ioCopyBT = $ioCopyB.Replace('\', '\\')
$ioNestAT = $ioNestA.Replace('\', '\\')
$ioNestBT = $ioNestB.Replace('\', '\\')
$ioZeroT = $ioZero.Replace('\', '\\')
$ioBigT = $ioBig.Replace('\', '\\')
$ioBigUnescaped = $ioBig.Replace('\', '/')
$ioDescT = $ioDesc.Replace('\', '\\')

# Leave 8192 bytes for compact boundary fixtures in the built-in source.
$fillHeap = 'file.read("' + $ioHeapPrefix.Replace('\', '/') + '"); '
$heap1024 = (('1, ' * 1023) + '1')
$heap1023 = (('1, ' * 1022) + '1')
$heap512 = (('1, ' * 511) + '1')
$fiveRecords = 'record A { } record B { } record C { } record D { } record E { } unit main() -> I32 { give 1; }'
$seventeenFields = 'record R { a: I32; b: I32; c: I32; d: I32; e: I32; f: I32; g: I32; h: I32; i: I32; j: I32; k: I32; l: I32; m: I32; n: I32; o: I32; p: I32; q: I32; } unit main() -> I32 { give 1; }'
# 33 payload fields overflow the 32-entry variant field table.
$variant33Fields = 'variant V { A(' + (($(0..32) | ForEach-Object { "f${_}: I32" }) -join ', ') + ') } unit main() { }'
# Contract member table holds 16 entries; the 17th must be diagnosed.
$contract17Members = 'contract C { ' + (($(0..16) | ForEach-Object { "routine r$_();" }) -join ' ') + ' } unit main() -> I32 { give 7; }'
# Extend cases: a contract with one required routine.
$extendFull = 'record R { x: I32; } contract C { routine f() -> I32; } extend R conforms C { routine f() -> I32 { give 5; } } unit main() -> I32 { give 7; }'
$extendCall = 'record R { x: I32; } contract C { routine f() -> I32; } extend R conforms C { routine f() -> I32 { give 5; } } unit main() -> I32 { give f(); }'
$extendParams = 'record R { } contract C { routine f(a: I32, b: I32) -> I32; } extend R conforms C { routine f(a: I32, b: I32) -> I32 { give a + b; } } unit main() -> I32 { give f(4, 5); }'
$extendMissing = 'record R { x: I32; } contract C { routine f() -> I32; } extend R conforms C { } unit main() -> I32 { give 7; }'
$extendDefault = 'record R { } contract C { routine f() -> I32; routine g() -> I32 { give 1; } } extend R conforms C { routine f() -> I32 { give 2; } } unit main() -> I32 { give 7; }'
$extendTwo = 'record R { } contract A { routine f(); } contract B { routine g(); } extend R conforms A + B { routine f() { } routine g() { } } unit main() -> I32 { give 7; }'
# The two prebound Boolean values leave room for 510 user bindings.
$maxBindings = 'unit main() -> I32 { ' + ((0..508 | ForEach-Object { "value a$_=$($_ % 10);" }) -join ' ') + ' change n = a508; n = n - 6; give n + true; }'
$overBindings = 'unit main() -> I32 { ' + ((0..510 | ForEach-Object { "value a$_=$($_ % 10);" }) -join ' ') + ' give 3; }'
# Recursion keeps three bindings in each frame (n, a and b).
$recursiveDeep = 'routine r(n: I32) -> I32 { value a: I32 = n; value b: I32 = a + 1; repeat n > 0 { give r(n - 1); } give a + b; } unit main() -> I32 { give r(100); }'
$recursiveOver = 'routine r(n: I32) -> I32 { value a: I32 = n; value b: I32 = a + 1; repeat n > 0 { give r(n - 1); } give a + b; } unit main() -> I32 { give r(170); }'
# Text descriptor table: 56 entries fit, a 57th must be diagnosed instead of
# overwriting later runtime tables.
$escaped56 = ('"\u{41}", ' * 55) + '"\u{41}"'
$escaped57 = ('"\u{41}", ' * 56) + '"\u{41}"'
# Many Text literals: 40 is over the old 32-entry cap and inside the new one.
$escaped40 = ('"\u{41}", ' * 39) + '"\u{41}"'
$escaped41 = ('"\u{41}", ' * 40) + '"\u{41}"'

# Source capacity: the buffer holds 8192 bytes. A program well over the old
# 4096-byte limit - a long block comment plus hundreds of statements - must be
# loaded, comment-stripped and parsed in full.
$longSource = '/* ' + ('c' * 4200) + ' */ unit main() -> I32 { change x = 0; ' + ('x = x + 1; ' * 300) + 'give x; }'

# More routines than the old 16-entry table held. Each routine takes a parameter,
# so this also exercises the parameter tables at high indices.
$manyRoutines = ''
for ($i = 0; $i -lt 24; $i++) {
    $manyRoutines += "routine r$i(x: I32) -> I32 { give x + $i; }`n"
}
$manyRoutines += 'unit main() -> I32 { give r0(1) + r12(2) + r23(3); }'

# The last slot exercises lookup, visibility, generic metadata and parameters.
$routineBoundary = 'unit m; use m as a;'
for ($i = 0; $i -lt 511; $i++) {
    $routineBoundary += "routine r$i(){}"
}
$routineBoundary += 'expose routine last<T>(x: T) -> T { give x; }unit main() -> I32 { give a.last(42); }'

# One routine past the capacity must be diagnosed, not crash.
$routineOverflow = ''
for ($i = 0; $i -lt 513; $i++) {
    $routineOverflow += "routine r$i(){}"
}
$routineOverflow += 'unit main() { }'

# Defer table: 95 entries fill it, a 96th must be diagnosed.
$deferFull = 'unit main() { ' + ('defer { } ' * 95) + '}'
$deferOverflow = 'unit main() { ' + ('defer { } ' * 96) + '}'

$depth512 = 'unit main() { value x = ' + ('(' * 512) + '0' + (')' * 512) + '; }'
$depth513 = 'unit main() { value x = ' + ('(' * 513) + '0' + (')' * 513) + '; }'
$depth3000 = 'unit main() { value x = ' + ('(' * 3000) + '0' + (')' * 3000) + '; }'

if (-not (Test-Path $seed)) {
    & powershell -NoProfile -ExecutionPolicy Bypass -File $injector
    if (-not (Test-Path $seed)) { throw 'seed.exe was not generated' }
}

$cases = @(
    @{ name = 'empty main'; source = 'unit main() { }'; exit = 0 },
    @{ name = 'give literal'; source = 'unit main() -> I32 { give 42; }'; exit = 42 },
    @{ name = 'binding'; source = 'unit main() -> I32 { value a: I32 = 40; give a; }'; exit = 40 },
    @{ name = 'mutable binding'; source = 'unit main() -> I32 { change b: I32 = 2; b = b * 3; give b; }'; exit = 6 },
    @{ name = 'mixed bindings'; source = 'unit main() -> I32 { value a: I32 = 40; change b: I32 = 2; b = b * 3; give a + b; }'; exit = 46 },
    @{ name = 'precedence'; source = 'unit main() -> I32 { give 2 * 3 + 4 * 5; }'; exit = 26 },
    @{ name = 'parentheses'; source = 'unit main() -> I32 { value a = (10 + 2) * 3; give a / 4; }'; exit = 9 },
    @{ name = 'unit literal'; source = 'unit main() -> I32 { value u = (); give 9; }'; exit = 9 },
    @{ name = 'unit literal from give'; source = 'unit main() -> I32 { give (); }'; exit = 0 },
    @{ name = 'left associative'; source = 'unit main() -> I32 { give 10 - 2 - 3; }'; exit = 5 },
    @{ name = 'less than'; source = 'unit main() -> I32 { give 3 < 5; }'; exit = 1 },
    @{ name = 'less than false'; source = 'unit main() -> I32 { give 5 < 3; }'; exit = 0 },
    @{ name = 'equal'; source = 'unit main() -> I32 { give 2 == 2; }'; exit = 1 },
    @{ name = 'not equal'; source = 'unit main() -> I32 { give 2 != 2; }'; exit = 0 },
    @{ name = 'greater or equal'; source = 'unit main() -> I32 { give 5 >= 5; }'; exit = 1 },
    @{ name = 'less or equal false'; source = 'unit main() -> I32 { give 4 <= 3; }'; exit = 0 },
    @{ name = 'repeat loop'; source = 'unit main() -> I32 { change i = 0; repeat i < 5 { i = i + 1; } give i; }'; exit = 5 },
    @{ name = 'repeat skips block'; source = 'unit main() -> I32 { repeat 0 > 1 { give 9; } give 7; }'; exit = 7 },
    @{ name = 'loop body binding does not leak'; source = 'unit main() -> I32 { repeat 1 > 0 { value inner = 5; stop; } give inner; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'loop body binding released each iteration'; source = 'unit main() -> I32 { change i = 0; repeat i < 40 { value step = 1; i = i + step; } give i; }'; exit = 40 },
    @{ name = 'shadowed binding restored after block'; source = 'unit main() -> I32 { value x = 9; repeat 1 > 0 { value x = 5; stop; } give x; }'; exit = 9 },
    @{ name = 'routine call statement in loop'; source = 'routine f(x: I32) -> I32 { give x + 1; } unit main() -> I32 { change i = 0; repeat i < 3 { f(i); i = i + 1; } give i; }'; exit = 3 },
    @{ name = 'routine call assignment in loop'; source = 'routine f(x: I32) -> I32 { give x + 1; } unit main() -> I32 { change i = 0; change acc = 0; repeat i < 3 { acc = f(i); i = i + 1; } give acc; }'; exit = 3 },
    @{ name = 'routine call in loop expression'; source = 'routine f(x: I32) -> I32 { give x + 1; } unit main() -> I32 { change i = 0; change acc = 0; repeat i < 3 { acc = 1 + f(i); i = i + 1; } give acc; }'; exit = 4 },
    @{ name = 'routine call in repeat condition'; source = 'routine f(x: I32) -> I32 { give x; } unit main() -> I32 { change i = 0; repeat f(i) < 3 { i = i + 1; } give i; }'; exit = 3 },
    @{ name = 'routine call in array repeat body'; source = 'routine f(x: I32) -> I32 { give x * 2; } unit main() -> I32 { change acc = 0; repeat item in [1, 2, 3] { acc = f(item); } give acc; }'; exit = 6 },
    @{ name = 'nested routine calls in loop'; source = 'routine f(x: I32) -> I32 { give x + 1; } routine g(x: I32) -> I32 { give x * 2; } unit main() -> I32 { change i = 0; change acc = 0; repeat i < 2 { acc = f(g(i)); i = i + 1; } give acc; }'; exit = 3 },
    @{ name = 'recursive call in loop body'; source = 'routine sum(n: I32) -> I32 { select n { 0 => { give 0; } } give n + sum(n - 1); } unit main() -> I32 { change i = 0; change acc = 0; repeat i < 3 { acc = sum(i); i = i + 1; } give acc; }'; exit = 3 },
    @{ name = 'select in loop with routine call'; source = 'routine f(x: I32) -> I32 { give x + 10; } unit main() -> I32 { change i = 0; change acc = 0; repeat i < 2 { select i { 0 => { acc = f(0); } _ => { acc = f(1); } } i = i + 1; } give acc; }'; exit = 11 },
    @{ name = 'select matching arm'; source = 'unit main() -> I32 { select 2 { 2 => { give 20; } _ => { give 0; } } give 9; }'; exit = 20 },
    @{ name = 'select no match'; source = 'unit main() -> I32 { select 3 { 1 => { give 9; } } give 7; }'; exit = 7 },
    @{ name = 'select on binding'; source = 'unit main() -> I32 { value x = 4; select x { 4 => { give 40; } } }'; exit = 40 },
    @{ name = 'select Text literal pattern'; source = 'unit main() -> I32 { select "abc" { "abc" => { give 7; } _ => { give 0; } } }'; exit = 7 },
    @{ name = 'select Text pattern miss'; source = 'unit main() -> I32 { select "abc" { "abd" => { give 7; } _ => { give 0; } } }'; exit = 0 },
    @{ name = 'select Char literal pattern'; source = "unit main() -> I32 { select 'A' { 'A' => { give 9; } _ => { give 0; } } }"; exit = 9 },
    @{ name = 'select true literal pattern'; source = 'unit main() -> I32 { select 1 { true => { give 4; } } give 0; }'; exit = 4 },
    @{ name = 'select integer literal pattern still runs'; source = 'unit main() -> I32 { select 2 { 1 => { give 1; } 2 => { give 20; } } give 0; }'; exit = 20 },
    @{ name = 'reject empty select'; source = 'unit main() -> I32 { select 1 { } give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject empty select with whitespace'; source = "unit main() -> I32 { select 1 {`n`n} give 7; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'select binding pattern'; source = 'unit main() -> I32 { select 5 { x => { give x; } } }'; exit = 5 },
    @{ name = 'select binding shadows then restores'; source = 'unit main() -> I32 { value x = 9; select 5 { x => { console.write(x); } } give x; }'; exit = 9; output = '5' },
    @{ name = 'select binding underscore name'; source = 'unit main() -> I32 { select 6 { _x => { give _x; } } }'; exit = 6 },
    @{ name = 'select binding arm skipped after match'; source = 'unit main() -> I32 { select 1 { 1 => { give 11; } y => { give 99; } } }'; exit = 11 },
    @{ name = 'select binding does not leak'; source = 'unit main() -> I32 { select 5 { x => { } } give x; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'select binding is immutable'; source = 'unit main() -> I32 { select 1 { x => { x = 2; } } give 0; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'select binding restored after stop'; source = 'unit main() -> I32 { value x = 9; repeat 1 > 0 { select 5 { x => { stop; } } } give x; }'; exit = 9 },
    @{ name = 'select binding restored after skip'; source = 'unit main() -> I32 { change i = 0; value x = 9; repeat i < 2 { i = i + 1; select 5 { x => { skip; } } } give x; }'; exit = 9 },
    @{ name = 'select nested binding shadows only its arm'; source = 'unit main() -> I32 { select 1 { a => { select 2 { a => { console.write(a); } } give a; } } }'; exit = 1; output = '2' },
    @{ name = 'select binding visible to defer'; source = 'unit main() -> I32 { select 3 { v => { defer { console.write(v); } } } give 0; }'; exit = 0; output = '3' },
    @{ name = 'select Text binding'; source = 'unit main() { select "hello" { t => { console.write(t); } } }'; exit = 0; output = 'hello' },
    @{ name = 'select array literal pattern'; source = 'unit main() -> I32 { select [1, 2] { [1, 2] => { give 7; } _ => { give 0; } } }'; exit = 7 },
    @{ name = 'select array pattern miss'; source = 'unit main() -> I32 { select [1, 2] { [1, 3] => { give 7; } _ => { give 0; } } }'; exit = 0 },
    @{ name = 'select array pattern length mismatch'; source = 'unit main() -> I32 { select [1, 2] { [1] => { give 7; } _ => { give 0; } } }'; exit = 0 },
    @{ name = 'select nested array pattern'; source = 'unit main() -> I32 { select [[1, 2], [3]] { [[1, 2], [3]] => { give 8; } _ => { give 0; } } }'; exit = 8 },
    @{ name = 'select array pattern Text elements'; source = 'unit main() -> I32 { select ["a", "bc"] { ["a", "bc"] => { give 9; } _ => { give 0; } } }'; exit = 9 },
    @{ name = 'select empty array pattern'; source = 'unit main() -> I32 { select [] { [] => { give 6; } _ => { give 0; } } }'; exit = 6 },
    @{ name = 'select unit literal pattern'; source = 'unit main() -> I32 { select () { () => { give 5; } } give 0; }'; exit = 5 },
    @{ name = 'select binding holds an array'; source = 'unit main() -> I32 { select [1, 2] { x => { give x[1]; } } }'; exit = 2 },
    @{ name = 'select binding with len'; source = 'unit main() -> I32 { select "abcd" { t => { give len(t); } } }'; exit = 4 },
    @{ name = 'select nested arm bindings'; source = 'unit main() -> I32 { select 1 { a => { select 2 { b => { give a * 10 + b; } } } } }'; exit = 12 },
    @{ name = 'select binding arm in a routine'; source = 'routine f(v: I32) -> I32 { select v { x => { give x + 1; } } } unit main() -> I32 { give f(41); }'; exit = 42 },
    @{ name = 'routine call'; source = 'routine f() -> I32 { give 5; } unit main() -> I32 { give f(); }'; exit = 5 },
    @{ name = 'routine result in expression'; source = 'routine double() -> I32 { give 42; } unit main() -> I32 { give double() + 1; }'; exit = 43 },
    @{ name = 'routine local scope'; source = 'routine f() -> I32 { value x = 7; give x; } unit main() -> I32 { give f() * 2; }'; exit = 14 },
    @{ name = 'routine generic params are skipped'; source = 'routine id<T>(x: T) -> T { give x; } unit main() -> I32 { give id(5); }'; exit = 5 },
    @{ name = 'routine call explicit generic args are skipped'; source = 'routine id<T>(x: T) -> T { give x; } unit main() -> I32 { give id<I64>(5); }'; exit = 5 },
    @{ name = 'record literal explicit generic args are skipped'; source = 'record Box<T> { value: T; } unit main() -> I32 { change b = Box<I64> { value: 9 }; give b.value; }'; exit = 9 },
    @{ name = 'variant construction explicit generic args are skipped'; source = 'variant Maybe<T> { Just(value: T), Nothing } unit main() -> I32 { change m = Maybe<I64>.Just(8); select m { Maybe.Just(value: x) => { give x; } _ => { give 0; } } }'; exit = 8 },
    @{ name = 'less-than comparison after a name still parses'; source = 'unit main() -> I32 { change i = 1; repeat i < 3 { i = i + 1; } give i; }'; exit = 3 },
    @{ name = 'reject empty call generic args'; source = 'routine id<T>(x: T) -> T { give x; } unit main() -> I32 { give id<>(5); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unclosed record literal generic args'; source = 'record Box<T> { value: T; } unit main() -> I32 { change b = Box<I64 { value: 1 }; give b.value; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject fifth routine generic parameter'; source = 'routine f<A, B, C, D, E>() { } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unclosed routine generic list'; source = 'routine f<T(x: T) -> T { give x; } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'routine falls off end'; source = 'routine zero() -> I32 { value x = 0; } unit main() -> I32 { give zero() + 5; }'; exit = 5 },
    @{ name = 'console write literal'; source = 'unit main() -> I32 { console.write("hello"); give 0; }'; exit = 0; output = 'hello' },
    @{ name = 'console write binding'; source = 'unit main() -> I32 { value t = "abc"; console.write(t); give 0; }'; exit = 0; output = 'abc' },
    @{ name = 'text equality'; source = 'unit main() -> I32 { value t = "abc"; give t == t; }'; exit = 1 },
    @{ name = 'console write in expression'; source = 'unit main() -> I32 { give console.write("x"); }'; exit = 0; output = 'x' },
    @{ name = 'routine parameter'; source = 'routine f(a: I32) -> I32 { give a + 1; } unit main() -> I32 { give f(4); }'; exit = 5 },
    @{ name = 'routine two parameters'; source = 'routine add(a: I32, b: I32) -> I32 { give a + b; } unit main() -> I32 { give add(40, 2); }'; exit = 42 },
    @{ name = 'routine parameter reused'; source = 'routine sq(x: I32) -> I32 { give x * x; } unit main() -> I32 { give sq(7); }'; exit = 49 },
    @{ name = 'nested call in argument'; source = 'routine f(a: I32) -> I32 { give a * 2; } unit main() -> I32 { give f(f(3)); }'; exit = 12 },
    @{ name = 'recursion'; source = 'routine sum(n: I32) -> I32 { select n { 0 => { give 0; } } give n + sum(n - 1); } unit main() -> I32 { give sum(3); }'; exit = 6 },
    @{ name = 'recursive factorial'; source = 'routine fact(n: I32) -> I32 { select n { 1 => { give 1; } } give n * fact(n - 1); } unit main() -> I32 { give fact(5); }'; exit = 120 },
    @{ name = 'double recursion'; source = 'routine fib(n: I32) -> I32 { select n { 0 => { give 0; } 1 => { give 1; } } give fib(n - 1) + fib(n - 2); } unit main() -> I32 { give fib(10); }'; exit = 55 },
    @{ name = 'parameters are scoped'; source = 'routine f(a: I32) -> I32 { give a; } unit main() -> I32 { give f(1) + f(2); }'; exit = 3 },
    @{ name = 'routine with text output'; source = 'routine f(a: I32) -> I32 { console.write("hi"); give a; } unit main() -> I32 { give f(3); }'; exit = 3; output = 'hi' },
    @{ name = 'reject wrong argument count'; source = 'routine f(a: I32) -> I32 { give a; } unit main() -> I32 { give f(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'give without expression'; source = 'unit main() -> I32 { give; }'; exit = 0 },
    @{ name = 'routine give without expression'; source = 'routine f() -> I32 { give; } unit main() -> I32 { give f() + 5; }'; exit = 5 },
    @{ name = 'array literal and index'; source = 'unit main() -> I32 { give [5][0]; }'; exit = 5 },
    @{ name = 'array sum of elements'; source = 'unit main() -> I32 { value a = [10, 20, 30]; give a[0] + a[1] + a[2]; }'; exit = 60 },
    @{ name = 'index a literal'; source = 'unit main() -> I32 { give [10, 20][1] / 4; }'; exit = 5 },
    @{ name = 'nested arrays'; source = 'unit main() -> I32 { value a = [[1, 2], [3, 4]]; give a[1][0]; }'; exit = 3 },
    @{ name = 'deeply nested array'; source = 'unit main() -> I32 { value a = [[1, [2, 3]], 4]; give a[0][1][0] + a[1]; }'; exit = 6 },
    @{ name = 'empty array'; source = 'unit main() -> I32 { value a = []; give 0; }'; exit = 0 },
    @{ name = 'array in repeat'; source = 'unit main() -> I32 { change total = 0; change i = 0; value a = [4, 5, 6]; repeat i < 3 { total = total + a[i]; i = i + 1; } give total; }'; exit = 15 },
    @{ name = 'array as argument'; source = 'routine first(a: I32) -> I32 { give a; } unit main() -> I32 { give first([7, 8][0]); }'; exit = 7 },
    @{ name = 'array element in arithmetic'; source = 'unit main() -> I32 { give [2, 3][1] * 4; }'; exit = 12 },
    @{ name = 'array element assignment'; source = 'unit main() -> I32 { change a = [1, 2, 3]; a[1] = 40; give a[0] + a[1] + a[2]; }'; exit = 44 },
    @{ name = 'array element assignment by index'; source = 'unit main() -> I32 { change a = [0, 0, 0]; change i = 2; a[i] = 7; give a[2]; }'; exit = 7 },
    @{ name = 'array element reads itself'; source = 'unit main() -> I32 { change a = [5]; a[0] = a[0] * 3 + 1; give a[0]; }'; exit = 16 },
    @{ name = 'nested element assignment'; source = 'unit main() -> I32 { change a = [[1, 2], [3, 4]]; a[1][0] = 9; give a[0][0] + a[1][0]; }'; exit = 10 },
    @{ name = 'chained element assignment'; source = 'unit main() -> I32 { change a = [[[0]]]; a[0][0][0] = 6; give a[0][0][0]; }'; exit = 6 },
    # Bounds: index must be 0 <= index < length (the word before the elements).
    # A violation prints a stable diagnostic and exits with code 3.
    @{ name = 'bounds check index equals length'; source = 'unit main() -> I32 { value a = [10, 20, 30]; give a[3]; }'; exit = 3; output = 'SABRE: index out of bounds' },
    @{ name = 'bounds check negative index'; source = 'unit main() -> I32 { value a = [10, 20, 30]; give a[0 - 1]; }'; exit = 3; output = 'SABRE: index out of bounds' },
    @{ name = 'bounds check huge index'; source = 'unit main() -> I32 { value a = [10, 20, 30]; give a[9223372036854775807]; }'; exit = 3; output = 'SABRE: index out of bounds' },
    @{ name = 'bounds check empty array'; source = 'unit main() -> I32 { give [][0]; }'; exit = 3; output = 'SABRE: index out of bounds' },
    @{ name = 'bounds check valid last element'; source = 'unit main() -> I32 { value a = [10, 20, 30]; give a[2]; }'; exit = 30 },
    @{ name = 'bounds check nested read'; source = 'unit main() -> I32 { value a = [[1, 2], [3, 4]]; give a[0][2]; }'; exit = 3; output = 'SABRE: index out of bounds' },
    @{ name = 'bounds check element assignment'; source = 'unit main() -> I32 { change a = [1, 2]; a[2] = 5; give 0; }'; exit = 3; output = 'SABRE: index out of bounds' },
    @{ name = 'bounds check negative assignment index'; source = 'unit main() -> I32 { change a = [1, 2]; a[0 - 1] = 5; give 0; }'; exit = 3; output = 'SABRE: index out of bounds' },
    @{ name = 'bounds check chained assignment descent'; source = 'unit main() -> I32 { change a = [[1, 2]]; a[0][2] = 5; give 0; }'; exit = 3; output = 'SABRE: index out of bounds' },
    # Text indexing: a Text value is a descriptor {data, byte length}; the index
    # is a byte offset, bounds checked against the byte length, and the result
    # is the UTF-8 byte as an integer. Text is immutable, so an element store is
    # rejected by the array bounds check.
    @{ name = 'text index first byte'; source = 'unit main() -> I32 { give "abc"[0]; }'; exit = 97 },
    @{ name = 'text index last byte'; source = 'unit main() -> I32 { give "abc"[2]; }'; exit = 99 },
    @{ name = 'text index expression'; source = 'unit main() -> I32 { give "abc"[1 + 1]; }'; exit = 99 },
    @{ name = 'text index from binding'; source = 'unit main() -> I32 { value t = "xyz"; give t[1]; }'; exit = 121 },
    @{ name = 'text index UTF-8 bytes'; source = 'unit main() -> I32 { give "\u{00E9}"[0] * 1000 + "\u{00E9}"[1]; }'; exit = 195169 },
    @{ name = 'text index NUL byte'; source = 'unit main() -> I32 { give "\0"[0]; }'; exit = 0 },
    @{ name = 'text index in arithmetic'; source = 'unit main() -> I32 { give "abc"[0] + "abc"[1]; }'; exit = 195 },
    @{ name = 'text index after array index'; source = 'unit main() -> I32 { give ["ab", "cd"][1][0]; }'; exit = 99 },
    @{ name = 'text index of a record field'; source = 'record R { s: Text; } unit main() -> I32 { value r = R { s: "ab" }; give r.s[1]; }'; exit = 98 },
    @{ name = 'text index of a routine parameter'; source = 'routine f(t: Text) -> I32 { give t[0]; } unit main() -> I32 { give f("Q"); }'; exit = 81 },
    @{ name = 'text index of a routine result'; source = 'routine f() -> Text { give "hi"; } unit main() -> I32 { give f()[1]; }'; exit = 105 },
    @{ name = 'text parameter and result with len'; source = 'routine f(t: Text) -> Text { give t; } unit main() -> I32 { value s = f("hi"); give len(s); }'; exit = 2 },
    @{ name = 'text index of file.read'; source = "unit main() -> I32 { file.save(`"$ioCopyBT`", `"hello`"); value t = file.read(`"$ioCopyBT`"); give t[1]; }"; exit = 101 },
    @{ name = 'text index equals length'; source = 'unit main() -> I32 { give "abc"[3]; }'; exit = 3; output = 'SABRE: index out of bounds' },
    @{ name = 'text index negative'; source = 'unit main() -> I32 { give "abc"[0 - 1]; }'; exit = 3; output = 'SABRE: index out of bounds' },
    @{ name = 'text index huge'; source = 'unit main() -> I32 { give "abc"[9223372036854775807]; }'; exit = 3; output = 'SABRE: index out of bounds' },
    @{ name = 'text index empty text'; source = 'unit main() -> I32 { give ""[0]; }'; exit = 3; output = 'SABRE: index out of bounds' },
    @{ name = 'text element store is rejected'; source = 'unit main() { change s = "ab"; s[0] = 65; }'; exit = 3; output = 'SABRE: index out of bounds' },
    @{ name = 'heap limit array literal'; source = "unit main() -> I32 { $fillHeap value a = [$heap1024]; give 0; }"; exit = 6; output = 'SABRE: heap exhausted' },
    @{ name = 'heap exactly full is allowed'; source = "unit main() -> I32 { $fillHeap value a = [$heap1023]; give len(a); }"; exit = 1023 },
    @{ name = 'heap limit after exact fill'; source = "unit main() -> I32 { $fillHeap value a = [$heap1023]; value b = [1]; give 0; }"; exit = 6; output = 'SABRE: heap exhausted' },
    @{ name = 'many arrays over the old heap limit'; source = 'unit main() -> I32 { change i = 0; repeat i < 200 { value a = [1, 2, 3]; i = i + 1; } give 0; }'; exit = 0 },
    @{ name = '512-element literal fits the larger heap'; source = "unit main() -> I32 { value a = [$heap512]; give len(a); }"; exit = 512 },
    @{ name = 'heap limit in repeat'; source = 'unit main() -> I32 { change i = 0; repeat i < 32769 { value a = [1, 2, 3]; i = i + 1; } give 0; }'; exit = 6; output = 'SABRE: heap exhausted' },
    @{ name = 'array patterns compare by content beyond the old heap boundary'; source = "unit main() -> I32 { $fillHeap value a = [[1], 2]; select a { [[1], 2] => { give 42; } _ => { give 0; } } }"; exit = 42 },
    @{ name = 'heap limit after file.read'; source = "unit main() -> I32 { value t = file.read(`"$ioBigT`"); value b = [1]; give 0; }"; exit = 6; output = 'SABRE: heap exhausted' },
    @{ name = 'reject immutable element assignment'; source = 'unit main() -> I32 { value a = [1]; a[0] = 2; give a[0]; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'stop exits repeat'; source = 'unit main() -> I32 { repeat 1 { stop; } give 7; }'; exit = 7 },
    @{ name = 'stop after one iteration'; source = 'unit main() -> I32 { change i = 0; repeat 1 { i = i + 1; stop; } give i; }'; exit = 1 },
    @{ name = 'skip rest of iteration'; source = 'unit main() -> I32 { change i = 0; change total = 0; repeat i < 5 { i = i + 1; skip; total = total + 100; } give total; }'; exit = 0 },
    @{ name = 'stop in nested repeat'; source = 'unit main() -> I32 { change i = 0; change total = 0; repeat i < 5 { i = i + 1; repeat i == 3 { total = total + 10; stop; } total = total + 1; } give total; }'; exit = 15 },
    # stop/skip in a select arm unwind to the loop at once: statements after
    # the select in the same body do not run.
    @{ name = 'stop in select arm unwinds'; source = 'unit main() -> I32 { change x = 0; repeat 1 { select 1 { 1 => { stop; } } x = 99; } give x; }'; exit = 0 },
    @{ name = 'skip in select arm unwinds'; source = 'unit main() -> I32 { change i = 0; change total = 0; repeat i < 3 { i = i + 1; select i { 2 => { skip; } } total = total + 10; } give total; }'; exit = 20 },
    @{ name = 'stop in nested select unwinds'; source = 'unit main() -> I32 { change x = 0; repeat 1 { select 1 { 1 => { select 1 { 1 => { stop; } } } } x = 9; } give x; }'; exit = 0 },
    @{ name = 'stop in select inside array repeat'; source = 'unit main() -> I32 { change total = 0; repeat a in [1, 2, 3] { select a { 2 => { skip; } } total = total + a; } give total; }'; exit = 4 },
    @{ name = 'inner repeat consumes stop before outer'; source = 'unit main() -> I32 { change i = 0; change n = 0; repeat i < 3 { i = i + 1; select i { 1 => { repeat 1 { stop; } n = n + 1; } } n = n + 10; } give n; }'; exit = 31 },
    # A stop/skip inside a routine takes effect at the call: the rest of the
    # calling statement is abandoned, not finished first.
    @{ name = 'stop in routine exits loop'; source = 'routine f() { stop; } unit main() -> I32 { change i = 0; repeat i < 3 { i = i + 1; f(); } give i; }'; exit = 1 },
    @{ name = 'stop in routine abandons call expression'; source = 'routine f() -> I32 { stop; give 1; } unit main() -> I32 { change x = 0; repeat 1 { x = f() + 10; } give x; }'; exit = 0 },
    @{ name = 'stop in routine abandons element store'; source = 'routine f() -> I32 { stop; give 1; } unit main() -> I32 { change a = [0, 0]; repeat 1 { a[f()] = 9; } give a[0]; }'; exit = 0 },
    @{ name = 'skip in routine starts next iteration'; source = 'routine f() { skip; } unit main() -> I32 { change n = 0; change t = 0; repeat n < 3 { n = n + 1; f(); t = t + 10; } give t; }'; exit = 0 },
    @{ name = 'stop in nested routine call'; source = 'routine g() { stop; } routine f() { g(); console.write("x"); } unit main() -> I32 { repeat 1 { f(); } give 7; }'; exit = 7 },
    @{ name = 'stop in routine inside select arm'; source = 'routine f() { stop; } unit main() -> I32 { change x = 0; repeat 1 { select 1 { 1 => { f(); } } x = 99; } give x; }'; exit = 0 },
    @{ name = 'stop in routine exits inner loop only'; source = 'routine f() { stop; } unit main() -> I32 { change n = 0; repeat n < 1 { repeat 1 { f(); } n = n + 1; } give n; }'; exit = 1 },
    @{ name = 'stop in routine inside array repeat'; source = 'routine f() { stop; } unit main() -> I32 { change n = 0; repeat x in [1, 2, 3] { f(); n = n + 1; } give n; }'; exit = 0 },
    @{ name = 'give after stop keeps loop value'; source = 'routine f() -> I32 { stop; give 1; } unit main() -> I32 { change x = 5; repeat 1 { x = f(); } give x; }'; exit = 5 },
    @{ name = 'stop in routine at unit level unwinds'; source = 'routine f() { stop; } unit main() -> I32 { f(); console.write("x"); give 7; }'; exit = 0; output = '' },
    # defer: the block runs at scope exit, LIFO, on block end, loop body end,
    # routine return (including give) and give at unit level.
    @{ name = 'defer runs at block end LIFO'; source = 'unit main() -> I32 { defer { console.write("1"); } defer { console.write("2"); } console.write("a"); }'; exit = 0; output = 'a21' },
    @{ name = 'defer runs on give'; source = 'unit main() -> I32 { defer { console.write("d"); } give 5; }'; exit = 5; output = 'd' },
    @{ name = 'defer in nested scopes'; source = 'unit main() -> I32 { defer { console.write("outer"); } select 1 { 1 => { defer { console.write("arm"); } console.write("x"); } } console.write("y"); }'; exit = 0; output = 'xarmyouter' },
    @{ name = 'defer runs per loop iteration'; source = 'unit main() -> I32 { change i = 0; repeat i < 2 { defer { console.write("d"); } i = i + 1; } }'; exit = 0; output = 'dd' },
    @{ name = 'defer at routine give'; source = 'routine f() -> I32 { defer { console.write("f"); } give 3; } unit main() -> I32 { defer { console.write("m"); } give f(); }'; exit = 3; output = 'fm' },
    @{ name = 'defer sees bindings'; source = 'unit main() -> I32 { value x = 7; defer { console.write(x); } give 0; }'; exit = 0; output = '7' },
    @{ name = 'defer nested in a deferred block'; source = 'unit main() -> I32 { defer { console.write("A"); defer { console.write("B"); } console.write("C"); } give 0; }'; exit = 0; output = 'ACB' },
    @{ name = 'defer recursion is LIFO'; source = 'routine r(n: I32) { defer { console.write(n); } select n { 0 => { give; } } r(n - 1); } unit main() { r(2); }'; exit = 0; output = '012' },
    @{ name = 'defer runs on stop'; source = 'unit main() -> I32 { change i = 0; repeat 1 { defer { console.write("d"); } i = i + 1; stop; } give i; }'; exit = 1; output = 'd' },
    @{ name = 'defer runs on skip'; source = 'unit main() -> I32 { change i = 0; repeat i < 3 { defer { console.write(i); } i = i + 1; skip; } give 0; }'; exit = 0; output = '123' },
    @{ name = 'defer at routine fall off'; source = 'routine f() { defer { console.write("x"); } } unit main() { f(); }'; exit = 0; output = 'x' },
    @{ name = 'defer per iteration then give'; source = 'unit main() -> I32 { defer { console.write("u"); } change i = 0; repeat i < 2 { defer { console.write(i); } i = i + 1; } give 7; }'; exit = 7; output = '12u' },
    @{ name = 'defer give wins over returned value'; source = 'unit main() -> I32 { defer { give 9; } give 5; }'; exit = 9 },
    @{ name = 'defer after stop in routine'; source = 'routine f() { defer { console.write("f"); } stop; } unit main() -> I32 { change x = 0; repeat 1 { x = f() + 10; } give x; }'; exit = 0; output = 'f' },
    @{ name = 'defer in array repeat'; source = 'unit main() -> I32 { change t = 0; repeat x in [1, 2, 3] { defer { console.write(x); } t = t + x; } give t; }'; exit = 6; output = '123' },
    @{ name = 'defer is still a binding name'; source = 'unit main() -> I32 { value defer = 5; give defer; }'; exit = 5 },
    @{ name = 'defer table full is allowed'; source = $deferFull; exit = 0 },
    @{ name = 'reject defer table overflow'; source = $deferOverflow; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject defer without a block'; source = 'unit main() { defer }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unclosed defer block'; source = 'unit main() { defer { give 1; '; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject defer at top level'; source = 'defer { } unit main() { }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'repeat until'; source = 'unit main() -> I32 { change i = 0; repeat { i = i + 1; } until i == 3; give i; }'; exit = 3 },
    @{ name = 'repeat condition with until'; source = 'unit main() -> I32 { change i = 0; repeat i < 10 { i = i + 1; } until i == 2; give i; }'; exit = 2 },
    @{ name = 'stop wins over until'; source = 'unit main() -> I32 { repeat { stop; } until 1; give 9; }'; exit = 9 },
    @{ name = 'until false loops'; source = 'unit main() -> I32 { change i = 0; repeat { i = i + 1; select i { 5 => { stop; } } } until 0; give i; }'; exit = 5 },
    @{ name = 'line comment and newlines'; source = "unit main() -> I32 {`n    // comment`n    give 5;`n}"; exit = 5 },
    @{ name = 'trailing line comment'; source = 'unit main() -> I32 { give 6; } // tail'; exit = 6 },
    @{ name = 'comment keeps text slashes'; source = 'unit main() -> I32 { console.write("a//b"); give 0; }'; exit = 0; output = 'a//b' },
    @{ name = 'repeat in array'; source = 'unit main() -> I32 { change total = 0; repeat x in [4, 5, 6] { total = total + x; } give total; }'; exit = 15 },
    @{ name = 'repeat in empty array'; source = 'unit main() -> I32 { change n = 0; repeat x in [] { n = n + 1; } give n; }'; exit = 0 },
    @{ name = 'repeat in nested'; source = 'unit main() -> I32 { change total = 0; repeat a in [1, 2] { repeat b in [10, 20] { total = total + a * b; } } give total; }'; exit = 90 },
    @{ name = 'repeat in with stop'; source = 'unit main() -> I32 { repeat x in [1, 2] { stop; } give 5; }'; exit = 5 },
    @{ name = 'repeat in with skip'; source = 'unit main() -> I32 { repeat x in [1, 2] { skip; } give 5; }'; exit = 5 },
    @{ name = 'repeat in binds the item'; source = 'unit main() -> I32 { repeat x in [1, 2] { give x; } give 9; }'; exit = 1 },
    @{ name = 'true is one'; source = 'unit main() -> I32 { give true; }'; exit = 1 },
    @{ name = 'false is zero'; source = 'unit main() -> I32 { give false; }'; exit = 0 },
    @{ name = 'select on true'; source = 'unit main() -> I32 { select true { 1 => { give 7; } } give 0; }'; exit = 7 },
    # A matched arm with a non-give body must continue the select, not end it:
    # later arms are skipped, and skipping handles nested blocks.
    @{ name = 'select arm continues after assignment'; source = 'unit main() -> I32 { change x = 0; select 1 { 1 => { x = 5; } _ => { x = 9; } } give x; }'; exit = 5 },
    @{ name = 'select arm continues after repeat'; source = 'unit main() -> I32 { select 1 { 1 => { repeat 0 { } } _ => { give 9; } } give 7; }'; exit = 7 },
    @{ name = 'select arm continues after console.write'; source = 'unit main() -> I32 { select 1 { 1 => { console.write("a"); } _ => { give 9; } } give 7; }'; exit = 7; output = 'a' },
    @{ name = 'select empty arm continues'; source = 'unit main() -> I32 { select 1 { 1 => { } _ => { give 9; } } give 7; }'; exit = 7 },
    @{ name = 'select wildcard arm continues'; source = 'unit main() -> I32 { change y = 0; select 5 { 1 => { give 1; } _ => { y = 2; } 3 => { give 3; } } give y + 10; }'; exit = 12 },
    @{ name = 'select later arm is skipped, not run'; source = 'unit main() -> I32 { select 1 { 1 => { change x = 1; } _ => { select 2 { 2 => { give 99; } } } } give 5; }'; exit = 5 },
    @{ name = 'select duplicate pattern runs first'; source = 'unit main() -> I32 { select 2 { 1 => { give 1; } 2 => { give 20; } 2 => { give 99; } } give 0; }'; exit = 20 },
    @{ name = 'repeat until Bool changes'; source = 'unit main() -> I32 { change x = false; repeat x == false { x = true; } give 3; }'; exit = 3 },
    @{ name = 'block comment'; source = 'unit main() -> I32 { /* comment */ give 7; }'; exit = 7 },
    @{ name = 'nested block comment'; source = 'unit main() -> I32 { /* outer /* inner */ still outer */ give 9; }'; exit = 9 },
    @{ name = 'block comment multiline'; source = "unit main() -> I32 { /* line1`nline2 */ give 3; }"; exit = 3 },
    @{ name = 'block comment does not touch string'; source = 'unit main() -> I32 { console.write("/*ok*/"); give 0; }'; exit = 0; output = '/*ok*/' },
    # Comment pre-pass: quotes and backslashes are ordinary characters inside
    # comments, and comment markers are ordinary characters inside Text literals.
    @{ name = 'line comment with quote and backslash'; source = "unit main() -> I32 {`n    // `"MZ`" = 0x5A4D, C:\tmp\file`n    give 11;`n}"; exit = 11 },
    @{ name = 'line comment with unmatched quote'; source = "unit main() -> I32 { // `"`n give 12; }"; exit = 12 },
    @{ name = 'block comment with quote'; source = 'unit main() -> I32 { /* "quoted" and \ */ give 13; }'; exit = 13 },
    @{ name = 'text literal keeps comment markers'; source = 'unit main() -> I32 { console.write("// not a comment /* nor */"); give 0; }'; exit = 0; output = '// not a comment /* nor */' },
    @{ name = 'dos_magic comment from the bug report'; source = 'expose routine dos_magic() -> I64 { give 23117; } // "MZ" = 0x5A4D'; exit = 0 },
    @{ name = 'console.write integer'; source = 'unit main() -> I32 { console.write(42); give 0; }'; exit = 0; output = '42' },
    @{ name = 'console.write expression'; source = 'unit main() -> I32 { console.write(10 + 5); give 0; }'; exit = 0; output = '15' },
    @{ name = 'console.write negative'; source = 'unit main() -> I32 { console.write(0 - 7); give 0; }'; exit = 0; output = '-7' },
    # The digit buffer must not overlap the WriteFile byte-count slot: five or
    # more digits used to print NUL bytes for the leading digits.
    @{ name = 'console.write five digits'; source = 'unit main() -> I32 { console.write(10000); give 0; }'; exit = 0; output = '10000' },
    @{ name = 'console.write nine digits'; source = 'unit main() -> I32 { console.write(123456789); give 0; }'; exit = 0; output = '123456789' },
    @{ name = 'console.write negative many digits'; source = 'unit main() -> I32 { console.write(0 - 123456789); give 0; }'; exit = 0; output = '-123456789' },
    @{ name = 'modulo basic'; source = 'unit main() -> I32 { give 10 % 3; }'; exit = 1 },
    @{ name = 'modulo zero remainder'; source = 'unit main() -> I32 { give 9 % 3; }'; exit = 0 },
    @{ name = 'modulo in expression'; source = 'unit main() -> I32 { give 1 + 10 % 4; }'; exit = 3 },
    # Division and remainder by zero print a stable diagnostic and exit 4
    # instead of faulting in the CPU.
    @{ name = 'division by zero'; source = 'unit main() -> I32 { give 7 / 0; }'; exit = 4; output = 'SABRE: division by zero' },
    @{ name = 'modulo by zero'; source = 'unit main() -> I32 { give 7 % 0; }'; exit = 4; output = 'SABRE: division by zero' },
    @{ name = 'division by zero binding'; source = 'unit main() -> I32 { change z = 0; give 5 / z; }'; exit = 4; output = 'SABRE: division by zero' },
    @{ name = 'division truncates toward zero'; source = 'unit main() -> I32 { give 0 - 7 / 2; }'; exit = -3 },
    @{ name = 'modulo takes the dividend sign'; source = 'unit main() -> I32 { give 0 - 7 % 2; }'; exit = -1 },
    # Checked arithmetic: overflow prints a stable diagnostic and exits 5
    # (specification/types.md: + - * and negation trap by default).
    @{ name = 'add overflow'; source = 'unit main() -> I32 { give 9223372036854775807 + 1; }'; exit = 5; output = 'SABRE: integer overflow' },
    @{ name = 'subtract overflow'; source = 'unit main() -> I32 { give (0 - 9223372036854775807) - 2; }'; exit = 5; output = 'SABRE: integer overflow' },
    @{ name = 'multiply overflow'; source = 'unit main() -> I32 { give 4000000000 * 4000000000; }'; exit = 5; output = 'SABRE: integer overflow' },
    @{ name = 'divide overflow'; source = 'unit main() -> I32 { give (0 - 9223372036854775807 - 1) / -1; }'; exit = 5; output = 'SABRE: integer overflow' },
    @{ name = 'minimum integer remainder by minus one is zero'; source = 'unit main() -> I32 { give (0 - 9223372036854775807 - 1) % -1; }'; exit = 0 },
    @{ name = 'multiply by minus one overflow'; source = 'unit main() -> I32 { give (0 - 9223372036854775807 - 1) * -1; }'; exit = 5; output = 'SABRE: integer overflow' },
    @{ name = 'unary minus overflow'; source = 'unit main() -> I32 { give -(0 - 9223372036854775807 - 1); }'; exit = 5; output = 'SABRE: integer overflow' },
    @{ name = 'max plus zero does not overflow'; source = 'unit main() -> I32 { give 9223372036854775807 + 0 == 9223372036854775807; }'; exit = 1 },
    # The decimal literal reader rejects anything above I64::MAX instead of wrapping.
    @{ name = 'max literal accepted'; source = 'unit main() -> I32 { give 9223372036854775807 == 9223372036854775807; }'; exit = 1 },
    @{ name = 'max literal arithmetic'; source = 'unit main() -> I32 { give 9223372036854775807 / 9223372036854775807; }'; exit = 1 },
    @{ name = 'literal above max rejected'; source = 'unit main() -> I32 { give 9223372036854775808; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'huge literal rejected'; source = 'unit main() -> I32 { give 123456789012345678901234567890; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'wrapped literal is not zero'; source = 'unit main() -> I32 { give 18446744073709551616 == 0; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'literal above max in array rejected'; source = 'unit main() -> I32 { value a = [9223372036854775808]; give a[0]; }'; exit = 1; output = 'SABRE: parse error' },
    # Integer literal forms (specification/lexical.md): 0x hex, 0b binary,
    # 0o octal and `_` digit separators. The I64::MAX range check applies to
    # every base: the specification gives hex no unsigned-bit-pattern
    # exemption, and stage0 has no type context to fit a literal to.
    @{ name = 'hex literal'; source = 'unit main() -> I32 { give 0xFF; }'; exit = 255 },
    @{ name = 'hex literal lowercase digits'; source = 'unit main() -> I32 { give 0xdead; }'; exit = 57005 },
    @{ name = 'hex literal separator'; source = 'unit main() -> I32 { give 0xDEAD_BEEF == 3735928559; }'; exit = 1 },
    @{ name = 'binary literal'; source = 'unit main() -> I32 { give 0b1010; }'; exit = 10 },
    @{ name = 'binary literal separator'; source = 'unit main() -> I32 { give 0b1010_0011; }'; exit = 163 },
    @{ name = 'octal literal'; source = 'unit main() -> I32 { give 0o755; }'; exit = 493 },
    @{ name = 'decimal literal separator'; source = 'unit main() -> I32 { give 1_000_000; }'; exit = 1000000 },
    @{ name = 'mixed bases add'; source = 'unit main() -> I32 { give 0x10 + 0o10 + 0b10; }'; exit = 26 },
    @{ name = 'hex max literal accepted'; source = 'unit main() -> I32 { give 0x7FFFFFFFFFFFFFFF == 9223372036854775807; }'; exit = 1 },
    @{ name = 'hex literal above max rejected'; source = 'unit main() -> I32 { give 0x8000000000000000; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'hex all ones rejected'; source = 'unit main() -> I32 { give 0xFFFFFFFFFFFFFFFF; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'hex invalid digit rejected'; source = 'unit main() -> I32 { give 0xG; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'binary invalid digit rejected'; source = 'unit main() -> I32 { give 0b1_2; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'octal invalid digit rejected'; source = 'unit main() -> I32 { give 0o8; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'trailing separator rejected'; source = 'unit main() -> I32 { give 1_; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'double separator rejected'; source = 'unit main() -> I32 { give 1__0; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'separator after prefix rejected'; source = 'unit main() -> I32 { give 0x_FF; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'empty hex digits rejected'; source = 'unit main() -> I32 { give 0x; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'hex literal in select pattern'; source = 'unit main() -> I32 { select 0x10 { 0x10 => { give 7; } _ => { give 0; } } }'; exit = 7 },
    @{ name = 'multiply without overflow'; source = 'unit main() -> I32 { give 1000 * 1000; }'; exit = 1000000 },
    @{ name = 'reject immutable assignment'; source = 'unit main() -> I32 { value a = 1; a = 2; give a; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unknown name'; source = 'unit main() -> I32 { give x; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject missing expression'; source = 'unit main() -> I32 { give + ; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'routine table beyond 16 entries'; source = $manyRoutines; exit = 41 },
    @{ name = '512th routine stores parameters and visibility'; source = $routineBoundary; exit = 42 },
    @{ name = 'reject routine table overflow'; source = $routineOverflow; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unclosed routine body'; source = 'routine f() { give 1;'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unclosed routine body before unit'; source = 'routine f() { value x = 1; unit main() {}'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'file.save and file.read round trip'; source = "unit main() -> I32 { file.save(`"$ioRoundT`", `"hello`"); value t = file.read(`"$ioRoundT`"); console.write(t); give 0; }"; exit = 0; output = 'hello' },
    @{ name = 'file.save returns zero'; source = "unit main() -> I32 { give file.save(`"$ioZeroT`", `"z`"); }"; exit = 0 },
    @{ name = 'file.save empty content'; source = "unit main() -> I32 { file.save(`"$ioEmptyT`", `"`"); value t = file.read(`"$ioEmptyT`"); console.write(`"[`"); console.write(t); console.write(`"]`"); give 0; }"; exit = 0; output = '[]' },
    @{ name = 'file.save content from file.read'; source = "unit main() -> I32 { file.save(`"$ioCopyAT`", `"xyz`"); value t = file.read(`"$ioCopyAT`"); file.save(`"$ioCopyBT`", t); value u = file.read(`"$ioCopyBT`"); console.write(u); give 0; }"; exit = 0; output = 'xyz' },
    @{ name = 'file.save with nested file.read argument'; source = "unit main() -> I32 { value a = `"$ioNestAT`"; value b = `"$ioNestBT`"; file.save(a, `"nested`"); file.save(b, file.read(a)); value t = file.read(b); console.write(t); give 0; }"; exit = 0; output = 'nested' },
    @{ name = 'file.read missing file'; source = "unit main() -> I32 { file.read(`"$ioMissingT`"); give 0; }"; exit = 2; output = 'SABRE: io error' },
    @{ name = 'file.save invalid path'; source = "unit main() -> I32 { file.save(`"$ioBadT`", `"x`"); give 0; }"; exit = 2; output = 'SABRE: io error' },
    @{ name = 'file.save rejects scalar content'; source = "unit main() -> I32 { file.save(`"$ioRoundT`", 42); give 0; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'file.save packs octets without encoding'; source = "unit main() -> I32 { file.save(`"$ioRoundT`", [0, 13, 128, 255]); value t = file.read(`"$ioRoundT`"); give (len(t) == 4) + (t[0] == 0) + (t[1] == 13) + (t[2] == 128) + (t[3] == 255); }"; exit = 5 },
    @{ name = 'file.save handles an empty octet array'; source = "unit main() -> I32 { file.save(`"$ioRoundT`", [1]); file.save(`"$ioRoundT`", []); give len(file.read(`"$ioRoundT`")); }"; exit = 0 },
    @{ name = 'file.save writes only a selected octet prefix'; source = "unit main() -> I32 { file.save(`"$ioRoundT`", [42, 0, 256], 2); value out = file.read(`"$ioRoundT`"); give len(out) * 100 + out[0] + out[1]; }"; exit = 242 },
    @{ name = 'file.save accepts an evaluated Text length'; source = "unit main() -> I32 { value text = `"abcd`"; file.save(`"$ioRoundT`", text, len(text) - 2); console.write(file.read(`"$ioRoundT`")); give 0; }"; exit = 0; output = 'ab' },
    @{ name = 'file.save rejects a negative prefix length'; source = "unit main() -> I32 { file.save(`"$ioRoundT`", [1], -1); give 0; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'file.save rejects a prefix past the source'; source = "unit main() -> I32 { file.save(`"$ioRoundT`", `"a`", 2); give 0; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'file.read does not accept a third argument'; source = "unit main() -> I32 { give len(file.read(`"$ioRoundT`", 0, 0)); }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'file.save rejects an octet below zero'; source = "unit main() -> I32 { file.save(`"$ioRoundT`", [0, -1]); give 0; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'file.save rejects an octet above 255'; source = "unit main() -> I32 { file.save(`"$ioRoundT`", [256]); give 0; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'file.saveWords writes little-endian words and a partial word'; source = "unit main() -> I32 { file.save(`"$ioRoundT`", `"abc`"); value padding = file.read(`"$ioRoundT`"); file.saveWords(`"$ioRoundT`", [0x0102030405060708, -1], 9); value out = file.read(`"$ioRoundT`"); give (len(out) == 9) + (out[0] == 8) + (out[7] == 1) + (out[8] == 255); }"; exit = 4 },
    @{ name = 'file.saveWords writes a zero-byte file'; source = "unit main() -> I32 { file.saveWords(`"$ioRoundT`", [], 0); give len(file.read(`"$ioRoundT`")); }"; exit = 0 },
    @{ name = 'file.saveWords requires a count'; source = "unit main() -> I32 { file.saveWords(`"$ioRoundT`", [1]); give 0; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'file.saveWords rejects Text content'; source = "unit main() -> I32 { file.saveWords(`"$ioRoundT`", `"text`", 1); give 0; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'file.saveWords rejects a negative count'; source = "unit main() -> I32 { file.saveWords(`"$ioRoundT`", [1], -1); give 0; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'file.saveWords rejects a count beyond the packed array'; source = "unit main() -> I32 { file.saveWords(`"$ioRoundT`", [1], 9); give 0; }"; exit = 1; output = 'SABRE: parse error' },
    # Entry model: the unit body runs. A routine named main is not an entry
    # point, and `unit main;` (no block) declares nothing to execute.
    @{ name = 'unit body prints exact stdout'; source = 'unit main() { console.write("ABC"); }'; exit = 0; output = 'ABC' },
    @{ name = 'unit body with return type prints exact stdout'; source = 'unit main() -> I32 { console.write("ABC"); give 0; }'; exit = 0; output = 'ABC' },
    @{ name = 'routine main is not an entry point'; source = "unit main;`nroutine main() { console.write(`"ABC`"); }"; exit = 0; output = '' },
    # Text equality compares content, not descriptor addresses.
    @{ name = 'text equality by content'; source = 'unit main() -> I32 { give "abc" == "abc"; }'; exit = 1 },
    @{ name = 'text inequality by content'; source = 'unit main() -> I32 { give "abc" != "abc"; }'; exit = 0 },
    @{ name = 'text equality different content'; source = 'unit main() -> I32 { give "abc" == "abd"; }'; exit = 0 },
    @{ name = 'text inequality different content'; source = 'unit main() -> I32 { give "abc" != "abd"; }'; exit = 1 },
    @{ name = 'text equality different length'; source = 'unit main() -> I32 { give "ab" == "abc"; }'; exit = 0 },
    @{ name = 'text equality empty'; source = 'unit main() -> I32 { give "" == ""; }'; exit = 1 },
    @{ name = 'text equality binding and literal'; source = 'unit main() -> I32 { value t = "abc"; give t == "abc"; }'; exit = 1 },
    @{ name = 'text equality array element'; source = 'unit main() -> I32 { value a = ["abc"]; give a[0] == "abc"; }'; exit = 1 },
    @{ name = 'text equality with file.read'; source = "unit main() -> I32 { file.save(`"$ioCopyAT`", `"xyz`"); value t = file.read(`"$ioCopyAT`"); give t == `"xyz`"; }"; exit = 1 },
    @{ name = 'text inequality with file.read'; source = "unit main() -> I32 { file.save(`"$ioCopyBT`", `"xyz`"); value t = file.read(`"$ioCopyBT`"); give t != `"xyz`"; }"; exit = 0 },
    @{ name = 'text equality in repeat condition'; source = 'unit main() -> I32 { repeat "a" == "a" { give 3; } give 0; }'; exit = 3 },
    # len: Text byte length, array element count.
    @{ name = 'len of text literal'; source = 'unit main() -> I32 { give len("abc"); }'; exit = 3 },
    @{ name = 'len of empty text'; source = 'unit main() -> I32 { give len(""); }'; exit = 0 },
    @{ name = 'len of text binding'; source = 'unit main() -> I32 { value t = "hello"; give len(t); }'; exit = 5 },
    @{ name = 'len of array literal'; source = 'unit main() -> I32 { give len([4, 5, 6]); }'; exit = 3 },
    @{ name = 'len of empty array'; source = 'unit main() -> I32 { give len([]); }'; exit = 0 },
    @{ name = 'len of array binding'; source = 'unit main() -> I32 { value a = [1, 2]; give len(a); }'; exit = 2 },
    @{ name = 'len with whitespace before paren'; source = 'unit main() -> I32 { give len ("ab"); }'; exit = 2 },
    @{ name = 'len in expression'; source = 'unit main() -> I32 { give len("abc") + 1; }'; exit = 4 },
    @{ name = 'len is still a usable variable name'; source = 'unit main() -> I32 { value len = 5; give len; }'; exit = 5 },
    @{ name = 'len of file.read text'; source = "unit main() -> I32 { file.save(`"$ioCopyBT`", `"hello`"); value t = file.read(`"$ioCopyBT`"); give len(t); }"; exit = 5 },
    @{ name = 'len of integer is a parse error'; source = 'unit main() -> I32 { give len(42); }'; exit = 1; output = 'SABRE: parse error' },
    # Unary operators and logical operators.
    @{ name = 'unary minus after plus'; source = 'unit main() -> I32 { give 10 + -3; }'; exit = 7 },
    @{ name = 'unary minus after binary minus'; source = 'unit main() -> I32 { give 10 - -3; }'; exit = 13 },
    @{ name = 'unary minus binds tighter than multiply'; source = 'unit main() -> I32 { give 2 * -3 + 10; }'; exit = 4 },
    @{ name = 'double unary minus'; source = 'unit main() -> I32 { give -(-5); }'; exit = 5 },
    @{ name = 'unary minus exit code is signed'; source = 'unit main() -> I32 { give -5; }'; exit = -5 },
    @{ name = 'unary minus after index postfix'; source = 'unit main() -> I32 { give -[10, 20][1] + 30; }'; exit = 10 },
    @{ name = 'unary plus'; source = 'unit main() -> I32 { give +5; }'; exit = 5 },
    @{ name = 'logical not of zero'; source = 'unit main() -> I32 { give !0; }'; exit = 1 },
    @{ name = 'logical not of nonzero'; source = 'unit main() -> I32 { give !5; }'; exit = 0 },
    @{ name = 'double logical not'; source = 'unit main() -> I32 { give !!7; }'; exit = 1 },
    @{ name = 'bitwise not unary'; source = 'unit main() -> I32 { give ~5 + 6; }'; exit = 0 },
    @{ name = 'and normalizes to one'; source = 'unit main() -> I32 { give 2 && 3; }'; exit = 1 },
    @{ name = 'or normalizes to one'; source = 'unit main() -> I32 { give 2 || 0; }'; exit = 1 },
    @{ name = 'and binds tighter than or'; source = 'unit main() -> I32 { give 0 && 0 || 1; }'; exit = 1 },
    @{ name = 'and binds tighter than or reversed'; source = 'unit main() -> I32 { give 0 || 0 && 0; }'; exit = 0 },
    @{ name = 'comparison binds tighter than and'; source = 'unit main() -> I32 { give (1 < 2) && (3 > 2); }'; exit = 1 },
    @{ name = 'comparison binds tighter than or'; source = 'unit main() -> I32 { give 1 == 2 || 3 == 3; }'; exit = 1 },
    @{ name = 'and short-circuits division'; source = 'unit main() -> I32 { give 0 && 1 / 0; }'; exit = 0 },
    @{ name = 'or short-circuits division'; source = 'unit main() -> I32 { give 1 || 1 / 0; }'; exit = 1 },
    @{ name = 'and short-circuit skips write'; source = 'unit main() -> I32 { give 0 && console.write("x"); }'; exit = 0; output = '' },
    @{ name = 'or short-circuit skips write'; source = 'unit main() -> I32 { give 1 || console.write("y"); }'; exit = 1; output = '' },
    @{ name = 'and evaluates write'; source = 'unit main() -> I32 { give 1 && console.write("z"); }'; exit = 0; output = 'z' },
    @{ name = 'or evaluates write'; source = 'unit main() -> I32 { give 0 || console.write("w"); }'; exit = 0; output = 'w' },
    @{ name = 'short-circuit stops at closing paren'; source = 'unit main() -> I32 { give (1 || console.write("q")) + 5; }'; exit = 6; output = '' },
    @{ name = 'and in repeat condition'; source = 'unit main() -> I32 { change n = 0; repeat n < 3 && n != 2 { n = n + 1; } give n; }'; exit = 2 },
    @{ name = 'not of and'; source = 'unit main() -> I32 { give !(0 && 0); }'; exit = 1 },
    # The short-circuit scan must stop at a '{' that starts a block (select arm
    # list, repeat body) and still scan a record literal inside the operand.
    @{ name = 'select and short circuit'; source = 'unit main() -> I32 { select 0 && 1 { 1 => { give 1; } _ => { give 2; } } give 3; }'; exit = 2 },
    @{ name = 'select or short circuit'; source = 'unit main() -> I32 { select 1 || 2 { 1 => { give 1; } _ => { give 2; } } give 3; }'; exit = 1 },
    @{ name = 'select and evaluates right'; source = 'unit main() -> I32 { select 1 && 0 { 0 => { give 10; } _ => { give 20; } } give 3; }'; exit = 10 },
    @{ name = 'select or evaluates right'; source = 'unit main() -> I32 { select 0 || 0 { 0 => { give 30; } _ => { give 40; } } give 3; }'; exit = 30 },
    @{ name = 'select and short circuit on binding'; source = 'unit main() -> I32 { change a = 0; change b = 1; select a && b { 1 => { give 1; } _ => { give 2; } } give 3; }'; exit = 2 },
    @{ name = 'select or short circuit on binding'; source = 'unit main() -> I32 { change a = 1; change b = 0; select a || b { 1 => { give 1; } _ => { give 2; } } give 3; }'; exit = 1 },
    @{ name = 'repeat condition and short circuit'; source = 'unit main() -> I32 { repeat 0 && 1 { give 9; } give 7; }'; exit = 7 },
    @{ name = 'repeat condition or short circuit'; source = 'unit main() -> I32 { change i = 0; repeat 1 || i { i = i + 1; stop; } give i; }'; exit = 1 },
    @{ name = 'repeat until or short circuit'; source = 'unit main() -> I32 { repeat { } until 1 || 1; give 8; }'; exit = 8 },
    @{ name = 'record literal in skipped operand'; source = 'record P { x: I32; } unit main() -> I32 { select 0 && P { x: 1 }.x { 1 => { give 1; } _ => { give 7; } } give 9; }'; exit = 7 },
    @{ name = 'record literal in evaluated operand'; source = 'record P { x: I32; } unit main() -> I32 { select 1 && P { x: 1 }.x { 1 => { give 1; } _ => { give 7; } } give 9; }'; exit = 1 },
    # parse_assignment2 keeps a binding index in r15; a call on the RHS or in an
    # index must not clobber it.
    @{ name = 'assignment from routine call'; source = 'routine f() -> I32 { give 7; } unit main() -> I32 { change t = 0; t = f(); give t; }'; exit = 7 },
    @{ name = 'assignment from len'; source = 'unit main() -> I32 { change n = 0; n = len("abc"); give n; }'; exit = 3 },
    @{ name = 'element index from routine call'; source = 'routine f() -> I32 { give 1; } unit main() -> I32 { change a = [0, 0]; a[f()] = 9; give a[1]; }'; exit = 9 },
    @{ name = 'repeat assigns a routine result'; source = 'routine f(a: I32) -> I32 { give a + 1; } unit main() -> I32 { change i = 0; repeat i < 2 { i = f(i); } give i; }'; exit = 2 },
    # Bitwise operators at the grammar's precedence: | below ^ below & below
    # << >> below additive. & and | are excluded from && and ||.
    @{ name = 'bitwise and'; source = 'unit main() -> I32 { give 12 & 10; }'; exit = 8 },
    @{ name = 'bitwise or'; source = 'unit main() -> I32 { give 12 | 3; }'; exit = 15 },
    @{ name = 'bitwise xor'; source = 'unit main() -> I32 { give 12 ^ 10; }'; exit = 6 },
    @{ name = 'shift left'; source = 'unit main() -> I32 { give 1 << 4; }'; exit = 16 },
    @{ name = 'shift right'; source = 'unit main() -> I32 { give 256 >> 4; }'; exit = 16 },
    @{ name = 'shift right is arithmetic'; source = 'unit main() -> I32 { give (0 - 16) >> 2; }'; exit = -4 },
    @{ name = 'shift amount is masked'; source = 'unit main() -> I32 { give 1 << 64; }'; exit = 1 },
    @{ name = 'bitwise precedence'; source = 'unit main() -> I32 { give 1 | 2 ^ 3 & 4 << 1; }'; exit = 3 },
    @{ name = 'shift binds looser than additive'; source = 'unit main() -> I32 { give 1 + 2 << 3; }'; exit = 24 },
    @{ name = 'shift rhs is additive'; source = 'unit main() -> I32 { give 1 << 2 + 1; }'; exit = 8 },
    @{ name = 'bitwise binds tighter than comparison'; source = 'unit main() -> I32 { give 6 & 3 == 3; }'; exit = 0 },
    @{ name = 'bitwise and is not logical and'; source = 'unit main() -> I32 { give 6 & 3 && 1; }'; exit = 1 },
    @{ name = 'bitwise or is not logical or'; source = 'unit main() -> I32 { give 0 || 5 | 2; }'; exit = 1 },
    @{ name = 'bitwise not combined with and'; source = 'unit main() -> I32 { give ~0 & 255; }'; exit = 255 },
    @{ name = 'bitwise xor precedence over and'; source = 'unit main() -> I32 { give 7 ^ 3 & 1; }'; exit = 6 },
    @{ name = 'bitwise in repeat condition'; source = 'unit main() -> I32 { change i = 0; repeat i < 4 && (i & 1) == 0 { i = i + 1; } give i; }'; exit = 1 },
    @{ name = 'bitwise in select expression'; source = 'unit main() -> I32 { select 1 | 2 { 3 => { give 7; } } give 0; }'; exit = 7 },
    @{ name = 'bitwise in routine argument'; source = 'routine f(a: I32, b: I32) -> I32 { give a + b; } unit main() -> I32 { give f(6 & 3, 1 << 2); }'; exit = 6 },
    @{ name = 'modulo of a negative operand'; source = 'unit main() -> I32 { give 10 % -3; }'; exit = 1 },
    # Text ordering compares content, like equality.
    @{ name = 'text less than'; source = 'unit main() -> I32 { give "abc" < "abd"; }'; exit = 1 },
    @{ name = 'text less than false'; source = 'unit main() -> I32 { give "abc" < "abc"; }'; exit = 0 },
    @{ name = 'text less or equal'; source = 'unit main() -> I32 { give "abc" <= "abc"; }'; exit = 1 },
    @{ name = 'text greater than'; source = 'unit main() -> I32 { give "b" > "abc"; }'; exit = 1 },
    @{ name = 'text greater or equal false'; source = 'unit main() -> I32 { give "abc" >= "abd"; }'; exit = 0 },
    @{ name = 'text prefix is less'; source = 'unit main() -> I32 { give "ab" < "abc"; }'; exit = 1 },
    @{ name = 'text ordering is not numeric'; source = 'unit main() -> I32 { give "10" < "9"; }'; exit = 1 },
    @{ name = 'empty text is less'; source = 'unit main() -> I32 { give "" < "a"; }'; exit = 1 },
    @{ name = 'text ordering with logical and'; source = 'unit main() -> I32 { give "abc" < "abd" && "b" > "a"; }'; exit = 1 },
    @{ name = 'text ordering array elements'; source = 'unit main() -> I32 { value a = ["abc", "abd"]; give a[0] < a[1]; }'; exit = 1 },
    @{ name = 'text ordering with file.read'; source = "unit main() -> I32 { file.save(`"$ioCopyAT`", `"abc`"); value t = file.read(`"$ioCopyAT`"); give t < `"abd`"; }"; exit = 1 },
    # Text escapes decode to content bytes; escaped Text lives on the heap.
    @{ name = 'text escape newline and tab length'; source = 'unit main() -> I32 { give len("a\nb\tc"); }'; exit = 5 },
    @{ name = 'text escape carriage return length'; source = 'unit main() -> I32 { give len("a\rb"); }'; exit = 3 },
    @{ name = 'text escape quote'; source = 'unit main() -> I32 { console.write("q\"b"); give 0; }'; exit = 0; output = 'q"b' },
    @{ name = 'text escape backslash'; source = 'unit main() -> I32 { console.write("a\\b"); give 0; }'; exit = 0; output = 'a\b' },
    @{ name = 'text escape apostrophe'; source = "unit main() -> I32 { console.write(`"it\'s`"); give 0; }"; exit = 0; output = "it's" },
    @{ name = 'text escape NUL length'; source = 'unit main() -> I32 { give len("a\0b"); }'; exit = 3 },
    @{ name = 'text escape NUL is not empty'; source = 'unit main() -> I32 { give "\0" == ""; }'; exit = 0 },
    @{ name = 'text escape unicode ASCII'; source = 'unit main() -> I32 { give "\u{41}" == "A"; }'; exit = 1 },
    @{ name = 'text escape unicode two-byte length'; source = 'unit main() -> I32 { give len("\u{20AC}"); }'; exit = 3 },
    @{ name = 'text escape unicode four-byte length'; source = 'unit main() -> I32 { give len("\u{1F600}"); }'; exit = 4 },
    @{ name = 'text escape unicode NUL length'; source = 'unit main() -> I32 { give len("\u{0}"); }'; exit = 1 },
    @{ name = 'text escape unicode ordering'; source = 'unit main() -> I32 { give "\u{1F600}" > "\u{FFFF}"; }'; exit = 1 },
    @{ name = 'reject unknown text escape'; source = 'unit main() -> I32 { console.write("\q"); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject empty unicode escape'; source = 'unit main() -> I32 { console.write("\u{}"); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject surrogate unicode escape'; source = 'unit main() -> I32 { console.write("\u{D800}"); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unicode escape above max'; source = 'unit main() -> I32 { console.write("\u{110000}"); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject seven digit unicode escape'; source = 'unit main() -> I32 { console.write("\u{1234567}"); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject non-hex unicode escape'; source = 'unit main() -> I32 { console.write("\u{1G}"); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unicode escape without brace'; source = 'unit main() -> I32 { console.write("\u41"); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'heap limit in escaped text'; source = "unit main() -> I32 { $fillHeap value a = [$heap1023]; value t = `"a\n`"; give 0; }"; exit = 6; output = 'SABRE: heap exhausted' },
    # Char literals evaluate to their Unicode scalar value.
    @{ name = 'char literal A'; source = "unit main() -> I32 { give 'A'; }"; exit = 65 },
    @{ name = 'char literal equals integer'; source = "unit main() -> I32 { give 'A' == 65; }"; exit = 1 },
    @{ name = 'char literal newline'; source = "unit main() -> I32 { give '\n'; }"; exit = 10 },
    @{ name = 'char literal carriage return'; source = "unit main() -> I32 { give '\r'; }"; exit = 13 },
    @{ name = 'char literal tab'; source = "unit main() -> I32 { give '\t'; }"; exit = 9 },
    @{ name = 'char literal backslash'; source = "unit main() -> I32 { give '\\'; }"; exit = 92 },
    @{ name = 'char literal apostrophe'; source = "unit main() -> I32 { give '\''; }"; exit = 39 },
    @{ name = 'char literal quote'; source = "unit main() -> I32 { give '\`"'; }"; exit = 34 },
    @{ name = 'char literal NUL'; source = "unit main() -> I32 { give '\0'; }"; exit = 0 },
    @{ name = 'char literal unicode ASCII'; source = "unit main() -> I32 { give '\u{41}'; }"; exit = 65 },
    @{ name = 'char literal unicode four-byte'; source = "unit main() -> I32 { give '\u{1F600}' == 128512; }"; exit = 1 },
    @{ name = 'char literal arithmetic'; source = "unit main() -> I32 { give 'Z' - 'A'; }"; exit = 25 },
    @{ name = 'char literal in expression'; source = "unit main() -> I32 { give 'A' + 1; }"; exit = 66 },
    @{ name = 'reject empty char literal'; source = "unit main() -> I32 { give ''; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject two-character char literal'; source = "unit main() -> I32 { give 'ab'; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unclosed char literal'; source = "unit main() -> I32 { give 'a; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unknown char escape'; source = "unit main() -> I32 { give '\q'; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject surrogate char escape'; source = "unit main() -> I32 { give '\u{DFFF}'; }"; exit = 1; output = 'SABRE: parse error' },
    # `unsafe` parses as a block; stage0 has no pointer or foreign operations yet.
    @{ name = 'unsafe block runs'; source = 'unit main() -> I32 { unsafe { give 7; } }'; exit = 7 },
    @{ name = 'unsafe empty block continues'; source = 'unit main() -> I32 { unsafe { } give 3; }'; exit = 3 },
    @{ name = 'unsafe block runs defers'; source = 'unit main() -> I32 { change i = 0; repeat 1 { unsafe { defer { i = i + 2; } i = i + 1; } stop; } give i; }'; exit = 3 },
    @{ name = 'unsafe is still a binding name'; source = 'unit main() -> I32 { value unsafe = 5; give unsafe; }'; exit = 5 },
    @{ name = 'reject unsafe without a block'; source = 'unit main() -> I32 { unsafe give 1; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unclosed unsafe block'; source = 'unit main() -> I32 { unsafe { give 1; }'; exit = 1 },
    @{ name = 'private routine runs'; source = 'private routine f() -> I32 { give 3; } unit main() -> I32 { give f(); }'; exit = 3 },
    @{ name = 'private record runs'; source = 'private record P { x: I32; } unit main() -> I32 { value p = P { x: 4 }; give p.x; }'; exit = 4 },
    @{ name = 'private unit runs'; source = 'private unit main() -> I32 { give 5; }'; exit = 5 },
    @{ name = 'private record field assignment'; source = 'private record P { x: I32; } unit main() -> I32 { change p = P { x: 1 }; p.x = 8; give p.x; }'; exit = 8 },
    # strip_comments must not end a Text literal at an escaped quote.
    @{ name = 'comment stripper keeps escaped quote'; source = 'unit main() -> I32 { console.write("a\"//b"); give 0; }'; exit = 0; output = 'a"//b' },
    # Records: declarations, literals and field reads.
    @{ name = 'record declaration runs'; source = 'record Point { x: I32; y: I32; } unit main() -> I32 { give 5; }'; exit = 5 },
    @{ name = 'record literal and field read'; source = 'record Point { x: I32; y: I32; } unit main() -> I32 { value p = Point { x: 3, y: 4 }; give p.x + p.y; }'; exit = 7 },
    @{ name = 'record fields in any order'; source = 'record Point { x: I32; y: I32; } unit main() -> I32 { value p = Point { y: 4, x: 3 }; give p.x * 10 + p.y; }'; exit = 34 },
    @{ name = 'record text field'; source = 'record Person { name: Text; age: I32; } unit main() -> I32 { value p = Person { age: 40, name: "Ada" }; console.write(p.name); give p.age + 2; }'; exit = 42; output = 'Ada' },
    @{ name = 'record in array'; source = 'record Point { x: I32; y: I32; } unit main() -> I32 { value a = [Point { x: 1, y: 2 }, Point { x: 3, y: 4 }]; give a[1].x + a[0].y; }'; exit = 5 },
    @{ name = 'record field is record expression'; source = 'record Inner { v: I32; } record Outer { n: I32; } unit main() -> I32 { value o = Outer { n: Inner { v: 6 }.v }; give o.n + 1; }'; exit = 7 },
    @{ name = 'record generic params are skipped'; source = 'record Box<T> { value: T; } unit main() -> I32 { change b = Box { value: 9 }; give b.value; }'; exit = 9 },
    @{ name = 'record generic params with spaces and nesting'; source = 'record Pair<A, B> { a: A; b: B; } unit main() -> I32 { change p = Pair { b: 2, a: 3 }; give p.a * 10 + p.b; }'; exit = 32 },
    @{ name = 'reject empty record generic list'; source = 'record Box<> { value: I64; } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject fifth record generic parameter'; source = 'record B<A, B, C, D, E> { f: I64; } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unclosed record generic list'; source = 'record Box<T { value: T; } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'empty record'; source = 'record Empty { } unit main() -> I32 { value e = Empty { }; give 9; }'; exit = 9 },
    @{ name = 'two record types'; source = 'record Point { x: I32; y: I32; } record Pair { a: I32; b: I32; } unit main() -> I32 { value p = Point { x: 7, y: 8 }; value q = Pair { a: 2, b: 3 }; give p.x + q.b; }'; exit = 10 },
    @{ name = 'record field type is skipped'; source = 'record R { a: [I32; 2]; b: routine(I32) -> I32; } unit main() -> I32 { give 3; }'; exit = 3 },
    @{ name = 'record literal after parentheses'; source = 'record Point { x: I32; } unit main() -> I32 { give (Point { x: 6 }).x; }'; exit = 6 },
    @{ name = 'record binding reassignment'; source = 'record Point { x: I32; } unit main() -> I32 { change p = Point { x: 1 }; p = Point { x: 8 }; give p.x; }'; exit = 8 },
    @{ name = 'record field assignment'; source = 'record Point { x: I32; y: I32; } unit main() -> I32 { change p = Point { x: 1, y: 2 }; p.x = 9; give p.x * 10 + p.y; }'; exit = 92 },
    @{ name = 'record field assignment from expression'; source = 'record Point { x: I32; y: I32; } unit main() -> I32 { change p = Point { x: 1, y: 2 }; p.y = p.x + 4; give p.y; }'; exit = 5 },
    @{ name = 'chained field assignment'; source = 'record Inner { v: I32; } record Outer { a: I32; inner: Inner; } unit main() -> I32 { change o = Outer { a: 1, inner: Inner { v: 2 } }; o.inner.v = 40; give o.inner.v + 2; }'; exit = 42 },
    @{ name = 'chained field assignment three levels'; source = 'record A { x: I32; } record B { a: A; } record C { b: B; } unit main() -> I32 { change c = C { b: B { a: A { x: 1 } } }; c.b.a.x = 9; give c.b.a.x; }'; exit = 9 },
    @{ name = 'chained field assignment Text'; source = 'record T { t: Text; } record W { inner: T; } unit main() { change w = W { inner: T { t: "old" } }; w.inner.t = "new"; console.write(w.inner.t); }'; exit = 0; output = 'new' },
    @{ name = 'chained field expression statement'; source = 'record Inner { v: I32; } record Outer { inner: Inner; } unit main() -> I32 { change o = Outer { inner: Inner { v: 7 } }; o.inner.v; give 3; }'; exit = 3 },
    @{ name = 'reject chained assignment to unknown field'; source = 'record Inner { v: I32; } record Outer { inner: Inner; } unit main() -> I32 { change o = Outer { inner: Inner { v: 2 } }; o.inner.z = 1; give 0; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject chained assignment to immutable root'; source = 'record Inner { v: I32; } record Outer { inner: Inner; } unit main() -> I32 { value o = Outer { inner: Inner { v: 2 } }; o.inner.v = 1; give 0; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject field assignment to unknown field'; source = 'record Point { x: I32; } unit main() -> I32 { change p = Point { x: 1 }; p.z = 9; give p.x; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject field assignment to immutable binding'; source = 'record Point { x: I32; } unit main() -> I32 { value p = Point { x: 1 }; p.x = 9; give p.x; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject fifth record'; source = $fiveRecords; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject seventeenth record field'; source = $seventeenFields; exit = 1; output = 'SABRE: parse error' },
    @{ name = '512 bindings fit and the last slot is writable'; source = $maxBindings; exit = 3 },
    @{ name = 'reject 513th binding'; source = $overBindings; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'recursive routine over 128 bindings runs'; source = $recursiveDeep; exit = 1 },
    @{ name = 'reject recursion over 512 bindings'; source = $recursiveOver; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unknown record literal'; source = 'unit main() -> I32 { value p = Missing { x: 1 }; give 0; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject duplicate record field'; source = 'record Point { x: I32; y: I32; } unit main() -> I32 { value p = Point { x: 1, x: 2 }; give 0; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject missing record field'; source = 'record Point { x: I32; y: I32; } unit main() -> I32 { value p = Point { x: 1 }; give 0; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unknown record field in literal'; source = 'record Point { x: I32; } unit main() -> I32 { value p = Point { z: 1 }; give 0; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unknown record field access'; source = 'record Point { x: I32; } unit main() -> I32 { value p = Point { x: 1 }; give p.z; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject trailing comma in record literal'; source = 'record Point { x: I32; y: I32; } unit main() -> I32 { value p = Point { x: 1, y: 2, }; give 0; }'; exit = 1; output = 'SABRE: parse error' },
    # `as` truncates to the target width and reinterprets two's complement.
    @{ name = 'cast to U8 truncates'; source = 'unit main() -> I32 { give 300 as U8; }'; exit = 44 },
    @{ name = 'cast to I8 sign extends'; source = 'unit main() -> I32 { give 200 as I8; }'; exit = -56 },
    @{ name = 'cast negative to unsigned'; source = 'unit main() -> I32 { give (0 - 1) as U8; }'; exit = 255 },
    @{ name = 'cast to I16'; source = 'unit main() -> I32 { give 65535 as I16; }'; exit = -1 },
    @{ name = 'cast to I32'; source = 'unit main() -> I32 { give 4294967295 as I32; }'; exit = -1 },
    @{ name = 'chained casts'; source = 'unit main() -> I32 { give 1 as U8 as I64; }'; exit = 1 },
    @{ name = 'cast to I32 keeps value'; source = 'unit main() -> I32 { give 300 as I32; }'; exit = 300 },
    @{ name = 'cast binds tighter than plus'; source = 'unit main() -> I32 { give 5 + 3 as U8; }'; exit = 8 },
    @{ name = 'cast before multiplication'; source = 'unit main() -> I32 { give 2 as I64 * 3; }'; exit = 6 },
    @{ name = 'cast result in arithmetic'; source = 'unit main() -> I32 { give 260 as U8 + 1; }'; exit = 5 },
    @{ name = 'cast in index'; source = 'unit main() -> I32 { change a = [0, 0]; a[1 as U8] = 9; give a[1]; }'; exit = 9 },
    @{ name = 'cast of a comparison'; source = 'unit main() -> I32 { give (1 < 2) as U8; }'; exit = 1 },
    @{ name = 'reject cast to Text'; source = 'unit main() -> I32 { give 1 as Text; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject cast to I128'; source = 'unit main() -> I32 { give 1 as I128; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject cast without a type'; source = 'unit main() -> I32 { give 1 as; }'; exit = 1; output = 'SABRE: parse error' },
    # Variants: declarations before the unit, [tag][case] heap construction and
    # path patterns in select. The tag is 0x20000000 + variant index; the case
    # index is local to the variant.
    @{ name = 'variant declaration runs'; source = 'variant V { A, B } unit main() -> I32 { give 5; }'; exit = 5 },
    @{ name = 'variant generic params are skipped'; source = 'variant Maybe<T> { Just(value: T), Nothing } unit main() -> I32 { change m = Maybe.Just(8); select m { Maybe.Just(value: x) => { give x; } _ => { give 0; } } }'; exit = 8 },
    @{ name = 'reject empty variant generic list'; source = 'variant V<> { A, B } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unclosed variant generic list'; source = 'variant V<T { A, B } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'variant select first case'; source = 'variant State { Idle, Busy } unit main() -> I32 { value s = State.Idle; select s { State.Idle => { give 1; } State.Busy => { give 2; } } give 0; }'; exit = 1 },
    @{ name = 'variant select second case'; source = 'variant State { Idle, Busy } unit main() -> I32 { value s = State.Busy; select s { State.Idle => { give 1; } State.Busy => { give 2; } } give 0; }'; exit = 2 },
    @{ name = 'variant select third case'; source = 'variant V { A, B, C } unit main() -> I32 { select V.C { V.A => { give 1; } V.B => { give 2; } V.C => { give 3; } } give 0; }'; exit = 3 },
    @{ name = 'variant pattern miss falls to wildcard'; source = 'variant V { A, B } unit main() -> I32 { select V.B { V.A => { give 1; } _ => { give 3; } } }'; exit = 3 },
    @{ name = 'variant pattern miss is skipped'; source = 'variant V { A, B } unit main() -> I32 { select V.B { V.A => { give 3; } } give 4; }'; exit = 4 },
    @{ name = 'variant tag distinguishes types'; source = 'variant A { X } variant B { X } unit main() -> I32 { select B.X { A.X => { give 1; } B.X => { give 2; } } give 0; }'; exit = 2 },
    @{ name = 'variant case index is local'; source = 'variant A { X, Y } variant B { Y } unit main() -> I32 { select B.Y { A.Y => { give 1; } B.Y => { give 2; } } give 0; }'; exit = 2 },
    @{ name = 'variant in array'; source = 'variant V { A, B, C } unit main() -> I32 { value a = [V.A, V.C]; select a[1] { V.C => { give 7; } _ => { give 0; } } }'; exit = 7 },
    @{ name = 'variant arm continues after match'; source = 'variant V { A, B } unit main() -> I32 { change x = 0; select V.A { V.A => { x = 5; } V.B => { x = 9; } } give x; }'; exit = 5 },
    @{ name = 'variant nested select'; source = 'variant V { A, B } unit main() -> I32 { select V.A { V.A => { select V.B { V.B => { give 4; } } } } give 0; }'; exit = 4 },
    @{ name = 'variant tag and case layout'; source = 'variant V { A, B, C } unit main() -> I32 { value v = V.C; give (v[0] == 536870912) + v[1]; }'; exit = 3 },
    @{ name = 'variant len is two'; source = 'variant V { A } unit main() -> I32 { give len(V.A); }'; exit = 2 },
    @{ name = 'select on plain value skips variant arm'; source = 'variant V { A } unit main() -> I32 { select 5 { V.A => { give 1; } _ => { give 2; } } }'; exit = 2 },
    @{ name = 'variant is still a binding name'; source = 'unit main() -> I32 { value variant = 5; give variant; }'; exit = 5 },
    @{ name = 'private variant runs'; source = 'private variant V { A } unit main() -> I32 { select V.A { V.A => { give 5; } } give 0; }'; exit = 5 },
    @{ name = 'variant trailing comma'; source = 'variant V { A, B, } unit main() -> I32 { select V.B { V.B => { give 6; } } give 0; }'; exit = 6 },
    @{ name = 'reject unknown variant case in pattern'; source = 'variant V { A } unit main() -> I32 { select V.A { V.Z => { give 1; } } give 0; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unknown variant in construction'; source = 'unit main() -> I32 { value v = Missing.A; give 0; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject empty variant declaration'; source = 'variant V { } unit main() { }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject variant missing comma'; source = 'variant V { A B } unit main() { }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject fifth variant'; source = 'variant A { X } variant B { X } variant C { X } variant D { X } variant E { X } unit main() { }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject seventeenth case'; source = 'variant V { a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p,q } unit main() { }'; exit = 1; output = 'SABRE: parse error' },
    # Variant payload fields: declarations store per-case field names, the type
    # is skipped; construction fills fields positionally or by name in any
    # order; a payload pattern binds fields as arm-scoped immutable bindings.
    @{ name = 'variant payload declaration runs'; source = 'variant V { A(x: I32) } unit main() -> I32 { give 5; }'; exit = 5 },
    @{ name = 'variant payload construct and bind'; source = 'variant State { Idle, Busy(count: I32) } unit main() -> I32 { value s = State.Busy(3); select s { State.Idle => { give 0; } State.Busy(count) => { give count; } } }'; exit = 3 },
    @{ name = 'variant payload named fields any order'; source = 'variant P { Pair(x: I32, y: I32) } unit main() -> I32 { value p = P.Pair(y: 4, x: 3); give p[2] * 10 + p[3]; }'; exit = 34 },
    @{ name = 'variant payload mixed positional and named'; source = 'variant V { A(x: I32, y: I32, z: I32) } unit main() -> I32 { value v = V.A(1, z: 3, y: 2); give v[2] * 100 + v[3] * 10 + v[4]; }'; exit = 123 },
    @{ name = 'variant payload layout length'; source = 'variant V { A(x: I32, y: I32) } unit main() -> I32 { value v = V.A(7, 8); give len(v); }'; exit = 4 },
    @{ name = 'variant payload tag case layout'; source = 'variant V { U, A(x: I32) } unit main() -> I32 { value v = V.A(9); give v[0] == 536870912 && v[1] == 1 && v[2] == 9; }'; exit = 1 },
    @{ name = 'variant payload index after len'; source = 'variant V { A(x: I32) } unit main() -> I32 { value v = V.A(9); give v[2] + len(v); }'; exit = 12 },
    @{ name = 'variant payload pattern ignores payload'; source = 'variant V { A(x: I32) } unit main() -> I32 { select V.A(5) { V.A => { give 9; } } give 0; }'; exit = 9 },
    @{ name = 'variant payload pattern empty parens ignores payload'; source = 'variant V { A(x: I32) } unit main() -> I32 { select V.A(5) { V.A() => { give 9; } } give 0; }'; exit = 9 },
    @{ name = 'variant payload named literal pattern'; source = 'variant V { A(x: I32) } unit main() -> I32 { select V.A(1) { V.A(x: 2) => { give 1; } V.A(x: 1) => { give 2; } } give 0; }'; exit = 2 },
    @{ name = 'variant payload named wildcard pattern'; source = 'variant V { A(x: I32) } unit main() -> I32 { select V.A(1) { V.A(x: _) => { give 1; } } give 0; }'; exit = 1 },
    @{ name = 'variant payload named binding pattern'; source = 'variant V { A(x: I32, y: I32) } unit main() -> I32 { value v = V.A(7, 8); select v { V.A(y: 8, x: n) => { give n; } } }'; exit = 7 },
    @{ name = 'variant payload Text field'; source = 'variant V { T(t: Text) } unit main() -> I32 { select V.T("abc") { V.T(t: "abc") => { give 8; } _ => { give 0; } } }'; exit = 8 },
    @{ name = 'variant payload binding shadows and restores'; source = 'variant V { A(x: I32) } unit main() -> I32 { value x = 9; select V.A(5) { V.A(x) => { console.write(x); } } give x; }'; exit = 9; output = '5' },
    @{ name = 'variant payload binding restored after stop'; source = 'variant V { A(x: I32) } unit main() -> I32 { value x = 9; repeat 1 > 0 { select V.A(5) { V.A(x) => { stop; } } } give x; }'; exit = 9 },
    @{ name = 'variant payload binding does not leak'; source = 'variant V { A(x: I32) } unit main() -> I32 { select V.A(5) { V.A(x) => { } } give x; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'variant payload binding is immutable'; source = 'variant V { A(x: I32) } unit main() -> I32 { select V.A(5) { V.A(x) => { x = 2; } } give 0; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'variant payload binding visible to defer'; source = 'variant V { A(x: I32) } unit main() -> I32 { select V.A(5) { V.A(x) => { defer { console.write(x); } } } give 0; }'; exit = 0; output = '5' },
    @{ name = 'variant payload in array'; source = 'variant V { A(n: I32) } unit main() -> I32 { value a = [V.A(1), V.A(2)]; select a[1] { V.A(n) => { give n; } } }'; exit = 2 },
    @{ name = 'variant payload field type skipped'; source = 'variant V { A(f: [I32; 2], g: routine(I32) -> I32, m: Map<K, V>) } unit main() -> I32 { value v = V.A(1, 2, 3); give v[2] + v[3] + v[4]; }'; exit = 6 },
    @{ name = 'variant payload trailing comma after case'; source = 'variant V { A(x: I32), } unit main() -> I32 { select V.A(3) { V.A(x) => { give x; } } }'; exit = 3 },
    @{ name = 'variant unit case with empty parens'; source = 'variant V { A } unit main() -> I32 { value a = V.A(); select a { V.A() => { give 6; } } give 0; }'; exit = 6 },
    @{ name = 'variant payload nested construction'; source = 'variant A { X(p: I32, q: I32) } variant B { Y(n: I32) } unit main() -> I32 { value v = A.X(B.Y(1), 2); give v[2][2] + v[3]; }'; exit = 3 },
    @{ name = 'variant payload case index local to type'; source = 'variant A { X(n: I32) } variant B { Y(n: I32) } unit main() -> I32 { value a = A.X(1); value b = B.Y(2); select b { A.X(n) => { give 9; } B.Y(n) => { give n; } } }'; exit = 2 },
    @{ name = 'variant payload arm continues after match'; source = 'variant V { A(x: I32) } unit main() -> I32 { change r = 0; select V.A(5) { V.A(x) => { r = x; } V.A(y) => { r = 99; } } give r; }'; exit = 5 },
    @{ name = 'variant payload in routine'; source = 'variant V { A(x: I32) } routine f() -> I32 { select V.A(6) { V.A(x) => { give x; } } give 0; } unit main() -> I32 { give f(); }'; exit = 6 },
    @{ name = 'variant payload skip unwinds'; source = 'variant V { A(x: I32) } unit main() -> I32 { change i = 0; change t = 0; repeat i < 2 { i = i + 1; select V.A(i) { V.A(x) => { skip; } } t = t + 100; } give t; }'; exit = 0 },
    @{ name = 'variant payload heap limit'; source = "variant V { A(x: I32, y: I32) } unit main() -> I32 { $fillHeap value a = [$heap1023]; value v = V.A(1, 2); give 0; }"; exit = 6; output = 'SABRE: heap exhausted' },
    @{ name = 'reject variant payload duplicate field'; source = 'variant V { A(x: I32, y: I32) } unit main() { value v = V.A(x: 1, x: 2); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject variant payload missing field'; source = 'variant V { A(x: I32, y: I32) } unit main() { value v = V.A(x: 1); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject variant payload unknown field'; source = 'variant V { A(x: I32) } unit main() { value v = V.A(z: 1); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject variant payload construction without fields'; source = 'variant V { A(x: I32) } unit main() { value v = V.A; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject variant payload pattern missing field'; source = 'variant V { A(x: I32, y: I32) } unit main() { select V.A(1, 2) { V.A(x) => { } } }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject variant payload pattern duplicate field'; source = 'variant V { A(x: I32, y: I32) } unit main() { select V.A(1, 2) { V.A(x: _, x: _) => { } } }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject variant payload pattern unknown field'; source = 'variant V { A(x: I32) } unit main() { select V.A(1) { V.A(z: _) => { } } }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject variant payload too many positional'; source = 'variant V { A(x: I32) } unit main() { value v = V.A(1, 2); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject variant payload pattern trailing comma'; source = 'variant V { A(x: I32) } unit main() { select V.A(1) { V.A(x: _,) => { } } }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject variant payload positional underscore'; source = 'variant V { A(x: I32) } unit main() { select V.A(1) { V.A(_) => { } } }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject variant payload field trailing comma'; source = 'variant V { A(x: I32,) } unit main() { }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject variant payload field overflow'; source = $variant33Fields; exit = 1; output = 'SABRE: parse error' },

    # Regression, binding initializer parse error: the array element loop calls
    # back into the parser with pushed elements on the stack, so the error path
    # arrives misaligned. parse_error realigns its own stack and must exit 1
    # promptly (it used to crash in ExitProcess with 0xC0000409).
    @{ name = 'parse error in array binding initializer exits 1'; source = 'unit main() { change v = [1, x]; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'parse error in nested array binding initializer exits 1'; source = 'unit main() { change v = [[1], [2, y]]; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'parse error after several array elements exits 1'; source = 'unit main() { value v = [1, 2, 3, 4, z]; }'; exit = 1; output = 'SABRE: parse error' },

    # Regression, skip in a repeat ... until body: skip must start the next
    # iteration by re-evaluating until. The select caps the loop at 10 so a
    # regression fails with 10 instead of hanging.
    @{ name = 'skip in repeat until re-evaluates until'; source = 'unit main() -> I32 { change j = 0; repeat { j = j + 1; select j >= 10 { 1 => { stop; } } skip; } until j >= 3; give j; }'; exit = 3 },
    @{ name = 'skip in repeat condition loop re-evaluates condition'; source = 'unit main() -> I32 { change i = 0; repeat i < 5 { i = i + 1; skip; } give i; }'; exit = 5 },
    @{ name = 'skip in repeat until still runs defers'; source = 'unit main() -> I32 { change j = 0; change t = 0; repeat { j = j + 1; defer { t = t + 10; } skip; } until j >= 2; give t; }'; exit = 20 },

    # Regression, Text descriptor table: the 57th descriptor is a parse error
    # (check_text_capacity 0x3B6E), not an overwrite of later runtime tables.
    @{ name = '56 escaped Text literals fit'; source = "unit main() { value a = [$escaped56]; console.write(a[55]); }"; exit = 0; output = 'A' },
    @{ name = 'many Text literals over the old cap'; source = "unit main() { value a = [$escaped40]; console.write(a[39]); }"; exit = 0; output = 'A' },
    @{ name = '57th escaped Text literal is a parse error'; source = "unit main() { value a = [$escaped57]; }"; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'Text descriptor overflow in a loop is a parse error'; source = 'unit main() { change j = 0; repeat j < 62 { j = j + 1; console.write("\u{41}"); } }'; exit = 1; output = ('A' * 56) + 'SABRE: parse error' },
    @{ name = 'file.read Text descriptor overflow is a parse error'; source = "unit main() { value p = `"$ioDescT`"; " + ('file.read(p); ' * 56) + '}'; exit = 1; output = 'SABRE: parse error' },

    # Contract declarations (stage 1): members are routine signatures, default
    # bodies and associated types; types are skipped like record field types.
    @{ name = 'contract declaration runs'; source = 'contract C { } unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'contract with routine signature and default'; source = 'contract C { routine f() -> I32; routine g() -> I32 { give 1; } } unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'contract with associated types'; source = 'contract C { alias Item; alias Pair = [I32; 2]; } unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'contract generic params are skipped'; source = 'contract C<T> { routine f(x: T) -> T; } unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'contract member types are skipped'; source = 'contract C { routine f(a: [I32; 2], b: Map<Text, I32>) -> [U8]; } unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'private contract runs'; source = 'private contract C { } unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'contract is still a binding name'; source = 'unit main() -> I32 { value contract = 9; give contract; }'; exit = 9 },
    @{ name = 'reject duplicate contract'; source = 'contract C { } contract C { } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject fifth contract'; source = 'contract A { } contract B { } contract C { } contract D { } contract E { } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject seventeenth contract member'; source = $contract17Members; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unknown contract member'; source = 'contract C { frobnicate f(); } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unclosed contract'; source = 'contract C { routine f(); unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },

    # Alias declarations.
    @{ name = 'alias declaration runs'; source = 'alias Number = I32; unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'alias generic params are skipped'; source = 'alias Pair<T> = [T; 2]; unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'reject alias without type'; source = 'alias Number; unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },

    # Extend declarations (stage 2): conformance is recorded and required
    # contract routines must be declared in the extend block.
    @{ name = 'extend conformance runs'; source = $extendFull; exit = 7 },
    @{ name = 'extend routine is callable'; source = $extendCall; exit = 5 },
    @{ name = 'extend routine with parameters'; source = $extendParams; exit = 9 },
    @{ name = 'extend default member needs no implementation'; source = $extendDefault; exit = 7 },
    @{ name = 'extend two contracts'; source = $extendTwo; exit = 7 },
    @{ name = 'extend alias member'; source = 'record R { } contract C { alias Item; } extend R conforms C { alias Item = I32; } unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'reject missing associated type member'; source = 'record R { } contract C { alias Item; } extend R conforms C { } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'associated type default needs no implementation'; source = 'record R { } contract C { alias Item = I32; } extend R conforms C { } unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'reject duplicate routine member'; source = 'contract C { routine f(); routine f(); } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject duplicate alias member'; source = 'contract C { alias Item; alias Item = I32; } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'same member name in two contracts is allowed'; source = 'contract A { routine f(); } contract B { routine f(); } unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'extend value binding'; source = 'record R { } extend R { value k = 9; } unit main() -> I32 { give k; }'; exit = 9 },
    @{ name = 'extend variant conforms'; source = 'variant V { A } contract C { routine f(); } extend V conforms C { routine f() { } } unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'extend path keeps the last segment'; source = 'record R { } contract C { } extend mod.R conforms C { } unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'extend without conforms runs'; source = 'record R { x: I32; } extend R { routine g() -> I32 { give 3; } } unit main() -> I32 { give g(); }'; exit = 3 },
    @{ name = 'reject extend missing contract member'; source = $extendMissing; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject extend unknown contract'; source = 'record R { } extend R conforms Nope { } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject extend unknown type'; source = 'contract C { } extend Nope conforms C { } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject ninth conformance'; source = ('record R { } contract C { } ' + ('extend R conforms C { } ' * 9) + 'unit main() -> I32 { give 7; }'); exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unknown extend item'; source = 'record R { } extend R { frobnicate; } unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unclosed extend'; source = 'record R { } extend R { unit main() -> I32 { give 7; }'; exit = 1; output = 'SABRE: parse error' },

    # Method dispatch (stage 3): value.method(args) resolves through the
    # conformance table to the extend routine; the receiver is bound as self.
    @{ name = 'method dispatch runs'; source = 'record R { x: I32; } contract C { routine f() -> I32; } extend R conforms C { routine f() -> I32 { give 5; } } unit main() -> I32 { value r = R { x: 1 }; give r.f(); }'; exit = 5 },
    @{ name = 'method dispatch with arguments'; source = 'record R { x: I32; } contract C { routine add(a: I32, b: I32) -> I32; } extend R conforms C { routine add(a: I32, b: I32) -> I32 { give a + b; } } unit main() -> I32 { value r = R { x: 1 }; give r.add(4, 5); }'; exit = 9 },
    @{ name = 'method result in expression'; source = 'record R { x: I32; } contract C { routine f() -> I32; } extend R conforms C { routine f() -> I32 { give 5; } } unit main() -> I32 { value r = R { x: 1 }; give r.f() + 10; }'; exit = 15 },
    @{ name = 'method sees self'; source = 'record R { w: I32; h: I32; } contract C { routine area() -> I32; } extend R conforms C { routine area() -> I32 { give self.w * self.h; } } unit main() -> I32 { value r = R { w: 6, h: 7 }; give r.area(); }'; exit = 42 },
    @{ name = 'method dispatch is per type'; source = 'record A { } record B { } contract C { routine f() -> I32; } extend A conforms C { routine f() -> I32 { give 11; } } extend B conforms C { routine f() -> I32 { give 22; } } unit main() -> I32 { value a = A { }; value b = B { }; give a.f() + b.f(); }'; exit = 33 },
    @{ name = 'variant method dispatch'; source = 'variant V { A } contract C { routine f() -> I32; } extend V conforms C { routine f() -> I32 { give 33; } } unit main() -> I32 { value v = V.A; give v.f(); }'; exit = 33 },
    @{ name = 'contract default method dispatches'; source = 'record R { } contract C { routine f() -> I32 { give 9; } } extend R conforms C { } unit main() -> I32 { value r = R { }; give r.f(); }'; exit = 9 },
    @{ name = 'inherent extend method dispatches'; source = 'record R { } extend R { routine h() -> I32 { give 8; } } unit main() -> I32 { value r = R { }; give r.h(); }'; exit = 8 },
    @{ name = 'method in loop restores self'; source = 'record R { } contract C { routine f() -> I32; } extend R conforms C { routine f() -> I32 { give 1; } } unit main() -> I32 { value r = R { }; change i = 0; change t = 0; repeat i < 40 { t = t + r.f(); i = i + 1; } give t; }'; exit = 40 },
    @{ name = 'method nested as an argument'; source = 'record R { x: I32; } contract C { routine f() -> I32; routine k(a: I32) -> I32; } extend R conforms C { routine f() -> I32 { give 5; } routine k(a: I32) -> I32 { give a * 2; } } routine add(a: I32, b: I32) -> I32 { give a + b; } unit main() -> I32 { value r = R { x: 1 }; give add(r.f(), r.k(3)); }'; exit = 11 },
    @{ name = 'method in select expression'; source = 'record R { x: I32; } contract C { routine k(a: I32) -> I32; } extend R conforms C { routine k(a: I32) -> I32 { give a * 2; } } unit main() -> I32 { value r = R { x: 1 }; select r.k(2) { 4 => { give 44; } _ => { give 0; } } }'; exit = 44 },
    @{ name = 'reject unknown method'; source = 'record R { } contract C { routine g(); } extend R conforms C { routine g() { } } unit main() -> I32 { value r = R { }; give r.f(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject method not in contract'; source = 'record R { } contract C { routine f(); } extend R conforms C { routine f() { } } unit main() -> I32 { value r = R { }; give r.g(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject method argument count'; source = 'record R { } contract C { routine f() -> I32; } extend R conforms C { routine f() -> I32 { give 5; } } unit main() -> I32 { value r = R { }; give r.f(1); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject method on a non-record value'; source = 'unit main() -> I32 { value x = 5; give x.f(); }'; exit = 1; output = 'SABRE: parse error' },

    # Contract method dispatch (stage 3): value.method(args) resolves through the
    # extend method table for the receiver's declared type; a record field of the
    # same name still wins, and an unknown method or receiver type is rejected.
    @{ name = 'method dispatch on a record'; source = 'record R { x: I32; } extend R { routine get() -> I32 { give 5; } } unit main() -> I32 { value r = R { x: 1 }; give r.get(); }'; exit = 5 },
    @{ name = 'method dispatch with an argument'; source = 'record R { x: I32; } extend R { routine add(a: I32) -> I32 { give a + 1; } } unit main() -> I32 { value r = R { x: 1 }; give r.add(41); }'; exit = 42 },
    @{ name = 'method reads self field'; source = 'record R { x: I32; } extend R { routine get() -> I32 { give self.x; } } unit main() -> I32 { value r = R { x: 9 }; give r.get(); }'; exit = 9 },
    @{ name = 'method dispatch through a contract'; source = 'contract C { routine get() -> I32; } record R { x: I32; } extend R conforms C { routine get() -> I32 { give 7; } } unit main() -> I32 { value r = R { x: 1 }; give r.get(); }'; exit = 7 },
    @{ name = 'method dispatch picks the receiver type'; source = 'record A { } record B { } extend A { routine id() -> I32 { give 1; } } extend B { routine id() -> I32 { give 2; } } unit main() -> I32 { value b = B { }; give b.id(); }'; exit = 2 },
    @{ name = 'record field wins over a method'; source = 'record R { get: I32; } extend R { routine get() -> I32 { give 5; } } unit main() -> I32 { value r = R { get: 3 }; give r.get; }'; exit = 3 },
    @{ name = 'method dispatch on a variant'; source = 'variant V { A } extend V { routine tag() -> I32 { give 6; } } unit main() -> I32 { value v = V.A; give v.tag(); }'; exit = 6 },
    @{ name = 'method call inside an expression'; source = 'record R { } extend R { routine two() -> I32 { give 2; } } unit main() -> I32 { value r = R { }; give r.two() * 3 + 1; }'; exit = 7 },
    @{ name = 'method argument expression'; source = 'record R { } extend R { routine add(a: I32) -> I32 { give a + 2; } } unit main() -> I32 { value r = R { }; give r.add(5 * 8); }'; exit = 42 },
    @{ name = 'reject unknown method'; source = 'record R { } extend R { routine get() -> I32 { give 5; } } unit main() -> I32 { value r = R { }; give r.nope(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject method on an undeclared type'; source = 'record R { } extend R { routine get() -> I32 { give 5; } } unit main() -> I32 { value q = 3; give q.get(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject method without parens'; source = 'record R { } extend R { routine get() -> I32 { give 5; } } unit main() -> I32 { value r = R { }; give r.get; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject method missing argument'; source = 'record R { } extend R { routine add(a: I32) -> I32 { give a; } } unit main() -> I32 { value r = R { }; give r.add(); }'; exit = 1; output = 'SABRE: parse error' },

    # Source capacity regression: 0x2F00 source offset holds 8192 bytes now, so
    # a source well over the old 4096-byte limit loads and runs.
    @{ name = 'source well over 4096 bytes'; source = $longSource; exit = 300 },

    # Module support (stage A): `use` declarations are recorded. The alias is
    # the last path segment or the identifier after `as`; the module path is
    # kept as a source span. 16 imports fit, a 17th is a parse error, and the
    # declaration must be a dotted path, an optional `as` alias and `;`.
    @{ name = 'use declaration runs'; source = 'use core.array; unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'use single segment'; source = 'use core; unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'use as alias'; source = 'use core.array as arr; unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'exposed use declaration runs'; source = 'expose use core.array; unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'use after a routine declaration'; source = 'routine f() -> I32 { give 3; } use m.n; unit main() -> I32 { give f(); }'; exit = 3 },
    @{ name = 'dotted unit header runs'; source = 'unit core.array; unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'dotted unit header with use'; source = 'unit app.main; use core.array; unit main() -> I32 { give 7; }'; exit = 7 },
    @{ name = 'reject use without semicolon'; source = 'use core.array unit main() { }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject use without a path'; source = 'use ; unit main() { }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject use with an empty segment'; source = 'use a..b; unit main() { }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject as without an alias'; source = 'use a as ; unit main() { }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'use is still a binding name'; source = 'unit main() -> I32 { value use = 5; give use; }'; exit = 5 },
    @{ name = '64 use declarations fit and the last alias resolves'; source = ('unit a.last; ' + ((0..62 | ForEach-Object { "use m$_;" }) -join ' ') + ' use a.last as tail; expose routine answer() -> I32 { give 42; } unit main() -> I32 { give tail.answer(); }'); exit = 42 },
    @{ name = 'reject 65th use declaration'; source = (((0..64 | ForEach-Object { "use m$_;" }) -join ' ') + ' unit main() { }'); exit = 1; output = 'SABRE: parse error' },

    # Module support (stage B): a dotted call whose prefix is a use alias
    # resolves to the routine named by the method segment, through the normal
    # argument/parameter path. Without such a routine the method-name builtin
    # dispatch still runs (console.write keeps working even if an alias is
    # named console).
    @{ name = 'use alias resolves a routine call'; source = 'expose routine f() -> I32 { give 5; } use m; unit main() -> I32 { give m.f(); }'; exit = 5 },
    @{ name = 'use alias call with arguments'; source = 'expose routine add(a: I32, b: I32) -> I32 { give a + b; } use m; unit main() -> I32 { give m.add(40, 2); }'; exit = 42 },
    @{ name = 'use alias call in an expression'; source = 'expose routine double(x: I32) -> I32 { give x * 2; } use m; unit main() -> I32 { give m.double(21) + 1; }'; exit = 43 },
    @{ name = 'as alias resolves a routine call'; source = 'expose routine f() -> I32 { give 6; } use a.b as c; unit main() -> I32 { give c.f(); }'; exit = 6 },
    @{ name = 'last segment is the default alias'; source = 'expose routine f() -> I32 { give 7; } use a.b; unit main() -> I32 { give b.f(); }'; exit = 7 },
    @{ name = 'alias call recursion'; source = 'expose routine sum(n: I32) -> I32 { select n { 0 => { give 0; } } give n + sum(n - 1); } use m; unit main() -> I32 { give m.sum(4); }'; exit = 10 },
    @{ name = 'reject alias call argument count'; source = 'expose routine f(a: I32) -> I32 { give a; } use m; unit main() -> I32 { give m.f(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unknown routine through an alias'; source = 'use m; unit main() -> I32 { give m.nope(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'reject unknown module alias'; source = 'unit main() -> I32 { give nosuch.nope(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'console write still dispatches by method name'; source = 'unit main() { console.write("ok"); }'; exit = 0; output = 'ok' },
    @{ name = 'alias named console keeps console write'; source = 'use core.console; unit main() { console.write("ok2"); }'; exit = 0; output = 'ok2' },

    # Module support (stage C): top-level declarations are private by default;
    # an expose prefix marks the next declaration public. A private routine is
    # rejected when reached through a use alias of another module, but stays
    # callable directly and through an alias of this file's own module header.
    @{ name = 'reject private routine through an alias'; source = 'routine f() -> I32 { give 3; } use m; unit main() -> I32 { give m.f(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'exposed routine runs through an alias'; source = 'expose routine f() -> I32 { give 3; } use m; unit main() -> I32 { give m.f(); }'; exit = 3 },
    @{ name = 'private routine is callable directly'; source = 'routine f() -> I32 { give 3; } unit main() -> I32 { give f(); }'; exit = 3 },
    @{ name = 'private item visible in its own module'; source = 'unit m; use m; routine f() -> I32 { give 4; } unit main() -> I32 { give m.f(); }'; exit = 4 },
    @{ name = 'own module through an as alias'; source = 'unit a.b; use a.b as c; routine f() -> I32 { give 12; } unit main() -> I32 { give c.f(); }'; exit = 12 },
    @{ name = 'reject private routine from another module'; source = 'unit x.y; expose routine g() -> I32 { give 3; } routine f() -> I32 { give 4; } use a.b; unit main() -> I32 { give b.f(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'expose before alias does not leak'; source = 'expose alias X = I32; routine f() -> I32 { give 6; } use m; unit main() -> I32 { give m.f(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'expose before extend does not leak'; source = 'record R { } expose extend R { } routine f() -> I32 { give 12; } use m; unit main() -> I32 { give m.f(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'expose before record does not leak'; source = 'expose record R { x: I32; } routine f() -> I32 { give 9; } use m; unit main() -> I32 { give m.f(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'expose before variant does not leak'; source = 'expose variant V { A } routine f() -> I32 { give 10; } use m; unit main() -> I32 { give m.f(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'expose before contract does not leak'; source = 'expose contract C { } routine f() -> I32 { give 11; } use m; unit main() -> I32 { give m.f(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'expose unit body keeps later routines private'; source = 'expose unit main() { } routine f() -> I32 { give 13; } use m; unit main2() -> I32 { give m.f(); }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'exposed header keeps private items visible'; source = 'expose unit a.b; routine f() -> I32 { give 7; } use a.b; unit main() -> I32 { give b.f(); }'; exit = 7 },
    @{ name = 'explicit private prefix through own alias'; source = 'unit m; use m; private routine f() -> I32 { give 8; } unit main() -> I32 { give m.f(); }'; exit = 8 },
    @{ name = 'Char double quote in binding followed by newline'; source = 'unit main() -> I32 {' + "`n" + '    value x = ''"'';' + "`n" + '    give x; }'; exit = 34 },
    @{ name = 'Char double quote in assignment followed by newline'; source = 'unit main() -> I32 {' + "`n" + '    change x = 1;' + "`n" + '    x = ''"'';' + "`n" + '    give x; }'; exit = 34 },
    @{ name = 'Char double quote in write followed by newline'; source = 'unit main() -> I32 {' + "`n" + '    console.write(''"'');' + "`n" + '    give 7; }'; exit = 7; output = '34' },
    @{ name = 'Char escaped apostrophe followed by newline'; source = 'unit main() -> I32 {' + "`n" + '    value x = ''\'''';' + "`n" + '    give x; }'; exit = 39 },
    @{ name = 'Text escaped quote with line comment and newline'; source = 'unit main() -> I32 {' + "`n" + '    value t = "a\"b"; // comment' + "`n" + '    give 9; }'; exit = 9 },
    @{ name = '512 nested parentheses parse'; source = $depth512; exit = 0 },
    @{ name = '513 nested parentheses are a parse error'; source = $depth513; exit = 1; output = 'SABRE: parse error' },
    @{ name = '3000 nested parentheses are a clean parse error'; source = $depth3000; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'binding type annotation with space before colon'; source = 'unit main() -> I32 { value x : I32 = 5; give x; }'; exit = 5 },
    @{ name = 'change binding type annotation with space before colon'; source = 'unit main() -> I32 { change x : I32 = 5; x = x + 1; give x; }'; exit = 6 },
    @{ name = 'binding typed Text with space before colon'; source = 'unit main() -> I32 { value x : Text = "hi"; console.write(x); give 0; }'; exit = 0; output = 'hi' },
    @{ name = 'text dot len returns byte length'; source = 'unit main() -> I32 { value a: Text = "hello"; give a.len; }'; exit = 5 },
    @{ name = 'text dot len on empty literal'; source = 'unit main() -> I32 { value a: Text = ""; give a.len; }'; exit = 0 },
    @{ name = 'Text concatenation is left associative and preserves inputs'; source = 'unit main() -> I32 { value a = "a"; value b = "b"; value c = a + b + "c"; console.write(c); console.write(a); console.write(b); give c.len; }'; exit = 3; output = 'abcab' },
    @{ name = 'Text concatenation with two empty operands'; source = 'unit main() -> I32 { give ("" + "").len; }'; exit = 0 },
    @{ name = 'Text concatenation preserves NUL and UTF-8 bytes'; source = 'unit main() -> I32 { value t = "x\0" + "\u{e9}"; give (t[1] == 0) + (t[2] == 195) + (t[3] == 169); }'; exit = 3 },
    @{ name = 'Text plus integer is a clean parse error'; source = 'unit main() -> I32 { give "a" + 1; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'integer plus Text is a clean parse error'; source = 'unit main() -> I32 { give 1 + "a"; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'Text concatenation may exactly fill the heap'; source = "unit main() -> I32 { file.read(`"$ioBigUnescaped`"); give len(`"abcdef`" + `"uvwxyz`"); }"; exit = 12 },
    @{ name = 'Text concatenation checks heap capacity'; source = "unit main() -> I32 { file.read(`"$ioBigUnescaped`"); give len(`"abcdef`" + `"uvwxyz0`"); }"; exit = 6; output = 'SABRE: heap exhausted' },
    @{ name = 'Text concatenation checks descriptor capacity'; source = 'unit main() -> I32 { value e = ""; change t = e; change n = 0; repeat n < 56 { t = t + e; n = n + 1; } give 0; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'text minus text is a clean parse error'; source = 'unit main() -> I32 { value a: Text = "a"; value b: Text = "b"; give a - b; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'text times text is a clean parse error'; source = 'unit main() -> I32 { value a: Text = "a"; value b: Text = "b"; give a * b; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'text div text is a clean parse error'; source = 'unit main() -> I32 { value a: Text = "a"; value b: Text = "b"; give a / b; }'; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'text mod text is a clean parse error'; source = 'unit main() -> I32 { value a: Text = "a"; value b: Text = "b"; give a % b; }'; exit = 1; output = 'SABRE: parse error' }
)

# The patched copy lives outside the repository: a file that has just been
# executed can stay locked for a while (indexer or scanner), which made the
# next run fail to overwrite it.
$tmp = Join-Path $env:TEMP ("sabre-stage0-test-" + $PID + ".exe")
$passed = 0
$failed = 0
foreach ($case in $cases) {
    Copy-Item $seed $tmp -Force
    $bytes = [IO.File]::ReadAllBytes($tmp)
    $sourceBytes = [Text.Encoding]::ASCII.GetBytes($case.source)
    if ($sourceBytes.Length -gt $sourceCapacity) {
        throw "source for '$($case.name)' is $($sourceBytes.Length) bytes; the seed holds $sourceCapacity"
    }
    for ($i = 0; $i -lt $sourceCapacity; $i++) {
        $bytes[$sourceOffset + $i] = if ($i -lt $sourceBytes.Length) { $sourceBytes[$i] } else { 0x20 }
    }
    [IO.File]::WriteAllBytes($tmp, $bytes)

    $output = (& $tmp 2>&1 | Out-String).Trim()
    $code = $LASTEXITCODE
    $ok = ($code -eq $case.exit)
    if ($case.ContainsKey('output')) { $ok = $ok -and ($output -eq $case.output) }

    if ($ok) {
        $passed++
        Write-Output "PASS  $($case.name)"
    } else {
        $failed++
        Write-Output "FAIL  $($case.name): expected exit $($case.exit), got $code; output [$output]"
    }
}
# Quoted source path: argv[1] arrives with surrounding double quotes. The seed
# copies the quoted path into the 0x7408 scratch buffer without the quotes
# (quoted_path_copy 0x3BB3) and loads the file, including a directory with spaces.
$quotedDir = Join-Path $ioDir 'quoted path dir'
New-Item -ItemType Directory -Path $quotedDir -Force | Out-Null
$quotedFile = Join-Path $quotedDir 'program.sabre'
$plainFile = Join-Path $ioDir 'plain.sabre'
$quotedOut = Join-Path $ioDir 'quoted-missing.sabre'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($quotedFile, 'unit main() -> I32 { give 37; }', $utf8)
[IO.File]::WriteAllText($plainFile, 'unit main() -> I32 { give 38; }', $utf8)

function Invoke-SeedWithArgs {
    param([string]$ArgumentLine)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $seed
    $psi.Arguments = $ArgumentLine
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEnd()
    $err = $p.StandardError.ReadToEnd()
    $p.WaitForExit(15000) | Out-Null
    return [pscustomobject]@{ Exit = $p.ExitCode; Output = $out + $err }
}

$quotedCases = @(
    @{ name = 'quoted source path with spaces'; arg = '"' + $quotedFile + '"'; exit = 37 },
    @{ name = 'quoted source path without spaces'; arg = '"' + $plainFile + '"'; exit = 38 },
    @{ name = 'quoted missing source path falls back'; arg = '"' + $quotedOut + '"'; exit = 46 }
)
foreach ($case in $quotedCases) {
    $r = Invoke-SeedWithArgs $case.arg
    $ok = ($r.Exit -eq $case.exit) -and ($r.Output -eq '')
    if ($ok) {
        $passed++
        Write-Output "PASS  $($case.name)"
    } else {
        $failed++
        Write-Output "FAIL  $($case.name): expected exit $($case.exit), got $($r.Exit); output [$($r.Output)]"
    }
}

# Program arguments: the source path stays the first command-line token and
# the tokens after it are the program's arguments. argc() is the count and
# argv(i) is the i-th argument as a Text value (0-based, bounds checked).
# argv_capture stores at most 16 arguments; each takes a slot in the
# 32-entry Text descriptor table. When arguments follow an unquoted source
# path, the path is copied NUL-terminated to 0x7408 so CreateFileA does not
# read the arguments as part of the file name.
$argFile = Join-Path $ioDir 'arg-program.sabre'
$arg16 = (1..16 | ForEach-Object { "a$_" }) -join ' '
$arg17 = (1..17 | ForEach-Object { "a$_" }) -join ' '
$main42 = 'unit main() -> I32 { give 42; }'
$limitProgram = 'routine endOfSource() -> I32 { give 42; } unit main() -> I32 { give endOfSource(); }'
$maxSource = '/*' + ('x' * (1048575 - $limitProgram.Length - 4)) + '*/' + $limitProgram
$fullHeapArray = ('1,' * 131070) + '42'
$heap8190 = ('1,' * 8189) + '42'
$utf8Scalars = [string][char]0xE9 + [char]0x20AC + [char]::ConvertFromUtf32(0x1F600) + [char]::ConvertFromUtf32(0x10FFFF)
$charTwoBytes = [char]0xE9
$charThreeBytes = [char]0x20AC
$charFourBytes = [char]::ConvertFromUtf32(0x1F600)
$charMaxScalar = [char]::ConvertFromUtf32(0x10FFFF)
$charDel = [char]0x7F
$commentStart = [Text.Encoding]::ASCII.GetBytes('// ')
$commentEnd = [Text.Encoding]::ASCII.GetBytes("`n" + $main42)
$finalComment = [Text.Encoding]::ASCII.GetBytes($main42 + '// ')
$argCases = @(
    @{ name = 'no arguments runs the built-in program'; source = $null; args = ''; exit = 46 },
    @{ name = 'argc is zero without program arguments'; source = 'unit main() -> I32 { give argc(); }'; args = ''; exit = 0 },
    @{ name = 'argc counts arguments after the source path'; source = 'unit main() -> I32 { give argc(); }'; args = 'one two three'; exit = 3 },
    @{ name = 'argv(0) is a Text value'; source = 'unit main() -> I32 { give len(argv(0)); }'; args = 'hello'; exit = 5 },
    @{ name = 'argv content equality'; source = 'unit main() -> I32 { give argv(0) == "hello"; }'; args = 'hello'; exit = 1 },
    @{ name = 'argv(1) writes its content'; source = 'unit main() { console.write(argv(1)); }'; args = 'a bcd'; exit = 0; output = 'bcd' },
    @{ name = 'quoted argument keeps spaces'; source = 'unit main() -> I32 { give len(argv(0)); }'; args = '"hello world"'; exit = 11 },
    @{ name = 'empty quoted argument is empty Text'; source = 'unit main() -> I32 { give len(argv(0)); }'; args = '""'; exit = 0 },
    @{ name = 'argv out of range is an index error'; source = 'unit main() -> I32 { give argv(3); }'; args = 'x'; exit = 3; output = 'SABRE: index out of bounds' },
    @{ name = '16 arguments fit'; source = 'unit main() -> I32 { give argc(); }'; args = $arg16; exit = 16 },
    @{ name = '17 arguments are a parse error'; source = 'unit main() { }'; args = $arg17; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'arguments share the Text descriptor cap'; source = "unit main() { value a = [$escaped40]; }"; args = $arg16; exit = 0 },
    @{ name = '57th Text descriptor with arguments is a parse error'; source = "unit main() { value a = [$escaped41]; }"; args = $arg16; exit = 1; output = 'SABRE: parse error' },
    @{ name = 'a binding shadows argc'; source = 'unit main() -> I32 { value argc = 9; give argc; }'; args = 'x'; exit = 9 },
    @{ name = 'assignment from argc keeps r15'; source = 'unit main() -> I32 { change n = 0; n = argc(); give n; }'; args = 'p q'; exit = 2 },
    @{ name = 'source file over 4096 bytes'; source = $longSource; args = ''; exit = 300 }
    @{ name = 'disk source crosses the old 8192-byte boundary'; source = ('/*' + ('x' * 9000) + '/* nested */ tail */' + $main42); args = ''; exit = 42 }
    @{ name = 'routine at end of a 1048575-byte disk source'; source = $maxSource; args = ''; exit = 42 }
    @{ name = '1048576-byte disk source is rejected'; source = ($maxSource + ' '); args = ''; exit = 1; output = 'E5009: stage0 source limit 1048575 bytes' }
    @{ name = '131071-element array fills heap and supports last-index read'; source = "unit main() -> I32 { value a = [$fullHeapArray]; give a[131070]; }"; args = ''; exit = 42 }
    @{ name = '131072-element array exceeds heap'; source = "unit main() -> I32 { value a = [$fullHeapArray,1]; give 0; }"; args = ''; exit = 6; output = 'SABRE: heap exhausted' }
    @{ name = 'empty array length at heap frontier'; source = "unit main() -> I32 { value a = [$heap8190]; value empty = []; give len(empty); }"; args = ''; exit = 0 }
    @{ name = 'disk source with embedded NUL is rejected'; source = ($main42 + [char]0 + 'junk'); args = ''; exit = 1; output = 'SABRE: parse error' }
    @{ name = 'empty disk source is an I/O error'; source = ''; args = ''; exit = 2; output = 'SABRE: io error' }
    @{ name = 'leading UTF-8 BOM is ignored'; source = ([string][char]0xFEFF + $main42); args = ''; exit = 42 }
    @{ name = 'UTF-8 scalar values preserve byte lengths'; source = ('unit main() -> I32 { give len("' + $utf8Scalars + '"); }'); args = ''; exit = 13 }
    @{ name = 'raw two-byte char decodes to its scalar'; source = "unit main() -> I32 { give '$charTwoBytes'; }"; args = ''; exit = 233 }
    @{ name = 'raw three-byte char decodes to its scalar'; source = "unit main() -> I32 { give '$charThreeBytes'; }"; args = ''; exit = 8364 }
    @{ name = 'raw four-byte char decodes to its scalar'; source = "unit main() -> I32 { give '$charFourBytes'; }"; args = ''; exit = 128512 }
    @{ name = 'raw final Unicode scalar matches an escape'; source = "unit main() -> I32 { select '$charMaxScalar' { '\u{10FFFF}' => { give 42; } _ => { give 0; } } }"; args = ''; exit = 42 }
    @{ name = 'raw multi-scalar char is rejected'; source = "unit main() -> I32 { give '$charTwoBytes$charThreeBytes'; }"; args = ''; exit = 1; output = 'SABRE: parse error' }
    @{ name = 'raw ASCII delete char is rejected'; source = "unit main() -> I32 { give '$charDel'; }"; args = ''; exit = 1; output = 'SABRE: parse error' }
    @{ name = 'overlong UTF-8 in a comment is rejected'; bytes = [byte[]]($commentStart + @(0xC0, 0xAF) + $commentEnd); args = ''; exit = 1; output = 'SABRE: parse error' }
    @{ name = 'UTF-8 surrogate in a comment is rejected'; bytes = [byte[]]($commentStart + @(0xED, 0xA0, 0x80) + $commentEnd); args = ''; exit = 1; output = 'SABRE: parse error' }
    @{ name = 'UTF-8 beyond the final scalar is rejected'; bytes = [byte[]]($commentStart + @(0xF4, 0x90, 0x80, 0x80) + $commentEnd); args = ''; exit = 1; output = 'SABRE: parse error' }
    @{ name = 'truncated UTF-8 at EOF is rejected'; bytes = [byte[]]($finalComment + @(0xE2, 0x82)); args = ''; exit = 1; output = 'SABRE: parse error' }
)
foreach ($case in $argCases) {
    $line = ''
    if ($case.ContainsKey('bytes')) {
        [IO.File]::WriteAllBytes($argFile, $case.bytes)
        $line = '"' + $argFile + '"'
    } elseif ($null -ne $case.source) {
        [IO.File]::WriteAllText($argFile, $case.source, $utf8)
        $line = '"' + $argFile + '"'
    }
    if ($case.args) { $line = ($line + ' ' + $case.args).Trim() }
    $r = Invoke-SeedWithArgs $line
    $ok = ($r.Exit -eq $case.exit)
    if ($case.ContainsKey('output')) { $ok = $ok -and ($r.Output.Trim() -eq $case.output) }
    if ($ok) {
        $passed++
        Write-Output "PASS  $($case.name)"
    } else {
        $failed++
        Write-Output "FAIL  $($case.name): expected exit $($case.exit), got $($r.Exit); output [$($r.Output.Trim())]"
    }
}
# An unquoted source path followed by arguments still loads the file: the
# path is copied to 0x7408 first (skipped when the scratch path has spaces,
# because Windows command-line splitting already makes that form invalid).
if ($argFile -notmatch ' ') {
    [IO.File]::WriteAllText($argFile, 'unit main() -> I32 { give argc(); }', $utf8)
    $r = Invoke-SeedWithArgs ($argFile + ' one two')
    if ($r.Exit -eq 2) {
        $passed++
        Write-Output 'PASS  unquoted source path with arguments loads'
    } else {
        $failed++
        Write-Output "FAIL  unquoted source path with arguments loads: expected exit 2, got $($r.Exit); output [$($r.Output.Trim())]"
    }
}
Remove-Item $tmp -Force -ErrorAction SilentlyContinue
Remove-Item $ioDir -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "$passed passed, $failed failed"
if ($failed -ne 0) { exit 1 }
