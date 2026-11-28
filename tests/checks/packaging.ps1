# Проверки упаковки Windows (docs/CONTRACT.md §8, §9): портативный exe, установщик,
# SHA256, окно приложения, тихая установка/удаление без прав администратора.
# Вызывается из tests\run-all.ps1: Invoke-PackagingChecks -Root <repo>

Add-Type -AssemblyName System.Drawing

if (-not ('CakeQaWin' -as [type])) {
    Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;

public static class CakeQaWin
{
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int count);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowTextLength(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdc, uint flags);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();

    public static IntPtr FindWindowForProcess(uint pid, out string title)
    {
        IntPtr found = IntPtr.Zero;
        string foundTitle = string.Empty;
        EnumWindows(delegate (IntPtr hWnd, IntPtr lParam)
        {
            uint windowPid;
            GetWindowThreadProcessId(hWnd, out windowPid);
            if (windowPid != pid) { return true; }
            if (!IsWindowVisible(hWnd)) { return true; }
            int length = GetWindowTextLength(hWnd);
            if (length <= 0) { return true; }
            StringBuilder sb = new StringBuilder(length + 2);
            GetWindowText(hWnd, sb, sb.Capacity);
            found = hWnd;
            foundTitle = sb.ToString();
            return false;
        }, IntPtr.Zero);
        title = foundTitle;
        return found;
    }
}
'@
}

function Get-AppWindowInfo {
    param([System.Diagnostics.Process]$Process)
    $title = ''
    $hwnd = [CakeQaWin]::FindWindowForProcess([uint32]$Process.Id, [ref]$title)
    if ($hwnd -eq [IntPtr]::Zero) {
        return [pscustomobject]@{ Handle = [IntPtr]::Zero; Title = ''; Width = 0; Height = 0; Left = 0; Top = 0 }
    }
    $rect = New-Object CakeQaWin+RECT
    [void][CakeQaWin]::GetWindowRect($hwnd, [ref]$rect)
    return [pscustomobject]@{
        Handle = $hwnd
        Title  = $title
        Width  = $rect.Right - $rect.Left
        Height = $rect.Bottom - $rect.Top
        Left   = $rect.Left
        Top    = $rect.Top
    }
}

function Save-WindowCapture {
    param([IntPtr]$Handle, [string]$Path)
    $rect = New-Object CakeQaWin+RECT
    [void][CakeQaWin]::GetWindowRect($Handle, [ref]$rect)
    $width = $rect.Right - $rect.Left
    $height = $rect.Bottom - $rect.Top
    if ($width -le 0 -or $height -le 0) { return $null }
    # Do NOT call SetForegroundWindow here: activating the window moves focus to the first
    # focusable element and the skip-link ("Перейти к содержимому") slides over the title.
    # That is a capture artifact, not application state (verified: the app's own
    # CapturePreviewAsync and a non-activating PrintWindow both show a clean header).
    # PrintWindow with PW_RENDERFULLCONTENT renders correctly without activation.
    $bitmap = New-Object System.Drawing.Bitmap($width, $height, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $hdc = $graphics.GetHdc()
    $ok = [CakeQaWin]::PrintWindow($Handle, $hdc, 2)
    $graphics.ReleaseHdc($hdc)
    $graphics.Dispose()
    $directory = Split-Path -Parent $Path
    if ($directory -and -not (Test-Path $directory)) { New-Item -ItemType Directory -Force -Path $directory | Out-Null }
    $bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)

    # оценка «окно отрисовано»: разнообразие цветов и доля пустых пикселей
    $stepX = [Math]::Max([int]($width / 60), 1)
    $stepY = [Math]::Max([int]($height / 60), 1)
    $total = 0
    $blank = 0
    $colors = New-Object 'System.Collections.Generic.HashSet[int]'
    for ($y = 0; $y -lt $height; $y += $stepY) {
        for ($x = 0; $x -lt $width; $x += $stepX) {
            $c = $bitmap.GetPixel($x, $y)
            $total += 1
            if (($c.R -gt 245 -and $c.G -gt 245 -and $c.B -gt 245) -or ($c.R -lt 12 -and $c.G -lt 12 -and $c.B -lt 12)) {
                $blank += 1
            }
            if ($colors.Count -lt 2000) { [void]$colors.Add(($c.R -shl 16) -bor ($c.G -shl 8) -bor $c.B) }
        }
    }
    $bitmap.Dispose()
    return [pscustomobject]@{
        Ok             = $ok
        Path           = $Path
        Bytes          = (Get-Item $Path).Length
        Width          = $width
        Height         = $height
        BlankRatio     = [math]::Round(($blank / [Math]::Max($total, 1)), 3)
        DistinctColors = $colors.Count
    }
}

