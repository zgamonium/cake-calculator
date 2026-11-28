# Раннер автотестов «Калькулятора тортов» (docs/CONTRACT.md §9).
#
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\run-all.ps1
#   powershell.exe ... -File tests\run-all.ps1 -SkipPackaging   # без установки/удаления exe
#   powershell.exe ... -File tests\run-all.ps1 -SkipBrowser     # без Chromium (только статика/сервер)
#
# Возвращает exit code 0, если нет ни одного FAIL, иначе 1.
# Печатает краткую сводку «PASS n / FAIL m / SKIP k» и сохраняет полный отчёт в JSON.
[CmdletBinding()]
param(
    [int]$Port = 8765,
    [switch]$SkipPackaging,
    [switch]$SkipBrowser,
    [string]$JsonOut = '',
    [string]$ReportOut = ''
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

# Safety net: Windows PowerShell 5.1 parses a .ps1 without a UTF-8 BOM as ANSI and
# then fails on Cyrillic strings. All repository scripts are kept with a BOM; this
# repairs any file that lost it (for example after an external edit) before loading.
function Repair-ScriptBom {
    param([string]$Directory)
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    foreach ($file in Get-ChildItem -Path $Directory -Recurse -File -Filter *.ps1) {
        $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { continue }
        $text = [System.Text.Encoding]::UTF8.GetString($bytes)
        if ($text -match '[\u0400-\u04FF]') {
            [System.IO.File]::WriteAllText($file.FullName, $text, $utf8Bom)
            Write-Host ("  BOM восстановлен: {0}" -f $file.Name) -ForegroundColor Yellow
        }
    }
}
Repair-ScriptBom -Directory $PSScriptRoot
$repoScripts = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
if (Test-Path $repoScripts) { Repair-ScriptBom -Directory (Join-Path $repoScripts '..\scripts') }

. (Join-Path $PSScriptRoot 'lib\common.ps1')
. (Join-Path $PSScriptRoot 'cdp.ps1')
. (Join-Path $PSScriptRoot 'checks\server.ps1')
. (Join-Path $PSScriptRoot 'checks\static.ps1')
. (Join-Path $PSScriptRoot 'checks\browser.ps1')
. (Join-Path $PSScriptRoot 'checks\print.ps1')
. (Join-Path $PSScriptRoot 'checks\packaging.ps1')

if (-not $JsonOut) { $JsonOut = Join-Path $PSScriptRoot 'results\last-run.json' }
if (-not $ReportOut) { $ReportOut = Join-Path $PSScriptRoot 'results\last-run.txt' }
$jsonDir = Split-Path -Parent $JsonOut
if ($jsonDir -and -not (Test-Path $jsonDir)) { New-Item -ItemType Directory -Force -Path $jsonDir | Out-Null }

$startedAt = Get-Date
$stopwatch = [Diagnostics.Stopwatch]::StartNew()
$all = New-CheckList
$server = $null
$session = $null

Write-Host ''
Write-Host '==================================================================' -ForegroundColor White
Write-Host '  Калькулятор тортов — автотесты (QA)' -ForegroundColor White
Write-Host ("  {0}" -f $startedAt.ToString('yyyy-MM-dd HH:mm:ss')) -ForegroundColor DarkGray
Write-Host '==================================================================' -ForegroundColor White

function Write-AllChecks {
    param($List)
    foreach ($check in $List) { Write-CheckLine -Check $check }
}

try {
    # ------------------------------------------------------------------ 1 ---
    Write-Section '1. Окружение'
    $dotnetVersion = 'нет'
    try {
        $candidates = New-Object System.Collections.Generic.List[string]
        if ($env:DOTNET_ROOT) { $candidates.Add((Join-Path $env:DOTNET_ROOT 'dotnet.exe')) | Out-Null }
        $candidates.Add((Join-Path $env:LOCALAPPDATA 'dotnet-sdk\dotnet.exe')) | Out-Null
        $dotnetCommand = Get-Command dotnet -ErrorAction SilentlyContinue
        if ($dotnetCommand -and $dotnetCommand.Path) { $candidates.Add([string]$dotnetCommand.Path) | Out-Null }
        foreach ($candidate in $candidates) {
            if (-not $candidate -or -not (Test-Path $candidate)) { continue }
            $version = (& $candidate --version 2>$null | Select-Object -First 1)
            if ($LASTEXITCODE -eq 0 -and $version) {
                $dotnetVersion = ("{0} ({1})" -f $version, $candidate)
                break
            }
        }
    }
    catch { $dotnetVersion = 'ошибка проверки: ' + $_.Exception.Message }
    $edgePath = ''
    try { $edgePath = Get-CdpEdgePath } catch { }
    $edgeVersion = if ($edgePath) { (Get-Item $edgePath).VersionInfo.FileVersion } else { 'нет' }
    $psVersion = $PSVersionTable.PSVersion.ToString()
    $webView2 = Get-ChildItem 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients' -ErrorAction SilentlyContinue |
        Where-Object { (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).name -like '*WebView2*' } |
        ForEach-Object { (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).pv } |
        Select-Object -First 1
    Write-Host ("  ОС:            {0}" -f [System.Environment]::OSVersion.VersionString)
    Write-Host ("  PowerShell:    {0} ({1})" -f $psVersion, $PSVersionTable.PSEdition)
    Write-Host ("  Edge:          {0} {1}" -f $edgeVersion, $edgePath)
    Write-Host ("  WebView2:      {0}" -f $(if ($webView2) { $webView2 } else { 'не найден в реестре' }))
    Write-Host ("  .NET SDK:      {0}" -f $dotnetVersion)
    Write-Host ("  Порт:          {0}" -f $Port)

    # ------------------------------------------------------------------ 2 ---
    Write-Section '2. Статические проверки src/'
    $staticChecks = Invoke-StaticChecks -Root $Root
    foreach ($check in $staticChecks) { $all.Add($check) | Out-Null }
    Write-AllChecks -List $staticChecks

    # ------------------------------------------------------------------ 3 ---
    Write-Section '3. Статический сервер scripts/serve.ps1'
    $serverChecks = Invoke-ServerChecks -Root $Root -Port $Port
    foreach ($check in $serverChecks) { $all.Add($check) | Out-Null }
    Write-AllChecks -List $serverChecks

    # ------------------------------------------------------------------ 4 ---
    if ($SkipBrowser) {
        Add-Skip -List $all -Id 'B-00' -Title 'Браузерные проверки (формулы, UI, адаптив, file://)' -Detail 'пропущено -SkipBrowser'
        Write-Section '4. Браузерные проверки — ПРОПУЩЕНЫ (-SkipBrowser)'
    }
    else {
        Write-Section '4. Браузер: формулы, UI, клавиатура, адаптив, file://'
        $server = Start-TestServer -Root $Root -Port $Port -Quiet
        if (-not (Wait-TestServer -Port $Port -TimeoutSec 25)) {
            Add-Fail -List $all -Id 'B-00' -Title 'Сервер для браузерных проверок поднялся' -Detail "нет ответа на http://localhost:$Port/index.html"
        }
        else {
            $browserChecks = Invoke-BrowserChecks -Root $Root -Port $Port
            foreach ($check in $browserChecks) { $all.Add($check) | Out-Null }
            Write-AllChecks -List $browserChecks
        }
    }

    # ------------------------------------------------------------------ 5 ---
    if ($SkipBrowser) {
        Add-Skip -List $all -Id 'PR-00' -Title 'Проверки печати' -Detail 'пропущено -SkipBrowser'
        Write-Section '5. Печать — ПРОПУЩЕНА (-SkipBrowser)'
    }
    else {
        Write-Section '5. Печать: print-медиа, PDF, скриншот A4'
        if (-not $server) {
            $server = Start-TestServer -Root $Root -Port $Port -Quiet
            [void](Wait-TestServer -Port $Port -TimeoutSec 25)
        }
        $printChecks = Invoke-PrintChecks -Root $Root -Port $Port
        foreach ($check in $printChecks) { $all.Add($check) | Out-Null }
        Write-AllChecks -List $printChecks
    }

    # ------------------------------------------------------------------ 7 ---
    if ($SkipPackaging) {
        Add-Skip -List $all -Id 'PKG-00' -Title 'Упаковка Windows (exe, установщик, удаление)' -Detail 'пропущено -SkipPackaging'
        Write-Section '7. Упаковка — ПРОПУЩЕНА (-SkipPackaging)'
    }
    else {
        Write-Section '7. Упаковка Windows: portable exe, установщик, удаление'
        $packagingChecks = Invoke-PackagingChecks -Root $Root
        foreach ($check in $packagingChecks) { $all.Add($check) | Out-Null }
        Write-AllChecks -List $packagingChecks
    }
# ------------------------------------------------------------------ 6 ---
    Write-Section '6. Скриншоты и документация'
    $screenshotDir = Join-Path $Root 'docs\screenshots'
    $expectedShots = @(
        @{ Name = 'app-desktop.png'; Width = 1280; Height = 900 },
        @{ Name = 'app-mobile.png'; Width = 390; Height = 844 },
        @{ Name = 'print-a4.png'; Width = 794; Height = 1123 },
        @{ Name = 'window.png'; Width = 0; Height = 0 }
    )
    $shotBad = @()
    $shotDetail = @()
    foreach ($expected in $expectedShots) {
        $path = Join-Path $screenshotDir $expected.Name
        if (-not (Test-Path $path)) { $shotBad += "нет $($expected.Name)"; continue }
        $size = if ($expected.Name -like '*.png') { Get-CdpImageSize -Path $path } else { $null }
        if (-not $size) { $shotBad += "$($expected.Name): не PNG"; continue }
        if ($expected.Width -gt 0 -and ($size.Width -ne $expected.Width -or $size.Height -ne $expected.Height)) {
            $shotBad += ("{0}: {1}×{2}, ждали {3}×{4}" -f $expected.Name, $size.Width, $size.Height, $expected.Width, $expected.Height)
        }
        if ($size.Bytes -gt 400KB) { $shotBad += ("{0}: {1} КБ > 400 КБ" -f $expected.Name, [math]::Round($size.Bytes/1KB)) }
        $shotDetail += ("{0}={1}×{2} ({3} КБ)" -f $expected.Name, $size.Width, $size.Height, [math]::Round($size.Bytes/1KB))
    }
    Add-Check -List $all -Id 'DOC-01' -Ok ($shotBad.Count -eq 0) `
        -Title 'docs/screenshots: 4 PNG с точными именами и размерами из README' `
        -Detail (($shotBad + $shotDetail) -join '; ')

    $readmePath = Join-Path $Root 'README.md'
    $readmeBad = @()
    if (Test-Path $readmePath) {
        $readme = Get-Content $readmePath -Raw -Encoding UTF8
        foreach ($expected in $expectedShots) {
            if ($readme -notmatch [regex]::Escape($expected.Name)) { $readmeBad += "README не ссылается на $($expected.Name)" }
        }
    }
    else { $readmeBad += 'нет README.md' }
    Add-Check -List $all -Id 'DOC-02' -Ok ($readmeBad.Count -eq 0) `
        -Title 'README ссылается на все четыре скриншота' -Detail ($readmeBad -join '; ')

    $buildDoc = Join-Path $Root 'docs\BUILD.md'
    Add-Check -List $all -Id 'DOC-03' -Ok (Test-Path $buildDoc) `
        -Title 'docs/BUILD.md существует (инструкция сборки и выбор установщика)' `
        -Detail $(if (Test-Path $buildDoc) { "$([math]::Round((Get-Item $buildDoc).Length/1KB,1)) КБ" } else { 'файла нет' })

    
}
catch {
    Add-Fail -List $all -Id 'RUN-00' -Title 'Раннер выполнился без исключений' -Detail ($_.Exception.Message + ' @ ' + $_.InvocationInfo.PositionMessage)
}
finally {
    if ($session) { Stop-CdpSession -Session $session }
    if ($server) { Stop-TestServer -Server $server }
    # не оставляем за собой висящих тестовых серверов (иначе они держат stdout-пайп)
    $swept = Stop-AllTestServers -PortRangeStart $Port
    if ($swept -gt 0) { Write-Host ("  Подметено тестовых серверов: {0}" -f $swept) -ForegroundColor DarkGray }
}

$stopwatch.Stop()
$summary = Get-CheckSummary -List $all

Write-Host ''
Write-Host '==================================================================' -ForegroundColor White
if ($summary.Fail -eq 0) {
    Write-Host ("  ИТОГ: PASS {0} / FAIL {1} / SKIP {2}" -f $summary.Pass, $summary.Fail, $summary.Skip) -ForegroundColor Green
}
else {
    Write-Host ("  ИТОГ: PASS {0} / FAIL {1} / SKIP {2}" -f $summary.Pass, $summary.Fail, $summary.Skip) -ForegroundColor Red
}
Write-Host ("  Время: {0:N1} c" -f $stopwatch.Elapsed.TotalSeconds) -ForegroundColor DarkGray
Write-Host '==================================================================' -ForegroundColor White

if ($summary.Fail -gt 0) {
    Write-Host ''
    Write-Host '  ПРОВАЛЕННЫЕ ПРОВЕРКИ:' -ForegroundColor Red
    foreach ($failed in ($all | Where-Object { $_.Status -eq 'FAIL' })) {
        Write-Host ("   • {0} — {1}" -f $failed.Id, $failed.Title) -ForegroundColor Red
        if ($failed.Detail) { Write-Host ("     {0}" -f $failed.Detail) -ForegroundColor DarkRed }
    }
}
if ($summary.Skip -gt 0) {
    Write-Host ''
    Write-Host '  ПРОПУЩЕНО:' -ForegroundColor Yellow
    foreach ($skipped in ($all | Where-Object { $_.Status -eq 'SKIP' })) {
        Write-Host ("   • {0} — {1}: {2}" -f $skipped.Id, $skipped.Title, $skipped.Detail) -ForegroundColor Yellow
    }
}

$result = [pscustomobject]@{
    startedAt = $startedAt.ToString('o')
    elapsedSec = [math]::Round($stopwatch.Elapsed.TotalSeconds, 1)
    summary = $summary
    checks = $all
}
try {
    $result | ConvertTo-Json -Depth 6 | Set-Content -Path $JsonOut -Encoding UTF8
    Write-Host ''
    Write-Host ("  JSON: {0}" -f $JsonOut) -ForegroundColor DarkGray

    $lines = @()
    $lines += ("КАЛЬКУЛЯТОР ТОРТОВ — автотесты, {0}" -f $startedAt.ToString('yyyy-MM-dd HH:mm:ss'))
    $lines += ("PASS {0} / FAIL {1} / SKIP {2} за {3:N1} c" -f $summary.Pass, $summary.Fail, $summary.Skip, $stopwatch.Elapsed.TotalSeconds)
    $lines += ''
    foreach ($check in $all) {
        $lines += ("[{0}] {1} — {2}" -f $check.Status, $check.Id, $check.Title)
        if ($check.Detail) { $lines += ("      " + $check.Detail) }
    }
    $lines | Set-Content -Path $ReportOut -Encoding UTF8
    Write-Host ("  TXT:  {0}" -f $ReportOut) -ForegroundColor DarkGray
}
catch {
    Write-Host ("  Не удалось сохранить отчёт: " + $_.Exception.Message) -ForegroundColor Yellow
}

if ($summary.Fail -gt 0) { exit 1 }
exit 0
