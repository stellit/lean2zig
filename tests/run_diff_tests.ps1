$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
$zig = "$env:USERPROFILE\scoop\apps\zig\current\zig.exe"
$lean = "$env:USERPROFILE\scoop\apps\elan\current\.elan\bin\lean.exe"
$lake = "$env:USERPROFILE\scoop\apps\elan\current\.elan\bin\lake.exe"

if (-not (Test-Path $zig)) { $zig = "zig" }
if (-not (Test-Path $lean)) { $lean = "lean" }
if (-not (Test-Path $lake)) { $lake = "lake" }

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$passed = 0
$failed = 0

function Fail($msg) {
    Write-Host "  [FAIL] $msg" -ForegroundColor Red
    $script:failed++
}

function Pass($msg) {
    Write-Host "  [PASS] $msg" -ForegroundColor Green
    $script:passed++
}

function WriteUtf8NoBom($path, $text) {
    [System.IO.File]::WriteAllText($path, $text, $utf8NoBom)
}

function ReadNormalizedFile($path) {
    if (-not (Test-Path $path)) { return "" }
    for ($attempt = 0; $attempt -lt 10; $attempt++) {
        try {
            $fs = [System.IO.File]::Open($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try {
                $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)
                try {
                    return $sr.ReadToEnd().Replace("`r`n", "`n").Trim()
                } finally { $sr.Dispose() }
            } finally { $fs.Dispose() }
        } catch [System.IO.IOException] {
            Start-Sleep -Milliseconds 50
        }
    }
    $bytes = [System.IO.File]::ReadAllBytes($path)
    return [System.Text.Encoding]::UTF8.GetString($bytes).Replace("`r`n", "`n").Trim()
}

# Compatible with both Windows PowerShell 5.1 and PowerShell 7 (pwsh) without triggering NativeCommandError on stderr.
function Invoke-Native($exe, [string[]]$cmdArgs) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $lines = & $exe @cmdArgs 2>&1
        $code = $LASTEXITCODE
        return @{
            ExitCode = $code
            Output   = (($lines | ForEach-Object { $_.ToString() }) -join "`n")
        }
    } finally {
        $ErrorActionPreference = $prev
    }
}

Write-Host "=== Step 1: Pure Zig Runtime Unit Tests (x64 + Single-Threaded + x86 32-bit + WASM) ===" -ForegroundColor Cyan
Push-Location "$root\runtime"
$r = Invoke-Native $zig @("build", "test")
if ($r.ExitCode -eq 0) { Pass "runtime x64 zig build test (zero-leak)" } else { Fail "runtime x64 zig build test:`n$($r.Output)" }
$r = Invoke-Native $zig @("build", "test", "-Dsingle-threaded=true")
if ($r.ExitCode -eq 0) { Pass "runtime x64 single-threaded zig build test (R2-1)" } else { Fail "runtime single-threaded test:`n$($r.Output)" }
$r = Invoke-Native $zig @("build", "test", "-Dtarget=x86-windows")
if ($r.ExitCode -eq 0) { Pass "runtime x86 32-bit zig build test (zero-leak)" } else { Fail "runtime x86 32-bit zig build test:`n$($r.Output)" }
$r = Invoke-Native $zig @("build", "-Dtarget=wasm32-freestanding", "-Doptimize=ReleaseSmall")
if ($r.ExitCode -eq 0) {
    $wasmSz = (Get-Item "zig-out\bin\lean_rt.wasm").Length
    Pass "runtime wasm32-freestanding ($wasmSz bytes)"
} else { Fail "runtime wasm32-freestanding:`n$($r.Output)" }
Pop-Location

Write-Host "`n=== Step 2: Build lean2zig Compiler (Lean 4.35.0) ===" -ForegroundColor Cyan
Push-Location $root
$r = Invoke-Native $lake @("build")
if ($r.ExitCode -eq 0) { Pass "lake build lean2zig" } else { Fail "lake build lean2zig:`n$($r.Output)"; Pop-Location; exit 1 }

Write-Host "`n=== Step 3: Negative Test (Unmapped Tier-2 Extern Rejects Without Emitting Project) ===" -ForegroundColor Cyan
$negLean = "$root\tests\out\_neg_unmapped.lean"
$negOutDir = "$root\tests\out\_neg_unmapped_proj"
New-Item -ItemType Directory -Path "$root\tests\out" -Force | Out-Null
if (Test-Path $negOutDir) { Remove-Item -Recurse -Force $negOutDir }
$negSrc = @"
def main : IO Unit := do
  let bytes <- IO.getRandomBytes 4
  IO.println s!"{bytes.size}"
"@
WriteUtf8NoBom $negLean $negSrc
$rNeg = Invoke-Native $lake @("exe", "lean2zig", $negLean, "-o", $negOutDir, "--emit-project", "--runtime-path", "../../../runtime/src/lean_rt.zig")
if ($rNeg.ExitCode -eq 2 -and (-not (Test-Path "$negOutDir\generated.zig")) -and ($rNeg.Output -match "lean_io_get_random_bytes")) {
    Pass "unmapped Tier-2 extern fails with exit 2 and writes no output project"
} else {
    Fail "unmapped extern gate failed (exit=$($rNeg.ExitCode), fileExists=$(Test-Path "$negOutDir\generated.zig"))`n$($rNeg.Output)"
}
Remove-Item -Force $negLean -ErrorAction SilentlyContinue

Write-Host "`n=== Step 4: Differential Tests (File Redirect stdout+stderr, x64 + x86 32-bit, Zero-Leak, Non-Empty WASM) ===" -ForegroundColor Cyan
$cases = @(
    @{ Name = "01_adt_recursion"; Args = @(); ExpectExit = 0; LeakGate = $true },
    @{ Name = "02_closures_hof"; Args = @(); ExpectExit = 0; LeakGate = $true },
    @{ Name = "03_bignum_scalars"; Args = @(); ExpectExit = 0; LeakGate = $true },
    @{ Name = "04_collections_cow"; Args = @(); ExpectExit = 0; LeakGate = $true },
    @{ Name = "05_certified_prover"; Args = @(); ExpectExit = 0; LeakGate = $true },
    @{ Name = "07_review_regressions"; Args = @("alpha", "beta", "hello world"); ExpectExit = 0; LeakGate = $true },
    @{ Name = "09_uncaught_exception"; Args = @(); ExpectExit = 1; LeakGate = $false },
    @{ Name = "10_json_and_strings"; Args = @(); ExpectExit = 0; LeakGate = $true },
    @{ Name = "11_ref_cycle"; Args = @(); ExpectExit = 0; LeakGate = $false },
    @{ Name = "14_csimp_tailrec"; Args = @(); ExpectExit = 0; LeakGate = $true },
    @{ Name = "17_scalars_math"; Args = @(); ExpectExit = 0; LeakGate = $true },
    @{ Name = "18_containers_closures_misc"; Args = @(); ExpectExit = 0; LeakGate = $true }
)

