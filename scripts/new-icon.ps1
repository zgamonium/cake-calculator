# Генерация src/assets/icon.ico для «Калькулятора тортов».
# Запуск: powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\new-icon.ps1
# Требуется только System.Drawing (GDI+) из состава Windows; никаких внешних зависимостей.
[CmdletBinding()]
param(
    [string]$Out = (Join-Path (Split-Path -Parent $PSScriptRoot) 'src\assets\icon.ico'),
    [string]$PreviewPng = ''
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

function New-RoundedPath {
    param([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R)
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $R * 2
    if ($W -lt $d) { $d = [Math]::Min($W, $d) }
    if ($H -lt $d) { $d = [Math]::Min($H, $d) }
    $R = $d / 2
    $p.AddArc($X, $Y, $d, $d, 180, 90)
    $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90)
    $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}

function New-CakeBitmap {
    param([int]$Size)

    $bmp = New-Object System.Drawing.Bitmap($Size, $Size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    $g.Clear([System.Drawing.Color]::Transparent)

    $S = [single]$Size
    # палитра «тёплая кондитерская»
    $choco     = [System.Drawing.Color]::FromArgb(255, 92, 64, 51)      # #5C4033
    $caramel   = [System.Drawing.Color]::FromArgb(255, 201, 123, 60)    # #C97B3C
    $caramelHi = [System.Drawing.Color]::FromArgb(255, 226, 158, 92)    # #E29E5C
    $sponge    = [System.Drawing.Color]::FromArgb(255, 229, 183, 126)   # #E5B77E
    $cream     = [System.Drawing.Color]::FromArgb(255, 255, 246, 229)   # #FFF6E5
    $creamTop  = [System.Drawing.Color]::FromArgb(255, 255, 251, 242)   # #FFFBF2
    $plate     = [System.Drawing.Color]::FromArgb(255, 168, 120, 86)    # #A87856
    $cherry    = [System.Drawing.Color]::FromArgb(255, 191, 54, 44)     # #BF362C

    # фон: скруглённый квадрат с тёплым градиентом
    $pad = $S * 0.02
    $bgPath = New-RoundedPath -X $pad -Y $pad -W ($S - 2 * $pad) -H ($S - 2 * $pad) -R ($S * 0.21)
    $bgBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
        (New-Object System.Drawing.PointF(0, 0)),
        (New-Object System.Drawing.PointF(0, $S)),
        $creamTop, $caramelHi)
    $g.FillPath($bgBrush, $bgPath)
    if ($Size -ge 32) {
        $penW = [Math]::Max([single]($S * 0.018), [single]1.0)
        $bgPen = New-Object System.Drawing.Pen($caramel, $penW)
        $g.DrawPath($bgPen, $bgPath)
    }

    # тарелка
    $plateBrush = New-Object System.Drawing.SolidBrush($plate)
    $g.FillEllipse($plateBrush, $S * 0.12, $S * 0.78, $S * 0.76, $S * 0.10)

    # корпус торта: бисквит / крем / бисквит
    $left = $S * 0.18
    $width = $S * 0.64
    $spongeBrush = New-Object System.Drawing.SolidBrush($sponge)
    $creamBrush = New-Object System.Drawing.SolidBrush($cream)
    $chocoBrush = New-Object System.Drawing.SolidBrush($choco)

    # нижний корж
    $g.FillRectangle($spongeBrush, $left, $S * 0.62, $width, $S * 0.17)
    # прослойка крема
    $g.FillRectangle($creamBrush, $left, $S * 0.565, $width, $S * 0.055)
    # верхний корж
    $g.FillRectangle($spongeBrush, $left, $S * 0.40, $width, $S * 0.165)
    # контур коржей
    if ($Size -ge 32) {
        $outline = New-Object System.Drawing.Pen($choco, [Math]::Max([single]($S * 0.012), [single]1.0))
        $g.DrawRectangle($outline, $left, $S * 0.40, $width, $S * 0.39)
    }

    # верхний крем с «каплями»
    $topPath = New-RoundedPath -X ($left - $S * 0.015) -Y ($S * 0.30) -W ($width + $S * 0.03) -H ($S * 0.10) -R ($S * 0.045)
    $topBrush = New-Object System.Drawing.SolidBrush($creamTop)
    $g.FillPath($topBrush, $topPath)
    if ($Size -ge 24) {
        $dropBrush = New-Object System.Drawing.SolidBrush($creamTop)
        foreach ($fx in @(0.24, 0.38, 0.52, 0.66, 0.76)) {
            $dx = $S * $fx
            $g.FillEllipse($dropBrush, $dx - $S * 0.028, $S * 0.375, $S * 0.056, $S * 0.056)
        }
        $dropBrush.Dispose()
    }
    if ($Size -ge 32) {
        $topPen = New-Object System.Drawing.Pen($caramel, [Math]::Max([single]($S * 0.012), [single]1.0))
        $g.DrawPath($topPen, $topPath)
        $topPen.Dispose()
    }

    # вишенка
    $cr = $S * 0.075
    $g.FillEllipse($chocoBrush, $S * 0.5 - $cr * 0.45, $S * 0.175, $cr * 1.5, $cr * 1.5)  # «тень»/плодоножка
    $cherryBrush = New-Object System.Drawing.SolidBrush($cherry)
    $g.FillEllipse($cherryBrush, $S * 0.5 - $cr, $S * 0.20, $cr * 2, $cr * 2)
    if ($Size -ge 48) {
        $gloss = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(150, 255, 255, 255))
        $g.FillEllipse($gloss, $S * 0.5 - $cr * 0.55, $S * 0.215, $cr * 0.6, $cr * 0.45)
        $gloss.Dispose()
        $stemPen = New-Object System.Drawing.Pen($choco, [Math]::Max([single]($S * 0.012), [single]1.0))
        $g.DrawArc($stemPen, $S * 0.5 - $cr * 0.1, $S * 0.135, $cr * 1.4, $cr * 0.9, 200, 120)
        $stemPen.Dispose()
    }

    $cherryBrush.Dispose()
    $spongeBrush.Dispose()
    $creamBrush.Dispose()
    $chocoBrush.Dispose()
    $plateBrush.Dispose()
    $bgBrush.Dispose()
    $bgPath.Dispose()
    $topPath.Dispose()
    $topBrush.Dispose()
    $g.Dispose()
    return $bmp
}

