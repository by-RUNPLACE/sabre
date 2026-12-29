# Run with: powershell -NoProfile -ExecutionPolicy Bypass -File tests/assembler/run_asm_tests.ps1
# Assemble textual x64 and ARM64 programs with SABRE, link ELF and check bytes.
param([string]$ExecutionDirectory)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = Join-Path $root 'bootstrap/stage0/seed.exe'
$bundle = Join-Path $root 'bootstrap/stage0/bundle_assembler.ps1'
$linker = Join-Path $root 'linker/src/elf_image.sabre'
$utf8 = [Text.UTF8Encoding]::new($false)

function Check($condition, [string]$description) {
    if (-not $condition) { throw $description }
}

function Check-Bytes([string]$architecture, [string]$source, [string]$expected) {
    $binary = Join-Path $scratch "$architecture.bin"
    $message = & $seed $assembler $architecture $source $binary
    Check ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $binary)) "$architecture assembly failed: $message"
    $bytes = [IO.File]::ReadAllBytes($binary)
    Check ([BitConverter]::ToString($bytes).Replace('-', '') -ceq $expected) "$architecture instruction bytes differ"
    return ,$bytes
}

function Check-Executable([string]$architecture, [int]$machine, [string]$example, [string]$expected, [string]$name = 'assembler-exit42.elf') {
    $target = "$architecture-linux"
    $code = Check-Bytes $architecture (Join-Path $root "examples/assembler/$example") $expected
    $image = Join-Path $scratch "$target.elf"
    & $seed $linker $target (Join-Path $scratch "$architecture.bin") $image
    Check ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $image)) "$target link failed"
    $bytes = [IO.File]::ReadAllBytes($image)
    Check ([BitConverter]::ToUInt16($bytes, 18) -eq $machine) "$target wrong ELF machine"
    Check ([BitConverter]::ToUInt64($bytes, 24) -eq 0x4000B0) "$target wrong ELF entry"
    Check ([BitConverter]::ToUInt64($bytes, 96) -eq 176 + $code.Length) "$target load segment has the wrong extent"
    Check ([BitConverter]::ToString($bytes, 176, $code.Length).Replace('-', '') -ceq $expected) "$target linker changed the machine code"

    if ($ExecutionDirectory) {
        $destination = Join-Path $ExecutionDirectory $target
        $manifest = Join-Path $destination 'manifest.tsv'
        Check (Test-Path -LiteralPath $manifest -PathType Leaf) "$target execution manifest missing"
        $output = Join-Path $destination $name
        Check (-not (Test-Path -LiteralPath $output)) "$target assembly fixture already exists"
        Copy-Item -LiteralPath $image -Destination $output
        [IO.File]::AppendAllText($manifest, "$name`t42`n", $utf8)
    }
    Write-Output "PASS $target assemble and link $example"
}

function Check-Rejection([string]$name, [string]$target, [string]$source, [string]$diagnostic) {
    $inputFile = Join-Path $scratch "$name.sasm"
    $output = Join-Path $scratch "$name.bin"
    [IO.File]::WriteAllText($inputFile, $source, $utf8)
    $message = (& $seed $assembler $target $inputFile $output | Out-String).Trim()
    Check ($LASTEXITCODE -eq 1 -and $message.StartsWith($diagnostic + ':')) "$name diagnostic was '$message'"
    Check (-not (Test-Path -LiteralPath $output)) "$name left an output file"
    Write-Output "PASS $name rejected with $diagnostic"
}

