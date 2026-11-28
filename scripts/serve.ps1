# Локальный статический сервер для тестов «Калькулятора тортов».
#
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\serve.ps1 -Port 8765
#   → http://localhost:8765/index.html
#
# Требования (docs/CONTRACT.md §9):
#   • HttpListener, только localhost, без прав администратора;
#   • корректные MIME для html/css/js/svg/ico/png/woff2/json/map;
#   • защита от выхода за корень;
#   • корректная остановка по Ctrl+C (listener закрывается, порт освобождается).
#
# Файл сохранён в UTF-8 С BOM: Windows PowerShell 5.1 иначе читает кириллицу как ANSI.
[CmdletBinding()]
param(
    [int]$Port = 8765,
    [string]$Root = '',
    [switch]$Quiet,
    # Тестовый хук: остановиться после N обслуженных запросов (0 — работать до Ctrl+C).
    # Нужен автотестам, чтобы проверить именно путь корректного завершения (finally),
    # а не убийство процесса. На обычный запуск не влияет.
    [int]$MaxRequests = 0
)

$ErrorActionPreference = 'Stop'

# $PSScriptRoot в блоке param заполняется не во всех версиях PowerShell
# (в Windows PowerShell 5.1 он пуст), поэтому корень считается здесь.
#
# Корень по умолчанию — <repo>/src: контракт (§9) требует, чтобы страница
# открывалась как http://localhost:8765/index.html, а все пути внутри
# src/index.html относительные (css/…, js/…, assets/…). Сервить корень
# репозитория нельзя: там нет index.html, и относительные пути ломаются.
if (-not $Root) {
    $Root = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
}
$Root = [System.IO.Path]::GetFullPath($Root)

# Логи должны читаться в любой консоли (в т.ч. при перенаправлении в файл).
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

if (-not (Test-Path (Join-Path $Root 'index.html'))) {
    Write-Host "В каталоге $Root нет index.html — проверьте параметр -Root." -ForegroundColor Red
    exit 1
}

# ------------------------------------------------------------------- MIME ---
$Mime = @{
    '.html'  = 'text/html; charset=utf-8'
    '.htm'   = 'text/html; charset=utf-8'
    '.css'   = 'text/css; charset=utf-8'
    '.js'    = 'text/javascript; charset=utf-8'
    '.mjs'   = 'text/javascript; charset=utf-8'
    '.json'  = 'application/json; charset=utf-8'
    '.map'   = 'application/json; charset=utf-8'
    '.svg'   = 'image/svg+xml'
    '.ico'   = 'image/x-icon'
    '.png'   = 'image/png'
    '.jpg'   = 'image/jpeg'
    '.jpeg'  = 'image/jpeg'
    '.webp'  = 'image/webp'
    '.gif'   = 'image/gif'
    '.woff'  = 'font/woff'
    '.woff2' = 'font/woff2'
    '.ttf'   = 'font/ttf'
    '.txt'   = 'text/plain; charset=utf-8'
    '.md'    = 'text/plain; charset=utf-8'
    '.pdf'   = 'application/pdf'
    '.xml'   = 'application/xml; charset=utf-8'
}

function Write-Info {
    param([string]$Text)
    if (-not $Quiet) { Write-Host $Text }
}