foreach ($c in $cases) {
    $name = $c.Name
    $cliArgs = $c.Args
    $expectExit = $c.ExpectExit
    $leakGate = $c.LeakGate
    Write-Host "`n--- Case: $name ---" -ForegroundColor Yellow
    $leanFile = "$root\tests\cases\$name.lean"
    $outDir = "$root\tests\out\$name"

    # 1) Transpile strictly
    $rEmit = Invoke-Native $lake @("exe", "lean2zig", $leanFile, "-o", $outDir, "--emit-project", "--runtime-path", "../../../runtime/src/lean_rt.zig")
    if ($rEmit.ExitCode -ne 0) {
        Fail "$name lean2zig emit failed:`n$($rEmit.Output)"
        continue
    }
    $lastEmitLine = ($rEmit.Output -split "`n" | Where-Object { $_.Trim() -ne "" } | Select-Object -Last 1)
    Write-Host "  $lastEmitLine"

    # 2) Official Lean 4.35.0 reference run via redirected files (stdout + stderr)
    $leanStdoutFile = "$outDir\lean.stdout"
    $leanStderrFile = "$outDir\lean.stderr"
    $leanArgList = @("--run", $leanFile) + $cliArgs
    $pLean = Start-Process -FilePath $lean -ArgumentList $leanArgList -NoNewWindow -Wait -PassThru `
        -RedirectStandardOutput $leanStdoutFile -RedirectStandardError $leanStderrFile
    if ($pLean.ExitCode -ne $expectExit) {
        Fail "$name official lean --run unexpected exit=$($pLean.ExitCode) (expected $expectExit)"
        continue
    }
    $refStdout = ReadNormalizedFile $leanStdoutFile
    $refStderr = ReadNormalizedFile $leanStderrFile

    # Also capture zero-arg Lean reference for WASM comparison when cliArgs is non-empty
    if ($cliArgs.Count -gt 0) {
        $pLean0 = Start-Process -FilePath $lean -ArgumentList @("--run", $leanFile) -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput "$outDir\lean_noargs.stdout" -RedirectStandardError "$outDir\lean_noargs.stderr"
        if ($pLean0.ExitCode -ne $expectExit) {
            Fail "$name official lean --run (no args) failed"
            continue
        }
    }

    Push-Location $outDir

    # 3) GPA zero-leak gate (enabled for acyclic exit-0 programs; skipped for intentional reference cycles)
    if ($leakGate) {
        $rLeak = Invoke-Native $zig @("build", "test")
        if ($rLeak.ExitCode -eq 0) {
            Pass "$name zero-leak gate (std.testing.allocator)"
        } else {
            Fail "$name zero-leak gate failed:`n$($rLeak.Output)"
            Pop-Location
            continue
        }
    }

    # 4) Native 64-bit build + direct file redirection (runs DebugAllocator zero-leak check too!)
    $rB64 = Invoke-Native $zig @("build")
    if ($rB64.ExitCode -ne 0) {
        Fail "$name x64 zig build failed:`n$($rB64.Output)"
        Pop-Location
        continue
    }
    $zig64StdoutFile = "$outDir\zig64.stdout"
    $zig64StderrFile = "$outDir\zig64.stderr"
    if ($cliArgs.Count -gt 0) {
        $p64 = Start-Process -FilePath "$outDir\zig-out\bin\lean_app.exe" -ArgumentList $cliArgs -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $zig64StdoutFile -RedirectStandardError $zig64StderrFile
    } else {
        $p64 = Start-Process -FilePath "$outDir\zig-out\bin\lean_app.exe" -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $zig64StdoutFile -RedirectStandardError $zig64StderrFile
    }
    $z64Out = ReadNormalizedFile $zig64StdoutFile
    $z64Err = ReadNormalizedFile $zig64StderrFile
    if ($p64.ExitCode -eq $expectExit -and ($z64Out -ceq $refStdout) -and ($z64Err -ceq $refStderr)) {
        Pass "$name x64 file-redirected stdout+stderr exact match vs Lean 4.35.0 (exit=$expectExit)"
    } else {
        Fail "$name x64 mismatch (exit=$($p64.ExitCode), expected=$expectExit)!`n--- LEAN STDOUT ---`n$refStdout`n--- ZIG64 STDOUT ---`n$z64Out`n--- LEAN STDERR ---`n$refStderr`n--- ZIG64 STDERR ---`n$z64Err"
    }

    # 5) 32-bit x86 build + direct file redirection (validates 32-bit usize / wasm32 object model + DebugAllocator zero-leak)
    $rB32 = Invoke-Native $zig @("build", "-Dtarget=x86-windows")
    if ($rB32.ExitCode -ne 0) {
        Fail "$name x86 32-bit zig build failed:`n$($rB32.Output)"
        Pop-Location
        continue
    }
    $zig32StdoutFile = "$outDir\zig32.stdout"
    $zig32StderrFile = "$outDir\zig32.stderr"
    if ($cliArgs.Count -gt 0) {
        $p32 = Start-Process -FilePath "$outDir\zig-out\bin\lean_app.exe" -ArgumentList $cliArgs -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $zig32StdoutFile -RedirectStandardError $zig32StderrFile
    } else {
        $p32 = Start-Process -FilePath "$outDir\zig-out\bin\lean_app.exe" -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $zig32StdoutFile -RedirectStandardError $zig32StderrFile
    }
    $z32Out = ReadNormalizedFile $zig32StdoutFile
    $z32Err = ReadNormalizedFile $zig32StderrFile
    if ($p32.ExitCode -eq $expectExit -and ($z32Out -ceq $refStdout) -and ($z32Err -ceq $refStderr)) {
        Pass "$name x86 32-bit file-redirected stdout+stderr exact match (exit=$expectExit)"
    } else {
        Fail "$name x86 32-bit mismatch (exit=$($p32.ExitCode), expected=$expectExit)!`n--- ZIG32 STDERR ---`n$z32Err"
    }

    # 6) Non-empty wasm32-freestanding build (must retain full program via `lean_wasm_main`)
    $rWasm = Invoke-Native $zig @("build", "-Dtarget=wasm32-freestanding", "-Doptimize=ReleaseSmall")
    if ($rWasm.ExitCode -eq 0) {
        $wasmSz = (Get-Item "zig-out\bin\lean_app.wasm").Length
        if ($wasmSz -gt 1024) {
            Pass "$name non-empty wasm32-freestanding ($wasmSz bytes)"
        } else {
            Fail "$name wasm32-freestanding unexpectedly stripped/empty ($wasmSz bytes)"
        }
    } else {
        Fail "$name wasm32-freestanding build failed:`n$($rWasm.Output)"
    }
    Pop-Location
}

Write-Host "`n=== Step 5: Standalone C ABI Libraries (06_wasm_library, 08_c_abi_string, --no-runtime-exports/--export-prefix) ===" -ForegroundColor Cyan
foreach ($libName in @("06_wasm_library", "08_c_abi_string")) {
    $libLean = "$root\tests\cases\$libName.lean"
    $libOut = "$root\tests\out\$libName"
    $rLib = Invoke-Native $lake @("exe", "lean2zig", $libLean, "-o", $libOut, "--emit-project", "--runtime-path", "../../../runtime/src/lean_rt.zig")
    if ($rLib.ExitCode -eq 0) {
        Push-Location $libOut
        $rS = Invoke-Native $zig @("build", "-Doptimize=ReleaseSafe")
        if ($rS.ExitCode -eq 0) { Pass "$libName Windows staticlib" } else { Fail "$libName Windows staticlib:`n$($rS.Output)" }
        $rW = Invoke-Native $zig @("build", "-Dtarget=wasm32-freestanding", "-Doptimize=ReleaseSmall")
        if ($rW.ExitCode -eq 0) {
            $wasmSz = (Get-Item "zig-out\bin\lean_app.wasm").Length
            Pass "$libName wasm32-freestanding ($wasmSz bytes)"
        } else { Fail "$libName wasm32-freestanding:`n$($rW.Output)" }
        # iOS family: Zig 0.17's default panic handler and std.Io.Threaded do not compile there;
        # the runtime writes via std.c.write and generated.zig re-exports `rt.panic` (safety builds).
        foreach ($iosCfg in @(@("aarch64-ios", "ReleaseSafe"), @("aarch64-ios-simulator", "Debug"))) {
            $iosTarget = $iosCfg[0]; $iosMode = $iosCfg[1]
            $rI = Invoke-Native $zig @("build", "-Dtarget=$iosTarget", "-Doptimize=$iosMode", "-p", "zig-out-$iosTarget-$iosMode")
            if ($rI.ExitCode -eq 0) { Pass "$libName $iosTarget $iosMode staticlib" } else { Fail "$libName $iosTarget $iosMode staticlib:`n$($rI.Output)" }
        }
        # Android API 24 cross-compilation + verify generated.zig emits zero `threadlocal` symbols (M5)
        $rAnd = Invoke-Native $zig @("build", "-Dtarget=aarch64-linux-android.24", "-Doptimize=ReleaseSafe", "-p", "zig-out-android24")
        $genText = [System.IO.File]::ReadAllText("$libOut\generated.zig")
        if ($rAnd.ExitCode -eq 0 -and (-not ($genText -match "\bthreadlocal\b"))) {
            Pass "$libName aarch64-linux-android.24 staticlib + zero TLS in generated.zig (M5)"
        } else { Fail "$libName android24/TLS check failed:`n$($rAnd.Output)" }
        Pop-Location
    } else {
        Fail "$libName lean2zig failed:`n$($rLib.Output)"
    }
}

