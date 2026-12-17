$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$lean = "$env:USERPROFILE\scoop\apps\elan\current\.elan\bin\lean.exe"
if (-not (Test-Path $lean)) { $lean = "lean" }

$prefix = (& $lean --print-prefix).Trim()
$initDir = Join-Path $prefix "src\lean\Init"
$externMapFile = Join-Path $root "Lean2Zig\ExternMap.lean"

$initExterns = [System.Collections.Generic.HashSet[string]]::new()
$initExports = [System.Collections.Generic.HashSet[string]]::new()

Get-ChildItem -Path $initDir -Filter "*.lean" -Recurse | ForEach-Object {
    $content = Get-Content $_.FullName -Raw
    foreach ($m in [regex]::Matches($content, 'extern\s+"([A-Za-z0-9_]+)"')) {
        [void]$initExterns.Add($m.Groups[1].Value)
    }
    foreach ($m in [regex]::Matches($content, '@\[export\s+([A-Za-z0-9_]+)\]')) {
        [void]$initExports.Add($m.Groups[1].Value)
    }
}

$mapped = [System.Collections.Generic.HashSet[string]]::new()
$mapContent = Get-Content $externMapFile -Raw
foreach ($m in [regex]::Matches($mapContent, '\|\s+"([A-Za-z0-9_]+)"\s*=>')) {
    [void]$mapped.Add($m.Groups[1].Value)
}

$missingPure = New-Object System.Collections.Generic.List[string]
$missingTier2 = New-Object System.Collections.Generic.List[string]
foreach ($sym in ($initExterns | Sort-Object)) {
    if ($mapped.Contains($sym) -or $initExports.Contains($sym)) { continue }
    if ($sym -match '^lean_(io_|uv_|fs_|chmod|decode_|sharecommon|state_sharecommon|option_get_or_block|dbg_sleep|get_githash|set_st|runtime_)') {
        $missingTier2.Add($sym)
    } else {
        $missingPure.Add($sym)
    }
}

$extraMapped = New-Object System.Collections.Generic.List[string]
foreach ($sym in ($mapped | Sort-Object)) {
    if (-not $initExterns.Contains($sym)) {
        $extraMapped.Add($sym)
    }
}

Write-Host "Init @[extern] total: $($initExterns.Count), @[export] bootstrap: $($initExports.Count), ExternMap: $($mapped.Count)" -ForegroundColor Cyan
Write-Host "Unmapped pure/non-IO Init externs ($($missingPure.Count)):" -ForegroundColor Yellow
$missingPure | ForEach-Object { Write-Host "  - $_" }
Write-Host "Unmapped Tier-2 OS/IO/Async Init externs ($($missingTier2.Count)) (expected out of Tier-1 scope)" -ForegroundColor DarkGray
Write-Host "ExternMap entries not appearing in Init @[extern] ($($extraMapped.Count)) (compiler/runtime direct helpers):" -ForegroundColor DarkGray
$extraMapped | ForEach-Object { Write-Host "  * $_" }
