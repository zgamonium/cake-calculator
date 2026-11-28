# Запуск exe, проверка окна и снимок окна в PNG.
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\capture-window.ps1 -Exe <path> -Out <png> [-ExtraArgs --scroll-top]
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Exe,
    [Parameter(Mandatory = $true)][string]$Out,
    [int]$WaitSeconds = 25,
    [int]$MinAliveSeconds = 5,
    [string[]]$ExtraArgs = @('--scroll-top'),
    [switch]$KeepProcess
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class WinShot {
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr hdcBlt, uint nFlags);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@

[void][WinShot]::SetProcessDPIAware()

$exePath = (Resolve-Path $Exe).Path
$outPath = [System.IO.Path]::GetFullPath($Out)
$outDir = Split-Path -Parent $outPath
if ($outDir -and -not (Test-Path $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }

$exeInfo = Get-Item $exePath
$version = $exeInfo.VersionInfo.FileVersion

$proc = if ($ExtraArgs.Count -gt 0) {
    Start-Process -FilePath $exePath -ArgumentList $ExtraArgs -PassThru
}
else {
    Start-Process -FilePath $exePath -PassThru
}
$sw = [Diagnostics.Stopwatch]::StartNew()

# ждём появления главного окна
$hwnd = [IntPtr]::Zero
$deadline = (Get-Date).AddSeconds($WaitSeconds)
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 300
    if ($proc.HasExited) { break }
    $proc.Refresh()
    if ($proc.MainWindowHandle -ne [IntPtr]::Zero) {
        $hwnd = $proc.MainWindowHandle
        break
    }
}

function Get-BlankScore {
    param([System.Drawing.Bitmap]$Bitmap)
    # доля «пустых» пикселей (почти белые/чёрные) — признак неотрисованного окна
    $w = $Bitmap.Width; $h = $Bitmap.Height
    $stepX = [Math]::Max([int]($w / 40), 1)
    $stepY = [Math]::Max([int]($h / 40), 1)
    $total = 0; $blank = 0
    $distinct = @{}
    for ($y = 0; $y -lt $h; $y += $stepY) {
        for ($x = 0; $x -lt $w; $x += $stepX) {
            $c = $Bitmap.GetPixel($x, $y)
            $total++
            if (($c.R -gt 245 -and $c.G -gt 245 -and $c.B -gt 245) -or ($c.R -lt 12 -and $c.G -lt 12 -and $c.B -lt 12)) { $blank++ }
            $key = "$($c.R),$($c.G),$($c.B)"
            if ($distinct.Count -lt 500 -and -not $distinct.ContainsKey($key)) { $distinct[$key] = 1 }
        }
    }
    return [pscustomobject]@{
        BlankRatio = if ($total -gt 0) { [math]::Round($blank / $total, 3) } else { 1.0 }
        DistinctColors = $distinct.Count
    }
}

$result = [ordered]@{
    exe = $exePath
    fileVersion = $version
    pid = $proc.Id
    mainWindowTitle = ''
    windowHandle = ''
    windowRect = ''
    elapsedSec = 0
    aliveAfterMin = $false
    method = ''
    blankRatio = ''
    distinctColors = ''
    png = ''
    pngBytes = 0
}

$saved = $false
if ($hwnd -ne [IntPtr]::Zero) {
    $proc.Refresh()
    $result.mainWindowTitle = $proc.MainWindowTitle
    $result.windowHandle = ('0x{0:X}' -f $hwnd.ToInt64())

    # даём WebView2 отрисовать контент (и при --scroll-top — вернуться наверх)
    Start-Sleep -Milliseconds 3200

    $rect = New-Object WinShot+RECT
    [void][WinShot]::GetWindowRect($hwnd, [ref]$rect)
    $w = $rect.Right - $rect.Left
    $h = $rect.Bottom - $rect.Top
    $result.windowRect = "${w}x${h} at ($($rect.Left),$($rect.Top))"

    if ($w -gt 0 -and $h -gt 0) {
        [void][WinShot]::SetForegroundWindow($hwnd)

        # 1) PrintWindow с PW_RENDERFULLCONTENT (2) — работает и для DWM-композиции
        $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $hdc = $g.GetHdc()
        $ok = [WinShot]::PrintWindow($hwnd, $hdc, 2)
        $g.ReleaseHdc($hdc)
        $g.Dispose()
        $score = Get-BlankScore -Bitmap $bmp
        $result.method = "PrintWindow(2)=$ok"
        $result.blankRatio = $score.BlankRatio
        $result.distinctColors = $score.DistinctColors

        if (-not $ok -or $score.BlankRatio -gt 0.9 -or $score.DistinctColors -lt 12) {
            # 2) резерв: снимок экрана по прямоугольнику окна (окно — на передний план)
            $bmp.Dispose()
            [void][WinShot]::ShowWindow($hwnd, 9)       # SW_RESTORE
            [void][WinShot]::SetForegroundWindow($hwnd)
            Start-Sleep -Milliseconds 900
            $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            $g.CopyFromScreen($rect.Left, $rect.Top, 0, 0, (New-Object System.Drawing.Size($w, $h)))
            $g.Dispose()
            $score2 = Get-BlankScore -Bitmap $bmp
            $result.method = "$($result.method);CopyFromScreen blank=$($score2.BlankRatio) colors=$($score2.DistinctColors)"
            $result.blankRatio = $score2.BlankRatio
            $result.distinctColors = $score2.DistinctColors
        }

        $bmp.Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        $saved = $true
        $result.png = $outPath
        $result.pngBytes = (Get-Item $outPath).Length
    }
}

# процесс должен быть жив не меньше MinAliveSeconds
$need = $MinAliveSeconds - $sw.Elapsed.TotalSeconds
if ($need -gt 0) { Start-Sleep -Seconds ([int][Math]::Ceiling($need)) }
$proc.Refresh()
$result.elapsedSec = [math]::Round($sw.Elapsed.TotalSeconds, 1)
$result.aliveAfterMin = (-not $proc.HasExited)

if (-not $KeepProcess -and -not $proc.HasExited) {
    $proc.Kill()
    $proc.WaitForExit(5000) | Out-Null
}

$result | ConvertTo-Json -Compress
if (-not $saved) { exit 2 }
