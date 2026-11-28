# Сквозная проверка печати: страница отправляет postMessage('print'),
# приложение вызывает CoreWebView2.ShowPrintUI(Browser) и показывает встроенное окно печати.
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\test-print.ps1 [-Exe <path>] [-Out <png>]
[CmdletBinding()]
param(
    [string]$Exe = '',
    [string]$Out = '',
    [int]$TimeoutSec = 40
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$Root = Split-Path -Parent $PSScriptRoot
if (-not $Exe) { $Exe = Join-Path $Root 'artifacts\CakeCalculator-1.0.0-win-x64\CakeCalculator.exe' }
if (-not $Out) { $Out = Join-Path $Root 'artifacts\preview-print.png' }
$Exe = (Resolve-Path $Exe).Path
$Out = [System.IO.Path]::GetFullPath($Out)
$outDir = Split-Path -Parent $Out
if ($outDir -and -not (Test-Path $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class WinShotPrint {
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr hdcBlt, uint nFlags);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@

[void][WinShotPrint]::SetProcessDPIAware()

$report = Join-Path $env:TEMP ("cake-print-test-{0}.txt" -f ([guid]::NewGuid().ToString('N').Substring(0, 8)))
Remove-Item $report -ErrorAction SilentlyContinue

$proc = Start-Process -FilePath $Exe -ArgumentList '--print-test', $report -PassThru

try {
    # ждём отчёт о том, что postMessage отработал
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline -and -not (Test-Path $report)) {
        if ($proc.HasExited) { break }
        Start-Sleep -Milliseconds 300
    }

    $reportText = if (Test-Path $report) { (Get-Content $report -Raw -Encoding UTF8) } else { '' }
    $printRequested = $reportText -match 'print-requested:\s*True'

    # окно печати рисуется внутри WebView2 — снимаем всё окно как доказательство
    $hwnd = [IntPtr]::Zero
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Milliseconds 300
        $proc.Refresh()
        if ($proc.MainWindowHandle -ne [IntPtr]::Zero) { $hwnd = $proc.MainWindowHandle; break }
    }
    Start-Sleep -Seconds 4

    $pngSaved = $false
    if ($hwnd -ne [IntPtr]::Zero -and -not $proc.HasExited) {
        [void][WinShotPrint]::SetForegroundWindow($hwnd)
        Start-Sleep -Milliseconds 500
        $rect = New-Object WinShotPrint+RECT
        [void][WinShotPrint]::GetWindowRect($hwnd, [ref]$rect)
        $w = $rect.Right - $rect.Left
        $h = $rect.Bottom - $rect.Top
        if ($w -gt 0 -and $h -gt 0) {
            $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            $hdc = $g.GetHdc()
            $ok = [WinShotPrint]::PrintWindow($hwnd, $hdc, 2)
            $g.ReleaseHdc($hdc)
            $g.Dispose()
            if ($ok) {
                $bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
                $pngSaved = $true
            }
            $bmp.Dispose()
        }
    }

    $result = [ordered]@{
        exe = $Exe
        pid = $proc.Id
        alive = (-not $proc.HasExited)
        printRequested = [bool]$printRequested
        report = $reportText.Trim()
        screenshot = $Out
        screenshotBytes = if ($pngSaved) { (Get-Item $Out).Length } else { 0 }
        pass = ([bool]$printRequested -and $pngSaved)
    }
    $result | ConvertTo-Json -Depth 3

    if (-not $result.pass) { exit 3 }
}
finally {
    if (-not $proc.HasExited) {
        $proc.Kill()
        $proc.WaitForExit(5000) | Out-Null
    }
    Remove-Item $report -ErrorAction SilentlyContinue
}
