# Audits Zig runtime public function coverage and Lean2Zig/ExternMap.lean exercise coverage
# across runtime/test/*.zig and generated test projects in tests/out/*/*.zig.
# Compatible with both Windows PowerShell 5.1 and PowerShell 7 (pwsh).
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
$rtDir = Join-Path $root "runtime\src"
$rtTestDir = Join-Path $root "runtime\test"
$outDir = Join-Path $root "tests\out"

# Collect all rt.* and method invocation tokens from tests + generated Zig projects
$corpusFiles = @()
if (Test-Path $rtTestDir) {
    $corpusFiles += Get-ChildItem -Path $rtTestDir -Filter "*.zig" -File | ForEach-Object { $_.FullName }
}
if (Test-Path $outDir) {
    $corpusFiles += Get-ChildItem -Path $outDir -Filter "*.zig" -Recurse -File | ForEach-Object { $_.FullName }
}
$corpusFiles += (Join-Path $root "tests\run_diff_tests.ps1")

$rtTokens = New-Object 'System.Collections.Generic.HashSet[string]'
$methodTokens = New-Object 'System.Collections.Generic.HashSet[string]'
$hasMulAddF64 = $false
$hasMulAddF32 = $false

foreach ($cf in $corpusFiles) {
    $txt = [System.IO.File]::ReadAllText($cf, [System.Text.UTF8Encoding]::new($false))
    foreach ($m in [regex]::Matches($txt, '\brt(?:\.[A-Za-z0-9_]+)+')) {
        [void]$rtTokens.Add($m.Value)
    }
    foreach ($m in [regex]::Matches($txt, '\.([A-Za-z0-9_]+)\s*\(')) {
        [void]$methodTokens.Add($m.Groups[1].Value)
    }
    if ($txt.Contains('@mulAdd(f64,')) { $hasMulAddF64 = $true }
    if ($txt.Contains('@mulAdd(f32,')) { $hasMulAddF32 = $true }
}

# Parse lean_rt.zig re-export aliases
$leanRtSrc = [System.IO.File]::ReadAllText((Join-Path $rtDir "lean_rt.zig"), [System.Text.UTF8Encoding]::new($false))
$origToAliases = @{}
foreach ($m in [regex]::Matches($leanRtSrc, '(?m)^\s*pub\s+const\s+([A-Za-z0-9_]+)\s*=\s*([a-z_]+)\.([A-Za-z0-9_]+)\s*;')) {
    $key = "$($m.Groups[2].Value).$($m.Groups[3].Value)"
    if (-not $origToAliases.ContainsKey($key)) { $origToAliases[$key] = @() }
    $origToAliases[$key] += $m.Groups[1].Value
}

# 1. ExternMap.lean Tier-1 coverage (.call + .template)
$emapSrc = [System.IO.File]::ReadAllText((Join-Path $root "Lean2Zig\ExternMap.lean"), [System.Text.UTF8Encoding]::new($false))
$callMatches = [regex]::Matches($emapSrc, '\|\s*"([^"]+)"\s*=>\s*some\s*\(\.call\s+"([^"]+)"\)')
$tplMatches = [regex]::Matches($emapSrc, '\|\s*"([^"]+)"\s*=>\s*some\s*\(\.template\s+"([^"]+)"\)')
$emapTotal = $callMatches.Count + $tplMatches.Count
$emapHit = 0
$emapMissed = @()

foreach ($m in $callMatches) {
    $cName = $m.Groups[1].Value
    $zFn = $m.Groups[2].Value
    if ($rtTokens.Contains($zFn)) {
        $emapHit++
    } else {
        $emapMissed += "$cName -> $zFn"
    }
}
foreach ($m in $tplMatches) {
    $cName = $m.Groups[1].Value
    $pat = $m.Groups[2].Value
    $ok = ($pat.Contains('f64') -and $hasMulAddF64) -or ($pat.Contains('f32') -and $hasMulAddF32)
    if ($ok) { $emapHit++ } else { $emapMissed += "$cName -> template($pat)" }
}

$emapPct = [math]::Round((100.0 * $emapHit) / [math]::Max(1, $emapTotal), 2)
Write-Host ("=== ExternMap Tier-1 Exercise Coverage: {0}/{1} ({2}%) ===" -f $emapHit, $emapTotal, $emapPct) -ForegroundColor Cyan
if ($emapMissed.Count -gt 0) {
    Write-Host "Missed ExternMap entries:" -ForegroundColor Yellow
    $emapMissed | ForEach-Object { Write-Host "  $_" }
}

