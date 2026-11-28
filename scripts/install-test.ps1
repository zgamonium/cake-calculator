# Проверка установщика: тихая установка -> файлы/ярлыки/реестр -> запуск -> тихое удаление -> чистота.
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\install-test.ps1
[CmdletBinding()]
param(
    [string]$Version = '1.0.0',
    [string]$Setup = '',
    [switch]$KeepInstalled
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
if (-not $Setup) { $Setup = Join-Path $Root "artifacts\CakeCalculator-Setup-$Version.exe" }
$Setup = (Resolve-Path $Setup).Path

$InstallDir = Join-Path $env:LOCALAPPDATA 'Programs\CakeCalculator'
$AppExe = Join-Path $InstallDir 'CakeCalculator.exe'
$UninstExe = Join-Path $InstallDir 'unins000.exe'
$StartMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
$GroupDir = Join-Path $StartMenu 'Калькулятор тортов'
$GroupLnk = Join-Path $GroupDir 'Калькулятор тортов.lnk'
$UninstLnk = Join-Path $GroupDir 'Удалить Калькулятор тортов.lnk'

$DesktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Калькулятор тортов.lnk'
$UninstKeys = @(
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{7C3A61B2-9B4E-4F2A-9E51-5F1C2A7D8E10}_is1'
)
$LocalData = Join-Path $env:LOCALAPPDATA 'CakeCalculator'
$RoamingData = Join-Path $env:APPDATA 'CakeCalculator'

$report = [ordered]@{ setup = $Setup; checks = @(); ok = $true }
function Add-Check {
    param([string]$Name, [bool]$Pass, [string]$Detail = '')
    $script:report.checks += [pscustomobject]@{ check = $Name; pass = $Pass; detail = $Detail }
    if (-not $Pass) { $script:report.ok = $false }
    $mark = if ($Pass) { 'PASS' } else { 'FAIL' }
    Write-Host ("[{0}] {1} {2}" -f $mark, $Name, $Detail)
}

function Wait-ProcessExit {
    param([System.Diagnostics.Process]$Process, [int]$Seconds = 180)
    if (-not $Process.WaitForExit($Seconds * 1000)) {
        try { $Process.Kill() } catch { }
        throw "Процесс $($Process.Id) не завершился за $Seconds c"
    }
    return $Process.ExitCode
}

function Stop-CakeCalculator {
    Get-Process -Name 'CakeCalculator' -ErrorAction SilentlyContinue | ForEach-Object {
        try { $_.Kill(); $_.WaitForExit(5000) | Out-Null } catch { }
    }
}

Write-Host "Установщик: $Setup"
Add-Check 'setup существует' (Test-Path $Setup) ("{0:N1} МБ" -f ((Get-Item $Setup).Length / 1MB))

# --- страховка от «уже установлено» из прошлого прогона -----------------------
if (Test-Path $UninstExe) {
    Write-Host 'найдена предыдущая установка — удаляю перед тестом'
    $p = Start-Process -FilePath $UninstExe -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -PassThru
    [void](Wait-ProcessExit -Process $p -Seconds 120)
}

# ------------------------------------------------------------------ установка
Write-Host ''
Write-Host '--- тихая установка ---'
$sw = [Diagnostics.Stopwatch]::StartNew()
$inst = Start-Process -FilePath $Setup -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-' -PassThru -Wait
$sw.Stop()
Add-Check 'установка: код выхода 0' ($inst.ExitCode -eq 0) ("exit=$($inst.ExitCode), $([math]::Round($sw.Elapsed.TotalSeconds,1)) c")

Add-Check 'установлен CakeCalculator.exe' (Test-Path $AppExe) $AppExe
Add-Check 'установлен деинсталлятор unins000.exe' (Test-Path $UninstExe) $UninstExe
Add-Check 'папка в меню «Пуск»' (Test-Path $GroupDir) $GroupDir

# ярлыки проверяем по цели, а не по имени (имя ярлыка удаления зависит от языка)
$appLnkOk = $false
$uninstLnkOk = $false
$appLnkPath = ''
$uninstLnkPath = ''
if (Test-Path $GroupDir) {
    $shell = New-Object -ComObject WScript.Shell
    foreach ($lnk in Get-ChildItem $GroupDir -Filter '*.lnk') {
        $target = ''
        try { $target = $shell.CreateShortcut($lnk.FullName).TargetPath } catch { }
        if ($target -like '*\CakeCalculator.exe') { $appLnkOk = $true; $appLnkPath = $lnk.FullName }
        if ($target -like '*\unins000.exe') { $uninstLnkOk = $true; $uninstLnkPath = $lnk.FullName }
    }
}
Add-Check 'ярлык приложения в меню «Пуск» ведёт на exe' $appLnkOk $appLnkPath
Add-Check 'ярлык удаления в меню «Пуск» ведёт на unins000.exe' $uninstLnkOk $uninstLnkPath

$uninstKey = $UninstKeys[0]
$keyOk = Test-Path $uninstKey
$displayName = ''
$displayVersion = ''
if ($keyOk) {
    $props = Get-ItemProperty $uninstKey
    $displayName = $props.DisplayName
    $displayVersion = $props.DisplayVersion
}
Add-Check 'запись в «Программы и компоненты»' $keyOk $uninstKey
Add-Check 'DisplayName корректен' ($displayName -eq 'Калькулятор тортов') "DisplayName=$displayName"
Add-Check 'DisplayVersion корректен' ($displayVersion -eq $Version) "DisplayVersion=$displayVersion"

$exeInfo = if (Test-Path $AppExe) { (Get-Item $AppExe).VersionInfo } else { $null }
Add-Check 'версия файла 1.0.0.0' ($exeInfo -and $exeInfo.FileVersion -eq "$Version.0") "FileVersion=$($exeInfo.FileVersion)"

# ------------------------------------------------------------------- запуск
Write-Host ''
Write-Host '--- запуск установленного приложения ---'
$app = Start-Process -FilePath $AppExe -PassThru
$hwnd = [IntPtr]::Zero
$deadline = (Get-Date).AddSeconds(25)
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 300
    if ($app.HasExited) { break }
    $app.Refresh()
    if ($app.MainWindowHandle -ne [IntPtr]::Zero) { $hwnd = $app.MainWindowHandle; break }
}
$app.Refresh()
$title = $app.MainWindowTitle
Add-Check 'процесс жив' (-not $app.HasExited) "pid=$($app.Id)"
Add-Check 'окно создано' ($hwnd -ne [IntPtr]::Zero) ('0x{0:X}' -f $hwnd.ToInt64())
Add-Check 'заголовок окна «Калькулятор тортов»' ($title -eq 'Калькулятор тортов') "title='$title'"
Start-Sleep -Seconds 5
$app.Refresh()
Add-Check 'процесс жив через 5 с' (-not $app.HasExited) ''
Add-Check 'UserDataFolder WebView2 создан' (Test-Path (Join-Path $LocalData 'WebView2')) (Join-Path $LocalData 'WebView2')
Add-Check 'window.json создан' (Test-Path (Join-Path $RoamingData 'window.json')) (Join-Path $RoamingData 'window.json')
Stop-CakeCalculator
Start-Sleep -Milliseconds 800