# Verify multi-library symbol isolation flags (`--no-runtime-exports --export-prefix mod2_`)
$isoOut = "$root\tests\out\_iso_prefix"
$rIso = Invoke-Native $lake @("exe", "lean2zig", "$root\tests\cases\06_wasm_library.lean", "-o", $isoOut, "--no-runtime-exports", "--export-prefix", "mod2_")
if ($rIso.ExitCode -eq 0) {
    $isoCode = [System.IO.File]::ReadAllText("$isoOut\generated.zig")
    if (($isoCode -match "mod2_lean_rt_initialize") -and ($isoCode -match "mod2_lean_rt_dec") -and (-not ($isoCode -match "pub export fn .*lean_rt_mk_string"))) {
        Pass "multi-library --export-prefix & --no-runtime-exports symbol isolation (R2-7, R3-3)"
    } else {
        Fail "symbol isolation flags did not take effect"
    }
} else {
    Fail "symbol isolation emit failed:`n$($rIso.Output)"
}

# Verify `initModule()` idempotency with a real side-effecting `initialize` block (R2-4, R3-2)
$idemLean = "$root\tests\out\_idem_init.lean"
$idemOutDir = "$root\tests\out\_idem_init_proj"
$idemLeanSrc = @"
initialize gInitCount : IO.Ref Nat <- IO.mkRef 0
initialize do
  gInitCount.modify (fun n => n + 1)
def getInitCount : IO UInt32 := do
  return (<- gInitCount.get).toUInt32
"@
WriteUtf8NoBom $idemLean $idemLeanSrc
$rIdemEmit = Invoke-Native $lake @("exe", "lean2zig", $idemLean, "-o", $idemOutDir, "--runtime-path", "../../../runtime/src/lean_rt.zig")
if ($rIdemEmit.ExitCode -eq 0) {
    $idemTestPath = "$idemOutDir\idem_test.zig"
    $idemSrc = @"
const std = @import("std");
const rt = @import("lean_rt");
const gen = @import("generated");
test "initModule runs side-effect initialize exactly once per lifecycle and re-runs after deinit" {
    rt.init(std.testing.allocator);
    defer rt.deinit();
    try std.testing.expect(gen.initModule());
    try std.testing.expect(gen.initModule());
    try std.testing.expect(gen.initModule());
    const res1 = gen.l_getInitCount();
    try std.testing.expect(rt.ioResultIsOk(res1));
    try std.testing.expectEqual(@as(u32, 1), rt.unboxUint32(rt.ioResultGetValue(res1)));
    rt.dec(res1);

    rt.deinit();
    rt.init(std.testing.allocator);
    try std.testing.expect(gen.initModule());
    try std.testing.expect(gen.initModule());
    const res2 = gen.l_getInitCount();
    try std.testing.expect(rt.ioResultIsOk(res2));
    try std.testing.expectEqual(@as(u32, 1), rt.unboxUint32(rt.ioResultGetValue(res2)));
    rt.dec(res2);
}
"@
    WriteUtf8NoBom $idemTestPath $idemSrc
    Push-Location $idemOutDir
    $rIdem = Invoke-Native $zig @("test", "--dep", "lean_rt", "--dep", "generated", "-Mroot=idem_test.zig", "-Mlean_rt=../../../runtime/src/lean_rt.zig", "--dep", "lean_rt", "-Mgenerated=generated.zig")
    if ($rIdem.ExitCode -eq 0) { Pass "initModule() idempotency & post-deinit re-init verified (R2-4, R3-2)" } else { Fail "initModule() idempotency failed:`n$($rIdem.Output)" }
    Pop-Location
} else {
    Fail "initModule() idempotency emit failed:`n$($rIdemEmit.Output)"
}
Remove-Item -Force $idemLean -ErrorAction SilentlyContinue

# Verify failing `initialize` exits cleanly with code 1 and `uncaught exception: init boom` (no panic/abort) (R3-2, R3-4)
$initFailLean = "$root\tests\cases\12_init_fail.lean"
$initFailOut = "$root\tests\out\12_init_fail"
$rIfEmit = Invoke-Native $lake @("exe", "lean2zig", $initFailLean, "-o", $initFailOut, "--emit-project", "--runtime-path", "../../../runtime/src/lean_rt.zig")
if ($rIfEmit.ExitCode -eq 0) {
    Push-Location $initFailOut
    $rIfB64 = Invoke-Native $zig @("build")
    if ($rIfB64.ExitCode -eq 0) {
        $pIf64 = Start-Process -FilePath "$initFailOut\zig-out\bin\lean_app.exe" -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput "$initFailOut\zig64.stdout" -RedirectStandardError "$initFailOut\zig64.stderr"
        $ifOut = ReadNormalizedFile "$initFailOut\zig64.stdout"
        $ifErr = ReadNormalizedFile "$initFailOut\zig64.stderr"
        if ($pIf64.ExitCode -eq 1 -and $ifOut -ceq "" -and $ifErr -ceq "uncaught exception: init boom") {
            Pass "12_init_fail x64 returns exit 1 with exact stderr and no panic (R3-2)"
        } else {
            Fail "12_init_fail x64 mismatch: exit=$($pIf64.ExitCode) out='$ifOut' err='$ifErr'"
        }
    } else { Fail "12_init_fail x64 build failed:`n$($rIfB64.Output)" }

    $rIfB32 = Invoke-Native $zig @("build", "-Dtarget=x86-windows")
    if ($rIfB32.ExitCode -eq 0) {
        $pIf32 = Start-Process -FilePath "$initFailOut\zig-out\bin\lean_app.exe" -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput "$initFailOut\zig32.stdout" -RedirectStandardError "$initFailOut\zig32.stderr"
        $ifOut32 = ReadNormalizedFile "$initFailOut\zig32.stdout"
        $ifErr32 = ReadNormalizedFile "$initFailOut\zig32.stderr"
        if ($pIf32.ExitCode -eq 1 -and $ifOut32 -ceq "" -and $ifErr32 -ceq "uncaught exception: init boom") {
            Pass "12_init_fail x86 32-bit returns exit 1 with exact stderr and no panic (R3-2)"
        } else {
            Fail "12_init_fail x86 mismatch: exit=$($pIf32.ExitCode) out='$ifOut32' err='$ifErr32'"
        }
    } else { Fail "12_init_fail x86 build failed:`n$($rIfB32.Output)" }

    $rIfWasm = Invoke-Native $zig @("build", "-Dtarget=wasm32-freestanding", "-Doptimize=ReleaseSmall")
    if ($rIfWasm.ExitCode -eq 0) {
        Pass "12_init_fail wasm32-freestanding built ($((Get-Item 'zig-out\bin\lean_app.wasm').Length) bytes)"
    } else { Fail "12_init_fail wasm build failed:`n$($rIfWasm.Output)" }
    Pop-Location
} else {
    Fail "12_init_fail emit failed:`n$($rIfEmit.Output)"
}

# Verify R4-3: failing `initModule()` stays failed without re-executing earlier side-effect initializers until `deinit`
$retryLean = "$root\tests\out\_init_retry.lean"
$retryOutDir = "$root\tests\out\_init_retry_proj"
$retryLeanSrc = @"
initialize gCount : IO.Ref Nat <- IO.mkRef 0
initialize do
  gCount.modify (fun n => n + 1)
initialize do
  if (<- gCount.get) < 2 then throw (IO.userError "not yet")
def getCount : IO UInt32 := do
  return (<- gCount.get).toUInt32
