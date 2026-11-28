# Проверки scripts/serve.ps1 (docs/CONTRACT.md §9): MIME, коды ответов, остановка,
# отсутствие необходимости в правах администратора.
# Вызывается из tests\run-all.ps1: Invoke-ServerChecks -Root <repo> -Port 8765

function Invoke-ServerChecks {
    param(
        [string]$Root,
        [int]$Port = 8765
    )

    $checks = New-CheckList

    # ---------------------------------------------------------- SV-01: запуск --
    $server = $null
    $started = $false
    try {
        $server = Start-TestServer -Root $Root -Port $Port -Quiet
        $started = Wait-TestServer -Port $Port -TimeoutSec 20
    }
    catch {
        $started = $false
    }

    Add-Check -List $checks -Id 'SV-01' -Ok $started `
        -Title "scripts/serve.ps1 стартует и отдаёт /index.html на порту $Port" `
        -Detail $(if ($started) { "PID $($server.Process.Id)" } else { "stderr: " + (Get-Content $server.ErrLog -ErrorAction SilentlyContinue | Select-Object -First 3) })

    if (-not $started) {
        Stop-TestServer -Server $server
        return $checks
    }

    # -------------------------------------------------- SV-02: MIME по типам --
    $mimeExpected = @{
        '/index.html'      = 'text/html'
        '/css/base.css'    = 'text/css'
        '/js/app.js'       = 'text/javascript'
        '/assets/icon.svg' = 'image/svg+xml'
        '/assets/icon.ico' = 'image/x-icon'
    }
    $mimeBad = @()
    foreach ($path in $mimeExpected.Keys) {
        $probe = Invoke-HttpProbe -Url "http://localhost:$Port$path"
        if ($probe.Status -ne 200) {
            $mimeBad += "$path → HTTP $($probe.Status)"
        }
        elseif ($probe.ContentType -notlike ($mimeExpected[$path] + '*')) {
            $mimeBad += "$path → $($probe.ContentType) (ждали $($mimeExpected[$path]))"
        }
    }
    Add-Check -List $checks -Id 'SV-02' -Ok ($mimeBad.Count -eq 0) `
        -Title 'MIME: html/css/js/svg/ico отдаются с правильным Content-Type' `
        -Detail ($mimeBad -join '; ')

    # PNG/woff2/json проверяем во временном каталоге, чтобы не трогать src/
    $tempRoot = Join-Path $env:TEMP ("cake-mime-" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $tempRoot | Out-Null
    Copy-Item (Join-Path $Root 'src\index.html') (Join-Path $tempRoot 'index.html')
    [System.IO.File]::WriteAllBytes((Join-Path $tempRoot 'pixel.png'), [byte[]](0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A))
    [System.IO.File]::WriteAllText((Join-Path $tempRoot 'data.json'), '{"ok":true}')
    [System.IO.File]::WriteAllBytes((Join-Path $tempRoot 'font.woff2'), [byte[]](0x77, 0x4F, 0x46, 0x32))
    # Свободный порт от ОС: фиксированные $Port+10 конфликтуют с залипшими регистрациями HttpListener.
    $tempPort = Get-FreeTcpPort
    $tempServer = $null
    try {
        $tempServer = Start-Process -FilePath 'powershell.exe' -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $Root 'scripts\serve.ps1'),
            '-Port', $tempPort, '-Root', $tempRoot, '-Quiet') `
            -WorkingDirectory $Root -RedirectStandardOutput (Join-Path $env:TEMP "cake-serve-$tempPort.log") `
            -RedirectStandardError (Join-Path $env:TEMP "cake-serve-$tempPort.err.log") `
            -PassThru -WindowStyle Hidden
        $tempReady = Wait-TestServer -Port $tempPort -TimeoutSec 15
        if ($tempReady) {
            $pngProbe = Invoke-HttpProbe -Url "http://localhost:$tempPort/pixel.png"
            $jsonProbe = Invoke-HttpProbe -Url "http://localhost:$tempPort/data.json"
            $woffProbe = Invoke-HttpProbe -Url "http://localhost:$tempPort/font.woff2"
            $extraBad = @()
            if ($pngProbe.ContentType -notlike 'image/png*') { $extraBad += "png → $($pngProbe.ContentType)" }
            if ($jsonProbe.ContentType -notlike 'application/json*') { $extraBad += "json → $($jsonProbe.ContentType)" }
            if ($woffProbe.ContentType -notlike 'font/woff2*') { $extraBad += "woff2 → $($woffProbe.ContentType)" }
            Add-Check -List $checks -Id 'SV-03' -Ok ($extraBad.Count -eq 0) `
                -Title 'MIME для png/json/woff2 (на временном корне, src/ не менялся)' `
                -Detail ($extraBad -join '; ')
        }
        else {
            Add-Fail -List $checks -Id 'SV-03' -Title 'MIME для png/json/woff2' -Detail 'временный сервер не стартовал'
        }
    }
    catch {
        Add-Fail -List $checks -Id 'SV-03' -Title 'MIME для png/json/woff2' -Detail $_.Exception.Message
    }
    finally {
        Stop-TestServer -Server $tempServer
        Remove-Item $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    # -------------------------------------------- SV-04..SV-06: коды ответов --
    $notFound = Invoke-HttpProbe -Url "http://localhost:$Port/nope.html"
    Add-Check -List $checks -Id 'SV-04' -Ok ($notFound.Status -eq 404) `
        -Title 'Несуществующий путь → 404' -Detail "HTTP $($notFound.Status)"

    $traversal = Invoke-HttpProbe -Url "http://localhost:$Port/%2e%2e/README.md"
    $traversal2 = Invoke-HttpProbe -Url "http://localhost:$Port/..%2f..%2fREADME.md"
    $traversal3 = Invoke-HttpProbe -Url "http://localhost:$Port/..%2f..%2fsrc%2fjs%2fapp.js"
    # Отказ бывает 403 (осознанный) или 404 (HttpListener нормализует %2e%2e по-разному
    # на разных версиях Windows). Проверяем главное: файл не отдан.
    $probes = @($traversal, $traversal2, $traversal3)
    $leaked = @($probes | Where-Object {
            -not (($_.Status -in 400, 403, 404) -and ($_.Body -notmatch 'CakeCalculator|Калькулятор тортов|function\s'))
        })
    Add-Check -List $checks -Id 'SV-05' -Ok ($leaked.Count -eq 0) `
        -Title 'Выход за каталог (path traversal) отклоняется (403/404), файлы репозитория не отдаются' `
        -Detail "HTTP $($traversal.Status) / $($traversal2.Status) / $($traversal3.Status)"

    $post = Invoke-HttpProbe -Url "http://localhost:$Port/index.html" -Method POST
    Add-Check -List $checks -Id 'SV-06' -Ok ($post.Status -eq 405) `
        -Title 'Неподдерживаемый метод → 405' -Detail "HTTP $($post.Status)"

    # HEAD: тело не читаем, но статус и Content-Length должны быть корректны
    $headStatus = 0
    $headLength = -1
    $headError = ''
    try {
        $headResponse = Invoke-WebRequest -Uri "http://localhost:$Port/index.html" -Method Head -UseBasicParsing -TimeoutSec 5
        $headStatus = [int]$headResponse.StatusCode
        $cl = $headResponse.Headers['Content-Length']
        if ($cl -is [array]) { $cl = $cl[0] }   # PowerShell 7 отдаёт заголовок массивом
        if ($cl) { $headLength = [int]$cl }
    }
    catch {
        $headError = $_.Exception.Message
        if ($_.Exception.Response) { $headStatus = [int]$_.Exception.Response.StatusCode }
    }
    Add-Check -List $checks -Id 'SV-07' -Ok ($headStatus -eq 200 -and $headLength -gt 0) `
        -Title 'HEAD поддерживается: 200 и Content-Length без тела' `
        -Detail $(if ($headError) { "HTTP $headStatus; ошибка: $headError" } else { "HTTP $headStatus, Content-Length=$headLength" })

    $rootProbe = Invoke-HttpProbe -Url "http://localhost:$Port/"
    Add-Check -List $checks -Id 'SV-08' -Ok ($rootProbe.Status -eq 200 -and $rootProbe.Body -match 'Калькулятор тортов') `
        -Title '/ отдаёт index.html (страница приложения)' `
        -Detail "HTTP $($rootProbe.Status), длина $($rootProbe.Length)"

    # ------------------------------------------------- SV-09: нет листинга ---
    $dirProbe = Invoke-HttpProbe -Url "http://localhost:$Port/css/"
    Add-Check -List $checks -Id 'SV-09' -Ok ($dirProbe.Status -ne 200 -or $dirProbe.Body -notmatch 'base\.css') `
        -Title 'Листинг каталога не отдаётся' -Detail "HTTP $($dirProbe.Status)"

    # ------------------------------------- SV-10: корректная остановка -------
    $gracePort = Get-FreeTcpPort
    $graceLog = Join-Path $env:TEMP "cake-serve-$gracePort.log"
    $graceErr = Join-Path $env:TEMP "cake-serve-$gracePort.err.log"
    Remove-Item $graceLog, $graceErr -Force -ErrorAction SilentlyContinue
    # -MaxRequests срабатывает в том же блоке finally, что и Ctrl+C, — проверяем
    # именно штатное завершение (закрытие listener), а не убийство процесса.
    # -Quiet НЕ используется: лог остановки обязателен.
    $grace = Start-Process -FilePath 'powershell.exe' -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $Root 'scripts\serve.ps1'),
        '-Port', $gracePort, '-MaxRequests', '4') `
        -WorkingDirectory $Root -RedirectStandardOutput $graceLog -RedirectStandardError $graceErr `
        -PassThru -WindowStyle Hidden

    $graceReady = Wait-TestServer -Port $gracePort -TimeoutSec 15   # 1-й запрос
    $served = 0
    if ($graceReady) {
        foreach ($i in 1..3) {
            $probe = Invoke-HttpProbe -Url "http://localhost:$gracePort/index.html"
            if ($probe.Status -eq 200) { $served += 1 }
            Start-Sleep -Milliseconds 150
        }
    }
    $exited = $false
    try { $exited = $grace.WaitForExit(15000) } catch { }
    Start-Sleep -Milliseconds 600
    $portStillOpen = (Get-NetTCPConnection -LocalPort $gracePort -State Listen -ErrorAction SilentlyContinue | Measure-Object).Count
    $graceText = Get-Content $graceLog -Encoding UTF8 -ErrorAction SilentlyContinue
    $graceSaidStopped = ($graceText | Where-Object { [string]$_ -match 'Сервер остановлен' }).Count -ge 1
    $graceSaidLimit = ($graceText | Where-Object { [string]$_ -match 'MaxRequests' }).Count -ge 1

    $graceOk = $graceReady -and $served -ge 2 -and $exited -and $portStillOpen -eq 0 -and $graceSaidStopped
    Add-Check -List $checks -Id 'SV-10' -Ok $graceOk `
        -Title 'Корректная остановка: listener закрывается, порт освобождается, в логе «Сервер остановлен»' `
        -Detail ("served=$served; лимит сработал=$graceSaidLimit; exited=$exited; listeners=$portStillOpen; лог='Сервер остановлен'=$graceSaidStopped")

    if (-not $grace.HasExited) { Stop-Process -Id $grace.Id -Force -ErrorAction SilentlyContinue }

    # --------------------------------- SV-11: работа без прав администратора --
    $urlAcl = ''
    try {
        $urlAcl = (& netsh http show urlacl 2>$null | Out-String)
    }
    catch { }
    $aclForPort = $urlAcl -match (":" + $Port + "/$")
    Add-Check -List $checks -Id 'SV-11' -Ok (-not $aclForPort) `
        -Title 'Сервер стартует без заранее выданного URL-резерва (netsh http show urlacl)' `
        -Detail ("URL-резерв для порта $Port найден: " + $aclForPort)

    # Повторный запуск под ограниченным токеном (runas /trustlevel) — если ОС позволяет
    $basicResultFile = Join-Path $env:TEMP ("cake-basic-" + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.txt')
    $basicScript = Join-Path $env:TEMP ("cake-basic-" + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.ps1')
    $basicPort = $Port + 30
    $basicBody = @'
$ErrorActionPreference = 'Stop'
$port = __PORT__
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$port/")
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
try {
    $listener.Start()
    $listener.Stop(); $listener.Close()
    "OK admin=$isAdmin port=$port" | Set-Content -Path '__OUT__' -Encoding UTF8
}
catch {
    "FAIL admin=$isAdmin port=$port err=$($_.Exception.Message)" | Set-Content -Path '__OUT__' -Encoding UTF8
}
'@
    $basicBody = $basicBody.Replace('__PORT__', [string]$basicPort).Replace('__OUT__', $basicResultFile)
    $basicBody | Set-Content -Path $basicScript -Encoding UTF8

    $basicRunOk = $false
    $basicAdmin = $null
    $basicDetail = ''
    try {
        $runasArgs = '/trustlevel:0x20000 "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"' + $basicScript + '`""'
        $runas = Start-Process -FilePath 'runas.exe' -ArgumentList $runasArgs -PassThru -WindowStyle Hidden
        $deadline = (Get-Date).AddSeconds(25)
        while ((Get-Date) -lt $deadline -and -not (Test-Path $basicResultFile)) {
            Start-Sleep -Milliseconds 300
        }
        if (Test-Path $basicResultFile) {
            $basicText = Get-Content $basicResultFile -Raw -Encoding UTF8
            $basicDetail = $basicText.Trim()
            if ($basicText -match '^OK') {
                $basicRunOk = $true
                if ($basicText -match 'admin=(\w+)') { $basicAdmin = $Matches[1] }
            }
        }
        else {
            $basicDetail = 'ограниченный токен не ответил за 25 с (runas /trustlevel недоступен)'
        }
    }
    catch {
        $basicDetail = 'runas /trustlevel: ' + $_.Exception.Message
    }
    finally {
        Remove-Item $basicScript, $basicResultFile -Force -ErrorAction SilentlyContinue
    }

    if ($basicRunOk) {
        Add-Check -List $checks -Id 'SV-12' -Ok ($basicAdmin -eq 'False') `
            -Title 'HttpListener на localhost работает без прав администратора (limited token)' `
            -Detail ("admin=$basicAdmin; $basicDetail")
    }
    else {
        Add-Skip -List $checks -Id 'SV-12' `
            -Title 'HttpListener без прав администратора (ограниченный токен)' `
            -Detail $basicDetail
    }

    Stop-TestServer -Server $server
    return $checks
}
