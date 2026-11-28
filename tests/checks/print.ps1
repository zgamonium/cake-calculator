# Проверки печати (docs/CONTRACT.md §7, §9).
# Вызывается из tests\run-all.ps1: Invoke-PrintChecks -Root <repo> -Port 8765
#
# Что проверяется:
#   • печатные правила через штатную эмуляцию print-медиа CDP (эквивалент «@media print»);
#   • скриншот печатного вида docs/screenshots/print-a4.png;
#   • реальный PDF через msedge --print-to-pdf (как в задании) и через Page.printToPDF:
#     размер, число страниц, встроенные шрифты, отсутствие растрирования.

function Get-PdfInfo {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return $null }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $latin1 = [System.Text.Encoding]::GetEncoding(28591).GetString($bytes)
    $pageCount = 0
    $countMatch = [regex]::Match($latin1, '/Type\s*/Pages[^>]{0,200}?/Count\s+(\d+)')
    if ($countMatch.Success) {
        $pageCount = [int]$countMatch.Groups[1].Value
    }
    if ($pageCount -le 0) {
        $pageCount = ([regex]::Matches($latin1, '/Type\s*/Page[^s]')).Count
    }
    return [pscustomobject]@{
        Bytes        = $bytes.Length
        Pages        = $pageCount
        Fonts        = ([regex]::Matches($latin1, '/Type\s*/Font')).Count
        Images       = ([regex]::Matches($latin1, '/Subtype\s*/Image')).Count
        ToUnicode    = ($latin1 -match '/ToUnicode')
        ActualText   = ($latin1 -match '/ActualText')
        MediaBox     = ([regex]::Match($latin1, '/MediaBox\s*\[[^\]]+\]')).Value
        Producer     = ([regex]::Match($latin1, '/Producer\s*\(([^)]*)\)')).Groups[1].Value
    }
}

function Get-MediaBoxSize {
    # '/MediaBox [0 0 594.95996 841.91998]' -> ширина/высота страницы в пунктах (1 pt = 1/72").
    param([string]$MediaBox)
    if (-not $MediaBox) { return $null }
    $numbers = @([regex]::Matches($MediaBox, '-?\d+(?:\.\d+)?') | ForEach-Object { [double]$_.Value })
    if ($numbers.Count -ne 4) { return $null }
    return [pscustomobject]@{
        Width  = [math]::Round($numbers[2] - $numbers[0], 2)
        Height = [math]::Round($numbers[3] - $numbers[1], 2)
    }
}