function Start-AppProcess {
    param([string]$ExePath, [string[]]$Arguments = @())
    if ($Arguments.Count -gt 0) {
        return Start-Process -FilePath $ExePath -ArgumentList $Arguments -PassThru
    }
    return Start-Process -FilePath $ExePath -PassThru
}

function Wait-AppWindow {
    param([System.Diagnostics.Process]$Process, [int]$TimeoutSec = 30)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if ($Process.HasExited) { return $null }
        $info = Get-AppWindowInfo -Process $Process
        if ($info.Handle -ne [IntPtr]::Zero -and $info.Width -gt 200) { return $info }
        Start-Sleep -Milliseconds 400
    }
    return $null
}

function Get-WebView2DataFolderSize {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return -1 }
    $bytes = (Get-ChildItem -Path $Path -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
    if ($null -eq $bytes) { return 0 }
    return [long]$bytes
}

function Test-RunasTrustLevel {
    # Быстрый зонд: в некоторых конфигурациях runas /trustlevel запрещён политикой.
    # Без зонда тест тратил бы 90 с на ожидание установки, которая не начнётся.
    param([int]$TimeoutSec = 6)
    $probeOut = Join-Path $env:TEMP ('cake-runas-probe-' + [Guid]::NewGuid().ToString('N').Substring(0, 6) + '.txt')
    $probePs = Join-Path $env:TEMP ('cake-runas-probe-' + [Guid]::NewGuid().ToString('N').Substring(0, 6) + '.ps1')
    try {
        [System.IO.File]::WriteAllText($probePs, "Set-Content -Path '$probeOut' -Value ok -Encoding UTF8",
            (New-Object System.Text.UTF8Encoding($true)))
        Start-Process -FilePath 'runas.exe' -ArgumentList (
            '/trustlevel:0x20000 "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"' + $probePs + '`""'
        ) -WindowStyle Hidden | Out-Null
        $deadline = (Get-Date).AddSeconds($TimeoutSec)
        while ((Get-Date) -lt $deadline) {
            if (Test-Path $probeOut) { return $true }
            Start-Sleep -Milliseconds 300
        }
        return $false
    }
    catch {
        return $false
    }
    finally {
        Remove-Item $probeOut, $probePs -Force -ErrorAction SilentlyContinue
    }
}