# ------------------------------------------------------------- резолв пути ---
# Возвращает $null, если путь выходит за корень.
function Resolve-RequestPath {
    param([string]$UrlPath)

    $relative = [System.Uri]::UnescapeDataString($UrlPath)
    if ([string]::IsNullOrWhiteSpace($relative) -or $relative -eq '/') {
        $relative = '/index.html'
    }
    $relative = $relative.TrimStart('/').Replace('/', [System.IO.Path]::DirectorySeparatorChar)
    if ($relative -match '\.\.') { return $null }

    $full = [System.IO.Path]::GetFullPath((Join-Path $Root $relative))
    $rootWithSep = $Root.TrimEnd([System.IO.Path]::DirectorySeparatorChar) +
        [System.IO.Path]::DirectorySeparatorChar
    if (-not $full.StartsWith($rootWithSep, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $null
    }
    return $full
}

function Write-Response {
    param(
        [System.Net.HttpListenerContext]$Context,
        [int]$StatusCode,
        [string]$ContentType,
        [byte[]]$Body,
        [string]$ExtraHeaders = ''
    )
    $response = $Context.Response
    $response.StatusCode = $StatusCode
    $response.ContentType = $ContentType
    $response.Headers['Cache-Control'] = 'no-store, no-cache, must-revalidate'
    $response.Headers['X-Content-Type-Options'] = 'nosniff'
    if ($ExtraHeaders) {
        foreach ($pair in $ExtraHeaders.Split(';')) {
            if ($pair -match '^\s*([^:]+):\s*(.+)$') {
                $response.Headers[$Matches[1]] = $Matches[2]
            }
        }
    }
    $length = if ($null -eq $Body) { 0 } else { $Body.Length }
    $response.ContentLength64 = $length
    # HEAD: заголовки (включая Content-Length) отдаём, тело — нет (RFC 9110 §9.3.2).
    if ($length -gt 0 -and $Context.Request.HttpMethod -ne 'HEAD') {
        $response.OutputStream.Write($Body, 0, $length)
    }
    $response.Close()
}

function Send-Text {
    param(
        [System.Net.HttpListenerContext]$Context,
        [int]$StatusCode,
        [string]$ContentType,
        [string]$Text
    )
    Write-Response -Context $Context -StatusCode $StatusCode -ContentType $ContentType `
        -Body ([System.Text.Encoding]::UTF8.GetBytes($Text))
}

function Send-File {
    param(
        [System.Net.HttpListenerContext]$Context,
        [string]$FullPath
    )
    $extension = [System.IO.Path]::GetExtension($FullPath).ToLowerInvariant()
    $contentType = if ($Mime.ContainsKey($extension)) { $Mime[$extension] } else { 'application/octet-stream' }
    $bytes = [System.IO.File]::ReadAllBytes($FullPath)
    Write-Response -Context $Context -StatusCode 200 -ContentType $contentType -Body $bytes
}

# ------------------------------------------------------------------ сервер ---
$prefix = "http://localhost:$Port/"
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add($prefix)

$started = $false
try {
    $listener.Start()
    $started = $true
}
catch {
    Write-Host ''
    Write-Host "Не удалось занять $prefix" -ForegroundColor Red
    Write-Host ("  {0}" -f $_.Exception.Message) -ForegroundColor Red
    Write-Host ''
    Write-Host 'Вероятные причины: порт занят или нужна регистрация URL (netsh http add urlacl).' -ForegroundColor Yellow
    Write-Host 'Проверьте, не запущен ли уже сервер:' -ForegroundColor Yellow
    Write-Host "  Get-NetTCPConnection -LocalPort $Port -ErrorAction SilentlyContinue" -ForegroundColor Yellow
    exit 1
}

Write-Info ''
Write-Info '========================================================='
Write-Info '  Калькулятор тортов — локальный статический сервер'
Write-Info '========================================================='
Write-Info ("  Корень:  {0}" -f $Root)
Write-Info ("  Адрес:   {0}" -f $prefix)
Write-Info ("  Ссылка:  {0}index.html" -f $prefix)
Write-Info '  Остановка: Ctrl+C'
Write-Info '========================================================='
Write-Info ''

$requestCount = 0

try {
    while ($true) {
        # Проверка в начале цикла: срабатывает и после continue в ветках ошибок.
        if ($MaxRequests -gt 0 -and $requestCount -ge $MaxRequests) { break }
        $contextTask = $listener.GetContextAsync()
        while (-not $contextTask.IsCompleted) {
            Start-Sleep -Milliseconds 100
            if (-not $listener.IsListening) { break }
        }
        if (-not $listener.IsListening) { break }
        if (-not $contextTask.IsCompleted) { continue }

        $context = $contextTask.GetAwaiter().GetResult()
        $requestCount += 1
        if ($MaxRequests -gt 0 -and $requestCount -ge $MaxRequests) {
            Write-Info ("Достигнут лимит -MaxRequests {0}: корректная остановка." -f $MaxRequests)
        }

        $method = $context.Request.HttpMethod
        $rawPath = $context.Request.Url.AbsolutePath

        try {
            if ($method -ne 'GET' -and $method -ne 'HEAD') {
                Write-Response -Context $context -StatusCode 405 -ContentType 'text/plain; charset=utf-8' `
                    -Body ([System.Text.Encoding]::UTF8.GetBytes('Method Not Allowed')) `
                    -ExtraHeaders 'Allow: GET, HEAD'
                Write-Info ("[405] {0} {1}" -f $method, $rawPath)
                continue
            }

            $fullPath = Resolve-RequestPath -UrlPath $rawPath
            if (-not $fullPath) {
                Send-Text -Context $context -StatusCode 403 -ContentType 'text/plain; charset=utf-8' -Text 'Forbidden'
                Write-Info ("[403] {0}" -f $rawPath)
                continue
            }

            if ([System.IO.Directory]::Exists($fullPath)) {
                $index = Join-Path $fullPath 'index.html'
                if ([System.IO.File]::Exists($index)) {
                    $fullPath = $index
                }
                else {
                    Send-Text -Context $context -StatusCode 403 -ContentType 'text/plain; charset=utf-8' `
                        -Text 'Directory listing is disabled'
                    Write-Info ("[403] {0} (каталог)" -f $rawPath)
                    continue
                }
            }

            if (-not [System.IO.File]::Exists($fullPath)) {
                Send-Text -Context $context -StatusCode 404 -ContentType 'text/plain; charset=utf-8' `
                    -Text ("Not Found: " + $rawPath)
                Write-Info ("[404] {0}" -f $rawPath)
                continue
            }

            Send-File -Context $context -FullPath $fullPath
            if (-not $Quiet) {
                $size = (New-Object System.IO.FileInfo $fullPath).Length
                Write-Info ("[200] {0}  ({1} байт)" -f $rawPath, $size)
            }
        }
        catch {
            Write-Info ("[500] {0} — {1}" -f $rawPath, $_.Exception.Message)
            try {
                Send-Text -Context $context -StatusCode 500 -ContentType 'text/plain; charset=utf-8' -Text 'Internal Server Error'
            }
            catch { }
        }

        if ($MaxRequests -gt 0 -and $requestCount -ge $MaxRequests) { break }
    }
}
finally {
    try {
        if ($started -and $listener.IsListening) { $listener.Stop() }
    }
    catch { }
    try { $listener.Close() } catch { }
    Write-Info ''
    Write-Info ("Сервер остановлен. Обслужено запросов: {0}" -f $requestCount)
}