"@
WriteUtf8NoBom $retryLean $retryLeanSrc
$rRetryEmit = Invoke-Native $lake @("exe", "lean2zig", $retryLean, "-o", $retryOutDir, "--runtime-path", "../../../runtime/src/lean_rt.zig")
if ($rRetryEmit.ExitCode -eq 0) {
    $retryTestPath = "$retryOutDir\retry_test.zig"
    $retryZigSrc = @"
const std = @import("std");
const rt = @import("lean_rt");
const gen = @import("generated");
fn discard(_: []const u8) void {}
test "initModule failure is sticky and does not re-run earlier side-effect initializers until deinit" {
    rt.init(std.testing.allocator);
    defer rt.deinit();
    rt.setStderrHook(&discard);
    // First call: initializer A runs (gCount=1), initializer B fails -> returns false
    try std.testing.expect(!gen.initModule());
    const r1 = gen.l_getCount();
    try std.testing.expectEqual(@as(u32, 1), rt.unboxUint32(rt.ioResultGetValue(r1)));
    rt.dec(r1);
    // Second call without deinit: sticky failure -> returns false immediately, A must NOT run again!
    try std.testing.expect(!gen.initModule());
    const r2 = gen.l_getCount();
    try std.testing.expectEqual(@as(u32, 1), rt.unboxUint32(rt.ioResultGetValue(r2)));
    rt.dec(r2);
    // After deinit + re-init: state resets cleanly and initializer can run again from fresh state
    rt.deinit();
    rt.init(std.testing.allocator);
    rt.setStderrHook(&discard);
    try std.testing.expect(!gen.initModule());
    const r3 = gen.l_getCount();
    try std.testing.expectEqual(@as(u32, 1), rt.unboxUint32(rt.ioResultGetValue(r3)));
    rt.dec(r3);
}
"@
    WriteUtf8NoBom $retryTestPath $retryZigSrc
    Push-Location $retryOutDir
    $rRetry = Invoke-Native $zig @("test", "--dep", "lean_rt", "--dep", "generated", "-Mroot=retry_test.zig", "-Mlean_rt=../../../runtime/src/lean_rt.zig", "--dep", "lean_rt", "-Mgenerated=generated.zig")
    if ($rRetry.ExitCode -eq 0) { Pass "initModule() sticky failure & no-duplicate-side-effect retry verified (R4-3)" } else { Fail "initModule() sticky failure test failed:`n$($rRetry.Output)" }
    Pop-Location
} else {
    Fail "initModule() retry emit failed:`n$($rRetryEmit.Output)"
}
Remove-Item -Force $retryLean -ErrorAction SilentlyContinue

# Verify R4-1: 100 MiB stack_size allows deep non-tail recursion (13_deep_recursion: 100k Debug + 1M ReleaseFast + WASM default 1000)
$deepLean = "$root\tests\cases\13_deep_recursion.lean"
$deepOut = "$root\tests\out\13_deep_recursion"
$rDeepEmit = Invoke-Native $lake @("exe", "lean2zig", $deepLean, "-o", $deepOut, "--emit-project", "--runtime-path", "../../../runtime/src/lean_rt.zig")
if ($rDeepEmit.ExitCode -eq 0) {
    Push-Location $deepOut
    # Debug build: 100,000 non-tail recursion frames (previously crashed with stack overflow!)
    $rDeepDbg = Invoke-Native $zig @("build")
    if ($rDeepDbg.ExitCode -eq 0) {
        $pDeepDbg = Start-Process -FilePath "$deepOut\zig-out\bin\lean_app.exe" -ArgumentList @("100000") -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput "$deepOut\dbg.stdout" -RedirectStandardError "$deepOut\dbg.stderr"
        $dbgOut = ReadNormalizedFile "$deepOut\dbg.stdout"
        $dbgErr = ReadNormalizedFile "$deepOut\dbg.stderr"
        $exp100k = "sumTo 100000 = 5000050000`nbuild len = 100000"
        if ($pDeepDbg.ExitCode -eq 0 -and $dbgOut -ceq $exp100k -and $dbgErr -ceq "") {
            Pass "13_deep_recursion Debug x64 handles 100,000 non-tail frames (R4-1)"
        } else { Fail "13_deep_recursion Debug 100k failed: exit=$($pDeepDbg.ExitCode) out='$dbgOut' err='$dbgErr'" }
    } else { Fail "13_deep_recursion Debug build failed:`n$($rDeepDbg.Output)" }

    # ReleaseFast build: 3,000,000 non-tail recursion frames (exceeds 100 MiB PE stack; verifies 1 GiB worker thread!)
    $rDeepRel = Invoke-Native $zig @("build", "-Doptimize=ReleaseFast")
    if ($rDeepRel.ExitCode -eq 0) {
        $pDeepRel = Start-Process -FilePath "$deepOut\zig-out\bin\lean_app.exe" -ArgumentList @("3000000") -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput "$deepOut\rel.stdout" -RedirectStandardError "$deepOut\rel.stderr"
        $relOut = ReadNormalizedFile "$deepOut\rel.stdout"
        $relErr = ReadNormalizedFile "$deepOut\rel.stderr"
        $exp3m = "sumTo 3000000 = 4500001500000`nbuild len = 3000000"
        if ($pDeepRel.ExitCode -eq 0 -and $relOut -ceq $exp3m -and $relErr -ceq "") {
            Pass "13_deep_recursion ReleaseFast x64 handles 3,000,000 non-tail frames on big-stack thread (R5-1)"
        } else { Fail "13_deep_recursion ReleaseFast 3M failed: exit=$($pDeepRel.ExitCode) out='$relOut' err='$relErr'" }
    } else { Fail "13_deep_recursion ReleaseFast build failed:`n$($rDeepRel.Output)" }

    # WASM build (default arg n=1000 fits easily within V8 host call stack)
    $rDeepWasm = Invoke-Native $zig @("build", "-Dtarget=wasm32-freestanding", "-Doptimize=ReleaseSmall")
    if ($rDeepWasm.ExitCode -eq 0) {
        Pass "13_deep_recursion wasm32-freestanding built ($((Get-Item 'zig-out\bin\lean_app.wasm').Length) bytes)"
    } else { Fail "13_deep_recursion wasm build failed:`n$($rDeepWasm.Output)" }
    Pop-Location
} else {
    Fail "13_deep_recursion emit failed:`n$($rDeepEmit.Output)"
}

# Verify R5-1 Windows commit size stays low (< 64 MB PrivateMemorySize64) instead of pre-committing 1 GiB
$memLean = "$root\tests\out\_commit_check.lean"
$memOutDir = "$root\tests\out\_commit_check_proj"
$memLeanSrc = @"
def spin : Nat -> Nat -> Nat
  | 0, acc => acc
  | n + 1, acc => spin n ((acc * 3 + 1) % 1000000007)
def main : IO Unit := do
  IO.println s!"spin={spin 50000000 1}"