$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
$scratch = Join-Path $tempRoot ('sabre-asm-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$assembler = Join-Path $scratch 'sabre-asm.sabre'
try {
    & $bundle -Output $assembler
    Check-Executable 'x86_64' 62 'exit42-x64.sasm' 'E90B00000048B82A00000000000000C3E8F0FFFFFF4889C748B83C000000000000000F05'
    Check-Executable 'x86_64' 62 'stack-x64.sasm' '488D6424F049B82A000000000000004C89442408488B7C2408488D64241048B83C000000000000000F05' 'assembler-x64-stack.elf'
    Check-Executable 'x86_64' 62 'arithmetic-x64.sasm' 'B858FFFFFF41B8FCFFFFFF9941F7F84189C1B92000000041D3E141C1C10841C1C90848B8ACFFFFFFFFFFFFFF49B8FEFFFFFFFFFFFFFF489949F7F8410FAFC141BABA0600004429D0BA0000000041B80100000041F7F0C1E80048C1F8004089C7B83C0000000F05' 'assembler-x64-arithmetic.elf'
    Check-Executable 'x86_64' 62 'call-frame-x64.sasm' 'E92E000000554889E54154415549BC130000000000000049BD1700000000000000E806000000415D415C5DC34C89E04C01E8C3E8CDFFFFFF4889C748B83C000000000000000F05' 'assembler-x64-call-frame.elf'
    Check-Executable 'x86_64' 62 'memory-width-x64.sasm' '488D6424F049B82A000000785634124C8944240841B807000000448944240C408B7C2408408B44240CB9070000004039C80F8405000000BF00000000488D642410B83C0000000F05' 'assembler-x64-memory-width.elf'
    Check-Executable 'x86_64' 62 'spill-xmm-x64.sasm' '488D6424F049B82A00000078563412664D0F6EE0664C0F7E64240866480F6E5C240866480F7EDF4C39C70F840A00000048BF0000000000000000488D642410B83C0000000F05' 'assembler-x64-xmm-spill.elf'
    Check-Executable 'aarch64' 183 'exit42-arm64.sasm' '03000014400580D2C0035FD6FEFFFF97A80B80D2010000D4'
    Check-Executable 'aarch64' 183 'conditional-arm64.sasm' '000080D2C10080D2E20080D2230080D2010100B40000028B210003CBC1FFFFB5440580D21F0004EB40000054200080D2A80B80D2010000D4' 'assembler-arm64-conditional.elf'
    Check-Executable 'aarch64' 183 'stack-arm64.sasm' 'FF4300D1410580D2E10700F9E00740F9FF430091A80B80D2010000D4' 'assembler-arm64-stack.elf'
    Check-Executable 'aarch64' 183 'arithmetic-arm64.sasm' '011580D2820080D2230CC21A2408C29A657C029B8694021B6720C61AE724DF9AE728DF1AE02CDF9AA80B80D2010000D4' 'assembler-arm64-arithmetic.elf'
    Check-Executable 'aarch64' 183 'wide-arm64.sasm' 'E1FFBF5241FF9F72E2008052237C229B240580927F0004EB01020054E1FFBF52C1FF9F72237CA29BC400C0D2E4FFBFF244FE9FF27F0004EB010100548546821266B99DD2E6FFBFF2BF0006EB61000054400580D202000014000080D2A80B80D2010000D4' 'assembler-arm64-wide.elf'
    Check-Executable 'aarch64' 183 'call-frame-arm64.sasm' '0F000014FD7BBFA9FD03009103000094FD7BC1A8C0035FD6FF4300D161028052E2028052E10B01292300C0D2E3134129FF4300916000048BC0035FD6F2FFFF97A80B80D2010000D4' 'assembler-arm64-call-frame.elf'
    Check-Executable 'aarch64' 183 'memory-width-arm64.sasm' 'FF4300D1E1FF9F52A179B572E10300B962028052E2130039E2028052E20F0079E3134039E40F4079E50340B96000048B3F0005EB40000054000080D2FF430091A80B80D2010000D4' 'assembler-arm64-memory-width.elf'

    $numbers = Join-Path $scratch 'numbers.sasm'
    $numericSource = "mov r14, -9223372036854775808`r`nmov r15, 0x7fff_ffff_ffff_ffff`rmov r8, 0b10_10`nmov r9, 0o52`nret // final comment"
    [IO.File]::WriteAllText($numbers, $numericSource, $utf8)
    Remove-Item -LiteralPath (Join-Path $scratch 'x86_64.bin')
    $null = Check-Bytes 'x86_64' $numbers '49BE000000000000008049BFFFFFFFFFFFFFFF7F49B80A0000000000000049B92A00000000000000C3'
    Write-Output 'PASS x86_64 signed literals, all bases, comments and mixed line endings'

    $memory = Join-Path $scratch 'memory.sasm'
    [IO.File]::WriteAllText($memory, "mov r9, [r13]`nlea r11, [r12 + 128]`nmov [rbp - 129], r15", $utf8)
    $null = Check-Bytes 'x86_64' $memory '4D8B4D004D8D9C24800000004C89BD7FFFFFFF'
    Write-Output 'PASS x86_64 SIB, REX, zero displacement and signed disp32'

    $vectorMemory = Join-Path $scratch 'vector-memory.sasm'
    [IO.File]::WriteAllText($vectorMemory, "movq xmm15, [r13]`nmovq [r12 + 128], xmm8`nmovq [rbp - 129], xmm7", $utf8)
    $null = Check-Bytes 'x86_64' $vectorMemory '664D0F6E7D00664D0F7E84248000000066480F7EBD7FFFFFFF'
    Write-Output 'PASS x86_64 MOVQ between XMM registers and full-width addressed memory'

    $registers = Join-Path $scratch 'registers.sasm'
    [IO.File]::WriteAllText($registers, "mov r15d, 0xffff_ffff`ntest r15d, r15d`nimul r8, r15", $utf8)
    $null = Check-Bytes 'x86_64' $registers '41BFFFFFFFFF4585FF4D0FAFC7'
    Write-Output 'PASS x86_64 register widths, immediate bit patterns, and extended registers'

    $stackAdjustment = Join-Path $scratch 'stack-adjustment.sasm'
    [IO.File]::WriteAllText($stackAdjustment, "sub rsp, 120`nadd rsp, 120`nadd r12, -128", $utf8)
    $null = Check-Bytes 'x86_64' $stackAdjustment '4883EC784883C4784983C480'
    Write-Output 'PASS x86_64 stack adjustment and sign-extended immediates'

    $wide = Join-Path $scratch 'wide.sasm'
    [IO.File]::WriteAllText($wide, "movz x30, #0xabcd, #48`nmovk x30, #0x1234, lsl #32`nmovn wzr, #65535, #16`numull xzr, wzr, w0`nsmull x17, w30, wzr", $utf8)
    $null = Check-Bytes 'aarch64' $wide 'BE79F5D29E46C2F2FFFFBF12FF7FA09BD17F3F9B'
    Write-Output 'PASS aarch64 move-wide upper halfwords and long multiplication with zero registers'

    $pairs = Join-Path $scratch 'pairs.sasm'
    [IO.File]::WriteAllText($pairs, "stp x0, x1, [sp, #-512]`nldp x2, x3, [sp, #504]`nstp wzr, wzr, [sp, #-256]`nldp w0, w30, [x29], #252", $utf8)
    $null = Check-Bytes 'aarch64' $pairs 'E00720A9E28F5FA9FF7F2029A0FBDF28'
    Write-Output 'PASS aarch64 pair offsets at both scaled displacement limits'

    $scaled = Join-Path $scratch 'scaled.sasm'
    [IO.File]::WriteAllText($scaled, "ldr wzr, [x17, #16380]`nstrb wzr, [x17, #4095]`nldrh w30, [sp, #8190]`nstr xzr, [sp, #32760]", $utf8)
    $null = Check-Bytes 'aarch64' $scaled '3FFE7FB93FFE3F39FEFF7F79FFFF3FF9'
    Write-Output 'PASS aarch64 byte, halfword, word and doubleword maximum offsets'

    $large = Join-Path $scratch 'large.sasm'
    [IO.File]::WriteAllText($large, ('mov rax, 42' + "`n") * 128, $utf8)
    $null = Check-Bytes 'x86_64' $large ('48B82A00000000000000' * 128)
    Write-Output 'PASS x86_64 128 instruction records emit 1280 bytes'

    [IO.File]::WriteAllText($large, "b label126`n" + ((1..126 | ForEach-Object { "label${_}:`n" }) -join '') + 'ret', $utf8)
    $null = Check-Bytes 'aarch64' $large '01000014C0035FD6'
    Write-Output 'PASS aarch64 late label resolves at the 128-record boundary'

    [IO.File]::WriteAllText($large, "nop`n//" + ('x' * 8186), $utf8)
    $null = Check-Bytes 'aarch64' $large '1F2003D5'
    Write-Output 'PASS aarch64 exact 8192-byte assembly input'

    Check-Rejection 'unknown-instruction' 'x86_64' 'bogus' 'E5001'
    Check-Rejection 'duplicate-label' 'x86_64' "again:`nnop`nagain:`nret" 'E6003'
    Check-Rejection 'undefined-label' 'aarch64' 'bl target' 'E6001'
    Check-Rejection 'undefined-compare-label' 'aarch64' 'cbnz x30, target' 'E6001'
    Check-Rejection 'unknown-condition' 'aarch64' "b.zz target`ntarget:" 'E5001'
    Check-Rejection 'short-branch-range' 'x86_64' ("jmp8 far`n" + ('mov rax, 0' + "`n") * 13 + "far:`nret") 'E6002'
    Check-Rejection 'x64-displacement-range' 'x86_64' 'mov rax, [rbx + 2147483648]' 'E5003'
    Check-Rejection 'x64-memory-closing-bracket' 'x86_64' 'lea rax, [rbx - 8' 'E5003'
    Check-Rejection 'x64-mixed-register-widths' 'x86_64' 'add eax, r8' 'E5003'
    Check-Rejection 'x64-mixed-move-widths' 'x86_64' 'mov rax, r8d' 'E5003'
    Check-Rejection 'x64-move-immediate-range' 'x86_64' 'mov eax, 0x100000000' 'E5003'
    Check-Rejection 'x64-shift-count-range' 'x86_64' 'shr eax, 256' 'E5003'
    Check-Rejection 'x64-shift-count-register' 'x86_64' 'sar eax, dl' 'E5003'
    Check-Rejection 'x64-push-word-width' 'x86_64' 'push r12d' 'E5003'
    Check-Rejection 'x64-pop-memory-operand' 'x86_64' 'pop [rsp]' 'E5003'
    Check-Rejection 'x64-movq-narrow-data' 'x86_64' 'movq xmm0, eax' 'E5003'
    Check-Rejection 'x64-movq-xmm-range' 'x86_64' 'movq xmm16, [rsp]' 'E5003'
    Check-Rejection 'x64-movq-requires-xmm' 'x86_64' 'movq [rsp], rax' 'E5003'
    Check-Rejection 'x64-narrow-move-address-width' 'x86_64' 'mov eax, [esp]' 'E5003'
    Check-Rejection 'register-range' 'aarch64' 'movz x32, #0' 'E5003'
    Check-Rejection 'immediate-range' 'aarch64' 'svc #65536' 'E5003'
    Check-Rejection 'arithmetic-immediate-range' 'aarch64' 'sub sp, sp, #4096' 'E5003'
    Check-Rejection 'memory-offset-alignment' 'aarch64' 'ldr x0, [sp, #1]' 'E5003'
    Check-Rejection 'stack-as-shifted-register' 'aarch64' 'add sp, sp, x1' 'E5003'
    Check-Rejection 'mixed-data-register-widths' 'aarch64' 'sdiv w0, x1, w2' 'E5003'
    Check-Rejection 'stack-as-data-register' 'aarch64' 'msub x0, x1, x2, sp' 'E5003'
    Check-Rejection 'missing-accumulator' 'aarch64' 'madd w0, w1, w2' 'E5003'
    Check-Rejection 'invalid-data-register' 'aarch64' 'lslv w31, w1, w2' 'E5003'
    Check-Rejection 'wide-incompatible-shift' 'aarch64' 'movk w1, #1, lsl #32' 'E5003'
    Check-Rejection 'wide-unaligned-shift' 'aarch64' 'movz x0, #1, #8' 'E5003'
    Check-Rejection 'wide-unknown-shift' 'aarch64' 'movn x0, #1, lsr #16' 'E5003'
    Check-Rejection 'wide-immediate-overflow' 'aarch64' 'movk x0, #65536' 'E5003'
    Check-Rejection 'wide-stack-register' 'aarch64' 'movz sp, #0' 'E5003'
    Check-Rejection 'long-multiply-destination-width' 'aarch64' 'smull w0, w1, w2' 'E5003'
    Check-Rejection 'long-multiply-source-width' 'aarch64' 'umull x0, w1, x2' 'E5003'
    Check-Rejection 'pair-mixed-widths' 'aarch64' 'stp w1, x2, [sp]' 'E5003'
    Check-Rejection 'pair-misaligned-offset' 'aarch64' 'ldp x0, x1, [sp, #4]' 'E5003'
    Check-Rejection 'pair-displacement-range' 'aarch64' 'stp w0, w1, [sp, #256]' 'E5003'
    Check-Rejection 'pair-duplicate-load-destination' 'aarch64' 'ldp x0, x0, [sp]' 'E5003'
    Check-Rejection 'pair-load-writeback-overlap' 'aarch64' 'ldp x0, x1, [x0], #16' 'E5003'
    Check-Rejection 'pair-store-writeback-overlap' 'aarch64' 'stp x0, x1, [x1, #-16]!' 'E5003'
    Check-Rejection 'pair-mixed-indexing' 'aarch64' 'stp x0, x1, [sp, #16], #16' 'E5003'
    Check-Rejection 'pair-missing-pre-index-offset' 'aarch64' 'stp x0, x1, [sp]!' 'E5003'
    Check-Rejection 'byte-data-width' 'aarch64' 'ldrb x0, [sp]' 'E5003'
    Check-Rejection 'byte-offset-range' 'aarch64' 'strb w1, [sp, #4096]' 'E5003'
    Check-Rejection 'halfword-offset-alignment' 'aarch64' 'ldrh w1, [sp, #1]' 'E5003'
    Check-Rejection 'word-offset-range' 'aarch64' 'ldr w1, [sp, #16384]' 'E5003'
    Check-Rejection 'integer-overflow' 'x86_64' 'mov rax, 9223372036854775808' 'E5003'
    Check-Rejection 'binary-digit-range' 'x86_64' 'mov rax, 0b12' 'E5003'
    Check-Rejection 'underscore-position' 'x86_64' 'mov rax, 0x2_' 'E5003'
    Check-Rejection 'excess-operand' 'aarch64' 'ret x1' 'E1001'
    Check-Rejection 'record-capacity' 'aarch64' ("nop`n" * 129) 'E5009'
    Check-Rejection 'source-capacity' 'x86_64' ('//' + ('a' * 8191)) 'E5009'
} finally {
    $resolvedScratch = (Resolve-Path -LiteralPath $scratch).Path
    if ((Split-Path -Parent $resolvedScratch) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
    }
}
