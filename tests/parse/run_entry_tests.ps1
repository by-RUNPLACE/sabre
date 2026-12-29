# Compile source in SABRE, assemble it and link with the SABRE PE/ELF writers.
# Run from the repository root with powershell -File tests/parse/run_entry_tests.ps1.
param([string]$ElfExecutionDirectory, [string]$WindowsArmExecutionDirectory, [switch]$RequireWasmEngine)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $root 'bootstrap/stage0/seed.exe'
$utf8 = [Text.UTF8Encoding]::new($false)

function Check($condition, [string]$description) {
    if (-not $condition) { throw $description }
}

function Check-CoverNotes($message, [int]$count) {
    if (-not $count) { return -not $message }
    return ($message -join "`n") -cmatch "^W3001: unreachable select arm at byte \d+(\nN3002: covered by arm at byte \d+){$count}$"
}

function Export-Entry([string]$directory, [string]$target, [string]$image, [int]$expected) {
    if (-not $directory) { return }
    $destination = Join-Path $directory $target
    $manifest = Join-Path $destination 'manifest.tsv'
    $name = Split-Path -Leaf $image
    $output = Join-Path $destination $name
    Check (Test-Path -LiteralPath $manifest -PathType Leaf) "$target manifest missing"
    Check (-not (Test-Path -LiteralPath $output)) "$target entry case already exists"
    Copy-Item -LiteralPath $image -Destination $output
    [IO.File]::AppendAllText($manifest, "$name`t$expected`n", $utf8)
}

function Has-BackEdge([byte[]]$code, [bool]$arm) {
    if ($arm) {
        for ($index = 0; $index + 4 -le $code.Length; $index += 4) {
            $word = [BitConverter]::ToUInt32($code, $index)
            if (($word -band 0xFE000000) -eq 0x16000000) {
                $destination = $index + 4 * (($word -band 0x03FFFFFF) - 0x04000000)
                if ($destination -ge 0 -and $destination -lt $index) { return $true }
            }
        }
    } else {
        for ($index = 0; $index + 5 -le $code.Length; $index++) {
            if ($code[$index] -eq 0xE9) {
                $destination = $index + 5 + [BitConverter]::ToInt32($code, $index + 1)
                if ($destination -ge 0 -and $destination -lt $index) { return $true }
            }
        }
    }
    return $false
}

function Test-WindowsEntry([string]$image, [string]$name, [int]$expected) {
    $process = Start-Process -FilePath $image -WindowStyle Hidden -PassThru
    try {
        if (-not $process.WaitForExit(5000)) {
            $process.Kill()
            $process.WaitForExit()
            throw "$name timed out"
        }
        Check ($process.ExitCode -eq $expected) "$name exited $($process.ExitCode), expected $expected"
    } finally {
        $process.Dispose()
    }
}

function Build-Entry([string]$target, [string]$name, [string]$source, [int]$expected, [switch]$RequireBackEdge, [int]$CoverNotes, [switch]$OnlyReturn, [int]$MinimumBytes, [string[]]$Modules) {
    $windows = $target.EndsWith('-windows')
    $binary = Join-Path $scratch "$target-$name.bin"
    $extension = if ($windows) { 'exe' } else { 'elf' }
    $image = Join-Path $scratch "compiler-$name.$extension"
    $message = & $seed $frontend --emit-entry $target $source $binary @Modules
    $diagnostics = Check-CoverNotes $message $CoverNotes
    Check ($LASTEXITCODE -eq 0 -and $diagnostics) "$target compiler diagnostic: $message"
    $linker = if ($windows) { $pe } else { Join-Path $root 'linker/src/elf_image.sabre' }
    $message = & $seed $linker $target $binary $image
    Check ($LASTEXITCODE -eq 0 -and -not $message) "$target linker diagnostic: $message"
    $code = [IO.File]::ReadAllBytes($binary)
    Check ($code.Length -ge $MinimumBytes) "$target $name did not emit the expected amount of code"
    if ($OnlyReturn) {
        $size = @{ 'x86_64-windows' = 6; 'aarch64-windows' = 12; 'x86_64-linux' = 15; 'aarch64-linux' = 20 }[$target]
        Check ($code.Length -eq $size) "$target $name includes unreachable instructions"
    }
    if ($RequireBackEdge) {
        Check (Has-BackEdge $code ($target.StartsWith('aarch64-'))) "$target $name lost its machine-code loop"
    }
    $bytes = [IO.File]::ReadAllBytes($image)
    $offset = if ($windows) { 512 } else { 176 }
    Check ([BitConverter]::ToString($code) -ceq [BitConverter]::ToString($bytes, $offset, $code.Length)) "$target linker changed the entry code"
    if ($target -eq 'x86_64-windows') {
        Test-WindowsEntry $image "$target $name" $expected
    } elseif ($windows) {
        Export-Entry $WindowsArmExecutionDirectory $target $image $expected
    } else {
        Export-Entry $ElfExecutionDirectory $target $image ($expected -band 255)
    }
    Write-Output "PASS $target $name compiled and linked"
}

function Build-PeEntry([string]$target, [string]$name, [string]$source, [int]$expected, [int]$frameCount, [string[]]$Modules) {
    $image = Join-Path $scratch "compiler-pe-$name.exe"
    $message = & $seed $frontend --emit-pe $target $source $image @Modules
    Check ($LASTEXITCODE -eq 0 -and -not $message) "$target $name PE diagnostic: $message"
    $bytes = [IO.File]::ReadAllBytes($image)
    $arm = $target -eq 'aarch64-windows'
    $machine = if ($arm) { 0xAA64 } else { 0x8664 }
    $sections = if ($frameCount) { 4 } else { 2 }
    Check ([BitConverter]::ToUInt16($bytes, 68) -eq $machine -and
        [BitConverter]::ToUInt16($bytes, 70) -eq $sections -and
        [BitConverter]::ToUInt32($bytes, 104) -eq 0x1000) "$target $name PE header"
    $exceptionRva = [BitConverter]::ToUInt32($bytes, 224)
    $exceptionSize = [BitConverter]::ToUInt32($bytes, 228)
    if ($frameCount) {
        $rowSize = if ($arm) { 8 } else { 12 }
        Check ($exceptionRva -eq 0x2000 -and $exceptionSize -eq $rowSize * $frameCount) "$target $name exception directory"
        Check ([Text.Encoding]::ASCII.GetString($bytes, 368, 6) -ceq '.pdata' -and
            [Text.Encoding]::ASCII.GetString($bytes, 408, 6) -ceq '.xdata') "$target $name unwind section names"
        $table = [BitConverter]::ToUInt32($bytes, 388)
        $info = [BitConverter]::ToUInt32($bytes, 428)
        $previousEnd = 0x1000
        for ($index = 0; $index -lt $frameCount; $index++) {
            $row = $table + $index * $rowSize
            $begin = [BitConverter]::ToUInt32($bytes, $row)
            Check ($begin -eq $previousEnd) "$target $name function table is contiguous"
            $first = 512 + $begin - 0x1000
            if ($arm) {
                $unwindRva = [BitConverter]::ToUInt32($bytes, $row + 4)
                Check ($unwindRva -eq 0x3000 + 8 * $index) "$target $name frame record location"
                $unwind = $info + 8 * $index
                $header = [BitConverter]::ToUInt32($bytes, $unwind)
                $length = 4 * ($header -band 0x3FFFF)
                Check (($header -band 0xFFFC0000L) -eq 0x08200000 -and
                    [BitConverter]::ToUInt32($bytes, $unwind + 4) -eq 0xE3E48BE1L) "$target $name frame unwind codes"
                Check ([BitConverter]::ToString($bytes, $first, 8) -ceq 'FD-7B-BA-A9-FD-03-00-91' -and
                    [BitConverter]::ToString($bytes, $first + $length - 12, 12) -ceq 'BF-03-00-91-FD-7B-C6-A8-C0-03-5F-D6') "$target $name frame instructions"
                $previousEnd = $begin + $length
            } else {
                $end = [BitConverter]::ToUInt32($bytes, $row + 4)
                Check ([BitConverter]::ToUInt32($bytes, $row + 8) -eq 0x3000 -and
                    [BitConverter]::ToString($bytes, $info, 8) -ceq '01-04-01-00-04-E2-00-00') "$target $name frame unwind codes"
                Check ([BitConverter]::ToString($bytes, $first, 4) -ceq '48-83-EC-78' -and
                    [BitConverter]::ToString($bytes, 512 + $end - 0x1000 - 5, 5) -ceq '48-83-C4-78-C3') "$target $name frame instructions"
                $previousEnd = $end
            }
        }
    } else {
        Check ($exceptionRva -eq 0 -and $exceptionSize -eq 0) "$target $name leaf exception directory"
    }
    if ($arm) { Export-Entry $WindowsArmExecutionDirectory $target $image $expected }
    else { Test-WindowsEntry $image "$target $name PE" $expected }
    Write-Output "PASS $target $name PE with $frameCount unwind entries"
}