function ConvertTo-PngBytes {
    param([System.Drawing.Bitmap]$Bitmap)
    $ms = New-Object System.IO.MemoryStream
    $Bitmap.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    return , $ms.ToArray()
}

$sizes = @(16, 32, 48, 256)
$frames = @()
foreach ($size in $sizes) {
    $bmp = New-CakeBitmap -Size $size
    $bytes = ConvertTo-PngBytes -Bitmap $bmp
    $frames += [pscustomobject]@{ Size = $size; Bytes = $bytes }
    if ($PreviewPng -and $size -eq 256) {
        $dir = Split-Path -Parent $PreviewPng
        if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        [System.IO.File]::WriteAllBytes($PreviewPng, $bytes)
    }
    $bmp.Dispose()
}

$outDir = Split-Path -Parent $Out
if ($outDir -and -not (Test-Path $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }

# ICO: ICONDIR + ICONDIRENTRY[] + PNG-данные кадров
$ms = New-Object System.IO.MemoryStream
$bw = New-Object System.IO.BinaryWriter($ms)
$bw.Write([UInt16]0)                  # reserved
$bw.Write([UInt16]1)                  # type = ICO
$bw.Write([UInt16]$frames.Count)      # count

$offset = 6 + 16 * $frames.Count
foreach ($f in $frames) {
    $dim = if ($f.Size -ge 256) { 0 } else { $f.Size }
    $bw.Write([Byte]$dim)             # width
    $bw.Write([Byte]$dim)             # height
    $bw.Write([Byte]0)                # colors in palette
    $bw.Write([Byte]0)                # reserved
    $bw.Write([UInt16]1)              # planes
    $bw.Write([UInt16]32)             # bpp
    $bw.Write([UInt32]$f.Bytes.Length)
    $bw.Write([UInt32]$offset)
    $offset += $f.Bytes.Length
}
foreach ($f in $frames) { $bw.Write($f.Bytes) }
$bw.Flush()
[System.IO.File]::WriteAllBytes($Out, $ms.ToArray())
$bw.Dispose()
$ms.Dispose()

# валидация: ICO открывается GDI+, кадры читаются
$icon = New-Object System.Drawing.Icon($Out)
$check = @()
foreach ($size in $sizes) {
    $frame = New-Object System.Drawing.Icon($Out, $size, $size)
    $check += "$($frame.Width)x$($frame.Height)"
    $frame.Dispose()
}
$icon.Dispose()

$info = Get-Item $Out
Write-Output "icon: $($info.FullName)"
Write-Output "size: $($info.Length) bytes"
Write-Output "frames: $($check -join ', ')"
Write-Output "sha256: $((Get-FileHash $Out -Algorithm SHA256).Hash)"
if ($PreviewPng) { Write-Output "preview: $PreviewPng" }