function Get-ShortcutTarget {
    param([string]$Path)
    try {
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($Path)
        $target = [string]$shortcut.TargetPath
        [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
        return $target
    }
    catch {
        return ''
    }
}

function Invoke-PackagingChecks {
    param(
        [string]$Root,
        [string]$ScreenshotDir = ''
    )

    $checks = New-CheckList
    [void][CakeQaWin]::SetProcessDPIAware()
    if (-not $ScreenshotDir) { $ScreenshotDir = Join-Path $Root 'docs\screenshots' }
    if (-not (Test-Path $ScreenshotDir)) { New-Item -ItemType Directory -Force -Path $ScreenshotDir | Out-Null }

    $artifacts = Join-Path $Root 'artifacts'
    $portableExe = Join-Path $artifacts 'CakeCalculator-1.0.0-win-x64\CakeCalculator.exe'
    $setupExe = Join-Path $artifacts 'CakeCalculator-Setup-1.0.0.exe'
    $sumsPath = Join-Path $artifacts 'SHA256SUMS.txt'

    # ------------------------------------------------ PKG-01: артефакты ------
    $artifactBad = @()
    if (-not (Test-Path $portableExe)) { $artifactBad += 'нет портативного exe' }
    if (-not (Test-Path $setupExe)) { $artifactBad += 'нет установщика' }
    if (-not (Test-Path $sumsPath)) { $artifactBad += 'нет SHA256SUMS.txt' }
    $publishFiles = @(Get-ChildItem (Split-Path $portableExe -Parent) -File -ErrorAction SilentlyContinue)
    if ($publishFiles.Count -ne 1) { $artifactBad += "в каталоге публикации $($publishFiles.Count) файлов (ожидался 1)" }
    $exeSize = 0
    if (Test-Path $portableExe) { $exeSize = (Get-Item $portableExe).Length }
    if ($exeSize -lt 20MB) { $artifactBad += "exe всего $([math]::Round($exeSize/1MB,1)) МБ" }
    $artifactDetail = if (Test-Path $portableExe) {
        "exe=$([math]::Round($exeSize/1MB,1)) МБ, изменён $((Get-Item $portableExe).LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))"
    } else { 'exe отсутствует' }
    Add-Check -List $checks -Id 'PKG-01' -Ok ($artifactBad.Count -eq 0) `
        -Title 'Артефакты на месте: портативный exe (single-file), установщик, SHA256SUMS.txt' `
        -Detail (($artifactBad + @($artifactDetail)) -join '; ')

    # ------------------------------------------------ PKG-02: SHA256 ---------
    $shaBad = @()
    $shaLines = @()
    if (Test-Path $sumsPath) {
        foreach ($line in Get-Content $sumsPath -Encoding UTF8) {
            if ($line -notmatch '^([0-9A-Fa-f]{64})\s+(.+)$') { continue }
            $expected = $Matches[1].ToUpperInvariant()
            $relative = $Matches[2].Trim()
            $file = Join-Path $artifacts ($relative -replace '/', '\')
            if (-not (Test-Path $file)) { $shaBad += "${relative}: файл не найден"; continue }
            $actual = (Get-FileHash -Path $file -Algorithm SHA256).Hash.ToUpperInvariant()
            $shaLines += ("{0}: {1}" -f $relative, $(if ($actual -eq $expected) { 'совпало' } else { "НЕ совпало (факт $actual)" }))
            if ($actual -ne $expected) { $shaBad += $relative }
        }
        $listed = ([regex]::Matches((Get-Content $sumsPath -Raw -Encoding UTF8), '^[0-9A-Fa-f]{64}', 'Multiline')).Count
        if ($listed -lt 2) { $shaBad += "в SHA256SUMS.txt $listed строк (ожидалось 2)" }
    }
    Add-Check -List $checks -Id 'PKG-02' -Ok ($shaBad.Count -eq 0) `
        -Title 'SHA256SUMS.txt совпадает с фактическими хешами exe и установщика' `
        -Detail (($shaBad + $shaLines) -join '; ')

    # ---------------------------------------- PKG-03: портативный exe --------
    $webviewData = Join-Path $env:LOCALAPPDATA 'CakeCalculator\WebView2'
    $portableProc = $null
    $portableShot = Join-Path $ScreenshotDir 'window.png'
    $portableBad = @()
    $portableDetail = ''
    try {
        $portableProc = Start-AppProcess -ExePath $portableExe
        $windowInfo = Wait-AppWindow -Process $portableProc -TimeoutSec 35
        if (-not $windowInfo) {
            $portableBad += 'окно не появилось за 35 с'
        }
        else {
            Start-Sleep -Seconds 3  # WebView2 дорисовывает содержимое
            $windowInfo = Get-AppWindowInfo -Process $portableProc
            if ($windowInfo.Title -ne 'Калькулятор тортов') {
                $portableBad += "заголовок окна '$($windowInfo.Title)'"
            }
            if ($windowInfo.Width -lt 900 -or $windowInfo.Height -lt 600) {
                $portableBad += "окно $($windowInfo.Width)×$($windowInfo.Height)"
            }
            $capture = Save-WindowCapture -Handle $windowInfo.Handle -Path $portableShot
            if ($capture -and ($capture.BlankRatio -gt 0.85 -or $capture.DistinctColors -lt 15)) {
                $portableBad += "окно похоже на пустое (blank=$($capture.BlankRatio), цветов=$($capture.DistinctColors))"
            }
            $portableDetail = "окно $($windowInfo.Width)×$($windowInfo.Height) «$($windowInfo.Title)»; снимок $([math]::Round($capture.Bytes/1KB)) КБ, цветов=$($capture.DistinctColors), blank=$($capture.BlankRatio)"
        }

        if ($portableProc.HasExited) { $portableBad += "процесс завершился, код $($portableProc.ExitCode)" }
        else {
            Start-Sleep -Seconds 2
            if ($portableProc.HasExited) { $portableBad += 'процесс завершился в течение 2 с' }
        }

        $dataSize = Get-WebView2DataFolderSize -Path $webviewData
        if ($dataSize -lt 0) { $portableBad += "не создан $webviewData" }
        else { $portableDetail += "; WebView2-профиль $([math]::Round($dataSize/1MB,1)) МБ" }
    }
    catch {
        $portableBad += $_.Exception.Message
    }
    finally {
        if ($portableProc -and -not $portableProc.HasExited) {
            Stop-Process -Id $portableProc.Id -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 800
        }
    }
    Add-Check -List $checks -Id 'PKG-03' -Ok ($portableBad.Count -eq 0) `
        -Title 'Портативный CakeCalculator.exe: окно «Калькулятор тортов», UI отрисован, процесс жив, профиль WebView2 создан' `
        -Detail (($portableBad + @($portableDetail)) -join '; ')

    $shotInfo = if (Test-Path $portableShot) { Get-Item $portableShot } else { $null }
    Add-Check -List $checks -Id 'PKG-04' -Ok ($shotInfo -and $shotInfo.Length -lt 400KB -and $shotInfo.Length -gt 5000) `
        -Title 'Скриншот окна docs/screenshots/window.png (PNG, < 400 КБ)' `
        -Detail $(if ($shotInfo) { "$([math]::Round($shotInfo.Length/1KB)) КБ" } else { 'файл не создан' })

    # -------------------------------- PKG-05: установщик без прав админа -----
    $installDir = Join-Path $env:LOCALAPPDATA 'Programs\CakeCalculator'
    $installedExe = Join-Path $installDir 'CakeCalculator.exe'
    $uninstaller = Join-Path $installDir 'unins000.exe'
    $startMenuRoot = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
    $uninstallRegistryRoot = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'

    $issPath = Join-Path $Root 'installer\CakeCalculator.iss'
    $issLowest = $false
    if (Test-Path $issPath) {
        $issLowest = (Get-Content $issPath -Raw -Encoding UTF8) -match 'PrivilegesRequired\s*=\s*lowest'
    }

    $setupLog = Join-Path $env:TEMP 'cake-setup-install.log'
    Remove-Item $setupLog -Force -ErrorAction SilentlyContinue

    $installOk = $false
    $installExit = $null
    $installStarted = (Get-Date)
    $installDetail = ''
    $usedLimitedToken = $false
    try {
        $setupArgs = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/NOCANCEL', ('/LOG=' + $setupLog))
        $runasUsable = Test-RunasTrustLevel
        $runasOk = $false
        if ($runasUsable) {
            try {
                $argLine = '/trustlevel:0x20000 "' + $setupExe + '" ' + ($setupArgs -join ' ')
                Start-Process -FilePath 'runas.exe' -ArgumentList $argLine -WindowStyle Hidden | Out-Null
                $deadline = (Get-Date).AddSeconds(90)
                while ((Get-Date) -lt $deadline) {
                    if (Test-Path $installedExe) { $runasOk = $true; break }
                    Start-Sleep -Milliseconds 700
                }
                if ($runasOk) { $usedLimitedToken = $true }
            }
            catch { $runasOk = $false }
        }

        if (-not $runasOk) {
            $setupProcess = Start-Process -FilePath $setupExe -ArgumentList $setupArgs -PassThru -Wait
            $installExit = $setupProcess.ExitCode
        }

        $deadline = (Get-Date).AddSeconds(120)
        while ((Get-Date) -lt $deadline) {
            if ((Test-Path $installedExe) -and (Test-Path $uninstaller)) { break }
            Start-Sleep -Milliseconds 700
        }
        Start-Sleep -Seconds 2

        $installOk = (Test-Path $installedExe) -and (Test-Path $uninstaller)
        $installDetail = "exe=$(Test-Path $installedExe); unins=$(Test-Path $uninstaller); runas-доступен=$runasUsable; ограниченный токен=$usedLimitedToken; код=$installExit; сек=$([math]::Round(((Get-Date)-$installStarted).TotalSeconds,1))"
        if (-not $installOk -and (Test-Path $setupLog)) {
            $tail = (Get-Content $setupLog -Tail 5 -ErrorAction SilentlyContinue) -join ' / '
            $installDetail += "; лог: $tail"
        }
    }
    catch {
        $installDetail = $_.Exception.Message
    }

    Add-Check -List $checks -Id 'PKG-05' -Ok ($installOk -and $issLowest -and ($usedLimitedToken -or $installExit -eq 0)) `
        -Title 'Тихая per-user установка (/VERYSILENT) без прав администратора: файлы и деинсталлятор на месте' `
        -Detail (("PrivilegesRequired=lowest: $issLowest; " + $installDetail))

    if (-not $installOk) {
        Add-Skip -List $checks -Id 'PKG-06' -Title 'Ярлыки и запись Uninstall' -Detail 'установка не удалась'
        Add-Skip -List $checks -Id 'PKG-07' -Title 'Запуск установленного exe' -Detail 'установка не удалась'
        Add-Skip -List $checks -Id 'PKG-08' -Title 'Тихое удаление' -Detail 'установка не удалась'
        return $checks
    }

    # ------------------------- PKG-06: ярлыки и запись в «Программы и компоненты»
    $allShortcuts = @(Get-ChildItem -Path $startMenuRoot -Recurse -Filter '*.lnk' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like '*Калькулятор тортов*' })
    $appShortcut = $null
    $uninstallShortcut = $null
    foreach ($lnk in $allShortcuts) {
        $target = Get-ShortcutTarget -Path $lnk.FullName
        if ($target -like '*CakeCalculator.exe') { $appShortcut = $lnk }
        elseif ($target -like '*unins*') { $uninstallShortcut = $lnk }
    }
    $uninstallKey = $null
    if (Test-Path $uninstallRegistryRoot) {
        $uninstallKey = Get-ChildItem $uninstallRegistryRoot -ErrorAction SilentlyContinue | Where-Object {
            $displayName = (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).DisplayName
            $displayName -like '*Калькулятор тортов*'
        } | Select-Object -First 1
    }
    $shortcutDetail = if ($appShortcut) {
        "приложение: " + $appShortcut.FullName + " → " + (Get-ShortcutTarget -Path $appShortcut.FullName)
    } else { 'ярлык приложения не найден' }
    if ($uninstallShortcut) { $shortcutDetail += "; деинсталлятор: есть" }
    $registryDetail = if ($uninstallKey) {
        $props = Get-ItemProperty $uninstallKey.PSPath -ErrorAction SilentlyContinue
        "DisplayName='$($props.DisplayName)'; DisplayVersion='$($props.DisplayVersion)'; ключ=$($uninstallKey.PSChildName)"
    } else { 'не найден' }
    Add-Check -List $checks -Id 'PKG-06' -Ok ([bool]$appShortcut -and [bool]$uninstallKey) `
        -Title 'Ярлык приложения в меню «Пуск» (ведёт на exe) и запись в списке установленных программ (HKCU Uninstall)' `
        -Detail ("$shortcutDetail; реестр: $registryDetail")

    # ------------------------- PKG-07: запуск установленного exe ------------
    $installedProc = $null
    $installedBad = @()
    $installedDetail = ''
    try {
        $installedProc = Start-AppProcess -ExePath $installedExe
        $windowInfo = Wait-AppWindow -Process $installedProc -TimeoutSec 35
        if (-not $windowInfo) {
            $installedBad += 'окно не появилось'
        }
        else {
            Start-Sleep -Seconds 3
            $windowInfo = Get-AppWindowInfo -Process $installedProc
            if ($windowInfo.Title -ne 'Калькулятор тортов') { $installedBad += "заголовок '$($windowInfo.Title)'" }
            $capture = Save-WindowCapture -Handle $windowInfo.Handle -Path (Join-Path $env:TEMP 'cake-installed-window.png')
            if ($capture -and $capture.DistinctColors -lt 15) { $installedBad += 'окно пустое' }
            $installedDetail = "окно $($windowInfo.Width)×$($windowInfo.Height), цветов=$($capture.DistinctColors)"
        }
        if ($installedProc.HasExited) { $installedBad += "процесс завершился ($($installedProc.ExitCode))" }
    }
    catch { $installedBad += $_.Exception.Message }
    finally {
        if ($installedProc -and -not $installedProc.HasExited) {
            Stop-Process -Id $installedProc.Id -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 800
        }
    }
    Add-Check -List $checks -Id 'PKG-07' -Ok ($installedBad.Count -eq 0) `
        -Title 'Установленный exe запускается и рисует окно «Калькулятор тортов»' `
        -Detail (($installedBad + @($installedDetail)) -join '; ')

    # ------------------------- PKG-08: тихое удаление ----------------------
    $uninstallLog = Join-Path $env:TEMP 'cake-setup-uninstall.log'
    Remove-Item $uninstallLog -Force -ErrorAction SilentlyContinue
    $uninstallExit = $null
    try {
        $uninstallProcess = Start-Process -FilePath $uninstaller -ArgumentList @(
            '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', ('/LOG=' + $uninstallLog)
        ) -PassThru -Wait
        $uninstallExit = $uninstallProcess.ExitCode
    }
    catch {
        $uninstallExit = -1
    }

    # Деинсталлятор Inno удаляется асинхронно (переименование + удаление) — ждём.
    $deadline = (Get-Date).AddSeconds(90)
    while ((Get-Date) -lt $deadline) {
        $dirGone = -not (Test-Path $installDir)
        $keyGone = $true
        if (Test-Path $uninstallRegistryRoot) {
            $keyGone = -not (Get-ChildItem $uninstallRegistryRoot -ErrorAction SilentlyContinue | Where-Object {
                $displayName = (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).DisplayName
                $displayName -like '*Калькулятор тортов*'
            })
        }
        $lnkGone = -not (Get-ChildItem -Path $startMenuRoot -Recurse -Filter '*.lnk' -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like '*Калькулятор тортов*' })
        if ($dirGone -and $keyGone -and $lnkGone) { break }
        Start-Sleep -Milliseconds 800
    }

    $dirGone = -not (Test-Path $installDir)
    $shortcutGone = -not (Get-ChildItem -Path $startMenuRoot -Recurse -Filter '*.lnk' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like '*Калькулятор тортов*' })
    $keyGone = $true
    if (Test-Path $uninstallRegistryRoot) {
        $keyGone = -not (Get-ChildItem $uninstallRegistryRoot -ErrorAction SilentlyContinue | Where-Object {
            $displayName = (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).DisplayName
            $displayName -like '*Калькулятор тортов*'
        })
    }
    $remnants = @()
    if (-not $dirGone) { $remnants += "осталась папка $installDir" }
    if (-not $shortcutGone) { $remnants += 'остался ярлык в «Пуск»' }
    if (-not $keyGone) { $remnants += 'осталась запись Uninstall' }
    Add-Check -List $checks -Id 'PKG-08' -Ok ($remnants.Count -eq 0 -and $uninstallExit -eq 0) `
        -Title 'Тихое удаление: папка, ярлык и запись Uninstall исчезли' `
        -Detail ("код=$uninstallExit; папка удалена=$dirGone; ярлык удалён=$shortcutGone; реестр очищен=$keyGone" +
            $(if ($remnants.Count) { '; ' + ($remnants -join '; ') } else { '' }))

    return $checks
}