function Reject-Program([string]$program, [string]$diagnostic, [string]$details = '*', [switch]$Wasm) {
    $source = Join-Path $scratch 'rejected.sabre'
    $output = Join-Path $scratch 'rejected.bin'
    [IO.File]::WriteAllText($source, $program, $utf8)
    $message = if ($Wasm) { & $seed $frontend --emit-wasm $source $output } else { & $seed $frontend --emit-entry x86_64-windows $source $output }
    Check ($LASTEXITCODE -eq 1 -and $message -like "${diagnostic}:$details") "expected $diagnostic for $program, got $message"
    Check (-not (Test-Path -LiteralPath $output)) 'rejected source produced entry code'
}

function Reject-Entry([string]$body, [string]$diagnostic, [string]$details = '*', [switch]$Wasm, [string]$Signature = '-> I32') {
    Reject-Program "unit main() $Signature { $body }" $diagnostic $details -Wasm:$Wasm
}

function Check-Program([string]$name, [string]$program, [string]$diagnostic, [int]$coverNotes, [string[]]$Modules) {
    $source = Join-Path $scratch 'checked.sabre'
    [IO.File]::WriteAllText($source, $program, $utf8)
    $before = @(Get-ChildItem -LiteralPath $scratch -File).Count
    $message = & $seed $frontend check $source @Modules
    if ($diagnostic) {
        Check ($LASTEXITCODE -eq 1 -and $message -like "${diagnostic}:*") "check $name expected $diagnostic, got $message"
    } else {
        Check ($LASTEXITCODE -eq 0 -and (Check-CoverNotes $message $coverNotes)) "check $name diagnostic: $message"
    }
    Check (@(Get-ChildItem -LiteralPath $scratch -File).Count -eq $before) "check $name created output"
    Write-Output "PASS check $name"
}

function Check-Entry([string]$name, [string]$body, [string]$diagnostic, [int]$coverNotes) {
    Check-Program $name "unit main() -> I32 { $body }" $diagnostic $coverNotes
}

function Verify-Wasm([string]$name, [string]$image, [string]$expected) {
    if ($engine) {
        $result = & $engine.Source -e $wasmProbe $image
        Check ($LASTEXITCODE -eq 0 -and $result -ceq $expected) "wasm32 $name returned $result, expected $expected"
        Write-Output "PASS wasm32 $name exported main produces $expected"
    } else {
        Write-Output "PASS wasm32 $name module bytes"
    }
}

function Build-Wasm([string]$name, [string]$source, [string]$expected, [byte[]]$opcodes) {
    $image = Join-Path $scratch "$name.wasm"
    $message = & $seed $frontend --emit-wasm $source $image
    Check ($LASTEXITCODE -eq 0 -and -not $message) "wasm32 $name diagnostic: $message"
    $bytes = [IO.File]::ReadAllBytes($image)
    Check ($bytes.Length -eq 35 + $opcodes.Length) "wasm32 $name module size"
    Check ([BitConverter]::ToString($bytes, 34, $opcodes.Length) -ceq [BitConverter]::ToString($opcodes)) "wasm32 $name instruction bytes"
    Verify-Wasm $name $image $expected
}

function Build-WasmRuntime([string]$name, [string]$source, [string]$expected, [int]$coverNotes, [int]$minimumBytes, [int]$functionCount, [string[]]$Modules) {
    $image = Join-Path $scratch "$name.wasm"
    $message = & $seed $frontend --emit-wasm $source $image @Modules
    $diagnostics = Check-CoverNotes $message $coverNotes
    Check ($LASTEXITCODE -eq 0 -and $diagnostics) "wasm32 $name diagnostic: $message"
    $bytes = [IO.File]::ReadAllBytes($image)
    Check ($bytes.Length -ge $minimumBytes) "wasm32 $name did not produce the expected module size"
    Check ([BitConverter]::ToString($bytes, 0, 8) -ceq '00-61-73-6D-01-00-00-00') "wasm32 $name module header"
    Check ([BitConverter]::ToString($bytes) -cmatch '02-10-7F-(01|0E)-7E-03-7F(-02-40){2,}-20-0B-0E') "wasm32 $name local groups and branch table"
    if ($functionCount) {
        Check ($bytes[8] -eq 1 -and $bytes[9] -lt 128 -and $bytes[10] -eq $functionCount) "wasm32 $name type count"
        $functions = 10 + $bytes[9]
        Check ($bytes[$functions] -eq 3 -and $bytes[$functions + 2] -eq $functionCount) "wasm32 $name function count"
    }
    Verify-Wasm $name $image $expected
}

