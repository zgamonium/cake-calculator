# Статические проверки офлайн-фронтенда (docs/CONTRACT.md §1, §7, §8).
# Вызывается из tests\run-all.ps1: Invoke-StaticChecks -Root <repo>

function Invoke-StaticChecks {
    param([string]$Root)

    $checks = New-CheckList
    $src = Join-Path $Root 'src'

    # ------------------------------------------------- S-01: состав src/ ------
    $required = @(
        'index.html',
        'css\base.css', 'css\components.css', 'css\print.css',
        'js\recipes.js', 'js\scale.js', 'js\format.js', 'js\storage.js', 'js\clipboard.js', 'js\app.js',
        'assets\icon.svg', 'assets\icon.ico'
    )
    $missing = @()
    foreach ($relative in $required) {
        if (-not (Test-Path (Join-Path $src $relative))) { $missing += $relative }
    }
    Add-Check -List $checks -Id 'S-01' -Ok ($missing.Count -eq 0) `
        -Title 'Состав src/: HTML, 3 CSS, 6 JS, icon.svg + icon.ico' `
        -Detail ("нет файлов: " + ($missing -join ', '))

    # ------------------------------------- S-02: внешние URL в исходниках ----
    $webFiles = Get-ChildItem -Path $src -Recurse -File -Include *.js, *.css, *.html, *.svg
    $externalHits = @()
    foreach ($file in $webFiles) {
        $text = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
        # грубо, но предсказуемо вырезаем комментарии: /* */, <!-- -->, // до конца строки
        $stripped = [regex]::Replace($text, '(?s)/\*.*?\*/', '')
        $stripped = [regex]::Replace($stripped, '(?s)<!--.*?-->', '')
        $stripped = [regex]::Replace($stripped, '(?m)(^|\s)//[^\r\n]*', '$1')
        # xmlns — это идентификатор пространства имён, а не сетевой запрос
        $stripped = [regex]::Replace($stripped, 'xmlns(:\w+)?\s*=\s*"[^"]*"', '')
        $lines = $stripped -split "`r?`n"
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $line = $lines[$i]
            if ($line -match 'https?://www\.w3\.org/') {
                # пространства имён XML/SVG — не запросы в сеть
                $line = [regex]::Replace($line, 'https?://www\.w3\.org/[^"''\s)]*', '')
            }
            if ($line -match 'https?://' -or $line -match '(src|href)\s*=\s*["'']//') {
                $externalHits += ("{0}:{1}: {2}" -f (Split-Path $file.FullName -Leaf), ($i + 1), $line.Trim())
            }
        }
    }
    Add-Check -List $checks -Id 'S-02' -Ok ($externalHits.Count -eq 0) `
        -Title 'В src/** нет http(s):// вне комментариев (офлайн-приложение)' `
        -Detail (($externalHits | Select-Object -First 8) -join ' | ')

    # ------------------------------ S-03: только относительные пути в HTML ----
    $html = [System.IO.File]::ReadAllText((Join-Path $src 'index.html'), [System.Text.Encoding]::UTF8)
    $absoluteRefs = @()
    $attrMatches = [regex]::Matches($html, '(?i)\b(?:src|href|action|poster)\s*=\s*(["\u0027])([^"\u0027]+)\1')
    foreach ($match in $attrMatches) {
        $value = $match.Groups[2].Value.Trim()
        if ($value.StartsWith('#')) { continue }
        if ($value -match '^(https?:)?//' -or $value.StartsWith('/') -or $value -match '^[a-z]+:') {
            if ($value -match '^data:') { continue }
            $absoluteRefs += $value
        }
    }
    Add-Check -List $checks -Id 'S-03' -Ok ($absoluteRefs.Count -eq 0) `
        -Title 'index.html ссылается только на относительные пути' `
        -Detail (($absoluteRefs) -join ', ')

    # ------------------------------------------ S-04: нет @import/url(http) ---
    $cssFirewall = @()
    foreach ($file in Get-ChildItem -Path (Join-Path $src 'css') -File -Filter *.css) {
        $css = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
        # комментарии не считаются: упоминание @import в пояснении — не директива
        $cssCode = [regex]::Replace($css, '(?s)/\*.*?\*/', '')
        if ($cssCode -match '@import') { $cssFirewall += "$($file.Name): @import" }
        if ($cssCode -match 'url\(\s*["'']?https?:') { $cssFirewall += "$($file.Name): url(http...)" }
        if ($cssCode -match '@font-face') {
            $faceBlocks = [regex]::Matches($cssCode, '(?s)@font-face\s*\{.*?\}')
            foreach ($block in $faceBlocks) {
                if ($block.Value -notmatch 'url\(\s*["'']?(data:|\.\./|\./|[a-z0-9_-]+/)') {
                    $cssFirewall += "$($file.Name): @font-face без локального источника"
                }
            }
        }
    }
    Add-Check -List $checks -Id 'S-04' -Ok ($cssFirewall.Count -eq 0) `
        -Title 'CSS без @import и сетевых url()/шрифтов' `
        -Detail ($cssFirewall -join '; ')

    # -------------------------- S-05: классические скрипты, без сети в JS -----
    $jsNetwork = @()
    foreach ($file in Get-ChildItem -Path (Join-Path $src 'js') -File -Filter *.js) {
        $js = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
        $jsStripped = [regex]::Replace($js, '(?s)/\*.*?\*/', '')
        $jsStripped = [regex]::Replace($jsStripped, '(?m)(^|\s)//[^\r\n]*', '$1')
        foreach ($pattern in @('\bfetch\s*\(', '\bXMLHttpRequest\b', '\bWebSocket\b', '\bnavigator\.sendBeacon\b', '\bimport\s*\(')) {
            if ($jsStripped -match $pattern) { $jsNetwork += "$($file.Name): $pattern" }
        }
    }
    $moduleScripts = [regex]::Matches($html, '(?i)<script[^>]*type\s*=\s*["'']module')
    Add-Check -List $checks -Id 'S-05' -Ok ($jsNetwork.Count -eq 0 -and $moduleScripts.Count -eq 0) `
        -Title 'Нет сетевых API в JS и нет ES-модулей (работает по file://)' `
        -Detail (($jsNetwork + @("module-script: " + $moduleScripts.Count)) -join '; ')

    # ---------------------------------------------- S-06: meta и структура ----
    $structureBad = @()
    if ($html -notmatch '(?i)<meta\s+charset\s*=\s*["'']?utf-8') { $structureBad += 'нет meta charset=utf-8' }
    if ($html -notmatch '(?i)<meta\s+name\s*=\s*["'']viewport') { $structureBad += 'нет meta viewport' }
    if ($html -notmatch '(?i)<html[^>]+lang\s*=\s*["'']ru["'']') { $structureBad += 'нет lang="ru"' }
    if ($html -notmatch '(?i)<title>[^<]*Калькулятор тортов') { $structureBad += 'нет <title>Калькулятор тортов' }
    if ($html -notmatch '(?i)id\s*=\s*["'']print-header') { $structureBad += 'нет блока #print-header' }
    Add-Check -List $checks -Id 'S-06' -Ok ($structureBad.Count -eq 0) `
        -Title 'HTML: charset, viewport, lang=ru, title, блок печатной шапки' `
        -Detail ($structureBad -join '; ')

    # --------------------------- S-07: все локальные ссылки существуют -------
    $brokenRefs = @()
    foreach ($match in $attrMatches) {
        $value = $match.Groups[2].Value.Trim()
        if ($value.StartsWith('#') -or $value -match '^(https?:|data:|mailto:)') { continue }
        $clean = ($value -split '[?#]')[0]
        $target = Join-Path $src ($clean -replace '/', '\')
        if (-not (Test-Path $target)) { $brokenRefs += $value }
    }
    Add-Check -List $checks -Id 'S-07' -Ok ($brokenRefs.Count -eq 0) `
        -Title 'Все относительные ссылки index.html ведут на существующие файлы' `
        -Detail ($brokenRefs -join ', ')

    # ---------------------------------- S-08: файлы читаются как UTF-8 -------
    $encodingBad = @()
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    foreach ($file in $webFiles) {
        $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
        if ($bytes.Length -eq 0) { $encodingBad += "$($file.Name): пустой"; continue }
        try { $strictUtf8.GetString($bytes) | Out-Null } catch { $encodingBad += "$($file.Name): не UTF-8" }
    }
    Add-Check -List $checks -Id 'S-08' -Ok ($encodingBad.Count -eq 0) `
        -Title 'Все файлы фронтенда — корректный UTF-8 и не пустые' -Detail ($encodingBad -join '; ')

    # ------------------------------- S-09: конвенция UTF-8 BOM для .ps1 -----
    $psFiles = @()
    $psFiles += Get-ChildItem -Path (Join-Path $Root 'scripts') -File -Filter *.ps1 -ErrorAction SilentlyContinue
    $psFiles += Get-ChildItem -Path (Join-Path $Root 'tests') -File -Filter *.ps1 -Recurse -ErrorAction SilentlyContinue
    $bomBad = @()
    foreach ($file in $psFiles) {
        $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
        $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
        $hasCyrillic = $false
        try {
            $text = [System.Text.Encoding]::UTF8.GetString($bytes)
            $hasCyrillic = $text -match '[\u0400-\u04FF]'
        }
        catch { }
        if ($hasCyrillic -and -not $hasBom) { $bomBad += (Split-Path $file.FullName -Leaf) }
    }
    Add-Check -List $checks -Id 'S-09' -Ok ($bomBad.Count -eq 0) `
        -Title 'Все .ps1 с кириллицей сохранены в UTF-8 с BOM (иначе PS 5.1 ломает парсинг)' `
        -Detail ('без BOM: ' + ($bomBad -join ', '))

    # ------------------- S-10: документированные команды запускаются ------
    # На этой машине нет PowerShell 7 и политика Restricted, поэтому `pwsh -File …`
    # из README не выполняется вовсе. Документация должна давать рабочую команду.
    $docBad = @()
    $docDetail = @()
    foreach ($docName in @('README.md', 'CONTRIBUTING.md')) {
        $docPath = Join-Path $Root $docName
        if (-not (Test-Path $docPath)) { $docBad += "нет $docName"; continue }
        $doc = [System.IO.File]::ReadAllText($docPath, [System.Text.Encoding]::UTF8)
        $pwshMentions = ([regex]::Matches($doc, '(?m)^.*\bpwsh\b.*$')).Count
        $bypassCommands = ([regex]::Matches($doc, 'powershell(\.exe)?\s+-NoProfile\s+-ExecutionPolicy\s+Bypass\s+-File')).Count
        if ($pwshMentions -gt 0) { $docBad += "${docName}: упоминает pwsh ($pwshMentions строк)" }
        if ($bypassCommands -lt 1) { $docBad += "${docName}: нет ни одной команды 'powershell -NoProfile -ExecutionPolicy Bypass -File'" }
        $docDetail += ("{0}: pwsh={1}, рабочих команд={2}" -f $docName, $pwshMentions, $bypassCommands)
    }
    # Команды из README должны запускаться и на этой машине: политика Restricted.
    $policy = Get-ExecutionPolicy
    if ($policy -ne 'Bypass' -and $docBad.Count -eq 0 -and $docDetail.Count -gt 0) {
        $docDetail += "ExecutionPolicy=$policy (поэтому -ExecutionPolicy Bypass в командах обязателен)"
    }
    Add-Check -List $checks -Id 'S-10' -Ok ($docBad.Count -eq 0) `
        -Title 'README/CONTRIBUTING дают рабочую команду: powershell -NoProfile -ExecutionPolicy Bypass -File, без pwsh' `
        -Detail (($docBad + $docDetail) -join '; ')

    # ------------------- S-11: печатный формат A4 в print.css ---------------
    $printCssPath = Join-Path $src 'css\print.css'
    $pageBad = @()
    $pageDetail = ''
    if (-not (Test-Path $printCssPath)) { $pageBad += 'нет print.css' }
    else {
        $printCss = [regex]::Replace(
            [System.IO.File]::ReadAllText($printCssPath, [System.Text.Encoding]::UTF8),
            '(?s)/\*.*?\*/', '')
        $pageRule = [regex]::Match($printCss, '(?s)@page\s*\{[^}]*\}')
        if (-not $pageRule.Success) { $pageBad += 'нет @page' }
        else {
            $rule = $pageRule.Value
            $pageDetail = ($rule -replace '\s+', ' ').Trim()
            if ($rule -notmatch '(?i)size\s*:\s*A4') { $pageBad += 'в @page нет size: A4' }
            if ($rule -notmatch '(?i)margin\s*:') { $pageBad += 'в @page нет margin' }
        }
    }
    Add-Check -List $checks -Id 'S-11' -Ok ($pageBad.Count -eq 0) `
        -Title 'print.css задаёт @page { size: A4 …; margin: … } — PDF печатается на A4, а не на Letter' `
        -Detail (($pageBad + @($pageDetail)) -join '; ')

    return $checks
}
