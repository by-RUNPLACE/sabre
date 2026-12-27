# Run with: powershell -NoProfile -ExecutionPolicy Bypass -File tests/native/run_native_tests.ps1
# Compile real SABRE source with the seed. Execute the PE output and check
# the ELF headers and machine-code shims without relying on a Linux host.
param([string]$ElfOutputDirectory, [string]$WindowsArmOutputDirectory)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $root 'bootstrap\stage0\seed.exe'
if (-not (Test-Path -LiteralPath $seed -PathType Leaf)) {
    throw 'Generate the seed with bootstrap/stage0/inject.ps1 first.'
}

function Check($ok, [string]$message) {
    if (-not $ok) { throw $message }
}

function Run-NativeProgram([string]$program) {
    $startInfo = [Diagnostics.ProcessStartInfo]::new($program)
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $process = [Diagnostics.Process]::Start($startInfo)
    try {
        if (-not $process.WaitForExit(5000)) {
            $process.Kill()
            $process.WaitForExit()
            throw "Native program timed out: $program"
        }
        return @{ Code = $process.ExitCode; Output = $process.StandardOutput.ReadToEnd() }
    } finally {
        $process.Dispose()
    }
}

function Compile-Case([string]$name, [string]$source, [int]$exitCode, [string]$diagnostic) {
    $sourceFile = Join-Path $scratch "$name.sabre"
    $program = Join-Path $scratch "$name.exe"
    [IO.File]::WriteAllText($sourceFile, $source, $utf8)
    $response = (& $seed --native $sourceFile $program | Out-String).Trim()
    $compileExit = $LASTEXITCODE
    if ($diagnostic) {
        Check ($compileExit -eq 1) "$name compiler exited $compileExit, expected 1"
        Check ($response.StartsWith($diagnostic)) "$name compiler diagnostic was '$response'"
        Check (-not (Test-Path -LiteralPath $program)) "$name unexpectedly wrote an executable"
    } else {
        Check ($compileExit -eq 0 -and $response.Length -eq 0) "$name compilation failed ($compileExit): $response"
        $run = Run-NativeProgram $program
        $nativeOutput = $run.Output.Trim()
        $nativeExit = $run.Code
        Check ($nativeExit -eq $exitCode) "$name native exit $nativeExit, expected $exitCode"
        Check ($nativeOutput.Length -eq 0) "$name unexpected native output: $nativeOutput"
        if ($ElfOutputDirectory -or $WindowsArmOutputDirectory) { $executionCases[$name] = $exitCode }
    }
    Write-Output "PASS $name"
}

function Export-Cases([string]$outputDirectory, [string[]]$targets) {
    Check (-not (Test-Path -LiteralPath $outputDirectory)) 'Cross-target export directory already exists'
    foreach ($target in $targets) {
        $isWindows = $target.EndsWith('-windows')
        $extension = if ($isWindows) { '.exe' } else { '.elf' }
        $targetDirectory = (New-Item -ItemType Directory -Path (Join-Path $outputDirectory $target) -Force).FullName
        $manifest = foreach ($name in $executionCases.Keys) {
            $file = $name + $extension
            $response = (& $seed --native (Join-Path $scratch "$name.sabre") (Join-Path $targetDirectory $file) $target | Out-String).Trim()
            Check ($LASTEXITCODE -eq 0 -and $response.Length -eq 0) "${target}: could not compile ${name}: $response"
            $code = $executionCases[$name]
            if (-not $isWindows) { $code = $code -band 0xFF }
            "$file`t$code"
        }
        [IO.File]::WriteAllText((Join-Path $targetDirectory 'manifest.tsv'), ($manifest -join "`n") + "`n", $utf8)
        Write-Output "Exported $($executionCases.Count) native execution cases for $target"
    }
}