$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
$engine = Get-Command -Name node -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
Check ($engine -or -not $RequireWasmEngine) 'Node.js is required to run the WebAssembly entry suite'
$scratch = Join-Path $tempRoot ('sabre-entry-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$frontend = Join-Path $scratch 'sabrec.sabre'
$pe = Join-Path $scratch 'sabre-pe.sabre'
# An independent engine runs the output. All compilation and encoding above
# are performed by the SABRE bundle.
$wasmProbe = @'
const { Worker } = require('node:worker_threads');
const worker = new Worker(`
    const { parentPort, workerData } = require('node:worker_threads');
    const bytes = require('node:fs').readFileSync(workerData);
    const instance = new WebAssembly.Instance(new WebAssembly.Module(bytes));
    try {
        parentPort.postMessage(instance.exports.main());
    } catch (error) {
        if (!(error instanceof WebAssembly.RuntimeError)) throw error;
        parentPort.postMessage('trap');
    }
`, { eval: true, workerData: process.argv[1] });
const timeout = setTimeout(() => process.exit(124), 5000);
worker.on('message', result => console.log(result));
worker.on('exit', code => {
    clearTimeout(timeout);
    process.exitCode = code;
});
'@
try {
    & (Join-Path $root 'bootstrap/stage0/bundle_frontend.ps1') -Output $frontend
    & (Join-Path $root 'bootstrap/stage0/bundle_pe_linker.ps1') -Output $pe
    $example = Join-Path $root 'examples/stage0/native_entry.sabre'
    $loop = Join-Path $root 'examples/stage0/native_entry_loop.sabre'
    $selection = Join-Path $root 'examples/stage0/native_entry_select.sabre'
    $boolean = Join-Path $root 'examples/stage0/native_entry_bool.sabre'
    $cleanup = Join-Path $root 'examples/stage0/native_entry_defer.sabre'
    $character = Join-Path $root 'examples/stage0/native_entry_char.sabre'
    $unsigned = Join-Path $root 'examples/stage0/native_entry_unsigned.sabre'
    $narrow = Join-Path $root 'examples/stage0/native_entry_narrow.sabre'
    $wide = Join-Path $root 'examples/stage0/native_entry_wide.sabre'
    $calls = Join-Path $root 'examples/stage0/check_routines.sabre'
    $tailCall = Join-Path $root 'examples/stage0/native_entry_tail_call.sabre'
    $recursion = Join-Path $root 'examples/stage0/entry_recursive_routines.sabre'
    $threeBytes = [char]0x7BB1
    $fourBytes = [char]::ConvertFromUtf32(0x1F9EA)
    $overflow = Join-Path $scratch 'overflow.sabre'
    $division = Join-Path $scratch 'division.sabre'
    $negative = Join-Path $scratch 'negative.sabre'
    $minRemainder = Join-Path $scratch 'minimum-remainder.sabre'
    [IO.File]::WriteAllText($overflow, 'unit main() -> I32 { value bad = -2147483648 / -1; give 42; }', $utf8)
    [IO.File]::WriteAllText($division, 'unit main() -> I32 { give 0x1234 % (5 - 5); }', $utf8)
    [IO.File]::WriteAllText($negative, 'unit main() -> I32 { give (~64 | (1 << 32)) >> 0; }', $utf8)
    [IO.File]::WriteAllText($minRemainder, 'unit main() -> I32 { give -2147483648 % -1; }', $utf8)
    $runtimeCases = @(
        @{ Name = 'runtime-add-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n = 2147483647; n += 1; give n;' }
        @{ Name = 'runtime-multiply'; Expected = 42; Body = 'change n = -7; n *= -6; give n;' }
        @{ Name = 'runtime-multiply-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n = -2147483648; n *= -1; give n;' }
        @{ Name = 'runtime-negate-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n = -2147483648; give -n;' }
        @{ Name = 'runtime-post-test'; Expected = 42; Body = 'change n: I32; repeat { n = 41; skip; } until true; give n + 1;' }
        @{ Name = 'runtime-stop'; Expected = 42; Body = 'change n: I32; repeat { value inner = 42; n = inner; stop; } give n;' }
        @{ Name = 'runtime-shadow'; Expected = 42; Body = 'change n = 40; { change n = 0; n += 1; } n += 2; give n;' }
        @{ Name = 'select-binding'; Expected = 42; Body = 'value n = -41; select n { 41 => { give 1; } n => { give -n + 1; } }' }
        @{ Name = 'select-terminating-arm'; Expected = 42; Body = 'change n: I32; select 2 { 1 => { give 0; } _ => { n = 42; } } give n;' }
        @{ Name = 'select-minimum'; Expected = 42; Body = 'value n = -2147483648; select n { -2147483648 => { give 42; } _ => { give 0; } }' }
        @{ Name = 'select-covered-arm'; Expected = 42; CoverNotes = 1; Body = 'change n: I32; select 1 { 1 => { n = 42; } 0x1 => {} _ => { give 0; } } give n;' }
        @{ Name = 'select-covered-stop'; Expected = 42; CoverNotes = 1; Body = 'change n: I32; repeat { select 1 { _ => { n = 42; stop; } 1 => { stop; } } } give n;' }
        @{ Name = 'select-post-test-skip'; Expected = 42; Body = 'change n: I32; repeat { select 1 { 1 => { n = 42; skip; } _ => { n = 0; } } } until true; give n;' }
        @{ Name = 'select-scrutinee-trap'; Expected = 5; WasmResult = 'trap'; Body = 'value n = 2147483647; select n + 1 { _ => { give 42; } }' }
        @{ Name = 'guard-short-and'; Expected = 42; Body = 'value n = 2147483647; repeat n != 2147483647 && n + 1 > n { give 0; } give 42;' }
        @{ Name = 'guard-short-or'; Expected = 42; Body = 'value n = 2147483647; repeat n == 2147483647 || n + 1 > n { give 42; } give 0;' }
        @{ Name = 'guard-trap-on-right'; Expected = 5; WasmResult = 'trap'; Body = 'value n = 2147483647; repeat n == 0 || n + 1 > n { give 42; } give 0;' }
        @{ Name = 'guard-init-through-stop'; Expected = 42; Body = 'change n: I32; repeat !(false || false) { n = 42; stop; } give n;' }
        @{ Name = 'guard-post-test'; Expected = 42; Body = 'change n = 40; repeat { n += 1; } until !(n < 42 && true); give n;' }
        @{ Name = 'runtime-divide'; Expected = 42; Body = 'change n = -42; give n / -1;' }
        @{ Name = 'runtime-nested-divide'; Expected = 42; Body = 'change n = -50; give 35 - (n / 7);' }
        @{ Name = 'runtime-divide-assignment'; Expected = 42; Body = 'change n = -84; n /= -2; give n;' }
        @{ Name = 'runtime-divide-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n = -2147483648; n /= -1; give n;' }
        @{ Name = 'runtime-divide-zero'; Expected = 4; WasmResult = 'trap'; Body = 'change n = 0; give 42 / n;' }
        @{ Name = 'runtime-remainder-zero'; Expected = 4; WasmResult = 'trap'; Body = 'change n = 0; give 42 % n;' }
        @{ Name = 'runtime-minimum-remainder'; Expected = 0; Body = 'change n = -2147483648; give n % -1;' }
        @{ Name = 'runtime-remainder-assignment'; Expected = 42; Body = 'change n = -47; n %= 7; give 47 + n;' }
        @{ Name = 'runtime-left-shift'; Expected = 42; Body = 'change n = 1; give 40 + (n << 33);' }
        @{ Name = 'runtime-left-shift-assignment'; Expected = 42; Body = 'change n = 42; n <<= 32; give n;' }
        @{ Name = 'runtime-right-shift-assignment'; Expected = -42; Body = 'change n = -84; n >>= -31; give n;' }
        @{ Name = 'runtime-right-shift'; Expected = -42; Body = 'change n = -84; give n >> 33;' }
        @{ Name = 'dead-after-return'; Expected = 42; OnlyReturn = $true; Body = 'give 42; give 9 / 0;' }
        @{ Name = 'dead-post-test'; Expected = 42; OnlyReturn = $true; Body = 'repeat { give 42; } until (9 / 0) == 0;' }
        @{ Name = 'dead-after-stop'; Expected = 42; Body = 'change n: I32; repeat { n = 42; stop; n = 0; } give n;' }
        @{ Name = 'constant-false-loop'; Expected = 42; Body = 'change n: I32; repeat false { give n; } give 42;' }
        @{ Name = 'bool-annotation'; Expected = 42; Body = 'value ready: Bool = true; repeat ready { give 42; } give 0;' }
        @{ Name = 'bool-from-comparison'; Expected = 42; Body = 'change n = 7; value ready = n == 7; repeat ready { give 42; } give 0;' }
        @{ Name = 'bool-initialize'; Expected = 42; Body = 'change ready: Bool; repeat { ready = true; } until ready; give 42;' }
        @{ Name = 'bool-equality'; Expected = 42; Body = 'value ready = false; change n = 1; repeat (n == 0) == ready { give 42; } give 0;' }
        @{ Name = 'bool-order'; Expected = 42; Body = 'repeat false < true { give 42; } give 0;' }
        @{ Name = 'bool-shadow'; Expected = 42; Body = 'value n = 42; { value n: Bool = false; repeat n { give 0; } } give n;' }
        @{ Name = 'bool-select-binding'; Expected = 42; Body = 'select false { ready => { repeat !ready { give 42; } give 0; } }' }
        @{ Name = 'bool-select-expression'; Expected = 42; Body = 'change n = 6; select n == 6 { false => { give 0; } true => { give 42; } }' }
        @{ Name = 'bool-select-covered'; Expected = 42; CoverNotes = 2; Body = 'change n: I32; select true { false => { n = 0; } true => { n = 42; } _ => {} } give n;' }
        @{ Name = 'runtime-long-entry'; Expected = 42; MinimumBytes = 337; Body = ('change n = -12;' + (' n += 2;' * 27) + ' give n;') }
        @{ Name = 'runtime-large-entry'; Expected = 42; MinimumBytes = 512; WasmMinimumBytes = 1024; Body = ('change n = -34;' + (' n += 2;' * 38) + ' give n;') }
        @{ Name = 'defer-lifo'; Expected = 42; Body = 'change n = 0; { defer { n *= 2; } defer { n += 1; } n = 20; } give n;' }
        @{ Name = 'defer-return-value'; Expected = 42; Body = 'change n = 2; defer { n = 17 + (n / 2); } give n + 40;' }
        @{ Name = 'defer-return-trap'; Expected = 5; WasmResult = 'trap'; Body = 'change n = 2147483647; defer { n += 1; } give 42;' }
        @{ Name = 'defer-skip-initializes'; Expected = 42; Body = 'change n: I32; repeat { defer { n = 42; } skip; } until n == 42; give n;' }
        @{ Name = 'defer-select-binding'; Expected = 42; Body = 'change n: I32; select 42 { answer => { defer { n = answer; } } } give n;' }
        @{ Name = 'defer-capture-at-exit'; Expected = 42; Body = 'change n: I32; change result = 0; { defer { result = n; } n = 42; } give result;' }
        @{ Name = 'defer-nesting'; Expected = 42; Body = 'change n = 39; { defer { defer { n += 2; } n += 1; } } give n;' }
        @{ Name = 'defer-lexical-capture'; Expected = 42; Body = 'change n = 0; value earlier = 40; { defer { n = earlier + 2; } value earlier = 0; } give n;' }
        @{ Name = 'defer-sibling-return'; Expected = 42; Body = 'defer { value scratch = 0; } value result = 42; select 2 { 1 => { give result; } _ => { give result; } }' }
        @{ Name = 'unsafe-scope-defer'; Expected = 42; Body = 'change n = 40; unsafe { defer { n += 2; } } give n;' }
        @{ Name = 'eight-live-locals'; Expected = 42; Body = 'change a = 1; change b = 2; change c = 3; change d = 4; change e = 5; change f = 6; change g = 7; change h = 8; give a + b + c + d + e + f + g + h + 6;' }
        @{ Name = 'extended-bool-local'; Expected = 42; Body = 'value a = 1; value b = 2; value c = 3; value d = 4; change ready = false; ready = true; repeat ready { give a + b + c + d + 32; } give 0;' }
        @{ Name = 'extended-compound-local'; Expected = 42; Body = 'change a = 1; value b = 2; value c = 3; value d = 4; change result = 84; result /= (b + 0); result <<= 32; give result;' }
        @{ Name = 'extended-cleanup-local'; Expected = 42; Body = 'value a = 1; value b = 2; value c = 3; value d = 4; change result: I32; { defer { result = 42; } } give result;' }
        @{ Name = 'extended-pattern-binding'; Expected = 42; Body = 'value a = 1; value b = 2; value c = 3; value d = 4; select 42 { result => { give result; } }' }
        @{ Name = 'unit-implicit-fallthrough'; Expected = 0; Signature = ''; Body = 'change n = 40; n += 2;' }
        @{ Name = 'unit-give'; Expected = 0; Signature = '-> Unit'; Body = 'give;' }
        @{ Name = 'unit-expression-give'; Expected = 0; Signature = '-> ()'; Body = 'give ();' }
        @{ Name = 'unit-cleanup-fallthrough'; Expected = 5; WasmResult = 'trap'; Signature = '-> Unit'; Body = 'change n = 2147483647; defer { n += 1; }' }
        @{ Name = 'unit-before-dead-code'; Expected = 0; OnlyReturn = $true; Signature = ''; Body = 'give; change n = 2147483647; n += 1;' }
        @{ Name = 'unit-local-result'; Expected = 0; Signature = '-> Unit'; Body = 'value empty = (); give empty;' }
        @{ Name = 'unit-local-cleanup'; Expected = 0; Signature = '-> ()'; Body = 'change empty: Unit; { defer { empty = (); } } give empty;' }
        @{ Name = 'unit-pattern-binding'; Expected = 0; Signature = ''; Body = 'value empty = (); select empty { matched => { give matched; } }' }
        @{ Name = 'unit-equality'; Expected = 42; Body = 'repeat () == () { give 42; } give 0;' }
        @{ Name = 'char-scalar-order'; Expected = 42; Body = "repeat '$threeBytes' == '\u{7bb1}' && '$fourBytes' == '\u{1f9ea}' && '$threeBytes' < '$fourBytes' { give 42; } give 0;" }
        @{ Name = 'char-pattern-binding'; Expected = 42; Body = "change marker: Char = 'A'; marker = '\n'; select marker { scalar => { repeat scalar == '\u{a}' { give 42; } give 0; } }" }
        @{ Name = 'char-cleanup-initialization'; Expected = 42; Body = "change marker: Char; { defer { marker = '\0'; } } select marker { '\0' => { give 42; } _ => { give 0; } }" }
        @{ Name = 'char-maximum-scalar'; Expected = 42; Body = "repeat '\u{10ffff}' > '\u{d7ff}' { give 42; } give 0;" }
        @{ Name = 'char-covered-escape'; Expected = 42; CoverNotes = 1; Body = "select 'A' { 'A' => { give 42; } '\u{41}' => { give 1; } _ => { give 0; } }" }
        @{ Name = 'u32-context-order'; Expected = 42; Body = 'value n: U32 = 2147483652; repeat 2147483651 < n && n > 0 && 2147483652 >= n { give 42; } give 0;' }
        @{ Name = 'u32-context-arithmetic'; Expected = 42; Body = 'value a: U32 = 0x80000000; value b = 41 + a; give ((b | 2) ^ a) as I32 - 1;' }
        @{ Name = 'u32-high-multiply'; Expected = 42; Body = 'change n: U32 = 1431655765; n *= 3; n >>= 26; give n as I32 - 21;' }
        @{ Name = 'u32-add-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: U32 = 0xFFFFFFFF; n += 1; give 42;' }
        @{ Name = 'u32-subtract-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: U32 = 0; n -= 1; give 42;' }
        @{ Name = 'u32-multiply-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: U32 = 0xFFFFFFFF; n *= n; give 42;' }
        @{ Name = 'u32-negate-zero'; Expected = 42; Body = 'value zero: U32 = 0; give (-zero) as I32 + 42;' }
        @{ Name = 'u32-negate-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'value n: U32 = 1; value bad = -n; give 42;' }
        @{ Name = 'u32-divide'; Expected = 42; Body = 'change n: U32 = 0xFFFFFFFF; n /= 100000000; give n as I32;' }
        @{ Name = 'u32-remainder'; Expected = 42; Body = 'value n: U32 = 0x80000000; give ((n % 2147483606) as I32);' }
        @{ Name = 'u32-divide-zero'; Expected = 4; WasmResult = 'trap'; Body = 'change n: U32 = 42; n /= 0; give 0;' }
        @{ Name = 'u32-remainder-zero'; Expected = 4; WasmResult = 'trap'; Body = 'value n: U32 = 0; give ((42 % n) as I32);' }
        @{ Name = 'u32-nested-divide'; Expected = 42; Body = 'value n: U32 = 0xFFFFFFFF; value answer: U32 = 11 + (n / 137000000); give answer as I32;' }
        @{ Name = 'u32-extended-local'; Expected = 42; Body = 'value a = 1; value b = 2; value c = 3; value d = 4; change n: U32 = 0xFFFFFFFF; n %= 100000000; n >>= 22; give (n as I32) + a + b + c + d + 10;' }
        @{ Name = 'u32-masked-shift'; Expected = 42; Body = 'value n: U32 = 0xA8000000; value count: U32 = 58; give ((n >> count) as I32);' }
        @{ Name = 'u32-unsigned-negation-as-cast'; Expected = -1; Body = 'value n = (-1) as U32; give n as I32;' }
        @{ Name = 'u32-pattern-covered'; Expected = 42; CoverNotes = 1; Body = 'value n: U32 = 0xFFFFFFFF; select n { 4294967295 => { give 42; } 0xFFFFFFFF => { give 1; } _ => { give 0; } }' }
        @{ Name = 'u32-pattern-binding'; Expected = 42; Body = 'value n: U32 = 0x80000000; select n { bits => { give (bits >> 31) as I32 + 41; } }' }
        @{ Name = 'u32-char-cast'; Expected = 42; Body = "value scalar = '\u{1f9ea}' as U32; value marker = scalar as Char; repeat marker == '\u{1f9ea}' { give 42; } give 0;" }
        @{ Name = 'u32-char-maximum'; Expected = 42; Body = "value scalar: U32 = 0x10ffff; repeat (scalar as Char) == '\u{10ffff}' { give 42; } give 0;" }
        @{ Name = 'u32-char-after-surrogates'; Expected = 42; Body = "value scalar: U32 = 0xe000; repeat (scalar as Char) == '\u{e000}' { give 42; } give 0;" }
        @{ Name = 'u32-char-surrogate-low'; Expected = 7; WasmResult = 'trap'; Body = 'value scalar: U32 = 0xd800; value invalid = scalar as Char; give 42;' }
        @{ Name = 'u32-char-surrogate-high'; Expected = 7; WasmResult = 'trap'; Body = 'value scalar: U32 = 0xdfff; value invalid = scalar as Char; give 42;' }
        @{ Name = 'u32-char-over-maximum'; Expected = 7; WasmResult = 'trap'; Body = 'value scalar: U32 = 0x110000; value invalid = scalar as Char; give 42;' }
        @{ Name = 'u32-char-high-bit'; Expected = 7; WasmResult = 'trap'; Body = 'value scalar: U32 = 0xFFFFFFFF; value invalid = scalar as Char; give 42;' }
        @{ Name = 'u32-char-short-circuit'; Expected = 42; Body = "value invalid: U32 = 0xd800; repeat true || (invalid as Char) == 'a' { give 42; } give 0;" }
        @{ Name = 'i8-minimum-literal'; Expected = 42; Body = 'value n: I8 = -0x80; give (n as I32) + 170;' }
        @{ Name = 'i8-signed-order'; Expected = 42; Body = 'value n: I8 = -1; repeat n < 0 && -128 <= n { give 42; } give 0;' }
        @{ Name = 'i8-shift-signed'; Expected = 42; Body = 'value n: I8 = -86; give ((n >> -7) as I32) + 85;' }
        @{ Name = 'i8-subtract-underflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: I8 = -128; n -= 1; give 42;' }
        @{ Name = 'i8-division-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: I8 = -128; n /= -1; give 42;' }
        @{ Name = 'i8-minimum-remainder'; Expected = 42; Body = 'value n: I8 = -128; give ((n % -1) as I32) + 42;' }
        @{ Name = 'i8-narrow-cast'; Expected = 42; Body = 'value n: U16 = 0xffea; value s = n as I8; give -(s as I32) + 20;' }
        @{ Name = 'i16-left-shift-wrap'; Expected = 42; Body = 'value n: I16 = 0x4015; give ((n << 1) as I32) + 32768;' }
        @{ Name = 'i16-add-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: I16 = 32767; n += 1; give 42;' }
        @{ Name = 'i16-negation-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'value n: I16 = -32768; give (-n) as I32;' }
        @{ Name = 'i16-narrow-cast'; Expected = 42; Body = 'value n: U32 = 0xFFFFFFFF; value s = n as I16; give (s as I32) + 43;' }
        @{ Name = 'u8-add-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: U8 = 255; n += 1; give 42;' }
        @{ Name = 'u8-complement'; Expected = 42; Body = 'value n: U8 = 213; give (~n) as I32;' }
        @{ Name = 'u8-inferred-cast-width'; Expected = 42; Body = 'value k = 300 as U8; value result = k - 2; give result as I32;' }
        @{ Name = 'u8-count-from-u16'; Expected = 42; Body = 'value count: U16 = 18; change n: U8 = 168; n >>= count; give n as I32;' }
        @{ Name = 'u8-pattern-coverage'; Expected = 42; CoverNotes = 1; Body = 'value n: U8 = 255; select n { 255 => { give 42; } 0xff => { give 0; } _ => { give 1; } }' }
        @{ Name = 'i16-pattern-binding'; Expected = 42; Body = 'value n: I16 = -32768; select n { 0 => { give 0; } result => { give (result as I32) + 32810; } }' }
        @{ Name = 'u16-unsigned-order'; Expected = 42; Body = 'value n: U16 = 65535; repeat 32767 < n && n <= 65535 { give 42; } give 0;' }
        @{ Name = 'u16-valid-high-product'; Expected = 42; Body = 'change n: U16 = 21845; n *= 3; n >>= 10; give (n as I32) - 21;' }
        @{ Name = 'u16-multiply-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: U16 = 65535; n *= n; give 42;' }
        @{ Name = 'u16-subtract-underflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: U16 = 0; n -= 1; give 42;' }
        @{ Name = 'u16-divide'; Expected = 42; Body = 'change n: U16 = 65520; n /= 1560; give n as I32;' }
        @{ Name = 'u16-extended-slot'; Expected = 42; Body = 'value a = 1; value b = 2; value c = 3; value d = 4; change n: U16 = 0xAA00; n >>= 10; give n as I32;' }
        @{ Name = 'narrow-unsigned-negation'; Expected = 5; WasmResult = 'trap'; Body = 'value n: U8 = 2; value invalid = -n; give 42;' }
        @{ Name = 'narrow-unsigned-zero-pattern'; Expected = 42; Body = 'value n: U8 = 0; select n { -0 => { give 42; } _ => { give 0; } }' }
        @{ Name = 'i64-minimum-literal'; Expected = 42; Body = 'value n: I64 = -9223372036854775808; give ((n + 42) as I32);' }
        @{ Name = 'i64-context-order'; Expected = 42; Body = 'value n: I64 = 0x10000002a; repeat 4294967296 < n && n <= 4294967338 { give 42; } give 0;' }
        @{ Name = 'i64-signed-widening'; Expected = 42; Body = 'value n: I16 = -7; value w = n as I64; repeat w == -7 { give 42; } give 0;' }
        @{ Name = 'i64-unsigned-widening'; Expected = 42; Body = 'value n: U32 = 0xffffffff; value w = n as I64; repeat w == 4294967295 { give 42; } give 0;' }
        @{ Name = 'i64-signed-multiply'; Expected = 42; Body = 'change n: I64 = -4294967296; n *= -42; give ((n >> 32) as I32);' }
        @{ Name = 'i64-multiply-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: I64 = -9223372036854775808; n *= -1; give 42;' }
        @{ Name = 'i64-multiply-zero'; Expected = 42; Body = 'change n: I64 = -9223372036854775808; n *= 0; give (n as I32) + 42;' }
        @{ Name = 'i64-add-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: I64 = 9223372036854775807; n += 1; give 42;' }
        @{ Name = 'i64-subtract-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: I64 = -9223372036854775808; n -= 1; give 42;' }
        @{ Name = 'i64-negate-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'value n: I64 = -9223372036854775808; give (-n) as I32;' }
        @{ Name = 'i64-negate'; Expected = 42; Body = 'value n: I64 = -180388626432; give ((-n >> 32) as I32);' }
        @{ Name = 'i64-divide'; Expected = 42; Body = 'value n: I64 = -4294967296; value m = n / 2; give ((m >> 30) as I32) + 44;' }
        @{ Name = 'i64-divide-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: I64 = -9223372036854775808; n /= -1; give 42;' }
        @{ Name = 'i64-minimum-remainder'; Expected = 42; Body = 'change n: I64 = -9223372036854775808; n %= -1; give (n as I32) + 42;' }
        @{ Name = 'i64-remainder-sign'; Expected = 42; Body = 'value n: I64 = -4294967338; give -((n % 4294967296) as I32);' }
        @{ Name = 'i64-divide-zero'; Expected = 4; WasmResult = 'trap'; Body = 'change n: I64 = 42; n /= 0; give 42;' }
        @{ Name = 'i64-pattern-minimum'; Expected = 42; Body = 'value n: I64 = -9223372036854775808; select n { -0x8000000000000000 => { give 42; } _ => { give 0; } }' }
        @{ Name = 'u64-maximum-pattern'; Expected = 42; CoverNotes = 1; Body = 'value n: U64 = 18446744073709551615; select n { 0xffff_ffff_ffff_ffff => { give 42; } 18446744073709551615 => { give 1; } _ => { give 0; } }' }
        @{ Name = 'u64-pattern-bit-width'; Expected = 42; Body = 'value n: U64 = 2147483648; select n { 2147483648 => { give 42; } _ => { give 0; } }' }
        @{ Name = 'u64-unsigned-order'; Expected = 42; Body = 'value n: U64 = 0x8000000000000000; repeat n > 0 && n < 18446744073709551615 { give 42; } give 0;' }
        @{ Name = 'u64-add-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: U64 = 0xffffffffffffffff; n += 1; give 42;' }
        @{ Name = 'u64-subtract-underflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: U64 = 0; n -= 1; give 42;' }
        @{ Name = 'u64-positive-high-multiply'; Expected = 42; Body = 'change n: U64 = 6148914691236517205; n *= 3; n >>= 58; give (n as I32) - 21;' }
        @{ Name = 'u64-multiply-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'change n: U64 = 0x8000000000000000; n *= 2; give 42;' }
        @{ Name = 'u64-nested-multiply'; Expected = 42; Body = 'value n: U64 = 0x100000002; value r: U64 = 0x200000000 + (n * 21); select r { 0x170000002a => { give 42; } _ => { give 0; } }' }
        @{ Name = 'u64-divide'; Expected = 42; Body = 'change n: U64 = 0xa800000000000000; n /= 0x0400000000000000; give n as I32;' }
        @{ Name = 'u64-nested-divide'; Expected = 42; Body = 'value n: U64 = 0xa800000000000000; value r: U64 = 0x100000000 + (n / 0x0400000000000000); select r { 0x10000002a => { give 42; } _ => { give 0; } }' }
        @{ Name = 'u64-remainder'; Expected = 42; Body = 'value n: U64 = 0x800000000000002a; give ((n % 0x8000000000000000) as I32);' }
        @{ Name = 'u64-remainder-zero'; Expected = 4; WasmResult = 'trap'; Body = 'value n: U64 = 0; give ((42 % n) as I32);' }
        @{ Name = 'u64-extended-local-shift'; Expected = 42; Body = 'value a = 0; value b = 0; value c = 0; value d = 0; change n: U64 = 0xa800000000000000; n >>= 58; give n as I32;' }
        @{ Name = 'u64-count-truncation'; Expected = 42; Body = 'value count: U64 = 0x100000021; change n = 21; n <<= count; give n;' }
        @{ Name = 'u64-count-extension'; Expected = 42; Body = 'value count: I8 = -61; change n: U64 = 0x1500000000000000; n <<= count; n >>= 58; give n as I32;' }
        @{ Name = 'u64-narrow-then-sign-extend'; Expected = 42; Body = 'value n: U64 = 0x12340000000000d6; value low = n as I8; value signed = low as I64; give (-signed) as I32;' }
        @{ Name = 'wide-same-width-reinterpret'; Expected = 42; Body = 'value n: U64 = 0xffffffffffffffff; value signed = n as I64; give (signed as I32) + 43;' }
        @{ Name = 'u64-complement'; Expected = 42; Body = 'value n: U64 = 0xffffffffffffffd5; give (~n) as I32;' }
        @{ Name = 'u64-negate-overflow'; Expected = 5; WasmResult = 'trap'; Body = 'value n: U64 = 0x8000000000000000; value invalid = -n; give 42;' }
        @{ Name = 'routine-mixed-argument-order'; Expected = 42; Program = 'routine increment(n: I32) -> I32 { give n + 1; } routine weight(left: I32, right: I32, tail: I32) -> I32 { give left * 10 + right + tail; } unit main() -> I32 { give weight(right: increment(0), 4, tail: increment(0)); }' }
        @{ Name = 'routine-arguments-evaluate-in-source-order'; Expected = 4; WasmResult = 'trap'; Program = 'routine zero() -> I32 { give 1 / 0; } routine overflow() -> I32 { give 2147483647 + 1; } routine join(first: I32, second: I32) -> I32 { give first + second; } unit main() -> I32 { give join(second: zero(), first: overflow()); }' }
        @{ Name = 'routine-wide-two-live-temporaries'; Expected = 42; Program = 'routine wide() -> U64 { give 0x100000015; } unit main() -> I32 { value n: U64 = wide() + (0x100000000 + wide()); select n { 0x30000002a => { give 42; } _ => { give 0; } } }' }
        @{ Name = 'routine-narrow-and-wide-temporaries'; Expected = 42; Program = 'routine wide() -> U64 { give 0x10000000a; } unit main() -> I32 { give 20 + ((0x20000000c + wide()) as I32); }' }
        @{ Name = 'routine-lexical-isolation'; Expected = 42; Program = 'routine combine(n: I32) -> I32 { change total = 0; repeat n > total { total += 1; } give total; } unit main() -> I32 { value n = 20; give n + combine(22); }' }
        @{ Name = 'routine-branches-and-ignorable-arguments'; Expected = 42; Program = 'routine pick(left: Bool, blank: Unit) -> I32 { select left { true => { give 20; } false => { give 22; } } } unit empty() -> Unit { give (); } unit main() -> I32 { give pick(true, empty()) + pick(blank: (), left: false); }' }
        @{ Name = 'routine-isolated-defer'; Expected = 42; Program = 'routine increment(count: I32) -> I32 { give count + 1; } routine audit() -> Unit { change count = 41; defer { select count { 42 => {} _ => { value failed = 1 / 0; } } } defer { count = increment(count); } give; } unit main() -> I32 { change count = 0; defer { audit(); count += 1; } give 42; }' }
        @{ Name = 'routine-defer-preserves-wide-result'; Expected = 42; Program = 'routine increment(n: I32) -> I32 { give n + 1; } routine next() -> U64 { change count = 41; defer { count = increment(count); } give 0x10000002a; } unit main() -> I32 { value n = next(); select n { 0x10000002a => { give 42; } _ => { give 0; } } }' }
        @{ Name = 'routine-unreachable-recursive-call'; Expected = 42; Program = 'routine answer() -> I32 { give 42; give answer(); } unit main() -> I32 { give answer(); }' }
        @{ Name = 'routine-warning-once'; Expected = 42; CoverNotes = 1; Program = 'routine half(ready: Bool) -> I32 { select ready { _ => { give 21; } true => { give 0; } } } unit main() -> I32 { give half(true) + half(false); }' }
        @{ Name = 'routine-tail-arguments-before-rebinding'; Expected = 42; Program = 'routine rotate(a: I32, b: I32, n: I32) -> I32 { select n { 0 => { give a; } _ => { give rotate(b: a, a: b, n: n - 1); } } } unit main() -> I32 { give rotate(20, 42, 1); }' }
        @{ Name = 'routine-tail-unit-many-iterations'; Expected = 42; Program = 'routine visit(n: I32) -> Unit { select n { 0 => { give; } _ => { give visit(n - 1); } } } unit main() -> I32 { visit(60000); give 42; }' }
        @{ Name = 'routine-tail-reentry-after-scope-cleanup'; Expected = 42; Program = 'routine next(n: I32) -> I32 { change result = n; { defer { result += 1; } } select result { 42 => { give result; } _ => { give next(result); } } } unit main() -> I32 { give next(39); }' }
    )
    foreach ($case in $runtimeCases) {
        $case.Path = Join-Path $scratch ($case.Name + '.sabre')
        $signature = '-> I32'
        if ($case.ContainsKey('Signature')) { $signature = $case.Signature }
        $program = if ($case.ContainsKey('Program')) { $case.Program } else { "unit main() $signature { $($case.Body) }" }
        [IO.File]::WriteAllText($case.Path, $program, $utf8)
    }
    foreach ($target in @('x86_64-windows', 'aarch64-windows', 'x86_64-linux', 'aarch64-linux')) {
        Build-Entry $target entry $example 42
        Build-Entry $target checked-overflow $overflow 5
        Build-Entry $target zero-divisor $division 4
        Build-Entry $target signed-result $negative -65
        Build-Entry $target minimum-remainder $minRemainder 0
        Build-Entry $target runtime-loop $loop 42 -RequireBackEdge
        Build-Entry $target runtime-select $selection 42
        Build-Entry $target bool-select-exhaustive $boolean 42
        Build-Entry $target defer-stop-initializes $cleanup 42
        Build-Entry $target char-pattern-example $character 42
        Build-Entry $target u32-shift-example $unsigned 42
        Build-Entry $target narrow-shift-example $narrow 42
        Build-Entry $target wide-shift-example $wide 42
        Build-Entry $target named-routine-example $calls 42
        Build-Entry $target tail-routine-example $tailCall 42 -RequireBackEdge
        foreach ($case in $runtimeCases) {
            Build-Entry $target $case.Name $case.Path $case.Expected -CoverNotes ([int]$case.CoverNotes) -OnlyReturn:([bool]$case.OnlyReturn) -MinimumBytes ([int]$case.MinimumBytes)
        }
    }
    $minimum = Join-Path $scratch 'minimum.sabre'
    [IO.File]::WriteAllText($minimum, 'unit main() -> I32 { give -2147483648; }', $utf8)
    Build-Wasm 'entry' $example '42' ([byte[]]@(65, 42))
    Build-Wasm 'minimum' $minimum '-2147483648' ([byte[]]@(65, 128, 128, 128, 128, 120))
    Build-Wasm 'signed-result' $negative '-65' ([byte[]]@(65, 191, 127))
    Build-Wasm 'minimum-remainder' $minRemainder '0' ([byte[]]@(65, 0))
    Build-Wasm 'checked-overflow' $overflow 'trap' ([byte[]]@(0))
    Build-Wasm 'zero-divisor' $division 'trap' ([byte[]]@(0))
    Build-WasmRuntime 'runtime-loop' $loop '42'
    Build-WasmRuntime 'runtime-select' $selection '42'
    Build-WasmRuntime 'bool-select-exhaustive' $boolean '42'
    Build-WasmRuntime 'defer-stop-initializes' $cleanup '42'
    Build-WasmRuntime 'char-pattern-example' $character '42'
    Build-WasmRuntime 'u32-shift-example' $unsigned '42'
    Build-WasmRuntime 'narrow-shift-example' $narrow '42'
    Build-WasmRuntime 'wide-shift-example' $wide '42'
    Build-WasmRuntime 'named-routine-example' $calls '42'
    Build-WasmRuntime 'tail-routine-example' $tailCall '42'
    foreach ($case in $runtimeCases) {
        $expected = [string]$case.Expected
        if ($case.WasmResult) { $expected = $case.WasmResult }
        Build-WasmRuntime $case.Name $case.Path $expected ([int]$case.CoverNotes) ([int]$case.WasmMinimumBytes)
    }
    Build-WasmRuntime 'recursive-fibonacci' $recursion '42' 0 0 2
    $linuxTargets = @('x86_64-linux', 'aarch64-linux')
    $windowsTargets = @('x86_64-windows', 'aarch64-windows')
    foreach ($target in $linuxTargets) { Build-Entry $target 'recursive-fibonacci' $recursion 42 }
    foreach ($target in $windowsTargets) {
        Build-PeEntry $target 'leaf' $example 42 0
        Build-PeEntry $target 'recursive-fibonacci' $recursion 42 2
    }
    $functions = @(
        @{ Name = 'mutual-recursion'; Count = 3; Result = '42'; Program = 'routine even(n: I32) -> Bool { select n { 0 => { give true; } _ => { give odd(n - 1); } } } routine odd(n: I32) -> Bool { select n { 0 => { give false; } _ => { give even(n - 1); } } } unit main() -> I32 { select even(14) && odd(7) { true => { give 42; } false => { give 0; } } }' }
        @{ Name = 'recursive-wide-return-with-cleanup'; Count = 2; Result = '42'; Program = 'routine step(n: I32, total: U64) -> U64 { change count = n; defer { count += 1; } select n { 0 => { give total; } _ => { give 1 + step(total: total + 1, n: n - 1); } } } unit main() -> I32 { value total = step(3, 0x100000024); select total { 0x10000002a => { give 42; } _ => { give 0; } } }' }
        @{ Name = 'recursive-unit-parameters'; Count = 2; Result = '42'; Program = 'routine run(n: I32, blank: Unit) -> Unit { select n { 0 => { give blank; } _ => { run(blank: (), n: n - 1); give blank; } } } unit main() -> I32 { run(7, ()); give 42; }' }
        @{ Name = 'recursive-deferred-call-preserves-outer-value'; Count = 3; Result = '42'; Program = 'routine audit(n: I32) -> Unit { defer {} select n { 0 => { give; } _ => { audit(n - 1); give; } } } routine result() -> U64 { defer { audit(2); } give 0x10000002a; } unit main() -> I32 { select result() { 0x10000002a => { give 42; } _ => { give 0; } } }' }
        @{ Name = 'recursive-trap-with-pending-cleanup'; Count = 2; Result = 'trap'; Status = 4; Program = 'routine step(n: I32) -> I32 { defer {} select n { 0 => { give 42 / 0; } _ => { give step(n - 1); } } } unit main() -> I32 { give step(7); }' }
        @{ Name = 'recursive-overflow'; Count = 2; Result = 'trap'; Status = 5; Program = 'routine sum(n: I32) -> I32 { select n { 0 => { give 2147483647; } _ => { give sum(n - 1) + 1; } } } unit main() -> I32 { give sum(2); }' }
        @{ Name = 'separate-functions-preserve-live-locals'; Count = 2; Result = '42'; Program = 'routine f(a: I32, b: I32, c: I32, d: I32) -> I32 { give a + b + c + d; } unit main() -> I32 { value w = 38; value x = 1; value y = 1; value z = 2; give f(w, x, y, z); }' }
    )
    foreach ($case in $functions) {
        $path = Join-Path $scratch ($case.Name + '.sabre')
        [IO.File]::WriteAllText($path, $case.Program, $utf8)
        Build-WasmRuntime $case.Name $path $case.Result 0 0 $case.Count
        $status = if ($case.ContainsKey('Status')) { $case.Status } else { [int]$case.Result }
        foreach ($target in $linuxTargets) { Build-Entry $target $case.Name $path $status }
        foreach ($target in $windowsTargets) { Build-PeEntry $target $case.Name $path $status $case.Count }
    }
    $moduleExamples = Join-Path $root 'examples/stage0/modules'
    $moduleMain = Join-Path $moduleExamples 'main.sabre'
    $moduleFacade = Join-Path $moduleExamples 'facade.sabre'
    $moduleMath = Join-Path $moduleExamples 'math.sabre'
    $moduleFiles = @($moduleFacade, $moduleMath)
    $parityMain = Join-Path $scratch 'parity-main.sabre'
    $parityLibrary = Join-Path $scratch 'parity-math.sabre'
    [IO.File]::WriteAllText($parityMain, 'unit parity; use parity.math; expose routine even(n: I32) -> Bool { select n { 0 => { give true; } _ => { give math.odd(n - 1); } } } unit main() -> I32 { select even(6) && math.odd(5) { true => { give 42; } false => { give 0; } } }', $utf8)
    [IO.File]::WriteAllText($parityLibrary, 'unit parity.math; expose use parity as root; expose routine odd(n: I32) -> Bool { select n { 0 => { give false; } _ => { give root.even(n - 1); } } }', $utf8)
    foreach ($target in ($windowsTargets + $linuxTargets)) {
        Build-Entry $target 'module-reexports' $moduleMain 42 -Modules $moduleFiles
    }
    foreach ($target in $windowsTargets) {
        Build-PeEntry $target 'module-mutual-recursion' $parityMain 42 3 -Modules @($parityLibrary)
    }
    foreach ($target in $linuxTargets) {
        Build-Entry $target 'module-mutual-recursion' $parityMain 42 -Modules @($parityLibrary)
    }
    Build-WasmRuntime 'module-reexports' $moduleMain '42' 0 0 1 -Modules $moduleFiles
    Build-WasmRuntime 'module-mutual-recursion' $parityMain '42' 0 0 3 -Modules @($parityLibrary)

    Check-Program 'module header after a declaration' 'routine constant() -> I32 { give 42; } unit late.header;' ''
    Check-Program 'module reexports and mixed sources' ([IO.File]::ReadAllText($moduleMain)) '' -Modules $moduleFiles
    Check-Program 'module missing import' 'unit root; use nowhere;' 'E2010'
    Check-Program 'module duplicate header' 'unit first; unit second;' 'E2012'
    Check-Program 'module duplicate path across files' 'unit sabre.examples.modules.math;' 'E2012' -Modules @($moduleMath)
    Check-Program 'module duplicate alias' 'use sabre.examples.modules.math as m; use sabre.examples.modules.math as m;' 'E2013' -Modules @($moduleMath)
    Check-Program 'module private routine' 'use sabre.examples.modules.math; routine inspect_call() -> U64 { give math.add(40, 2); }' 'E2014' -Modules @($moduleMath)
    Check-Program 'module unknown named parameter' 'use sabre.examples.modules.math; routine inspect_call() -> U64 { give math.combine(unknown: 2, base: 40); }' 'E2001' -Modules @($moduleMath)
    Reject-Program 'routine left() -> I32 { give right(); } routine right() -> I32 { give left(); } unit main() -> I32 { give left(); }' 'E5001'
    Reject-Program 'routine next(n: I32) -> I32 { select n { 0 => { give 42; } _ => { give 1 + next(n - 1); } } } unit main() -> I32 { give next(1); }' 'E5001'
    Reject-Program 'routine next(n: I32) -> I32 { defer {} select n { 0 => { give 42; } _ => { give next(n - 1); } } } unit main() -> I32 { give next(1); }' 'E5001'
    foreach ($useWasm in @($false, $true)) {
        Reject-Program 'routine other() -> I32 { give local; } unit main() -> I32 { value local = 42; give other(); }' 'E2001' -Wasm:$useWasm
        Reject-Program 'routine unused() -> I32 { give false; } unit main() -> I32 { give 42; }' 'E3001' -Wasm:$useWasm
        Reject-Program 'routine f(a: I32, b: I32, c: I32, d: I32) -> I32 { give a; } unit main() -> I32 { value w = 1; value x = 2; value y = 3; value z = 4; value extra = 5; give f(w, x, y, z); }' 'E5009' -Wasm:$useWasm
    }
    Reject-Entry 'give 2147483648;' 'E3001'
    Reject-Entry 'value n: U32 = 42; give n;' 'E3001'
    Reject-Entry 'value n: Array<I32> = 42; give n;' 'E3001'
    Reject-Entry 'give missing + (1 / 0);' 'E2001'
    Reject-Entry 'value n = 1; value n = 2; give n;' 'E2015'
    Reject-Entry 'give 1 == (1 / 0);' 'E3001'
    Reject-Entry 'value n = 1;' 'E5001'
    Reject-Entry 'value n = 40; n += 2; give n;' 'E4004'
    Reject-Entry 'change n: I32; repeat false { n = 42; } give n;' 'E4024'
    Reject-Entry 'change n: I32; n += 42; give n;' 'E4024'
    Reject-Entry 'select 1 { -2147483648 => { give 0; } }' 'E3003' '*I32*uncovered value -2147483647*'
    Reject-Entry 'select 1 { true => { give 0; } }' 'E3001'
    Reject-Entry 'select 1 { -2147483649 => { give 0; } _ => { give 42; } }' 'E3001'
    Reject-Entry 'change n: I32; select 1 { 1 => { n = 42; } _ => {} } give n;' 'E4024'
    Reject-Entry 'select 1 { n => { n = 42; give n; } }' 'E4004'
    Reject-Entry 'select 1 { n => { value n = 42; give n; } }' 'E2015'
    Reject-Entry 'select 1 { n => {} } give n;' 'E2001'
    Reject-Entry 'select 1 { _ => { give 42; } 1 => { give missing; } }' 'E2001'
    Reject-Entry 'repeat false && 1 { give 0; } give 42;' 'E3001'
    Reject-Entry 'repeat true || missing == 0 { give 42; }' 'E2001'
    Reject-Entry 'change n: I32; repeat !(true && true) { n = 42; } give n;' 'E4024'
    Reject-Entry 'give 42; give missing;' 'E2001'
    Reject-Entry 'repeat false { give missing; } give 42;' 'E2001'
    Reject-Entry 'repeat { give 42; } until 1;' 'E3001'
    Reject-Entry 'value ready: Bool = 1; give 42;' 'E3001'
    Reject-Entry 'value n: I32 = false; give n;' 'E3001'
    Reject-Entry 'change ready: Bool; repeat ready { give 42; } give 0;' 'E4024'
    Reject-Entry 'value ready: Bool = true; ready = false; give 42;' 'E4004'
    Reject-Entry 'change ready: Bool = true; ready += false; give 42;' 'E3001'
    Reject-Entry 'repeat true == 1 { give 42; } give 0;' 'E3001'
    Reject-Entry 'value n = 1; repeat n { give 42; } give 0;' 'E3001'
    Reject-Entry 'select true { true => { give 42; } }' 'E3003' '*Bool*uncovered value false*'
    Reject-Entry 'select false { false => { give 42; } }' 'E3003' '*Bool*uncovered value true*'
    Reject-Entry 'select true { 1 => { give 0; } _ => { give 42; } }' 'E3001'
    Reject-Entry 'select true { ready => { ready = false; give 42; } }' 'E4004'
    Reject-Entry ('change n = 0;' + (' n += 1;' * 43) + ' give n;') 'E5009'
    Reject-Entry ('change n = 0;' + (' n += 1;' * 43) + ' give n;') 'E5009' -Wasm
    Reject-Entry 'change n: I32; give n;' 'E4024' -Wasm
    Reject-Entry 'repeat false && 1 { give 0; } give 42;' 'E3001' -Wasm
    Reject-Entry 'select true { true => { give 42; } }' 'E3003' '*Bool*uncovered value false*' -Wasm
    Reject-Entry 'defer { n = 42; } change n = 0; give n;' 'E2001'
    Reject-Entry 'change n: I32; { defer { value copy = n; } } give 42;' 'E4024'
    Reject-Entry 'change n: I32; defer { n = 42; } give n;' 'E4024'
    Reject-Entry 'defer { give 42; } give 0;' 'E5001'
    Reject-Entry 'give 1;' 'E3001' -Signature '-> Unit'
    Reject-Entry 'give ();' 'E3001'
    Reject-Entry 'give;' 'E3001'
    Reject-Entry 'give true;' 'E3001' -Signature '-> Bool'
    Reject-Entry 'give 1;' 'E3001' -Signature '-> Unit' -Wasm
    Reject-Entry 'change empty: Unit; give empty;' 'E4024' -Signature '-> Unit'
    Reject-Entry 'select () { true => { give 42; } _ => { give 0; } }' 'E3001'
    Reject-Entry "repeat 'A' == 65 { give 42; } give 0;" 'E3001'
    Reject-Entry "change marker: Char = 'A'; marker += 1; give 42;" 'E3001'
    Reject-Entry "select '\0' { '\0' => { give 42; } }" 'E3003' '*Char*uncovered scalar value 1*'
    Reject-Entry 'value n: U32 = 4294967296; give 42;' 'E3001'
    Reject-Entry 'value n: U32 = 0xFFFFFFFFFFFFFFFFFFFF; give 42;' 'E3001'
    Reject-Entry 'value n: U32 = 1; value m: I32 = 1; repeat n == m { give 42; } give 0;' 'E3001'
    Reject-Entry 'value n: U32 = 1; give (n as Bool) as I32;' 'E3001'
    Reject-Entry 'value marker = 65 as Char; give 42;' 'E3001'
    Reject-Entry "give 'A' as I32;" 'E3001'
    Reject-Entry 'value n: U32 = 0; select n { 0 => { give 42; } }' 'E3003' '*U32*uncovered value 1*'
    Reject-Entry 'value n: U32 = 0; select n { 4294967296 => { give 0; } _ => { give 42; } }' 'E3001'
    Reject-Entry 'change n: U32; n *= 1; give n as I32;' 'E4024' -Wasm
    Reject-Entry 'value n: I8 = -129; give 42;' 'E3001'
    Reject-Entry 'value n: I8 = 128; give 42;' 'E3001'
    Reject-Entry 'value n: I16 = 32768; give 42;' 'E3001'
    Reject-Entry 'value n: U8 = 256; give 42;' 'E3001'
    Reject-Entry 'value n: U16 = 65536; give 42;' 'E3001'
    Reject-Entry 'value n: I8 = 1; value k: U8 = 1; give (n + k) as I32;' 'E3001'
    Reject-Entry "value n: U16 = 65; repeat (n as Char) == 'A' { give 42; } give 0;" 'E3001'
    Reject-Entry 'value n: I8 = 0; select n { -128 => { give 42; } }' 'E3003' '*I8*uncovered value -127*'
    Reject-Entry 'value n: U16 = 0; select n { 0 => { give 42; } }' 'E3003' '*U16*uncovered value 1*'
    Reject-Entry 'value n: U8 = 0; select n { -1 => { give 0; } _ => { give 42; } }' 'E3001'
    Reject-Entry 'value n: I64 = 9223372036854775808; give 42;' 'E3001'
    Reject-Entry 'value n: I64 = -9223372036854775809; give 42;' 'E3001'
    Reject-Entry 'value n: U64 = 18446744073709551616; give 42;' 'E3001'
    Reject-Entry 'value n: U64 = 0x1ffffffffffffffff; give 42;' 'E3001'
    Reject-Entry 'value n: I64 = 42; give n;' 'E3001'
    Reject-Entry 'value n: I64 = 0; select n { -9223372036854775808 => { give 42; } }' 'E3003' '*I64*uncovered value -9223372036854775807*'
    Reject-Entry 'value n: U64 = 0; select n { 0 => { give 42; } }' 'E3003' '*U64*uncovered value 1*'
    $never = Join-Path $scratch 'defer-never.sabre'
    $neverBin = Join-Path $scratch 'defer-never.bin'
    [IO.File]::WriteAllText($never, 'unit main() -> I32 { change n = 0; defer { repeat { n = 1; } } give 42; }', $utf8)
    $message = & $seed $frontend --emit-entry x86_64-windows $never $neverBin
    Check ($LASTEXITCODE -eq 0 -and -not $message) "diverging defer: $message"
    $neverCode = [IO.File]::ReadAllBytes($neverBin)
    Check ((Has-BackEdge $neverCode $false) -and $neverCode -notcontains 0xC3) 'diverging defer must loop without returning'
    Write-Output 'PASS diverging cleanup omits the unreachable return'
    Reject-Entry 'change a = 1; change b = 2; change c = 3; change d = 4; change e = 5; change f = 6; change g = 7; change h = 8; change i = 9; give i;' 'E5009'
    Write-Output 'PASS semantic and unsupported entry errors preserve the output path'

    $bindings = (0..61 | ForEach-Object { "value n${_} = 1;" }) -join ' '
    Check-Entry '62 source locals' "$bindings give n61;"
    Check-Entry 'semantic local limit' "$bindings value extra = 1; give extra;" 'E5009'
    Check-Entry 'nested expression beyond register count' 'value n: I64 = 6; give (n + (n + (n + (n + (n + (n + n)))))) as I32;'
    Check-Entry 'body beyond assembler record count' ('change n = 0;' + (' n += 1;' * 43) + ' give n;')
    Check-Entry 'valid program with a runtime trap' 'change n: U8 = 255; n += 1; give 42;'
    Check-Entry 'definite initialization' 'change n: U64; give n as I32;' 'E4024'
    Check-Entry 'immutable binding' 'value n: I64 = 1; n = 42; give n as I32;' 'E4004'
    Check-Entry 'cleanup initializes a binding' 'change n: I64; { defer { n = 42; } } give n as I32;'
    Check-Entry 'dead code still checks types' 'give 42; give false;' 'E3001'
    Check-Entry 'match coverage warning' 'select true { false => { give 0; } true => { give 42; } _ => {} }' -coverNotes 2
    Check-Program 'forward named calls and Bool result' ([IO.File]::ReadAllText((Join-Path $root 'examples/stage0/check_routines.sabre')))
    Check-Program 'library without a main' 'unit demo.numbers; expose routine copy(n: U16) -> U16 { give n; }'
    Check-Program 'self-recursive signature' 'routine count(n: U16) -> U16 { repeat n > 0 { give count(n - 1); } give n; }'
    Check-Program 'mutually recursive signatures' 'routine even(n: I16) -> Bool { repeat n == 0 { give true; } give odd(n - 1); } routine odd(n: I16) -> Bool { repeat n == 0 { give false; } give even(n - 1); }'
    Check-Program 'Unit call as statement and return value' 'routine useValue(n: I64) { give; } routine relay() -> Unit { give useValue(42); } unit main() { relay(); }'
    Check-Program 'named arguments mixed with positionals' 'routine merge(a: I64, b: Bool) -> I64 { give a; } unit main() -> I32 { give merge(b: true, 42) as I32; }'
    Check-Program 'missing argument' 'routine f(n: I32) -> I32 { give n; } unit main() -> I32 { give f(); }' 'E3028'
    Check-Program 'extra argument' 'routine f(n: I32) -> I32 { give n; } unit main() -> I32 { give f(42, 1); }' 'E3028'
    Check-Program 'wrong argument type' 'routine f(n: U64) -> U64 { give n; } unit main() -> I32 { give f(true) as I32; }' 'E3001'
    Check-Program 'unknown routine' 'unit main() -> I32 { give missing(); }' 'E2001'
    Check-Program 'argument checking follows source order' 'routine f(a: I32, b: Bool) -> I32 { give a; } unit main() -> I32 { give f(missing, 1); }' 'E2001'
    Check-Program 'unknown named argument' 'routine f(n: I32) -> I32 { give n; } unit main() -> I32 { give f(other: 42); }' 'E2001'
    Check-Program 'duplicate named argument' 'routine f(a: I32, b: I32) -> I32 { give a + b; } unit main() -> I32 { give f(a: 1, a: 2); }' 'E2015'
    Check-Program 'routine shadowed by scalar local' 'routine f() -> I32 { give 42; } unit main() -> I32 { value f = 1; give f(); }' 'E3001'
    Check-Program 'duplicate routine name' 'routine f() {} routine f() {}' 'E2015'
    Check-Program 'duplicate parameter name' 'routine f(n: I32, n: I32) {}' 'E2015'
    Check-Program 'missing return path' 'routine f(n: Bool) -> I32 { repeat n { give 42; } }' 'E3001'
    Check-Program 'invalid body of an unused routine' 'routine unused() -> Bool { give 42; } unit main() -> I32 { give 0; }' 'E3001'
    Check-Program 'borrow parameter outside current subset' 'routine f(borrow n: I32) {}' 'E5001'
} finally {
    $resolvedScratch = (Resolve-Path -LiteralPath $scratch).Path
    if ((Split-Path -Parent $resolvedScratch) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
