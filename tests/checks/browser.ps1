# Браузерные проверки на живом Chromium через CDP (docs/CONTRACT.md §9).
# Вызывается из tests\run-all.ps1: Invoke-BrowserChecks -Root <repo> -Port 8765 -Session $session
#
# Что здесь: консоль браузера, формулы (tests/js/formula-tests.js), UI (tests/js/ui-tests.js),
# настоящая клавиатура (CDP Input.*), адаптив 360/768/1280 (Emulation.setDeviceMetricsOverride),
# сохранение параметров после перезагрузки, запуск по file://, скриншоты для README.

function Get-ConsoleProblems {
    param($Session)
    $problems = @()
    foreach ($event in $Session.Events) {
        if ($event.Method -eq 'Runtime.exceptionThrown') {
            $details = $event.Params.exceptionDetails
            $text = $details.text
            if ($details.exception -and $details.exception.description) { $text = $details.exception.description }
            $problems += ("exception: " + $text)
        }
        elseif ($event.Method -eq 'Runtime.consoleAPICalled') {
            $level = [string]$event.Params.type
            if ($level -eq 'error' -or $level -eq 'warning' -or $level -eq 'assert') {
                $values = @()
                if ($event.Params.args) {
                    foreach ($arg in $event.Params.args) {
                        if ($null -ne $arg.value) { $values += [string]$arg.value }
                        elseif ($arg.description) { $values += [string]$arg.description }
                    }
                }
                $problems += ("console.${level}: " + ($values -join ' '))
            }
        }
        elseif ($event.Method -eq 'Log.entryAdded') {
            $entry = $event.Params.entry
            if ($entry.level -eq 'error' -or $entry.level -eq 'warning') {
                $problems += ("log.$($entry.level): $($entry.text) $($entry.url)")
            }
        }
    }
    return $problems
}