$utf8 = [Text.UTF8Encoding]::new($false)
$executionCases = [ordered]@{}
$codeStart = 0x200
$overflowStub = 0x11D0
$divideByZeroStub = 0x11E0
$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
$scratch = Join-Path $tempRoot ('sabre native ' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
    Compile-Case 'precedence' 'unit main() -> I32 { give 6 * (9 - 2) + 4; }' 46 ''
    Compile-Case 'bindings' 'unit main() -> I32 { value a: I32 = 19; change b = 23; b = a + b; give b; }' 42 ''
    Compile-Case 'bases' 'unit main() -> I32 { give 0x1_F + 0b11 + 0o10; }' 42 ''
    Compile-Case 'utf8-bom' ([string][char]0xFEFF + 'unit main() -> I32 { give 42; }') 42 ''
    Compile-Case 'comments' "unit/* start /* nested */ end */ main() -> I32 {// line$([char]10)give 14 + 28; }" 42 ''
    Compile-Case 'unary' 'unit main() -> I32 { value a = -6; give +(-a * 7); }' 42 ''
    Compile-Case 'bitwise-all' 'unit main() -> I32 { give (~-1 | ((9 ^ 1) & 15) << 2) >> 1; }' 16 ''
    Compile-Case 'bitwise-precedence' 'unit main() -> I32 { give 8 | 7 ^ 3 & 1 + 2 << 1; }' 13 ''
    Compile-Case 'shift-associative' 'unit main() -> I32 { give 64 >> 1 >> 2; }' 8 ''
    Compile-Case 'shift-masked' 'unit main() -> I32 { give 1 << 32; }' 1 ''
    Compile-Case 'shift-negative-count' 'unit main() -> I32 { give 1 << -1; }' -2147483648 ''
    Compile-Case 'shift-signed-right' 'unit main() -> I32 { give -42 >> 1; }' -21 ''
    Compile-Case 'shift-with-condition' 'unit main() -> I32 { change n = 0; repeat n >> 1 < 3 { n = n + 1; } give n; }' 6 ''
    Compile-Case 'shift-wraps' 'unit main() -> I32 { give 1073741824 << 2; }' 0 ''
    Compile-Case 'division' 'unit main() -> I32 { give 20 + (-7 / 3) * 3 + (-7 % 3); }' 13 ''
    Compile-Case 'minimum-literal' 'unit main() -> I32 { give -2147483648 + 2147483647 + 43; }' 42 ''
    Compile-Case 'repeat-before' 'unit main() -> I32 { change i = 0; repeat i < 7 { i = i + 1; } give i * 6; }' 42 ''
    Compile-Case 'repeat-nested' 'unit main() -> I32 { change i = 0; change n = 0; repeat i < 2 { repeat { n = n + 3; stop; } i = i + 1; } give n * 7; }' 42 ''
    Compile-Case 'repeat-skip' 'unit main() -> I32 { change i = 0; repeat i < 7 { i = i + 1; skip; i = 0; } give i * 6; }' 42 ''
    Compile-Case 'repeat-shadowing' 'unit main() -> I32 { value k = 5; change i = 0; change n = 0; repeat i < 7 { value k = 2; n = n + k; i = i + 1; } give n * 3 + k - 5; }' 42 ''
    Compile-Case 'repeat-no-iterations' 'unit main() -> I32 { change a = 42; repeat 3 <= -2 { a = 1; } give a; }' 42 ''
    Compile-Case 'repeat-signed' 'unit main() -> I32 { change i = -6; repeat i != -3 { i = i + 1; } give -i * 14; }' 42 ''
    Compile-Case 'repeat-until' 'unit main() -> I32 { change n = 0; repeat { n = n + 1; } until n >= 6; give n * 7; }' 42 ''
    Compile-Case 'repeat-until-skip' 'unit main() -> I32 { change n = 0; repeat { n = n + 1; skip; n = 0; } until n >= 6; give n * 7; }' 42 ''
    Compile-Case 'repeat-until-stop' 'unit main() -> I32 { change n = 0; repeat { n = 42; stop; } until n == 0; give n; }' 42 ''
    Compile-Case 'select-match' 'unit main() -> I32 { change n = 0; select 2 + 3 { 4 => { n = 1; } 5 => { n = 42; } _ => { n = 2; } } give n; }' 42 ''
    Compile-Case 'select-first-match' 'unit main() -> I32 { change n = 0; select 5 { 5 => { n = 42; } 5 => { n = 1; } _ => { n = 2; } } give n; }' 42 ''
    Compile-Case 'select-fallback' 'unit main() -> I32 { change n = 0; select -1 { 1 => { n = 1; } _ => { n = 42; } } give n; }' 42 ''
    Compile-Case 'select-binding' 'unit main() -> I32 { select 6 * 7 { answer => { give answer; } } }' 42 ''
    Compile-Case 'select-underscore-binding' 'unit main() -> I32 { select 42 { _answer => { give _answer; } } }' 42 ''
    Compile-Case 'select-binding-shadow' 'unit main() -> I32 { value n = 2; change result = 0; select 40 { n => { result = n; } } give result + n; }' 42 ''
    Compile-Case 'select-literal-before-binding' 'unit main() -> I32 { select 6 { 5 => { give 1; } n => { give n * 7; } } }' 42 ''
    Compile-Case 'select-wildcard-before-literal' 'unit main() -> I32 { select 42 { _ => { give 42; } 42 => { give 1; } } }' 42 ''
    Compile-Case 'select-binding-before-literal' 'unit main() -> I32 { select 42 { n => { give n; } 42 => { give 1; } } }' 42 ''
    Compile-Case 'select-duplicate-literal-init' 'unit main() -> I32 { change n: I32; select 2 { 0x2 => { n = 42; } 2 => {} _ => { n = 1; } } give n; }' 42 ''
    Compile-Case 'select-typed-scope-restored' 'unit main() -> I32 { change n = 0; select 40 { bound => { change a: I32 = bound + 2; n = a; } } change a: I32 = n; give a; }' 42 ''
    Compile-Case 'select-repeat' 'unit main() -> I32 { change n = 0; select 3 { 3 => { repeat n < 6 { n = n + 1; } } _ => { n = 0; } } give n * 7; }' 42 ''
    Compile-Case 'repeat-select-stop' 'unit main() -> I32 { change i = 0; repeat { select i { 6 => { stop; } _ => { i = i + 1; } } } give i * 7; }' 42 ''
    Compile-Case 'routine-target' 'unit main() -> I32 { give answer(); } routine answer() -> I32 { give 42; }' 42 ''
    Compile-Case 'routine-forward-chain' 'routine answer() -> I32 { give base() + 2; } unit main() -> I32 { give answer(); } routine base() -> I32 { give 40; }' 42 ''
    Compile-Case 'routine-local-frame' 'routine plus() -> I32 { change a = 2; a = a * 3; give a; } unit main() -> I32 { value a = 36; give plus() + a; }' 42 ''
    Compile-Case 'routine-early-return' 'routine choose() -> I32 { select 1 { 1 => { give 42; } _ => {} } give 1; } unit main() -> I32 { give choose(); }' 42 ''
    Compile-Case 'entry-all-arms-return' 'unit main() -> I32 { select 1 { 1 => { give 42; } _ => { give 3; } } }' 42 ''
    Compile-Case 'entry-wildcard-return' 'unit main() -> I32 { select 2 { 1 => { give 3; } _ => { give 42; } } }' 42 ''
    Compile-Case 'entry-return-from-loop' 'unit main() -> I32 { repeat { give 42; } }' 42 ''
    Compile-Case 'entry-initialized-on-fallthrough' 'unit main() -> I32 { change n: I32; select 2 { 1 => { give 3; } _ => { n = 42; } } give n; }' 42 ''
    Compile-Case 'routine-all-arms-return' 'unit main() -> I32 { give choose(2); } routine choose(n: I32) -> I32 { select n { 1 => { give 3; } _ => { give 42; } } }' 42 ''
    Compile-Case 'statement-after-give' 'routine answer() -> I32 { give 42; value other = 1 / 0; } unit main() -> I32 { give answer(); value other = 1 / 0; }' 42 ''
    Compile-Case 'routine-four-parameters' 'routine combine(a: I32, b: I32, c: I32, d: I32) -> I32 { give a + 2 * b + 3 * c + d; } unit main() -> I32 { give combine(1, 2, 3, 28); }' 42 ''
    Compile-Case 'routine-nested-arguments' 'unit main() -> I32 { give combine(1, sum(10, 1), 16, sum(7, 7)); } routine combine(a: I32, b: I32, c: I32, d: I32) -> I32 { give a + b + c + d; } routine sum(x: I32, y: I32) -> I32 { give x + y; }' 42 ''
    Compile-Case 'routine-recursion' 'routine factorial(n: I32) -> I32 { select n { 0 => { give 1; } _ => {} } give n * factorial(n - 1); } unit main() -> I32 { give factorial(5); }' 120 ''
    Compile-Case 'routine-mutual-recursion' 'routine even(n: I32) -> I32 { select n { 0 => { give 1; } _ => {} } give odd(n - 1); } unit main() -> I32 { give 42 * even(10); } routine odd(n: I32) -> I32 { select n { 0 => { give 0; } _ => {} } give even(n - 1); }' 42 ''
    Compile-Case 'routine-argument-order' 'routine sum(a: I32, b: I32) -> I32 { give a + b; } unit main() -> I32 { give sum(2147483647 + 1, 3 / 0); }' 5 ''
    Compile-Case 'init-before-read' 'unit main() -> I32 { change n: I32; n = 42; give n; }' 42 ''
    Compile-Case 'init-through-select' 'unit main() -> I32 { change n: I32; select 2 { 1 => { n = 1; } _ => { n = 42; } } give n; }' 42 ''
    Compile-Case 'init-through-routine-return' 'routine get(k: I32) -> I32 { change n: I32; select k { 0 => { give 42; } _ => { n = 42; } } give n; } unit main() -> I32 { give get(2); }' 42 ''
    Compile-Case 'init-through-stop' 'unit main() -> I32 { change n: I32; repeat { n = 42; stop; } give n; }' 42 ''
    Compile-Case 'init-through-until' 'unit main() -> I32 { change n: I32; repeat { n = 42; } until n == 42; give n; }' 42 ''
    Compile-Case 'init-through-until-skip' 'unit main() -> I32 { change n: I32; repeat { n = 42; skip; } until n == 42; give n; }' 42 ''
    Compile-Case 'overflow-add' 'unit main() -> I32 { give 2147483647 + 1; }' 5 ''
    Compile-Case 'overflow-sub' 'unit main() -> I32 { give -2147483648 - 1; }' 5 ''
    Compile-Case 'overflow-mul' 'unit main() -> I32 { give 65536 * 65536; }' 5 ''
    Compile-Case 'overflow-neg' 'unit main() -> I32 { value a = -2147483648; give -a; }' 5 ''
    Compile-Case 'overflow-div' 'unit main() -> I32 { give -2147483648 / -1; }' 5 ''
    Compile-Case 'divide-zero' 'unit main() -> I32 { give 3 / 0; }' 4 ''
    Compile-Case 'remainder-zero' 'unit main() -> I32 { give 3 % 0; }' 4 ''
    Compile-Case 'remainder-minimum' 'unit main() -> I32 { give -2147483648 % -1; }' 0 ''
    Compile-Case 'unknown-local' 'unit main() -> I32 { give missing; }' 0 'E2001:'
    Compile-Case 'immutable-local' 'unit main() -> I32 { value a = 1; a = 2; give a; }' 0 'E4004:'
    Compile-Case 'duplicate-local' 'unit main() -> I32 { value a = 1; value a = 2; give a; }' 0 'E2015:'
    Compile-Case 'logical-double-token' 'unit main() -> I32 { give 1 || 2; }' 0 'E1001:'
    $badUtf8Source = Join-Path $scratch 'bad-utf8.sabre'
    $badUtf8Output = Join-Path $scratch 'bad-utf8.exe'
    [byte[]]$badPrefix = @(0x2F, 0x2F, 0xE0, 0x80, 0xAF, 0x0A)
    [IO.File]::WriteAllBytes($badUtf8Source, ($badPrefix + $utf8.GetBytes('unit main() -> I32 { give 42; }')))
    $badUtf8 = (& $seed --native $badUtf8Source $badUtf8Output | Out-String).Trim()
    Check ($LASTEXITCODE -eq 1 -and $badUtf8.StartsWith('E1001:') -and -not (Test-Path -LiteralPath $badUtf8Output)) 'Invalid UTF-8 hidden in a comment must reject before image creation'
    Write-Output 'PASS invalid UTF-8 in native source is rejected'
    Compile-Case 'duplicate-typed-local' 'unit main() -> I32 { change a: I32 = 1; change a: I32 = 2; give a; }' 0 'E2015:'
    Compile-Case 'repeat-local-lifetime' 'unit main() -> I32 { repeat 0 < 0 { value gone = 1; } give gone; }' 0 'E2001:'
    Compile-Case 'repeat-condition-type' 'unit main() -> I32 { repeat 42 { stop; } give 0; }' 0 'E1001:'
    Compile-Case 'stop-outside-repeat' 'unit main() -> I32 { stop; give 0; }' 0 'E1001:'
    Compile-Case 'select-missing-default' 'unit main() -> I32 { select 3 { 3 => {} } give 42; }' 0 'E3003:'
    Compile-Case 'select-empty' 'unit main() -> I32 { select 3 {} give 42; }' 0 'E1001:'
    Compile-Case 'select-split-arrow' 'unit main() -> I32 { select 3 { _ = > {} } give 42; }' 0 'E1001:'
    Compile-Case 'select-binding-immutable' 'unit main() -> I32 { select 42 { n => { n = 1; } } give 0; }' 0 'E4004:'
    Compile-Case 'select-binding-duplicates-local' 'unit main() -> I32 { select 42 { n => { change n: I32 = 1; } } give 0; }' 0 'E2015:'
    Compile-Case 'select-binding-expires' 'unit main() -> I32 { select 42 { n => {} } give n; }' 0 'E2001:'
    Compile-Case 'select-unreachable-arm-checked' 'unit main() -> I32 { select 42 { _ => { give 42; } 42 => { give missing; } } }' 0 'E2001:'
    Compile-Case 'big-literal' 'unit main() -> I32 { give 2147483648; }' 0 'E3001:'
    Compile-Case 'reserved-name' 'unit main() -> I32 { value contract = 1; give 1; }' 0 'E1001:'
    Compile-Case 'unclosed-comment' 'unit main() -> I32 { give 42; } /* unfinished' 0 'E1001:'
    Compile-Case 'missing-semicolon' 'unit main() -> I32 { give 42 }' 0 'E1001:'
    Compile-Case 'split-return-arrow' 'unit main() - /* gap */ > I32 { give 42; }' 0 'E1001:'
    Compile-Case 'trailing-input' 'unit main() -> I32 { give 42; } record Spare {}' 0 'E1001:'
    Compile-Case 'unknown-routine' 'unit main() -> I32 { give missing(); }' 0 'E2001:'
    Compile-Case 'duplicate-routine' 'routine twice() -> I32 { give 1; } routine twice() -> I32 { give 2; } unit main() -> I32 { give twice(); }' 0 'E2015:'
    Compile-Case 'routine-missing-give' 'unit main() -> I32 { give empty(); } routine empty() -> I32 {}' 0 'E1001:'
    Compile-Case 'routine-may-fall-through' 'unit main() -> I32 { give choose(1); } routine choose(n: I32) -> I32 { select n { 1 => { give 42; } _ => {} } }' 0 'E1001:'
    Compile-Case 'entry-may-fall-through' 'unit main() -> I32 { change n = 1; select n { 1 => { give 42; } _ => {} } }' 0 'E1001:'
    Compile-Case 'unknown-name-after-give' 'unit main() -> I32 { give 42; value other = missing; }' 0 'E2001:'
    Compile-Case 'duplicate-entry' 'unit main() -> I32 { give 42; } unit main() -> I32 { give 1; }' 0 'E1001:'
    Compile-Case 'missing-argument' 'routine id(a: I32) -> I32 { give a; } unit main() -> I32 { give id(); }' 0 'E3028:'
    Compile-Case 'extra-argument' 'routine id(a: I32) -> I32 { give a; } unit main() -> I32 { give id(1, 2); }' 0 'E3028:'
    Compile-Case 'immutable-parameter' 'routine id(a: I32) -> I32 { a = 3; give a; } unit main() -> I32 { give id(1); }' 0 'E4004:'
    Compile-Case 'duplicate-parameter' 'routine id(a: I32, a: I32) -> I32 { give a; } unit main() -> I32 { give id(1, 2); }' 0 'E2015:'
    Compile-Case 'local-shadows-routine' 'routine id() -> I32 { give 1; } unit main() -> I32 { value id = 1; give id(); }' 0 'E3001:'
    Compile-Case 'read-uninitialized' 'unit main() -> I32 { change n: I32; give n; }' 0 'E4024:'
    Compile-Case 'uninitialized-self-assignment' 'unit main() -> I32 { change n: I32; n = n + 1; give n; }' 0 'E4024:'
    Compile-Case 'init-on-one-arm-only' 'unit main() -> I32 { change n: I32; select 2 { 1 => { n = 1; } _ => {} } give n; }' 0 'E4024:'
    Compile-Case 'init-in-maybe-empty-loop' 'unit main() -> I32 { change n: I32; repeat 1 < 0 { n = 42; } give n; }' 0 'E4024:'
    Compile-Case 'init-skipped-before-condition' 'unit main() -> I32 { change n: I32; repeat { skip; n = 42; } until n == 42; give n; }' 0 'E4024:'
    Compile-Case 'init-bypassed-by-stop' 'unit main() -> I32 { change n: I32; repeat { select 0 { 0 => { stop; } _ => { n = 42; } } } until 0 == 0; give n; }' 0 'E4024:'
    Compile-Case 'init-cleared-on-scope-exit' 'unit main() -> I32 { repeat { value first = 42; stop; } change fresh: I32; give fresh; }' 0 'E4024:'
    Compile-Case 'untyped-uninitialized' 'unit main() -> I32 { change n; give 42; }' 0 'E1001:'
    Compile-Case 'immutable-uninitialized' 'unit main() -> I32 { value n: I32; give 42; }' 0 'E1001:'
    Compile-Case 'embedded-nul' ("unit main() -> I32 { give 42; }" + [char]0 + "ignored") 0 'E1001:'
    Compile-Case 'source-capacity' (' ' * 8192) 0 'E5009:'
    Compile-Case 'nesting-capacity' ('unit main() -> I32 { give ' + ('(' * 64) + '1' + (')' * 64) + '; }') 0 'E5009:'
    Compile-Case 'larger-native-body' ('unit main() -> I32 { give ' + ('1 + ' * 99) + '1; }') 100 ''
    Compile-Case 'code-capacity' ('unit main() -> I32 { give ' + ('1 + ' * 200) + '1; }') 0 'E5009:'

    $source = Join-Path $scratch 'bindings.sabre'
    $pe = Join-Path $scratch 'bindings.exe'
    $repeat = Join-Path $scratch 'repeat.exe'
    & $seed --native $source $repeat x86_64-windows
    Check ($LASTEXITCODE -eq 0) 'Explicit Windows compilation failed'
    $originalHash = (Get-FileHash -LiteralPath $pe).Hash
    Check ((Get-FileHash -LiteralPath $repeat).Hash -eq $originalHash) 'PE bytes differ across output paths'
    & $seed --native $source $pe | Out-Null
    Check ($LASTEXITCODE -eq 2) 'An existing destination must be refused'
    Check ((Get-FileHash -LiteralPath $pe).Hash -eq $originalHash) 'Existing output was modified'
    Write-Output 'PASS deterministic PE and existing-output protection'

    $elfPath = Join-Path $scratch 'bindings.elf'
    & $seed --native $source $elfPath x86_64-linux
    Check ($LASTEXITCODE -eq 0) 'Linux native compilation failed'
    $elf = [IO.File]::ReadAllBytes($elfPath)
    $peBytes = [IO.File]::ReadAllBytes($pe)
    Check ($peBytes.Length -eq 5120) 'Wrong PE image size'
    Check ([BitConverter]::ToUInt32($peBytes, 0x5C) -eq 4096) 'Wrong PE text size'
    Check ([BitConverter]::ToUInt32($peBytes, 0xE0) -eq 0x2080) 'Wrong PE exception directory'
    Check ([BitConverter]::ToUInt32($peBytes, 0x1284) -eq 0x2000) 'Wrong PE unwind end'
    Check ($elf.Length -eq 4608) 'Wrong ELF image size'
    Check ([BitConverter]::ToString($elf, 0, 8) -ceq '7F-45-4C-46-02-01-01-00') 'Wrong ELF identification'
    Check ([BitConverter]::ToUInt16($elf, 16) -eq 2) 'Wrong ELF type'
    Check ([BitConverter]::ToUInt16($elf, 18) -eq 62) 'Wrong ELF machine'
    Check ([BitConverter]::ToUInt64($elf, 24) -eq 0x400200) 'Wrong ELF entry'
    Check ([BitConverter]::ToUInt64($elf, 96) -eq $elf.Length) 'Wrong ELF segment size'
    Check ([BitConverter]::ToString($elf, 512, 7) -ceq '48-81-EC-A0-00-00-00') 'Wrong ELF entry prologue'
    Check ([BitConverter]::ToString($elf, 519, 16) -ceq [BitConverter]::ToString($peBytes, 519, 16)) 'Expression lowering differed across x64 formats'
    $code = [BitConverter]::ToString($elf, 519, $overflowStub - 519)
    Check ($code.Contains('89-C7-B8-3C-00-00-00-0F-05')) 'Missing native Linux return syscall'
    Check ([BitConverter]::ToString($elf, $overflowStub, 12) -ceq 'BF-05-00-00-00-B8-3C-00-00-00-0F-05') 'Wrong overflow trap'
    Check ([BitConverter]::ToString($elf, $divideByZeroStub, 12) -ceq 'BF-04-00-00-00-B8-3C-00-00-00-0F-05') 'Wrong divide-by-zero trap'
    Write-Output 'PASS ELF64 headers, x64 body and Linux syscall shims'

    $armPath = Join-Path $scratch 'bindings-arm64.elf'
    & $seed --native $source $armPath aarch64-linux
    Check ($LASTEXITCODE -eq 0) 'AArch64 native compilation failed'
    $arm = [IO.File]::ReadAllBytes($armPath)
    Check ($arm.Length -eq 4608) 'Wrong AArch64 image size'
    Check ([BitConverter]::ToUInt16($arm, 18) -eq 183) 'Wrong AArch64 ELF machine'
    Check ([BitConverter]::ToUInt64($arm, 112) -eq 65536) 'Wrong AArch64 segment alignment'
    $armBody = @(
        0xD10283FF, 0xD503201F, # aligned stack and NOP
        0x52800260, 0x72A00000, 0xB90023E0, # a = 19
        0x528002E0, 0x72A00000, 0xB90027E0, # b = 23
        0xB94023E0, 0xB90063E0, 0xB94027E0, 0xB94063E1, # a and b operands
        0x2B010000, 0x54007CE6, 0xB90027E0, # checked addition, write b
        0xB94027E0, 0xD2800BA8, 0xD4000001, 0xD4200000 # load b, exit
    )
    for ($i = 0; $i -lt $armBody.Count; $i++) {
        $actual = [BitConverter]::ToInt32($arm, $codeStart + $i * 4)
        Check ($actual -eq $armBody[$i]) ('AArch64 instruction {0} is 0x{1:X8}, expected 0x{2:X8}' -f $i, $actual, $armBody[$i])
    }
    Check ([BitConverter]::ToInt32($arm, $overflowStub) -eq 0x528000A0) 'Wrong AArch64 overflow exit'
    Check ([BitConverter]::ToInt32($arm, $divideByZeroStub) -eq 0x52800080) 'Wrong AArch64 divide-by-zero exit'
    Write-Output 'PASS ELF64 headers, AArch64 locals, checked addition and exit'

    $armMath = Join-Path $scratch 'integer-math-arm64.elf'
    $mathSource = Join-Path $scratch 'integer-math.sabre'
    [IO.File]::WriteAllText($mathSource, 'unit main() -> I32 { value a = 3; give (-a + 40) * 2 / 3 % 5; }', $utf8)
    & $seed --native $mathSource $armMath aarch64-linux
    Check ($LASTEXITCODE -eq 0) 'AArch64 arithmetic compilation failed'
    $math = [IO.File]::ReadAllBytes($armMath)
    $instructions = @(for ($i = $codeStart; $i -lt $overflowStub; $i += 4) { [BitConverter]::ToInt32($math, $i) })
    foreach ($expected in @(0x6B0003E0, 0x9B207C22, 0xEB20C05F, 0x1AC00C22, 0x1B008440)) {
        Check ($instructions -contains $expected) ('Missing AArch64 integer instruction 0x{0:X8}' -f $expected)
    }
    Write-Output 'PASS AArch64 checked negation, multiply, divide and remainder encoding'

    $armLoop = Join-Path $scratch 'repeat-arm64.elf'
    & $seed --native (Join-Path $scratch 'repeat-before.sabre') $armLoop aarch64-linux
    Check ($LASTEXITCODE -eq 0) 'AArch64 repeat compilation failed'
    $loopBytes = [IO.File]::ReadAllBytes($armLoop)
    $conditionalAt = 0
    $backedgeAt = 0
    for ($at = $codeStart; $at -lt $overflowStub; $at += 4) {
        $word = [BitConverter]::ToInt32($loopBytes, $at)
        if (($word -band 0xFF00001F) -eq 0x5400000A) { $conditionalAt = $at }
        if (($word -band 0xFC000000) -eq 0x14000000) { $backedgeAt = $at }
    }
    Check ($conditionalAt -ge 512 -and $backedgeAt -gt $conditionalAt) 'Missing AArch64 loop branches'
    $forwardOffset = ([BitConverter]::ToInt32($loopBytes, $conditionalAt) -shr 5) -band 0x7FFFF
    Check (($conditionalAt + 4 * $forwardOffset) -eq ($backedgeAt + 4)) 'Wrong AArch64 loop exit target'
    $backwardOffset = [BitConverter]::ToInt32($loopBytes, $backedgeAt) -band 0x03FFFFFF
    Check (($backedgeAt + 4 * ($backwardOffset - 0x04000000)) -eq 0x214) 'Wrong AArch64 repeat test target'
    Write-Output 'PASS AArch64 repeat comparison and backward branch fixups'

    $armUntil = Join-Path $scratch 'until-arm64.elf'
    & $seed --native (Join-Path $scratch 'repeat-until-skip.sabre') $armUntil aarch64-linux
    Check ($LASTEXITCODE -eq 0) 'AArch64 repeat until compilation failed'
    $untilBytes = [IO.File]::ReadAllBytes($armUntil)
    $untilBranch = 0
    $untilSkip = 0
    for ($at = $codeStart; $at -lt $overflowStub; $at += 4) {
        $word = [BitConverter]::ToInt32($untilBytes, $at)
        if (($word -band 0xFF00001F) -eq 0x5400000B) { $untilBranch = $at }
        if (($word -band 0xFC000000) -eq 0x14000000) { $untilSkip = $at }
    }
    Check ($untilSkip -ge 512 -and $untilBranch -gt $untilSkip) 'Missing AArch64 posttest branches'
    $untilBackward = (([BitConverter]::ToInt32($untilBytes, $untilBranch) -shr 5) -band 0x7FFFF) - 0x80000
    Check (($untilBranch + 4 * $untilBackward) -eq 0x214) 'Wrong AArch64 posttest body target'
    $untilForward = [BitConverter]::ToInt32($untilBytes, $untilSkip) -band 0x03FFFFFF
    Check (($untilSkip + 4 * $untilForward) -eq 0x244) 'Wrong AArch64 posttest continue target'
    Write-Output 'PASS AArch64 repeat until conditional backedge and skip'

    $armSelect = Join-Path $scratch 'select-arm64.elf'
    & $seed --native (Join-Path $scratch 'select-match.sabre') $armSelect aarch64-linux
    Check ($LASTEXITCODE -eq 0) 'AArch64 select compilation failed'
    $selectBytes = [IO.File]::ReadAllBytes($armSelect)
    $selectTests = @()
    $selectExits = @()
    for ($at = $codeStart; $at -lt $overflowStub; $at += 4) {
        $word = [BitConverter]::ToInt32($selectBytes, $at)
        if (($word -band 0xFF00001F) -eq 0x54000001) {
            $selectTests += @{ At = $at; To = $at + 4 * (($word -shr 5) -band 0x7FFFF) }
        }
        if (($word -band 0xFC000000) -eq 0x14000000) {
            $selectExits += @{ At = $at; To = $at + 4 * ($word -band 0x03FFFFFF) }
        }
    }
    Check ($selectTests.Count -eq 2 -and $selectExits.Count -eq 2) 'Missing AArch64 select branches'
    Check ($selectTests[0].To -eq ($selectExits[0].At + 4)) 'First select failure must reach the next arm'
    Check ($selectTests[1].To -eq ($selectExits[1].At + 4)) 'Second select failure must reach the wildcard'
    Check ($selectExits[0].To -eq $selectExits[1].To -and $selectExits[1].To -gt $selectTests[1].To) 'Matched AArch64 arms must share one exit'
    Write-Output 'PASS AArch64 select mismatch and shared exit fixups'

    $armBinding = Join-Path $scratch 'select-binding-arm.elf'
    & $seed --native (Join-Path $scratch 'select-binding.sabre') $armBinding aarch64-linux
    Check ($LASTEXITCODE -eq 0) 'AArch64 pattern binding compilation failed'
    $armBindingBytes = [IO.File]::ReadAllBytes($armBinding)
    $armBindingWords = @(for ($at = $codeStart; $at -lt $overflowStub; $at += 4) { [BitConverter]::ToInt32($armBindingBytes, $at) })
    $bindingStore = [Array]::IndexOf($armBindingWords, 0xB90023E0) # STR W0,[SP,#32]
    Check ($bindingStore -gt 0 -and $armBindingWords[$bindingStore - 1] -eq 0xB94063E0 -and
        $armBindingWords[$bindingStore + 1] -eq 0xB94023E0) 'AArch64 pattern must copy the saved scrutinee into the arm local and read it from there'
    Write-Output 'PASS AArch64 pattern binding copies the stored scrutinee into the arm slot'

    $bitSource = Join-Path $scratch 'bitwise-all.sabre'
    $bitX64 = [IO.File]::ReadAllBytes((Join-Path $scratch 'bitwise-all.exe'))
    $bitX64Text = [BitConverter]::ToString($bitX64, $codeStart, $overflowStub - $codeStart)
    foreach ($op in @('F7-D0', '31-C8', '21-C8', '91-D3-E0', '09-C8', '91-D3-F8')) {
        Check ($bitX64Text.Contains($op)) "Missing x64 bitwise instruction $op"
    }
    $bitArm = Join-Path $scratch 'bitwise-all-arm.elf'
    & $seed --native $bitSource $bitArm aarch64-linux
    Check ($LASTEXITCODE -eq 0) 'AArch64 bitwise compilation failed'
    $armBits = [IO.File]::ReadAllBytes($bitArm)
    $armWords = @(for ($at = $codeStart; $at -lt $overflowStub; $at += 4) { [BitConverter]::ToInt32($armBits, $at) })
    foreach ($word in @(0x2A2003E0, 0x4A000020, 0x0A000020, 0x1AC02020, 0x2A000020, 0x1AC02820)) {
        Check ($armWords -contains $word) 'Missing AArch64 bitwise or variable-shift instruction'
    }
    Write-Output 'PASS I32 bitwise and shift encodings on x64 and AArch64'

    $returnsSource = Join-Path $scratch 'entry-all-arms-return.sabre'
    $returnsX64 = Join-Path $scratch 'entry-returns-x64.elf'
    & $seed --native $returnsSource $returnsX64 x86_64-linux
    Check ($LASTEXITCODE -eq 0) 'Linux x64 nested return compilation failed'
    $returnsX64Bytes = [IO.File]::ReadAllBytes($returnsX64)
    $x64ExitBranches = @(for ($at = $codeStart; $at -lt $overflowStub - 4; $at++) {
        if ($returnsX64Bytes[$at] -ne 0xE9) { continue }
        $to = $at + 5 + [BitConverter]::ToInt32($returnsX64Bytes, $at + 1)
        if ($to -ge $codeStart -and $to -lt $overflowStub - 8 -and
            [BitConverter]::ToString($returnsX64Bytes, $to, 9) -ceq '89-C7-B8-3C-00-00-00-0F-05') { $to }
    })
    Check ($x64ExitBranches.Count -eq 3 -and $x64ExitBranches[0] -eq $x64ExitBranches[2]) 'x64 nested returns must use the same process exit shim'

    $returnsArm = Join-Path $scratch 'entry-returns-arm.elf'
    & $seed --native $returnsSource $returnsArm aarch64-linux
    Check ($LASTEXITCODE -eq 0) 'AArch64 nested return compilation failed'
    $returnsArmBytes = [IO.File]::ReadAllBytes($returnsArm)
    $armExitBranches = @(for ($at = $codeStart; $at -lt $overflowStub; $at += 4) {
        $word = [BitConverter]::ToInt32($returnsArmBytes, $at)
        if (($word -band 0xFC000000) -ne 0x14000000) { continue }
        $to = $at + 4 * ($word -band 0x03FFFFFF)
        if ($to -ge $codeStart -and $to -lt $overflowStub - 4 -and
            [BitConverter]::ToInt32($returnsArmBytes, $to) -eq 0xD2800BA8 -and
            [BitConverter]::ToInt32($returnsArmBytes, $to + 4) -eq 0xD4000001) { $to }
    })
    Check ($armExitBranches.Count -eq 3 -and $armExitBranches[0] -eq $armExitBranches[2]) 'AArch64 nested returns must use the same process exit shim'
    Write-Output 'PASS x64 and AArch64 nested returns reach the Linux exit shim'

    $routineSource = Join-Path $scratch 'routine-target.sabre'
    $routinePe = [IO.File]::ReadAllBytes((Join-Path $scratch 'routine-target.exe'))
    Check ([BitConverter]::ToUInt32($routinePe, 0xE4) -eq 24) 'PE unwind must have two entries'
    Check ([BitConverter]::ToString($routinePe, 0x207, 5) -ceq 'E8-09-00-00-00') 'Wrong PE routine call'
    Check ([BitConverter]::ToUInt32($routinePe, 0x1284) -eq 0x1015) 'Wrong PE entry unwind end'
    Check ([BitConverter]::ToUInt32($routinePe, 0x128C) -eq 0x1015) 'Wrong PE routine unwind start'

    $routineElf = Join-Path $scratch 'routine-target.elf'
    & $seed --native $routineSource $routineElf x86_64-linux
    Check ($LASTEXITCODE -eq 0) 'Linux x64 routine compilation failed'
    $routineX64 = [IO.File]::ReadAllBytes($routineElf)
    Check ([BitConverter]::ToString($routineX64, 0x207, 5) -ceq 'E8-09-00-00-00') 'Wrong Linux x64 routine call'
    Check ([BitConverter]::ToString($routineX64, 0x215, 7) -ceq '48-81-EC-A8-00-00-00') 'Linux exit shim overwrote the next procedure'

    $routineArmPath = Join-Path $scratch 'routine-target-arm64.elf'
    & $seed --native $routineSource $routineArmPath aarch64-linux
    Check ($LASTEXITCODE -eq 0) 'AArch64 routine compilation failed'
    $routineArm = [IO.File]::ReadAllBytes($routineArmPath)
    Check ([BitConverter]::ToInt32($routineArm, 0x208) -eq 0x94000004) 'Wrong AArch64 BL displacement'
    Check ([BitConverter]::ToInt32($routineArm, 0x218) -eq 0xD102C3FF) 'Wrong AArch64 callee frame'
    Check ([BitConverter]::ToInt32($routineArm, 0x21C) -eq 0xF90053FE) 'AArch64 callee must save its return address'
    Check ([BitConverter]::ToInt32($routineArm, 0x228) -eq 0xF94053FE) 'AArch64 callee must restore its return address'
    Check ([BitConverter]::ToInt32($routineArm, 0x230) -eq 0xD65F03C0) 'Wrong AArch64 return'
    Write-Output 'PASS routine branch fixups, Windows unwind ranges and Linux ABI shims'

    $argsSource = Join-Path $scratch 'routine-four-parameters.sabre'
    $argsX64Path = Join-Path $scratch 'four-parameters.elf'
    & $seed --native $argsSource $argsX64Path x86_64-linux
    Check ($LASTEXITCODE -eq 0) 'Linux x64 parameter compilation failed'
    $argsX64 = [BitConverter]::ToString([IO.File]::ReadAllBytes($argsX64Path), $codeStart, $overflowStub - $codeStart)
    foreach ($op in @('89-C7', '89-C6', '89-F8', '89-F0')) {
        Check ($argsX64.Contains($op)) "Missing SysV argument register move $op"
    }

    $argsArmPath = Join-Path $scratch 'four-parameters-arm64.elf'
    & $seed --native $argsSource $argsArmPath aarch64-linux
    Check ($LASTEXITCODE -eq 0) 'AArch64 parameter compilation failed'
    $argsArm = [IO.File]::ReadAllBytes($argsArmPath)
    $argsArmWords = @(for ($at = $codeStart; $at -lt $overflowStub; $at += 4) { [BitConverter]::ToInt32($argsArm, $at) })
    foreach ($register in @(1, 2, 3)) {
        Check ($argsArmWords -contains (0x2A0003E0 + $register)) "Missing outgoing W$register argument"
        Check ($argsArmWords -contains (0x2A0003E0 + ($register -shl 16))) "Missing incoming W$register argument"
    }
    Write-Output 'PASS SysV x64 and AArch64 integer argument register encoding'

    $initPe = [IO.File]::ReadAllBytes((Join-Path $scratch 'init-before-read.exe'))
    Check ([BitConverter]::ToString($initPe, 0x207, 5) -ceq 'B8-2A-00-00-00') 'An uninitialized declaration emitted a store'
    $initArmPath = Join-Path $scratch 'init-before-read-arm.elf'
    & $seed --native (Join-Path $scratch 'init-before-read.sabre') $initArmPath aarch64-linux
    Check ($LASTEXITCODE -eq 0) 'AArch64 initialized local compilation failed'
    $initArm = [IO.File]::ReadAllBytes($initArmPath)
    Check ([BitConverter]::ToInt32($initArm, 0x208) -eq 0x52800540) 'AArch64 uninitialized declaration emitted a store'
    Write-Output 'PASS definite initialization precedes the first physical store on x64 and AArch64'

    $windowsArm = Join-Path $scratch 'recursion-windows-arm.exe'
    & $seed --native (Join-Path $scratch 'routine-recursion.sabre') $windowsArm aarch64-windows
    Check ($LASTEXITCODE -eq 0) 'Windows ARM64 compilation failed'
    $winArmBytes = [IO.File]::ReadAllBytes($windowsArm)
    Check ($winArmBytes.Length -eq 5120 -and [BitConverter]::ToUInt16($winArmBytes, 0x44) -eq 0xAA64) 'Windows ARM64 must use a 5120-byte ARM64 PE image'
    Check ([BitConverter]::ToUInt32($winArmBytes, 0xE0) -eq 0x2080 -and [BitConverter]::ToUInt32($winArmBytes, 0xE4) -eq 24) 'ARM64 exception directory must describe entry, routine and trap fragments'
    Check ([BitConverter]::ToUInt32($winArmBytes, 0x178) -eq 0x200 -and [BitConverter]::ToUInt32($winArmBytes, 0x1284) -eq 0x2110) 'ARM64 .xdata must be mapped inside the image'
    Check ([BitConverter]::ToUInt32($winArmBytes, 0x1290) -eq 0x1FD0 -and [BitConverter]::ToUInt32($winArmBytes, 0x1294) -eq 0x2120) 'Missing ARM64 out-of-line trap unwind fragment'
    Check ([BitConverter]::ToUInt32($winArmBytes, 0x1320) -eq 0x0800000C -and [BitConverter]::ToInt32($winArmBytes, 0x1324) -eq 0xE495E1E5) 'Wrong ARM64 trap fragment unwind codes'
    $calleeStart = [BitConverter]::ToUInt32($winArmBytes, 0x1288) - 0xE00
    $calleeUnwind = [BitConverter]::ToUInt32($winArmBytes, 0x128C) - 0xE00
    $entryUnwind = [BitConverter]::ToUInt32($winArmBytes, 0x1310)
    $calleeHeader = [BitConverter]::ToUInt32($winArmBytes, $calleeUnwind)
    Check ($codeStart + 4 * ($entryUnwind -band 0x3FFFF) -eq $calleeStart) 'ARM64 entry range must end where the next procedure starts'
    Check (($entryUnwind -shr 18) -eq (0x08000000 -shr 18) -and ($calleeHeader -shr 18) -eq (0x08200000 -shr 18)) 'ARM64 routine should have one packed epilogue and entry none'
    foreach ($entry in @($codeStart, $calleeStart)) {
        Check ([BitConverter]::ToInt32($winArmBytes, $entry) -eq 0xA9B57BFD -and [BitConverter]::ToInt32($winArmBytes, $entry + 4) -eq 0x910003FD) 'ARM64 routine must create a chained 176-byte frame'
    }
    $epilogue = $calleeStart + 4 * ($calleeHeader -band 0x3FFFF) - 12
    Check ([BitConverter]::ToString($winArmBytes, $epilogue, 12) -ceq 'BF-03-00-91-FD-7B-CB-A8-C0-03-5F-D6') 'ARM64 epilogue must restore the frame and link register'
    $epilogueBranches = @(for ($at = $calleeStart; $at -lt $epilogue; $at += 4) {
        $word = [BitConverter]::ToInt32($winArmBytes, $at)
        if (($word -band 0xFC000000) -eq 0x14000000 -and $at + 4 * ($word -band 0x03FFFFFF) -eq $epilogue) { $at }
    })
    Check ($epilogueBranches.Count -ge 2) 'Both routine returns must use the declared ARM64 epilogue'
    $armEntryExit = $calleeStart - 4
    $armEntryBranch = [BitConverter]::ToInt32($winArmBytes, $armEntryExit)
    Check (($armEntryBranch -band 0xFC000000) -eq 0x14000000 -and $armEntryExit + 4 * ($armEntryBranch -band 0x03FFFFFF) -eq 0x11F0) 'ARM64 entry must branch to its process exit thunk'
    Check ([BitConverter]::ToString($winArmBytes, 0x11F0, 16) -ceq '90-0E-00-58-10-02-40-F9-00-02-3F-D6-00-00-20-D4') 'ARM64 exit thunk must load its relocated IAT address and call ExitProcess'
    Check ([BitConverter]::ToUInt32($winArmBytes, 0x128) -eq 0x2038 -and
        [Text.Encoding]::ASCII.GetString($winArmBytes, 0x124A, 11) -ceq 'ExitProcess' -and
        [Text.Encoding]::ASCII.GetString($winArmBytes, 0x1258, 12) -ceq 'KERNEL32.dll') 'ARM64 exit thunk requires the Kernel32 import and matching IAT entry'
    Check (([BitConverter]::ToUInt16($winArmBytes, 0x56) -band 1) -eq 0 -and
        ([BitConverter]::ToUInt16($winArmBytes, 0x9E) -band 0x160) -eq 0x160) 'Windows ARM64 PE must allow ASLR'
    Check ($winArmBytes[0x5A] -eq 1 -and $winArmBytes[0x5B] -eq 0) 'Windows ARM64 PE linker version'
    Check ([BitConverter]::ToUInt32($winArmBytes, 0x80) -eq 6 -and
        [BitConverter]::ToUInt32($winArmBytes, 0x88) -eq 6) 'Windows ARM64 PE OS and subsystem must use the loader-tested version fields'
    $armChecksum = [BitConverter]::ToUInt32($winArmBytes, 0x98)
    $sum = 0
    for ($offset = 0; $offset -lt $winArmBytes.Length; $offset += 2) {
        if ($offset -eq 0x98 -or $offset -eq 0x9A) { continue }
        $sum += [BitConverter]::ToUInt16($winArmBytes, $offset)
        $sum = ($sum -band 65535) + ($sum -shr 16)
    }
    $sum = ($sum -band 65535) + ($sum -shr 16)
    Check ($armChecksum -eq $sum + $winArmBytes.Length) 'Windows ARM64 PE checksum'
    Check ([BitConverter]::ToUInt32($winArmBytes, 0xF0) -eq 0x21D0 -and [BitConverter]::ToUInt32($winArmBytes, 0xF4) -eq 12 -and
        [BitConverter]::ToUInt32($winArmBytes, 0x13D0) -eq 0x2000 -and [BitConverter]::ToUInt32($winArmBytes, 0x13D4) -eq 12 -and
        [BitConverter]::ToUInt32($winArmBytes, 0x13D8) -eq 0xA1C0 -and [BitConverter]::ToUInt64($winArmBytes, 0x13C0) -eq 0x140002038) 'ARM64 base relocation must cover the preferred IAT address used by the thunk'
    Write-Output 'PASS Windows ARM64 PE headers, frame chaining, unwind ranges and shared exit'

    if ($ElfOutputDirectory) {
        Export-Cases $ElfOutputDirectory @('x86_64-linux', 'aarch64-linux')
    }
    if ($WindowsArmOutputDirectory) {
        Export-Cases $WindowsArmOutputDirectory @('aarch64-windows')
    }
} finally {
    $resolvedScratch = (Resolve-Path -LiteralPath $scratch).Path
    if ((Split-Path -Parent $resolvedScratch) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