# 2. Zig Runtime pub fn coverage
$rtFiles = Get-ChildItem -Path $rtDir -Filter "*.zig" -File | Where-Object { $_.Name -ne "lean_rt.zig" -and $_.Name -ne "wasm_smoke.zig" } | Sort-Object Name
$internalCounts = @{}
$fileContents = @{}
foreach ($rf in $rtFiles) {
    $c = [System.IO.File]::ReadAllText($rf.FullName, [System.Text.UTF8Encoding]::new($false))
    $fileContents[$rf.Name] = $c
    foreach ($m in [regex]::Matches($c, '\b[A-Za-z_][A-Za-z0-9_]*\b')) {
        $tok = $m.Value
        if ($internalCounts.ContainsKey($tok)) { $internalCounts[$tok]++ } else { $internalCounts[$tok] = 1 }
    }
}

Write-Host "`n=== Zig Runtime pub fn Coverage ===" -ForegroundColor Cyan
$totalFns = 0
$totalDirect = 0
$totalAny = 0
$scalarPrefixes = @("U8","U16","U32","U64","USz","I8","I16","I32","I64","ISz")
$objMethods = @("objsPtr","scalarBasePtr","dataPtr","valuePtr","lock","unlock","enter","leave")

foreach ($rf in $rtFiles) {
    $fname = $rf.Name
    $mod = [System.IO.Path]::GetFileNameWithoutExtension($fname)
    $fnMatches = [regex]::Matches($fileContents[$fname], '(?m)^\s*pub\s+(?:inline\s+)?fn\s+([A-Za-z0-9_]+)\s*\(')
    $direct = 0
    $anyHit = 0
    $missedDirect = @()
    foreach ($m in $fnMatches) {
        $fn = $m.Groups[1].Value
        $key = "$mod.$fn"
        $hit = $rtTokens.Contains("rt.$fn") -or $rtTokens.Contains("rt.$mod.$fn")
        if (-not $hit -and $origToAliases.ContainsKey($key)) {
            foreach ($a in $origToAliases[$key]) {
                if ($rtTokens.Contains("rt.$a")) { $hit = $true; break }
            }
        }
        if (-not $hit -and $fname -eq "scalar.zig") {
            foreach ($p in $scalarPrefixes) {
                if ($rtTokens.Contains("rt.scalar.$p.$fn")) { $hit = $true; break }
            }
        }
        if (-not $hit -and $fname -eq "object.zig" -and ($objMethods -contains $fn)) {
            if ($methodTokens.Contains($fn)) { $hit = $true }
        }
        if ($hit) {
            $direct++
            $anyHit++
        } elseif ($internalCounts.ContainsKey($fn) -and $internalCounts[$fn] -gt 1) {
            $anyHit++
            $missedDirect += $fn
        } else {
            $missedDirect += $fn
        }
    }
    $cnt = $fnMatches.Count
    $totalFns += $cnt
    $totalDirect += $direct
    $totalAny += $anyHit
    $pDir = [math]::Round((100.0 * $direct) / [math]::Max(1, $cnt), 2)
    $pAny = [math]::Round((100.0 * $anyHit) / [math]::Max(1, $cnt), 2)
    Write-Host ("  {0,-16} : {1,3}/{2,3} direct ({3,6}%) | {4,3}/{2,3} direct+internal ({5,6}%)" -f $fname, $direct, $cnt, $pDir, $anyHit, $pAny)
    if ($missedDirect.Count -gt 0) {
        Write-Host ("    non-direct: {0}" -f ($missedDirect -join ", ")) -ForegroundColor DarkGray
    }
}

$totDirPct = [math]::Round((100.0 * $totalDirect) / [math]::Max(1, $totalFns), 2)
$totAnyPct = [math]::Round((100.0 * $totalAny) / [math]::Max(1, $totalFns), 2)
Write-Host ("  {0,-16} : {1,3}/{2,3} direct ({3,6}%) | {4,3}/{2,3} direct+internal ({5,6}%)" -f "TOTAL", $totalDirect, $totalFns, $totDirPct, $totalAny, $totAnyPct) -ForegroundColor Green

if ($emapPct -lt 99.0 -or $totDirPct -lt 99.0) {
    Write-Host "Coverage threshold (< 99%) NOT met!" -ForegroundColor Red
    exit 1
}
Write-Host "`nPASS: Both ExternMap Tier-1 ($emapPct%) and Zig Runtime direct pub fn ($totDirPct%) coverage >= 99%!" -ForegroundColor Green