function Invoke-PrintChecks {
    param(
        [string]$Root,
        [int]$Port = 8765,
        [string]$ScreenshotDir = ''
    )

    $checks = New-CheckList
    if (-not $ScreenshotDir) { $ScreenshotDir = Join-Path $Root 'docs\screenshots' }
    if (-not (Test-Path $ScreenshotDir)) { New-Item -ItemType Directory -Force -Path $ScreenshotDir | Out-Null }

    $session = $null
    try {
        $session = Start-CdpSession -Url "http://localhost:$Port/index.html" -WindowSize @(1280, 900)
        # Печатный вид: выставляем понятную конфигурацию и включаем print-медиа
        Invoke-CdpEval -Session $session -Expression 'window.CakeCalc.setState({ recipeId: "medovik", diameter: 18, layers: 8 }); "ok"' | Out-Null
        Set-CdpPrintMedia -Session $session
        Start-Sleep -Milliseconds 400

        $report = Invoke-JsFile -Session $session -Root $Root -RelativePath 'tests\js\print-tests.js' -TimeoutMs 90000
        Add-JsReport -List $checks -Report $report

        # ---------------------------------------- print-a4.png -----------------
        $printShot = Join-Path $ScreenshotDir 'print-a4.png'
        Save-CdpScreenshot -Session $session -Path $printShot -Width 794 -Height 1123 | Out-Null
        $shotSize = Get-CdpImageSize -Path $printShot
        Add-Check -List $checks -Id 'PR-09' -Ok ($shotSize -and $shotSize.Width -eq 794 -and $shotSize.Height -eq 1123 -and $shotSize.Bytes -lt 400KB) `
            -Title 'Скриншот печатного вида docs/screenshots/print-a4.png (794×1123 ≈ A4 при 96 dpi)' `
            -Detail $(if ($shotSize) { "$($shotSize.Width)x$($shotSize.Height), $([math]::Round($shotSize.Bytes/1KB)) КБ" } else { 'файл не создан' })

        # ---------------------------------------- PDF через Page.printToPDF ---
        $tempDir = Join-Path $env:TEMP ("cake-pdf-" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $tempDir | Out-Null
        $cdpPdf = Join-Path $tempDir 'print-cdp.pdf'
        # ВАЖНО: print media должна быть включена в момент печати. Если вернуть screen,
        # Chromium печатает экранный интерфейс: лишние страницы и изображения (эмодзи).
        Set-CdpPrintMedia -Session $session
        Start-Sleep -Milliseconds 250
        Save-CdpPdf -Session $session -Path $cdpPdf -NoHeaderFooter | Out-Null
        $cdpInfo = Get-PdfInfo -Path $cdpPdf

        Add-Check -List $checks -Id 'PR-10' -Ok ($cdpInfo -and $cdpInfo.Bytes -gt 20480 -and $cdpInfo.Pages -ge 1 -and $cdpInfo.Fonts -gt 0 -and $cdpInfo.Images -eq 0) `
            -Title 'PDF (Page.printToPDF): > 20 КБ, страниц ≥ 1, текст шрифтами (без растрирования)' `
            -Detail $(if ($cdpInfo) {
                "байт=$($cdpInfo.Bytes); страниц=$($cdpInfo.Pages); шрифтов=$($cdpInfo.Fonts); изображений=$($cdpInfo.Images); ToUnicode=$($cdpInfo.ToUnicode); MediaBox=$($cdpInfo.MediaBox)"
            } else { 'PDF не создан' })

        # ------------------------- PDF через msedge --print-to-pdf (CLI) ------
        $edge = Get-CdpEdgePath
        $cliPdf = Join-Path $tempDir 'print-cli.pdf'
        $arguments = @(
            '--headless=new', '--disable-gpu', '--no-pdf-header-footer',
            ('--print-to-pdf=' + $cliPdf),
            "http://localhost:$Port/index.html"
        )
        $cliProcess = Start-Process -FilePath $edge -ArgumentList $arguments -PassThru -WindowStyle Hidden -Wait
        Start-Sleep -Milliseconds 600
        $cliInfo = Get-PdfInfo -Path $cliPdf
        Add-Check -List $checks -Id 'PR-11' -Ok ($cliInfo -and $cliInfo.Bytes -gt 20480 -and $cliInfo.Pages -ge 1 -and $cliProcess.ExitCode -eq 0) `
            -Title 'PDF (msedge --headless --print-to-pdf): файл есть, > 20 КБ, страниц ≥ 1' `
            -Detail $(if ($cliInfo) {
                "exit=$($cliProcess.ExitCode); байт=$($cliInfo.Bytes); страниц=$($cliInfo.Pages); шрифтов=$($cliInfo.Fonts); изображений=$($cliInfo.Images); MediaBox=$($cliInfo.MediaBox); Producer=$($cliInfo.Producer)"
            } else { "exit=$($cliProcess.ExitCode); PDF не создан" })

        # ------------------------- PR-15: размер страницы = A4 ---------------
        # CONTRACT §7 обещает печать на A4. Раньше @page size не задавался, и Chromium
        # печатал в Letter (612×792 pt). Теперь в print.css @page { size: A4 portrait }.
        # A4 = 210×297 мм = 595,28×841,89 pt; допуск ±2 pt покрывает округление Chromium.
        $a4Width = 595.0
        $a4Height = 842.0
        $a4Tolerance = 2.0
        $sizeProblems = @()
        $sizeParts = @()
        foreach ($candidate in @(
            @{ Name = 'Page.printToPDF'; Info = $cdpInfo },
            @{ Name = 'msedge --print-to-pdf'; Info = $cliInfo }
        )) {
            $info = $candidate.Info
            if (-not $info -or -not $info.MediaBox) {
                $sizeProblems += "$($candidate.Name): MediaBox не найден"
                continue
            }
            $size = Get-MediaBoxSize -MediaBox $info.MediaBox
            if (-not $size) {
                $sizeProblems += "$($candidate.Name): MediaBox не разобран ($($info.MediaBox))"
                continue
            }
            $deltaWidth = [math]::Abs($size.Width - $a4Width)
            $deltaHeight = [math]::Abs($size.Height - $a4Height)
            if ($deltaWidth -gt $a4Tolerance -or $deltaHeight -gt $a4Tolerance) {
                $sizeProblems += ("{0}: {1}×{2} pt вместо A4 {3}×{4} (отклонение {5}×{6} pt)" -f `
                    $candidate.Name, $size.Width, $size.Height, $a4Width, $a4Height, `
                    [math]::Round($deltaWidth, 2), [math]::Round($deltaHeight, 2))
            }
            $sizeParts += ("{0}: {1}×{2} pt (отклонение {3}/{4} pt)" -f `
                $candidate.Name, $size.Width, $size.Height, [math]::Round($deltaWidth, 2), [math]::Round($deltaHeight, 2))
        }
        Add-Check -List $checks -Id 'PR-15' -Ok ($sizeProblems.Count -eq 0) `
            -Title 'Размер страницы PDF — A4 (595×842 pt, допуск ±2 pt) в обоих способах печати' `
            -Detail (($sizeProblems + $sizeParts) -join '; ')

        # ------------------------- извлечение текста из PDF -------------------
        # Без сторонних библиотек: Chromium пишет текст в Identity-H, слова в PDF
        # не лежат открытым текстом. Проверяем косвенно и фиксируем метод честно.
        $textExtraction = $null
        if ($cliInfo) {
            $latin1 = [System.Text.Encoding]::GetEncoding(28591).GetString([System.IO.File]::ReadAllBytes($cliPdf))
            $hasTj = $latin1 -match '\bTj\b' -or $latin1 -match '\bTJ\b'
            $textExtraction = [pscustomobject]@{
                RawHasTj    = $hasTj
                ToUnicode   = $cliInfo.ToUnicode
                ActualText  = $cliInfo.ActualText
                Fonts       = $cliInfo.Fonts
            }
        }
        Add-Skip -List $checks -Id 'PR-12' `
            -Title 'Текст «Торт:» извлечён из реального PDF' `
            -Detail ("метод: прямого извлечения нет. Chromium пишет текст Identity-H-глифами: " +
                "ToUnicode=$($textExtraction.ToUnicode), ActualText=$($textExtraction.ActualText), " +
                "шрифтов=$($textExtraction.Fonts), изображений=$($cliInfo.Images). " +
                "Заголовок проверен в живом print-медиа (PR-02) и на скриншоте PR-09; " +
                "PDF подтверждает вёрстку (страницы/шрифты), но не текст без стороннего парсера.")

        Remove-Item $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    catch {
        Add-Fail -List $checks -Id 'PR-00' -Title 'Печатные проверки выполнились' -Detail $_.Exception.Message
    }
    finally {
        if ($session) { Stop-CdpSession -Session $session }
    }

    return $checks
}
