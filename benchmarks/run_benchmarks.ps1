# Runs the SABRE benchmark programs on the stage0 seed.
# Operating-system glue, not part of SABRE: it executes real programs and
# reports wall time. It never modifies the seed or the benchmark sources.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File benchmarks/run_benchmarks.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File benchmarks/run_benchmarks.ps1 -Runs 20
#
# Each benchmark returns its checksum as the process exit code; the expected
# value below comes from the program's arithmetic (documented in README.md).
# A benchmark fails on a wrong exit code, on unexpected output, or if the
# process cannot be started. The script exits 1 when any benchmark fails.
param(
    [ValidateRange(1, 1000)]
    [int]$Runs = 20
)

$ErrorActionPreference = 'Stop'

$root = Resolve-Path (Join-Path $PSScriptRoot '..')
$seed = Join-Path $root 'bootstrap\stage0\seed.exe'

if (-not (Test-Path $seed)) {
    throw "seed.exe not found at $seed. Generate it with: powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1"
}

# file = benchmark source, expect = exit code main gives (see README.md).
$benchmarks = @(
    @{ file = 'fib_recursive.sabre'; expect = 54120 },
    @{ file = 'gcd_pairs.sabre'; expect = 50000 },
    @{ file = 'array_sum_max.sabre'; expect = 544000029 },
    @{ file = 'nested_loops.sabre'; expect = 321169 },
    @{ file = 'variant_machine.sabre'; expect = 7047 },
    @{ file = 'record_chain.sabre'; expect = 185407 },
    @{ file = 'pattern_dispatch.sabre'; expect = 114 },
    @{ file = 'defer_scopes.sabre'; expect = 23915 }
)

function Get-Median([double[]]$values) {
    $sorted = @($values | Sort-Object)
    $n = $sorted.Count
    if ($n % 2 -eq 1) {
        return $sorted[($n - 1) / 2]
    }
    return ($sorted[($n / 2) - 1] + $sorted[$n / 2]) / 2
}

$failed = 0
foreach ($bench in $benchmarks) {
    $path = Join-Path $PSScriptRoot $bench.file
    if (-not (Test-Path $path)) {
        Write-Output ("FAIL  {0}: benchmark source missing" -f $bench.file)
        $failed++
        continue
    }

    $times = New-Object System.Collections.Generic.List[double]
    $failure = $null
    for ($i = 1; $i -le $Runs; $i++) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $raw = (& $seed $path 2>&1 | Out-String)
        $sw.Stop()

        $code = $LASTEXITCODE
        $out = $raw.TrimEnd("`r", "`n")
        if ($code -ne $bench.expect) {
            $failure = "run ${i}: expected exit $($bench.expect), got $code"
            break
        }
        if ($out -ne '') {
            $failure = "run ${i}: unexpected output [$out]"
            break
        }
        $times.Add($sw.Elapsed.TotalMilliseconds)
    }

    if ($null -ne $failure) {
        Write-Output ("FAIL  {0}: {1}" -f $bench.file, $failure)
        $failed++
        continue
    }

    $min = ($times | Measure-Object -Minimum).Minimum
    $median = Get-Median $times.ToArray()
    Write-Output ("PASS  {0}  runs={1}  min={2:N1} ms  median={3:N1} ms  exit={4}" -f `
            $bench.file, $Runs, $min, $median, $bench.expect)
}

Write-Output ''
if ($failed -ne 0) {
    Write-Output "$failed benchmark(s) failed"
    exit 1
}
Write-Output "all $($benchmarks.Count) benchmarks passed"
exit 0