# ------------------------------------------------------------------ удаление
if (-not $KeepInstalled) {
    Write-Host ''
    Write-Host '--- тихое удаление ---'
    if (-not (Test-Path $UninstExe)) {
        Add-Check 'удаление: деинсталлятор найден' $false $UninstExe
    }
    else {
        $un = Start-Process -FilePath $UninstExe -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -PassThru
        $code = Wait-ProcessExit -Process $un -Seconds 180
        Add-Check 'удаление: код выхода 0' ($code -eq 0) "exit=$code"
        Start-Sleep -Seconds 2
        Add-Check 'каталог установки удалён' (-not (Test-Path $InstallDir)) $InstallDir
        Add-Check 'папка ярлыков в меню «Пуск» удалена' (-not (Test-Path $GroupDir)) $GroupDir
        Add-Check 'ярлык удаления удалён' (-not (Test-Path $UninstLnk)) $UninstLnk
        Add-Check 'запись в «Программах и компонентах» удалена' (-not (Test-Path $uninstKey)) ''
        Add-Check 'данные %LOCALAPPDATA%\CakeCalculator удалены' (-not (Test-Path $LocalData)) ''
        Add-Check 'данные %APPDATA%\CakeCalculator удалены' (-not (Test-Path $RoamingData)) ''
        $desktopLeft = Test-Path $DesktopLnk
        Add-Check 'ярлык на рабочем столе не остался (не создавался)' (-not $desktopLeft) ''
    }
}
else {
    Write-Host 'удаление пропущено (-KeepInstalled)'
}

Write-Host ''
Write-Host ('ИТОГО: ' + $(if ($report.ok) { 'ВСЕ ПРОВЕРКИ PASS' } else { 'ЕСТЬ FAIL' }))
$report | ConvertTo-Json -Depth 4
if (-not $report.ok) { exit 1 }