"@
WriteUtf8NoBom $memLean $memLeanSrc
$rMemEmit = Invoke-Native $lake @("exe", "lean2zig", $memLean, "-o", $memOutDir, "--emit-project", "--runtime-path", "../../../runtime/src/lean_rt.zig")
if ($rMemEmit.ExitCode -eq 0) {
    Push-Location $memOutDir
    $rMemBuild = Invoke-Native $zig @("build", "-Doptimize=ReleaseFast")
    if ($rMemBuild.ExitCode -eq 0) {
        $pMem = Start-Process -FilePath "$memOutDir\zig-out\bin\lean_app.exe" -NoNewWindow -PassThru `
            -RedirectStandardOutput "$memOutDir\mem.stdout" -RedirectStandardError "$memOutDir\mem.stderr"
        $null = $pMem.Handle # retain OS handle so ExitCode is readable under PowerShell 5.1
        $peakPrivate = [int64]0
        while (-not $pMem.HasExited) {
            try {
                $pMem.Refresh()
                if ($pMem.PrivateMemorySize64 -gt $peakPrivate) { $peakPrivate = $pMem.PrivateMemorySize64 }
            } catch {}
            Start-Sleep -Milliseconds 15
        }
        $pMem.WaitForExit()
        $peakMB = [math]::Round($peakPrivate / 1MB, 1)
        $memOut = ReadNormalizedFile "$memOutDir\mem.stdout"
        if ($pMem.ExitCode -eq 0 -and ($memOut -match "^spin=\d+$") -and $peakPrivate -gt 0 -and $peakPrivate -lt (64 * 1024 * 1024)) {
            Pass "big-stack thread reserves without pre-committing 1 GiB (peak PrivateMemory=${peakMB} MB < 64 MB) (R5-1)"
        } else {
            Fail "big-stack thread commit check failed: exit=$($pMem.ExitCode) out='$memOut' peakPrivate=${peakMB} MB"
        }
    } else { Fail "commit check build failed:`n$($rMemBuild.Output)" }
    Pop-Location
} else { Fail "commit check emit failed:`n$($rMemEmit.Output)" }
Remove-Item -Force $memLean -ErrorAction SilentlyContinue

# Verify process-shared lock-free fast-path multi-threaded execution of compiled Lean code (8 concurrent threads, 733 funcs + Json + String COW + single process-level DebugAllocator zero-leak)
$mtTestPath = "$root\tests\out\10_json_and_strings\mt_shared_test.zig"
$mtZigSrc = @"
const std = @import("std");
const rt = @import("lean_rt");
const gen = @import("generated");

const WorkerRes = struct {
    exit_code: u8 = 255,
    out_ok: bool = false,
};

fn worker(expected: []const u8, res: *WorkerRes) void {
    // Run twice per thread with thread-local stdout capture while sharing ONE process-level runtime & constants
    rt.captureStart();
    const c1 = gen.leanMain();
    const out1 = std.mem.trim(u8, rt.capturedStdout(), " \r\n");
    const ok1 = std.mem.eql(u8, out1, expected);
    rt.captureStop();

    rt.captureStart();
    const c2 = gen.leanMain();
    const out2 = std.mem.trim(u8, rt.capturedStdout(), " \r\n");
    const ok2 = std.mem.eql(u8, out2, expected);
    rt.captureStop();

    res.exit_code = if (c1 == 0 and c2 == 0) 0 else 1;
    res.out_ok = ok1 and ok2;
}

test "8 concurrent threads execute 733-function Lean Json+String module with shared Once constants & zero leaks" {
    const expected = @embedFile("lean.stdout");
    const exp_norm = std.mem.trim(u8, expected, " \r\n");
    const alloc = std.testing.allocator;
    var norm_list: std.ArrayList(u8) = .empty;
    defer norm_list.deinit(alloc);
    for (exp_norm) |ch| {
        if (ch != '\r') try norm_list.append(alloc, ch);
    }

    var gpa: std.heap.DebugAllocator(.{ .thread_safe = true }) = .init;
    defer {
        const check = gpa.deinit();
        std.debug.assert(check != .leak);
    }
    rt.init(gpa.allocator());
    defer rt.deinit();

    const n_threads = 8;
    var threads: [n_threads]std.Thread = undefined;
    var results: [n_threads]WorkerRes = @splat(.{});
    for (0..n_threads) |i| {
        threads[i] = try std.Thread.spawn(.{}, worker, .{ norm_list.items, &results[i] });
    }
    for (0..n_threads) |i| {
        threads[i].join();
    }
    for (0..n_threads) |i| {
        try std.testing.expectEqual(@as(u8, 0), results[i].exit_code);
        try std.testing.expect(results[i].out_ok);
    }
}
"@
WriteUtf8NoBom $mtTestPath $mtZigSrc
Push-Location "$root\tests\out\10_json_and_strings"
$rMt = Invoke-Native $zig @("test", "--dep", "lean_rt", "--dep", "generated", "-Mroot=mt_shared_test.zig", "-Mlean_rt=../../../runtime/src/lean_rt.zig", "--dep", "lean_rt", "-Mgenerated=generated.zig")
if ($rMt.ExitCode -eq 0) { Pass "8-thread process-shared concurrent Lean Json+String execution (zero leaks)" } else { Fail "8-thread process-shared test failed:`n$($rMt.Output)" }
Pop-Location

# Verify M1, M2, M4, M7 with 15_mt_shared_state.lean:
# - Process-shared `initialize` IO.Ref (cross-thread visibility + 8-thread concurrent modify zero lost updates)
# - 100 short-lived threads calling large constant table WITHOUT per-thread finalize -> single copy, zero leaks
# - 8 threads doing 50 concurrent `IO.println` calls redirected to a real file -> 400 intact lines (no std.Io.Threaded race)
$mtStateLean = "$root\tests\cases\15_mt_shared_state.lean"
$mtStateOut = "$root\tests\out\15_mt_shared_state"
$rMtStateEmit = Invoke-Native $lake @("exe", "lean2zig", $mtStateLean, "-o", $mtStateOut, "--runtime-path", "../../../runtime/src/lean_rt.zig")
if ($rMtStateEmit.ExitCode -eq 0) {
    $mtStateTestPath = "$mtStateOut\mt_state_test.zig"
    $mtStateZigSrc = @'
const std = @import("std");
const rt = @import("lean_rt");
const gen = @import("generated");

fn callBump() u64 {
    const res = gen.l_mtBump();
    std.debug.assert(rt.ioResultIsOk(res));
    const v = rt.unboxUint64(rt.ioResultGetValue(res));
    rt.dec(res);
    return v;
}

fn callGetCounter() u64 {
    const res = gen.l_mtGetCounter();
    std.debug.assert(rt.ioResultIsOk(res));
    const v = rt.unboxUint64(rt.ioResultGetValue(res));
    rt.dec(res);
    return v;
}

fn callGetInitRuns() u32 {
    const res = gen.l_mtGetInitRuns();
    std.debug.assert(rt.ioResultIsOk(res));
    const v = rt.unboxUint32(rt.ioResultGetValue(res));
    rt.dec(res);
    return v;
}

fn bumpWorker(iters: usize) void {
    var i: usize = 0;
    while (i < iters) : (i += 1) {
        _ = callBump();
    }
}

fn shortLivedLookupWorker(idx: u32, out: *u64) void {
    // Deliberately do NOT call rt.init or rt.deinit on short-lived pool threads!
    out.* = gen.mt_lookup(idx);
}

test "M1 & M2: process-shared IO.Ref, single-run initialize, and 100 short-lived threads without finalize" {
    var gpa: std.heap.DebugAllocator(.{ .thread_safe = true }) = .init;
    defer {
        const check = gpa.deinit();
        std.debug.assert(check != .leak);
    }
    rt.init(gpa.allocator());
    defer rt.deinit();

    try std.testing.expect(gen.initModule());

    // M1: Cross-thread visibility of module-level IO.Ref
    try std.testing.expectEqual(@as(u64, 1), callBump());
    try std.testing.expectEqual(@as(u64, 2), callBump());
    try std.testing.expectEqual(@as(u64, 3), callBump());

    var t_single = try std.Thread.spawn(.{}, bumpWorker, .{1});
    t_single.join();
    try std.testing.expectEqual(@as(u64, 4), callGetCounter());

    // M1: 8 concurrent threads x 200 atomic IO.Ref.modify calls -> 4 + 1600 = 1604, zero lost updates
    const n_workers = 8;
    var workers: [n_workers]std.Thread = undefined;
    for (0..n_workers) |i| {
        workers[i] = try std.Thread.spawn(.{}, bumpWorker, .{200});
    }
    for (0..n_workers) |i| {
        workers[i].join();
    }
    try std.testing.expectEqual(@as(u64, 4 + n_workers * 200), callGetCounter());
    // Side-effect initialize ran strictly ONCE across all threads
    try std.testing.expectEqual(@as(u32, 1), callGetInitRuns());

    // M2: 100 short-lived threads touching 20,000-element bigTable WITHOUT calling finalize
    // First warm once and capture persistent count; 100 more short-lived threads must add ZERO persistent objects!
    try std.testing.expectEqual(@as(u64, 301), gen.mt_lookup(100));
    const persistent_after_first = rt.object.g_persistent_objs.items.len;

    var i: u32 = 0;
    while (i < 100) : (i += 1) {
        var val: u64 = 0;
        var t = try std.Thread.spawn(.{}, shortLivedLookupWorker, .{ i, &val });
        t.join();
        try std.testing.expectEqual(@as(u64, @as(u64, i) * 3 + 1), val);
    }
    try std.testing.expectEqual(persistent_after_first, rt.object.g_persistent_objs.items.len);

    // N1: 8 concurrent threads x 250 pushes into shared IO.Ref (Array Nat) -> 2000 elements,
    // ZERO entries added to g_persistent_objs (old arrays reclaimed immediately via negative MT RC) and zero leaks!
    const arrPushWorker = struct {
        fn run(tid: u64) void {
            var k: u64 = 0;
            while (k < 250) : (k += 1) {
                const res = gen.l_mtArrPush(tid * 1000 + k);
                std.debug.assert(rt.ioResultIsOk(res));
                rt.dec(res);
            }
        }
    }.run;
    var arr_workers: [8]std.Thread = undefined;
    for (0..8) |t_idx| {
        arr_workers[t_idx] = try std.Thread.spawn(.{}, arrPushWorker, .{@as(u64, t_idx)});
    }
    for (0..8) |t_idx| {
        arr_workers[t_idx].join();
    }
    const sz_res = gen.l_mtArrSize();
    try std.testing.expect(rt.ioResultIsOk(sz_res));
    try std.testing.expectEqual(@as(u64, 8 * 250), rt.unboxUint64(rt.ioResultGetValue(sz_res)));
    rt.dec(sz_res);
    try std.testing.expectEqual(persistent_after_first, rt.object.g_persistent_objs.items.len);
}
'@
    WriteUtf8NoBom $mtStateTestPath $mtStateZigSrc
    Push-Location $mtStateOut
    $rMtStateTest = Invoke-Native $zig @("test", "--dep", "lean_rt", "--dep", "generated", "-Mroot=mt_state_test.zig", "-Mlean_rt=../../../runtime/src/lean_rt.zig", "--dep", "lean_rt", "-Mgenerated=generated.zig")
    if ($rMtStateTest.ExitCode -eq 0) {
        Pass "15_mt_shared_state: process-shared IO.Ref + MT RC immediate reclaim + 100 short-lived threads zero leak (M1, M2, N1)"
    } else { Fail "15_mt_shared_state test failed:`n$($rMtStateTest.Output)" }

    # N1 memory regression check: 8,000 pushes into shared IO.Ref (Array Nat) must stay << 64 MB (was 366 MB before N1!)
    $n1ExePath = "$mtStateOut\n1_mem_exe.zig"
    $n1ExeSrc = @'
const rt = @import("lean_rt");
const gen = @import("generated");
pub fn main() u8 {
    defer rt.deinit();
    if (!gen.initModule()) return 1;
    const res = gen.l_mtArrPushN(8000);
    if (!rt.ioResultIsOk(res)) { rt.dec(res); return 2; }
    const sz = rt.unboxUint64(rt.ioResultGetValue(res));
    rt.dec(res);
    return if (sz == 8000) 0 else 3;
}
'@
    WriteUtf8NoBom $n1ExePath $n1ExeSrc
    $rN1Build = Invoke-Native $zig @("build-exe", "-O", "ReleaseSafe", "--dep", "lean_rt", "--dep", "generated", "-Mroot=n1_mem_exe.zig", "-Mlean_rt=../../../runtime/src/lean_rt.zig", "--dep", "lean_rt", "-Mgenerated=generated.zig", "-femit-bin=n1_mem.exe")
    if ($rN1Build.ExitCode -eq 0) {
        $pN1 = Start-Process -FilePath "$mtStateOut\n1_mem.exe" -NoNewWindow -PassThru `
            -RedirectStandardOutput "$mtStateOut\n1.stdout" -RedirectStandardError "$mtStateOut\n1.stderr"
        $null = $pN1.Handle
        $peakN1 = [int64]0
        while (-not $pN1.HasExited) {
            try {
                $pN1.Refresh()
                if ($pN1.PrivateMemorySize64 -gt $peakN1) { $peakN1 = $pN1.PrivateMemorySize64 }
            } catch {}
            Start-Sleep -Milliseconds 10
        }
        $pN1.WaitForExit()
        $peakN1MB = [math]::Round($peakN1 / 1MB, 1)
        if ($pN1.ExitCode -eq 0 -and $peakN1 -lt (64 * 1024 * 1024)) {
            Pass "N1: 8,000 shared IO.Ref Array.push peak PrivateMemory=${peakN1MB} MB < 64 MB (was 366 MB)"
        } else {
            Fail "N1 memory check failed: exit=$($pN1.ExitCode) peak=${peakN1MB} MB"
        }
    } else { Fail "N1 exe build failed:`n$($rN1Build.Output)" }

    # N2 negative test: calling lean_rt_finalize() while another thread is inside an exported Lean call must fail loudly!
    $n2ExePath = "$mtStateOut\n2_finalize_race.zig"
    $n2ExeSrc = @'
const std = @import("std");
const rt = @import("lean_rt");
const gen = @import("generated");

var worker_entered: std.atomic.Value(bool) = .init(false);

fn busyWorker() void {
    worker_entered.store(true, .release);
    // Spin inside exported Lean function so g_active_calls >= 1 while main calls finalize
    _ = gen.mt_slow_spin(400_000_000);
}

pub fn main() u8 {
    _ = gen.lean_rt_initialize();
    const t = std.Thread.spawn(.{}, busyWorker, .{}) catch return 2;
    while (!worker_entered.load(.acquire)) {
        std.atomic.spinLoopHint();
    }
    // Wait until the worker actually enters the C ABI wrapper (g_active_calls >= 1)
    while (@atomicLoad(u32, &rt.object.g_active_calls, .acquire) == 0) {
        std.atomic.spinLoopHint();
    }
    // Must panic loudly with "lean_rt_finalize() called while 1 Lean call(s) are still running"
    gen.lean_rt_finalize();
    t.join();
    return 0;
}
'@
    WriteUtf8NoBom $n2ExePath $n2ExeSrc
    $rN2Build = Invoke-Native $zig @("build-exe", "-O", "ReleaseSafe", "--dep", "lean_rt", "--dep", "generated", "-Mroot=n2_finalize_race.zig", "-Mlean_rt=../../../runtime/src/lean_rt.zig", "--dep", "lean_rt", "-Mgenerated=generated.zig", "-femit-bin=n2_finalize_race.exe")
    if ($rN2Build.ExitCode -eq 0) {
        $pN2 = Start-Process -FilePath "$mtStateOut\n2_finalize_race.exe" -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput "$mtStateOut\n2.stdout" -RedirectStandardError "$mtStateOut\n2.stderr"
        $n2Err = ReadNormalizedFile "$mtStateOut\n2.stderr"
        if ($pN2.ExitCode -ne 0 -and ($n2Err -match "lean_rt_finalize\(\) called while \d+ Lean call\(s\) are still running")) {
            Pass "N2: lean_rt_finalize() while worker active fails loudly instead of UAF"
        } else {
            Fail "N2 negative check failed: exit=$($pN2.ExitCode) stderr='$n2Err'"
        }
    } else { Fail "N2 exe build failed:`n$($rN2Build.Output)" }

    # O2 negative test: Zig host calling `gen.l_*` directly wrapped in `rt.CallGuard` catches concurrent `rt.deinit()`!
    $o2ExePath = "$mtStateOut\o2_callguard_race.zig"
    $o2ExeSrc = @'
const std = @import("std");
const rt = @import("lean_rt");
const gen = @import("generated");

var worker_entered: std.atomic.Value(bool) = .init(false);

fn directZigWorker() void {
    const guard = rt.CallGuard.enter();
    defer guard.leave();
    worker_entered.store(true, .release);
    _ = gen.l_mtSlowSpin(400_000_000);
}

pub fn main() u8 {
    if (!gen.initModule()) return 2;
    const t = std.Thread.spawn(.{}, directZigWorker, .{}) catch return 3;
    while (!worker_entered.load(.acquire)) {
        std.atomic.spinLoopHint();
    }
    rt.deinit();
    t.join();
    return 0;
}
'@
    WriteUtf8NoBom $o2ExePath $o2ExeSrc
    $rO2Build = Invoke-Native $zig @("build-exe", "-O", "ReleaseSafe", "--dep", "lean_rt", "--dep", "generated", "-Mroot=o2_callguard_race.zig", "-Mlean_rt=../../../runtime/src/lean_rt.zig", "--dep", "lean_rt", "-Mgenerated=generated.zig", "-femit-bin=o2_callguard_race.exe")
    if ($rO2Build.ExitCode -eq 0) {
        $pO2 = Start-Process -FilePath "$mtStateOut\o2_callguard_race.exe" -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput "$mtStateOut\o2.stdout" -RedirectStandardError "$mtStateOut\o2.stderr"
        $o2Err = ReadNormalizedFile "$mtStateOut\o2.stderr"
        if ($pO2.ExitCode -ne 0 -and ($o2Err -match "lean_rt_finalize\(\) called while \d+ Lean call\(s\) are still running")) {
            Pass "O2: rt.CallGuard protects direct Zig gen.l_* calls against concurrent rt.deinit()"
        } else {
            Fail "O2 CallGuard check failed: exit=$($pO2.ExitCode) stderr='$o2Err'"
        }
    } else { Fail "O2 exe build failed:`n$($rO2Build.Output)" }

    # M4: Concurrent `IO.println` to real redirected file across 8 threads (400 lines, zero interleaving)
    $mtPrintMainPath = "$mtStateOut\mt_println_exe.zig"
    $mtPrintSrc = @"
const std = @import("std");
const rt = @import("lean_rt");
const gen = @import("generated");

fn printWorker(tid: u32) void {
    var i: u32 = 0;
    while (i < 50) : (i += 1) {
        const res = gen.l_mtPrintln(tid, i);
        rt.dec(res);
    }
}

pub fn main() u8 {
    defer rt.deinit();
    if (!gen.initModule()) return 1;
    var threads: [8]std.Thread = undefined;
    for (0..8) |t| {
        threads[t] = std.Thread.spawn(.{}, printWorker, .{@as(u32, @intCast(t))}) catch return 2;
    }
    for (0..8) |t| {
        threads[t].join();
    }
    return 0;
}
"@
    WriteUtf8NoBom $mtPrintMainPath $mtPrintSrc
    $rPrintBuild = Invoke-Native $zig @("build-exe", "-O", "ReleaseSafe", "--dep", "lean_rt", "--dep", "generated", "-Mroot=mt_println_exe.zig", "-Mlean_rt=../../../runtime/src/lean_rt.zig", "--dep", "lean_rt", "-Mgenerated=generated.zig", "-femit-bin=mt_println.exe")
    if ($rPrintBuild.ExitCode -eq 0) {
        $pPrint = Start-Process -FilePath "$mtStateOut\mt_println.exe" -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput "$mtStateOut\mt_println.stdout" -RedirectStandardError "$mtStateOut\mt_println.stderr"
        $pOut = ReadNormalizedFile "$mtStateOut\mt_println.stdout"
        $pErr = ReadNormalizedFile "$mtStateOut\mt_println.stderr"
        $lines = @($pOut -split "`n" | Where-Object { $_.Trim() -ne "" })
        $badLines = @($lines | Where-Object { $_ -notmatch "^tid=[0-7] iter=\d+$" })
        if ($pPrint.ExitCode -eq 0 -and $pErr -ceq "" -and $lines.Count -eq 400 -and $badLines.Count -eq 0) {
            Pass "15_mt_shared_state: 8-thread concurrent IO.println redirected to file -> 400 intact lines (M4, M7)"
        } else {
            Fail "15_mt_shared_state concurrent println failed: exit=$($pPrint.ExitCode) lines=$($lines.Count) bad=$($badLines.Count) err='$pErr'"
        }
    } else { Fail "15_mt_shared_state println build failed:`n$($rPrintBuild.Output)" }
    Pop-Location
} else { Fail "15_mt_shared_state emit failed:`n$($rMtStateEmit.Output)" }

# Verify O1 end-to-end (16_thunk_mt_deinit.lean): persistent Thunk & global holding MT Array from shared IO.Ref
# Must pass GPA zero-leak test, ReleaseSafe native run (no segfault on deinit!), and WASM!
$o1Lean = "$root\tests\cases\16_thunk_mt_deinit.lean"
$o1Out = "$root\tests\out\16_thunk_mt_deinit"
$rO1Emit = Invoke-Native $lake @("exe", "lean2zig", $o1Lean, "-o", $o1Out, "--emit-project", "--runtime-path", "../../../runtime/src/lean_rt.zig")
if ($rO1Emit.ExitCode -eq 0) {
    Push-Location $o1Out
    $rO1Leak = Invoke-Native $zig @("build", "test")
    if ($rO1Leak.ExitCode -eq 0) {
        Pass "16_thunk_mt_deinit zero-leak & zero-double-free gate (std.testing.allocator) (O1)"
    } else { Fail "16_thunk_mt_deinit leak test failed:`n$($rO1Leak.Output)" }

    $rO1Rel = Invoke-Native $zig @("build", "-Doptimize=ReleaseSafe")
    if ($rO1Rel.ExitCode -eq 0) {
        $pO1 = Start-Process -FilePath "$o1Out\zig-out\bin\lean_app.exe" -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput "$o1Out\rel.stdout" -RedirectStandardError "$o1Out\rel.stderr"
        $o1Std = ReadNormalizedFile "$o1Out\rel.stdout"
        $o1Err = ReadNormalizedFile "$o1Out\rel.stderr"
        if ($pO1.ExitCode -eq 0 -and $o1Std -ceq "useT=4 saved10=40 after=1" -and $o1Err -ceq "") {
            Pass "16_thunk_mt_deinit ReleaseSafe clean exit & exact output (no segfault on deinit) (O1)"
        } else { Fail "16_thunk_mt_deinit ReleaseSafe mismatch: exit=$($pO1.ExitCode) out='$o1Std' err='$o1Err'" }
    } else { Fail "16_thunk_mt_deinit ReleaseSafe build failed:`n$($rO1Rel.Output)" }

    $rO1Wasm = Invoke-Native $zig @("build", "-Dtarget=wasm32-freestanding", "-Doptimize=ReleaseSmall")
    if ($rO1Wasm.ExitCode -eq 0) {
        Pass "16_thunk_mt_deinit wasm32-freestanding built ($((Get-Item 'zig-out\bin\lean_app.wasm').Length) bytes)"
    } else { Fail "16_thunk_mt_deinit wasm build failed:`n$($rO1Wasm.Output)" }
    Pop-Location
} else { Fail "16_thunk_mt_deinit emit failed:`n$($rO1Emit.Output)" }

if (Get-Command node -ErrorAction SilentlyContinue) {
    Write-Host "`n=== Step 6: Live WebAssembly Execution + Byte-for-Byte stdout/stderr Diff (Node V8, zero imports) ===" -ForegroundColor Cyan
    $rootFwd = $root.Replace('\', '/')
    $wasmVerifyPath = "$root\tests\out\_verify_wasm.js"
    $wasmVerifyJs = @"
const fs = require('fs');
async function load(rel) {
  return (await WebAssembly.instantiate(fs.readFileSync('$rootFwd/' + rel))).instance.exports;
}
function norm(s) { return s.replace(/\r\n/g, '\n').trim(); }
function readMem(exp, ptr, len) {
  return Buffer.from(new Uint8Array(exp.memory.buffer, ptr, len)).toString('utf8');
}
async function run() {
  const mainCases = [
    { name: '01_adt_recursion', expectExit: 0, noArgsRef: false },
    { name: '02_closures_hof', expectExit: 0, noArgsRef: false },
    { name: '03_bignum_scalars', expectExit: 0, noArgsRef: false },
    { name: '04_collections_cow', expectExit: 0, noArgsRef: false },
    { name: '05_certified_prover', expectExit: 0, noArgsRef: false },
    { name: '07_review_regressions', expectExit: 0, noArgsRef: true },
    { name: '09_uncaught_exception', expectExit: 1, noArgsRef: false },
    { name: '10_json_and_strings', expectExit: 0, noArgsRef: false },
    { name: '11_ref_cycle', expectExit: 0, noArgsRef: false },
    { name: '14_csimp_tailrec', expectExit: 0, noArgsRef: false },
    { name: '17_scalars_math', expectExit: 0, noArgsRef: false },
    { name: '18_containers_closures_misc', expectExit: 0, noArgsRef: false },
  ];
  for (const c of mainCases) {
    const exp = await load('tests/out/' + c.name + '/zig-out/bin/lean_app.wasm');
    exp.lean_rt_capture_start();
    const code = exp.lean_wasm_main();
    const outStr = norm(readMem(exp, exp.lean_rt_stdout_ptr(), exp.lean_rt_stdout_len()));
    const errStr = norm(readMem(exp, exp.lean_rt_stderr_ptr(), exp.lean_rt_stderr_len()));
    exp.lean_rt_capture_stop();
    if (code !== c.expectExit) throw new Error(c.name + ' WASM exit=' + code + ' expected=' + c.expectExit);
    const refBase = '$rootFwd/tests/out/' + c.name + '/' + (c.noArgsRef ? 'lean_noargs' : 'lean');
    const refOut = norm(fs.readFileSync(refBase + '.stdout', 'utf8'));
    const refErr = norm(fs.readFileSync(refBase + '.stderr', 'utf8'));
    if (outStr !== refOut) throw new Error(c.name + ' WASM stdout mismatch!\n--- REF ---\n' + refOut + '\n--- WASM ---\n' + outStr);
    if (errStr !== refErr) throw new Error(c.name + ' WASM stderr mismatch!\n--- REF ---\n' + refErr + '\n--- WASM ---\n' + errStr);
  }

  // Verify 12_init_fail in WASM: returns 1 cleanly with exact stderr and no trap
  const w12 = await load('tests/out/12_init_fail/zig-out/bin/lean_app.wasm');
  w12.lean_rt_capture_start();
  const code12 = w12.lean_wasm_main();
  const out12 = norm(readMem(w12, w12.lean_rt_stdout_ptr(), w12.lean_rt_stdout_len()));
  const err12 = norm(readMem(w12, w12.lean_rt_stderr_ptr(), w12.lean_rt_stderr_len()));
  w12.lean_rt_capture_stop();
  if (code12 !== 1 || out12 !== '' || err12 !== 'uncaught exception: init boom') {
    throw new Error('12_init_fail WASM mismatch: code=' + code12 + ' out=' + out12 + ' err=' + err12);
  }

  // Verify 13_deep_recursion (n=1000) & 14_csimp_tailrec (1,000,000 iterations!) in WASM
  const w13 = await load('tests/out/13_deep_recursion/zig-out/bin/lean_app.wasm');
  w13.lean_rt_capture_start();
  const code13 = w13.lean_wasm_main();
  const out13 = norm(readMem(w13, w13.lean_rt_stdout_ptr(), w13.lean_rt_stdout_len()));
  w13.lean_rt_capture_stop();
  if (code13 !== 0 || out13 !== 'sumTo 1000 = 500500\nbuild len = 1000') {
    throw new Error('13_deep_recursion WASM mismatch: ' + out13);
  }
  const w14 = await load('tests/out/14_csimp_tailrec/zig-out/bin/lean_app.wasm');
  if (w14.lean_csimp_sum(1000000) !== 500000500000n) throw new Error('14_csimp_tailrec WASM export failed');

  // Verify 16_thunk_mt_deinit in WASM
  const w16 = await load('tests/out/16_thunk_mt_deinit/zig-out/bin/lean_app.wasm');
  w16.lean_rt_capture_start();
  const code16 = w16.lean_wasm_main();
  const out16 = norm(readMem(w16, w16.lean_rt_stdout_ptr(), w16.lean_rt_stdout_len()));
  const err16 = norm(readMem(w16, w16.lean_rt_stderr_ptr(), w16.lean_rt_stderr_len()));
  w16.lean_rt_capture_stop();
  if (code16 !== 0 || out16 !== 'useT=4 saved10=40 after=1' || err16 !== '') {
    throw new Error('16_thunk_mt_deinit WASM mismatch: code=' + code16 + ' out=' + out16 + ' err=' + err16);
  }

  const w1 = await load('tests/out/01_adt_recursion/zig-out/bin/lean_app.wasm');
  if (w1.lean_add_u64(10000000000n, 23456789012n) !== 33456789012n) throw new Error('lean_add_u64 failed');
  if (w1.lean_fib_u64(40n) !== 102334155n) throw new Error('lean_fib_u64 failed');

  const w5 = await load('tests/out/05_certified_prover/zig-out/bin/lean_app.wasm');
  if (w5.lean_prove_peirce() !== 1) throw new Error('lean_prove_peirce failed');
  if (w5.lean_refute_non_taut() !== 2) throw new Error('lean_refute_non_taut failed');

  const w6 = await load('tests/out/06_wasm_library/zig-out/bin/lean_app.wasm');
  if (w6.lean_wasm_fib(20) !== 6765) throw new Error('lean_wasm_fib failed');
  if (w6.lean_wasm_gcd(1071n, 462n) !== 21n) throw new Error('lean_wasm_gcd failed');
  if (w6.lean_wasm_peirce_valid() !== 1) throw new Error('lean_wasm_peirce_valid failed');

  // Test C ABI lifecycle (status return) + alloc_bytes/free_bytes + NULL empty string + String round-trip inside WASM
  const w8 = await load('tests/out/08_c_abi_string/zig-out/bin/lean_app.wasm');
  if (w8.lean_rt_initialize() !== 0) throw new Error('lean_rt_initialize failed');
  if (w8.lean_rt_initialize() !== 0) throw new Error('lean_rt_initialize idempotent failed');
  if (w8.lean_sum_range(100) !== 14850n) throw new Error('lean_sum_range failed');

  const emptyObj = w8.lean_rt_mk_string(0, 0);
  if (w8.lean_rt_string_len(emptyObj) !== 0) throw new Error('NULL empty string failed');
  w8.lean_rt_dec(emptyObj);

  const inputBytes = Buffer.from('Lean4->Zig!', 'utf8');
  const bufPtr = w8.lean_rt_alloc_bytes(inputBytes.length);
  if (!bufPtr) throw new Error('lean_rt_alloc_bytes returned null');
  new Uint8Array(w8.memory.buffer, bufPtr, inputBytes.length).set(inputBytes);
  const sObj = w8.lean_rt_mk_string(bufPtr, inputBytes.length);
  w8.lean_rt_free_bytes(bufPtr, inputBytes.length);
  const revObj = w8.lean_reverse_str(sObj);
  const outStr = readMem(w8, w8.lean_rt_string_ptr(revObj), w8.lean_rt_string_len(revObj));
  w8.lean_rt_dec(revObj);
  w8.lean_rt_finalize();
  if (outStr !== '!giZ>-4naeL') throw new Error('lean_reverse_str mismatch: ' + outStr);
}
run().catch(e => { console.error(e); process.exit(1); });
"@
    WriteUtf8NoBom $wasmVerifyPath $wasmVerifyJs
    $rNode = Invoke-Native "node" @($wasmVerifyPath)
    if ($rNode.ExitCode -eq 0) {
        Pass "Live WASM byte-for-byte stdout+stderr diff across ALL 12 main cases + C ABI status/alloc/free/NULL/String round-trip"
    } else {
        Fail "Live WASM execution failed:`n$($rNode.Output)"
    }
    Remove-Item -Force $wasmVerifyPath -ErrorAction SilentlyContinue
}

Pop-Location
Write-Host "`n=========================================" -ForegroundColor Cyan
Write-Host "TOTAL: $passed passed, $failed failed" -ForegroundColor $(if ($failed -eq 0) { "Green" } else { "Red" })
if ($failed -ne 0) { exit 1 }