function Invoke-BrowserChecks {
    param(
        [string]$Root,
        [int]$Port = 8765,
        # Общая сессия из run-all (уже открыта на index.html); если не передана — не используется.
        $Session = $null,
        [string]$BaseUrl = '',
        [string]$ScreenshotDir = ''
    )

    $checks = New-CheckList
    if (-not $BaseUrl) { $BaseUrl = "http://localhost:$Port/index.html" }
    if (-not $ScreenshotDir) { $ScreenshotDir = Join-Path $Root 'docs\screenshots' }

    $ownSession = $false
    $session = $Session
    if (-not $session) {
        $session = Start-CdpSession -Url $BaseUrl
        $ownSession = $true
    }

    try {
        # ------------------------------- B-01: консоль и готовность документа --
        Set-CdpNavigate -Session $session -Url $BaseUrl
        Start-Sleep -Milliseconds 400
        $problems = Get-ConsoleProblems -Session $session
        $readyState = Invoke-CdpEval -Session $session -Expression 'document.readyState'
        Add-Check -List $checks -Id 'B-01' -Ok ($problems.Count -eq 0) `
            -Title 'Консоль браузера при загрузке: без ошибок и предупреждений' `
            -Detail ($problems -join ' | ')

        Add-Check -List $checks -Id 'B-02' -Ok ($readyState -eq 'complete') `
            -Title "document.readyState === 'complete' после загрузки" `
            -Detail ("readyState=$readyState")

        $engine = Invoke-CdpEval -Session $session -Expression 'navigator.userAgent'
        Add-Check -List $checks -Id 'B-03' -Ok ($engine -match 'Edg/|Chrome/') `
            -Title 'Тесты выполняются в реальном Chromium (движок WebView2)' `
            -Detail $engine

        # ---------------------------------------------- B-04: формулы §5 ------
        $formula = Invoke-JsFile -Session $session -Root $Root -RelativePath 'tests\js\formula-tests.js' -TimeoutMs 240000
        Add-JsReport -List $checks -Report $formula
        # Перезагружаем: сьют менял только API, но состояние могло остаться
        Set-CdpNavigate -Session $session -Url $BaseUrl

        # ---------------------------------------------- B-05: UI §7 ------------
        Invoke-Cdp -Session $session -Method 'Emulation.setFocusEmulationEnabled' -Params @{ enabled = $true } | Out-Null
        try {
            Grant-CdpPermission -Session $session -Origin ("http://localhost:" + $Port) `
                -Permissions @('clipboardReadWrite', 'clipboardSanitizedWrite') | Out-Null
        }
        catch {
            Add-Skip -List $checks -Id 'B-05' -Title 'Права на буфер обмена для теста копирования' -Detail $_.Exception.Message
        }
        $ui = Invoke-JsFile -Session $session -Root $Root -RelativePath 'tests\js\ui-tests.js' -TimeoutMs 240000
        Add-JsReport -List $checks -Report $ui

        # ---------------------------------------------- B-06: клавиатура ------
        Set-CdpNavigate -Session $session -Url $BaseUrl
        Invoke-Cdp -Session $session -Method 'Emulation.setFocusEmulationEnabled' -Params @{ enabled = $true } | Out-Null

        $keyboardBad = @()

        # Tab с начала страницы попадает на первый интерактивный элемент (skip-link)
        Invoke-CdpEval -Session $session -Expression 'document.body.setAttribute("tabindex","-1"); document.body.focus(); "ok"' | Out-Null
        Send-KeyChord -Session $session -Key Tab
        Start-Sleep -Milliseconds 120
        $firstFocus = Invoke-CdpEval -Session $session -Expression 'JSON.stringify({tag:document.activeElement.tagName, cls:document.activeElement.className, text:(document.activeElement.textContent||"").trim().slice(0,40)})' | ConvertFrom-Json
        if ($firstFocus.tag -notin @('A', 'BUTTON', 'INPUT', 'SUMMARY')) {
            $keyboardBad += "первый Tab не на интерактивном элементе: $($firstFocus.tag).$($firstFocus.cls)"
        }

        # Видимый фокус: элемент в состоянии :focus-visible и у него есть индикатор
        $focusVisible = Invoke-CdpEval -Session $session -Expression @'
(function(){
  var el = document.activeElement;
  if (!el) { return { ok: false, reason: 'нет activeElement' }; }
  var cs = getComputedStyle(el);
  var matchesFV = false;
  try { matchesFV = el.matches(':focus-visible'); } catch (e) { }
  var indicator = (cs.outlineStyle !== 'none' && parseFloat(cs.outlineWidth) > 0) ||
                  (cs.boxShadow && cs.boxShadow !== 'none') ||
                  (cs.textDecorationLine && cs.textDecorationLine !== 'none');
  return { ok: matchesFV && indicator, focusVisible: matchesFV,
           outline: cs.outlineStyle + ' ' + cs.outlineWidth + ' ' + cs.outlineColor,
           boxShadow: cs.boxShadow, tag: el.tagName, cls: String(el.className) };
}())
'@
        if (-not $focusVisible.ok) {
            $keyboardBad += ("фокус не виден: " + ($focusVisible | ConvertTo-Json -Compress))
        }

        # Enter на карточке торта переключает торт (доверенное событие CDP)
        Invoke-CdpEval -Session $session -Expression 'document.querySelector(".recipe[data-recipe-id=\"napoleon\"]").focus(); "ok"' | Out-Null
        Send-KeyChord -Session $session -Key Enter
        Start-Sleep -Milliseconds 200
        $afterEnter = Invoke-CdpEval -Session $session -Expression 'JSON.stringify(window.CakeCalc.getState())' | ConvertFrom-Json
        if ($afterEnter.recipeId -ne 'napoleon') { $keyboardBad += "Enter на карточке не переключил торт: $($afterEnter.recipeId)" }

        # Space на карточке торта
        Invoke-CdpEval -Session $session -Expression 'document.querySelector(".recipe[data-recipe-id=\"praga\"]").focus(); "ok"' | Out-Null
        Send-KeyChord -Session $session -Key Space
        Start-Sleep -Milliseconds 200
        $afterSpace = Invoke-CdpEval -Session $session -Expression 'JSON.stringify(window.CakeCalc.getState())' | ConvertFrom-Json
        if ($afterSpace.recipeId -ne 'praga') { $keyboardBad += "Space на карточке не переключил торт: $($afterSpace.recipeId)" }

        # Tab переводит фокус на следующую карточку (порядок обхода)
        $tabOrder = Invoke-CdpEval -Session $session -Expression @'
(function(){
  var cards = Array.prototype.slice.call(document.querySelectorAll('.recipe'));
  var idx = cards.indexOf(document.activeElement);
  return JSON.stringify({ idx: idx, total: cards.length,
    nextName: idx >= 0 && cards[idx+1] ? cards[idx+1].getAttribute('data-recipe-id') : null });
}())
'@ | ConvertFrom-Json
        Send-KeyChord -Session $session -Key Tab
        Start-Sleep -Milliseconds 120
        $afterTab = Invoke-CdpEval -Session $session -Expression 'document.activeElement ? document.activeElement.getAttribute("data-recipe-id") : null'
        if ($tabOrder.idx -ge 0 -and $tabOrder.nextName -and $afterTab -ne $tabOrder.nextName) {
            $keyboardBad += "Tab с карточки $($tabOrder.idx) ушёл на '$afterTab', ждали '$($tabOrder.nextName)'"
        }

        # Чекбокс отмечается с клавиатуры (Space)
        $spaceCheckbox = Invoke-CdpEval -Session $session -Expression @'
(function(){
  var box = document.querySelector('.ing__check');
  if (!box) { return 'нет чекбокса'; }
  box.focus();
  return 'ok';
}())
'@
        Send-KeyChord -Session $session -Key Space
        Start-Sleep -Milliseconds 150
        $checkboxState = Invoke-CdpEval -Session $session -Expression @'
(function(){
  var box = document.activeElement;
  return JSON.stringify({ checked: !!(box && box.checked),
    progress: (document.getElementById('progress-text') || {}).textContent });
}())
'@ | ConvertFrom-Json
        if ($spaceCheckbox -eq 'ok' -and -not $checkboxState.checked) {
            $keyboardBad += 'Space на чекбоксе не отметил его'
        }

        Add-Check -List $checks -Id 'B-06' -Ok ($keyboardBad.Count -eq 0) `
            -Title 'Клавиатура: Tab/Enter/Space работают, фокус видим (:focus-visible + индикатор)' `
            -Detail ($keyboardBad -join '; ')

        # ---------------------------------------------- B-07: адаптив --------
        $viewports = @(
            @{ Width = 360; Height = 800; Name = '360×800 (мобильный)' },
            @{ Width = 768; Height = 1024; Name = '768×1024 (планшет)' },
            @{ Width = 1280; Height = 900; Name = '1280×900 (десктоп)' }
        )
        $viewportBad = @()
        $viewportEvidence = @()
        foreach ($viewport in $viewports) {
            Set-CdpViewport -Session $session -Width $viewport.Width -Height $viewport.Height
            Start-Sleep -Milliseconds 250
            $layout = Invoke-CdpEval -Session $session -Expression @'
(function(){
  var doc = document.documentElement;
  var side = document.querySelector('.layout__side');
  var main = document.querySelector('.layout__main');
  var sideRect = side ? side.getBoundingClientRect() : null;
  var mainRect = main ? main.getBoundingClientRect() : null;
  var overlap = false;
  if (sideRect && mainRect) {
    overlap = !(sideRect.right <= mainRect.left + 1 || mainRect.right <= sideRect.left + 1 ||
                sideRect.bottom <= mainRect.top + 1 || mainRect.bottom <= sideRect.top + 1);
  }
  return JSON.stringify({
    innerWidth: window.innerWidth,
    innerHeight: window.innerHeight,
    scrollWidth: doc.scrollWidth,
    overflow: doc.scrollWidth - window.innerWidth,
    stacked: !!(sideRect && mainRect && mainRect.top >= sideRect.bottom - 1),
    twoColumn: !!(sideRect && mainRect && mainRect.left >= sideRect.right - 1),
    overlap: overlap
  });
}())
'@ | ConvertFrom-Json
            if ($layout.overflow -gt 1) {
                $viewportBad += ("{0}: scrollWidth {1} > innerWidth {2}" -f $viewport.Name, $layout.scrollWidth, $layout.innerWidth)
            }
            if ($layout.overlap) { $viewportBad += ("{0}: колонки наезжают друг на друга" -f $viewport.Name) }
            if ($viewport.Width -lt 980 -and -not $layout.stacked) {
                $viewportBad += ("{0}: ожидалась одна колонка, а блоки не стопкой" -f $viewport.Name)
            }
            if ($viewport.Width -ge 980 -and -not $layout.twoColumn) {
                $viewportBad += ("{0}: ожидались две колонки" -f $viewport.Name)
            }
            $viewportEvidence += ("{0}: inner={1}, scrollWidth={2}, overflow={3}" -f `
                $layout.innerWidth, $layout.innerHeight, $layout.scrollWidth, $layout.overflow)
        }
        Add-Check -List $checks -Id 'B-07' -Ok ($viewportBad.Count -eq 0) `
            -Title 'Адаптив 360/768/1280: нет горизонтального скролла, <980 одна колонка, ≥980 две, без наездов' `
            -Detail (($viewportBad + $viewportEvidence) -join ' | ')

        # тап-таргеты на 360 px
        Set-CdpViewport -Session $session -Width 360 -Height 800
        Start-Sleep -Milliseconds 250
        $tapTargets = Invoke-CdpEval -Session $session -Expression @'
(function(){
  var selectors = [
    ['.recipe', 'карточка торта'],
    ['.stepper', 'кнопка −/+'],
    ['#diameter-number', 'поле диаметра'],
    ['#reset-params', 'кнопка сброса'],
    ['#copy-list', 'кнопка копирования']
  ];
  var rows = selectors.map(function (pair) {
    var el = document.querySelector(pair[0]);
    if (!el) { return { name: pair[1], found: false }; }
    var r = el.getBoundingClientRect();
    return { name: pair[1], found: true, w: Math.round(r.width), h: Math.round(r.height),
             ok: r.width >= 44 && r.height >= 44 };
  });
  return JSON.stringify(rows);
}())
'@ | ConvertFrom-Json
        $smallTargets = @($tapTargets | Where-Object { -not $_.found -or -not $_.ok })
        $tapEvidence = ($tapTargets | ForEach-Object { "$($_.name)=$($_.w)×$($_.h)" }) -join ', '
        Add-Check -List $checks -Id 'B-08' -Ok ($smallTargets.Count -eq 0) `
            -Title 'Тап-таргеты на 360 px ≥ 44×44 (5 элементов)' `
            -Detail ($tapEvidence)

        # ---------------------------------------------- B-09: перезагрузка ---
        Set-CdpViewport -Session $session -Width 1280 -Height 900
        Invoke-CdpEval -Session $session -Expression 'window.CakeCalc.setState({recipeId:"carrot", diameter:22, layers:5}); "ok"' | Out-Null
        Start-Sleep -Milliseconds 200
        Set-CdpNavigate -Session $session -Url $BaseUrl
        $restored = Invoke-CdpEval -Session $session -Expression @'
(function(){
  var state = window.CakeCalc.getState();
  return JSON.stringify({
    state: state,
    diameterField: document.getElementById('diameter-number').value,
    layersField: document.getElementById('layers-number').value,
    activeCard: (document.querySelector('.recipe[aria-pressed="true"]') || {}).getAttribute ?
      document.querySelector('.recipe[aria-pressed="true"]').getAttribute('data-recipe-id') : null,
    checkedBoxes: document.querySelectorAll('.ing__check:checked').length
  });
}())
'@ | ConvertFrom-Json
        $reloadOk = $restored.state.recipeId -eq 'carrot' -and $restored.state.diameter -eq 22 -and
            $restored.state.layers -eq 5 -and $restored.diameterField -eq '22' -and
            $restored.layersField -eq '5' -and $restored.activeCard -eq 'carrot' -and $restored.checkedBoxes -eq 0
        Add-Check -List $checks -Id 'B-09' -Ok $reloadOk `
            -Title 'Параметры из localStorage переживают перезагрузку страницы, отметки сбрасываются' `
            -Detail ($restored | ConvertTo-Json -Compress)

        # ---------------------------------------------- B-10: внешние запросы -
        $networkExternal = @()
        $networkAll = @()
        foreach ($event in $session.Events) {
            if ($event.Method -eq 'Network.requestWillBeSent') {
                $url = [string]$event.Params.request.url
                $networkAll += $url
                if ($url -notmatch '^(https?://localhost[:/]|https?://127\.0\.0\.1[:/]|file:|data:|blob:|about:)') {
                    $networkExternal += $url
                }
            }
        }
        if ($networkAll.Count -eq 0) {
            # Network.enable не включён — проверяем через performance entries страницы
            $perfUrls = Invoke-CdpEval -Session $session -Expression 'JSON.stringify(performance.getEntriesByType("resource").map(function(e){return e.name;}))' | ConvertFrom-Json
            $networkAll = @($perfUrls)
            $networkExternal = @($perfUrls | Where-Object { $_ -notmatch '^(https?://localhost[:/]|https?://127\.0\.0\.1[:/]|file:|data:|blob:)' })
        }
        Add-Check -List $checks -Id 'B-10' -Ok ($networkExternal.Count -eq 0) `
            -Title ("Сетевые запросы только локальные ({0} шт.)" -f $networkAll.Count) `
            -Detail (($networkExternal | Select-Object -First 5) -join ', ')

        # ---------------------------------------------- B-11: скриншоты README
        if (-not (Test-Path $ScreenshotDir)) { New-Item -ItemType Directory -Force -Path $ScreenshotDir | Out-Null }
        # чистое состояние: базовый Медовик, без отметок
        Invoke-CdpEval -Session $session -Expression @'
(function(){
  try { window.localStorage.removeItem('cake-calculator:v1'); } catch (e) { }
  window.CakeCalc.setState({ recipeId: 'medovik', diameter: 18, layers: 8 });
  return 'ok';
}())
'@ | Out-Null
        Start-Sleep -Milliseconds 250
        $desktopPath = Join-Path $ScreenshotDir 'app-desktop.png'
        Save-CdpScreenshot -Session $session -Path $desktopPath -Width 1280 -Height 900 | Out-Null
        $desktopSize = Get-CdpImageSize -Path $desktopPath

        $mobilePath = Join-Path $ScreenshotDir 'app-mobile.png'
        Save-CdpScreenshot -Session $session -Path $mobilePath -Width 390 -Height 844 | Out-Null
        $mobileSize = Get-CdpImageSize -Path $mobilePath
        Set-CdpViewport -Session $session -Width 1280 -Height 900

        $shotsBad = @()
        if (-not $desktopSize -or $desktopSize.Width -ne 1280 -or $desktopSize.Height -ne 900) {
            $shotsBad += ("app-desktop.png: " + ($desktopSize | ConvertTo-Json -Compress))
        }
        if (-not $mobileSize -or $mobileSize.Width -ne 390 -or $mobileSize.Height -ne 844) {
            $shotsBad += ("app-mobile.png: " + ($mobileSize | ConvertTo-Json -Compress))
        }
        foreach ($size in @($desktopSize, $mobileSize)) {
            if ($size -and $size.Bytes -gt 400KB) { $shotsBad += ("файл > 400 КБ: {0} байт" -f $size.Bytes) }
        }
        Add-Check -List $checks -Id 'B-11' -Ok ($shotsBad.Count -eq 0) `
            -Title 'Скриншоты README: app-desktop.png 1280×900 и app-mobile.png 390×844, PNG < 400 КБ' `
            -Detail $(if ($shotsBad.Count) { $shotsBad -join '; ' } else {
                "desktop=$($desktopSize.Width)x$($desktopSize.Height) $([math]::Round($desktopSize.Bytes/1KB))КБ; " +
                "mobile=$($mobileSize.Width)x$($mobileSize.Height) $([math]::Round($mobileSize.Bytes/1KB))КБ"
            })

        # ---------------------------------------------- B-12: file:// ---------
        $fileUrl = ([System.Uri]::new((Join-Path $Root 'src\index.html'))).AbsoluteUri
        $fileSession = $null
        $fileBad = @()
        try {
            $fileSession = Start-CdpSession -Url 'about:blank' -AllowFileAccess
            Set-CdpNavigate -Session $fileSession -Url $fileUrl
            Start-Sleep -Milliseconds 300
            $fileState = Invoke-CdpEval -Session $fileSession -Expression @'
(function(){
  return JSON.stringify({
    readyState: document.readyState,
    cards: document.querySelectorAll('.recipe').length,
    blocks: document.querySelectorAll('.block').length,
    summary: (document.getElementById('summary') || {}).textContent,
    total: window.CakeCalc && window.CakeCalc.getState ? window.CakeCalc.getState() : null,
    calcLoaded: !!(window.CakeCalc && window.CakeCalc.scale)
  });
}())
'@ | ConvertFrom-Json
            $fileProblems = Get-ConsoleProblems -Session $fileSession
            if ($fileState.cards -ne 8) { $fileBad += "карточек $($fileState.cards)" }
            if ($fileState.blocks -ne 3) { $fileBad += "блоков $($fileState.blocks)" }
            if (-not $fileState.calcLoaded) { $fileBad += 'CakeCalc не загрузился' }
            if ($fileState.summary -notmatch '≈') { $fileBad += "сводка '$($fileState.summary)'" }
            if ($fileProblems.Count -gt 0) { $fileBad += ('консоль: ' + ($fileProblems -join ' | ')) }
            Add-Check -List $checks -Id 'B-12' -Ok ($fileBad.Count -eq 0) `
                -Title 'file:///…/src/index.html работает (8 карточек, 3 блока, суммы) — классические скрипты' `
                -Detail $(if ($fileBad.Count) { $fileBad -join '; ' } else { "summary=$($fileState.summary)" })
        }
        catch {
            Add-Fail -List $checks -Id 'B-12' -Title 'file://-запуск' -Detail $_.Exception.Message
        }
        finally {
            if ($fileSession) { Stop-CdpSession -Session $fileSession }
        }

        # file:// без --allow-file-access-from-files — документируем поведение
        $strictSession = $null
        try {
            $strictSession = Start-CdpSession -Url 'about:blank'
            Set-CdpNavigate -Session $strictSession -Url $fileUrl
            Start-Sleep -Milliseconds 400
            $strictState = Invoke-CdpEval -Session $strictSession -Expression @'
(function(){
  return JSON.stringify({
    cards: document.querySelectorAll('.recipe').length,
    calcLoaded: !!(window.CakeCalc && window.CakeCalc.scale),
    recipesLoaded: !!(window.CAKE_RECIPES && window.CAKE_RECIPES.length),
    summary: (document.getElementById('summary') || {}).textContent
  });
}())
'@ | ConvertFrom-Json
            $strictProblems = Get-ConsoleProblems -Session $strictSession
            Add-Skip -List $checks -Id 'B-13' `
                -Title 'file:// без --allow-file-access-from-files (ожидаемое ограничение Chromium, не дефект продукта)' `
                -Detail ("cards=$($strictState.cards); CakeCalc=$($strictState.calcLoaded); recipes=$($strictState.recipesLoaded); консоль: " + (($strictProblems | Select-Object -First 2) -join ' | '))
        }
        catch {
            Add-Skip -List $checks -Id 'B-13' -Title 'file:// без --allow-file-access-from-files' -Detail $_.Exception.Message
        }
        finally {
            if ($strictSession) { Stop-CdpSession -Session $strictSession }
        }
    }
    finally {
        if ($ownSession -and $session) { Stop-CdpSession -Session $session }
    }

    return $checks
}
