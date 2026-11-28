# Минимальный клиент Chrome DevTools Protocol для Windows PowerShell 5.1 / PowerShell 7.
# Без Node.js и внешних зависимостей: ClientWebSocket + JSON.
#
# Зачем: автотесты QA должны проверять настоящий Chromium (тот же движок, что и WebView2),
# уметь кликать, эмулировать размеры экрана и печатное медиа, снимать скриншоты и PDF.
# dsh_browser_* в этой среде localhost не открывает, поэтому работаем с Edge напрямую.
#
# Использование:
#   . "$PSScriptRoot\cdp.ps1"
#   $s = Start-CdpSession -Url 'http://localhost:8765/index.html'
#   Invoke-CdpEval -Session $s -Expression '1+1'          # → 2
#   Save-CdpScreenshot -Session $s -Path 'shot.png' -Width 1280 -Height 900
#   Stop-CdpSession -Session $s

$ErrorActionPreference = 'Stop'

function Get-CdpEdgePath {
    $candidates = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
        (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
        (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')
    )
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path $candidate)) { return $candidate }
    }
    throw 'Не найден msedge.exe/chrome.exe: CDP-тесты невозможны.'
}

function Receive-CdpRaw {
    param(
        [System.Net.WebSockets.ClientWebSocket]$Socket,
        [int]$TimeoutMs = 60000
    )
    $buffer = New-Object byte[] 131072
    $stream = New-Object System.IO.MemoryStream
    $cts = New-Object System.Threading.CancellationTokenSource
    $cts.CancelAfter($TimeoutMs)
    try {
        do {
            $segment = New-Object System.ArraySegment[byte] -ArgumentList @(, $buffer)
            $task = $Socket.ReceiveAsync($segment, $cts.Token)
            try { $task.Wait() } catch { throw "CDP: таймаут/обрыв при чтении ответа ($TimeoutMs мс)." }
            $result = $task.Result
            if ($result.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) {
                throw 'CDP: сокет закрыт браузером.'
            }
            $stream.Write($buffer, 0, $result.Count)
        } while (-not $result.EndOfMessage)
        $bytes = $stream.ToArray()
        if ($bytes.Length -eq 0) { return '' }
        return [System.Text.Encoding]::UTF8.GetString($bytes)
    }
    finally {
        $cts.Dispose()
        $stream.Dispose()
    }
}

function Send-CdpRaw {
    param(
        [System.Net.WebSockets.ClientWebSocket]$Socket,
        [string]$Text
    )
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $segment = New-Object System.ArraySegment[byte] -ArgumentList @(, $bytes)
    $cts = New-Object System.Threading.CancellationTokenSource
    $cts.CancelAfter(30000)
    try {
        $task = $Socket.SendAsync($segment, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $cts.Token)
        $task.Wait()
    }
    finally { $cts.Dispose() }
}

function Connect-CdpSocket {
    param([string]$WebSocketUrl, [int]$TimeoutMs = 30000)
    $socket = New-Object System.Net.WebSockets.ClientWebSocket
    $socket.Options.KeepAliveInterval = [TimeSpan]::FromSeconds(5)
    $cts = New-Object System.Threading.CancellationTokenSource
    $cts.CancelAfter($TimeoutMs)
    try {
        $task = $socket.ConnectAsync([Uri]$WebSocketUrl, $cts.Token)
        $task.Wait()
    }
    catch {
        throw ("CDP: не удалось подключиться к {0}: {1}" -f $WebSocketUrl, $_.Exception.Message)
    }
    finally { $cts.Dispose() }
    return $socket
}

# Отправляет команду и ждёт ответ с тем же id; события складывает в $Session.Events.
function Invoke-Cdp {
    param(
        [Parameter(Mandatory = $true)] $Session,
        [Parameter(Mandatory = $true)] [string]$Method,
        [hashtable]$Params = @{},
        [int]$TimeoutMs = 60000,
        [switch]$Browser
    )

    $socket = if ($Browser) { $Session.BrowserSocket } else { $Session.Socket }
    if (-not $socket) { throw "CDP: нет сокета для $Method (Browser=$Browser)." }

    $Session.NextId = [int]$Session.NextId + 1
    $id = [int]$Session.NextId
    $payload = @{ id = $id; method = $Method }
    if ($Params -and $Params.Count -gt 0) { $payload.params = $Params }
    $json = $payload | ConvertTo-Json -Depth 40 -Compress
    Send-CdpRaw -Socket $socket -Text $json

    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    while ($true) {
        $remaining = [int][Math]::Max(500, ($deadline - (Get-Date)).TotalMilliseconds)
        $raw = Receive-CdpRaw -Socket $socket -TimeoutMs $remaining
        if (-not $raw) { continue }
        $message = $raw | ConvertFrom-Json
        if ($null -ne $message.id -and [int]$message.id -eq $id) {
            if ($null -ne $message.error) {
                throw ("CDP {0} error {1}: {2}" -f $Method, $message.error.code, $message.error.message)
            }
            return $message.result
        }
        if ($null -ne $message.method) {
            if ($Session.Events.Count -lt 5000) {
                $Session.Events.Add([pscustomobject]@{
                        Method = $message.method
                        Params = $message.params
                        At     = (Get-Date)
                    }) | Out-Null
            }
        }
        if ((Get-Date) -gt $deadline) { throw "CDP: таймаут $Method ($TimeoutMs мс)." }
    }
}

function Wait-CdpCondition {
    param(
        [Parameter(Mandatory = $true)] $Session,
        [Parameter(Mandatory = $true)] [string]$Expression,
        [int]$TimeoutSec = 20,
        [string]$Label = 'условие'
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $value = Invoke-CdpEval -Session $Session -Expression $Expression -TimeoutMs 15000
        if ($value -eq $true) { return $true }
        Start-Sleep -Milliseconds 120
    }
    throw ("CDP: не дождались ({0}) за {1} с: {2}" -f $Label, $TimeoutSec, $Expression)
}

function Invoke-CdpEval {
    param(
        [Parameter(Mandatory = $true)] $Session,
        [Parameter(Mandatory = $true)] [string]$Expression,
        [int]$TimeoutMs = 60000,
        [switch]$NoReturnByValue
    )
    $params = @{
        expression    = $Expression
        awaitPromise  = $true
        userGesture   = $true
        returnByValue = (-not $NoReturnByValue)
    }
    $result = Invoke-Cdp -Session $Session -Method 'Runtime.evaluate' -Params $params -TimeoutMs $TimeoutMs
    if ($null -ne $result.exceptionDetails) {
        $text = $result.exceptionDetails.text
        if ($result.exceptionDetails.exception -and $result.exceptionDetails.exception.description) {
            $text = $result.exceptionDetails.exception.description
        }
        throw ("JS-исключение в странице: {0}" -f $text)
    }
    if ($NoReturnByValue) { return $result }
    return $result.result.value
}

function Get-CdpDevToolsPort {
    param([string]$UserDataDir, [int]$TimeoutSec = 30)
    $portFile = Join-Path $UserDataDir 'DevToolsActivePort'
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if (Test-Path $portFile) {
            $lines = Get-Content $portFile -ErrorAction SilentlyContinue
            if ($lines -and $lines.Count -ge 1 -and $lines[0] -match '^\d+$') {
                return [int]$lines[0]
            }
        }
        Start-Sleep -Milliseconds 150
    }
    throw "CDP: браузер не сообщил порт отладки ($portFile)."
}

function Get-CdpTargetList {
    param([int]$Port, [int]$TimeoutSec = 30)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $url = "http://127.0.0.1:$Port/json/list"
    while ((Get-Date) -lt $deadline) {
        try {
            $response = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 3
            return ($response.Content | ConvertFrom-Json)
        }
        catch { Start-Sleep -Milliseconds 200 }
    }
    throw "CDP: не удалось получить список целей на порту $Port."
}

function Start-CdpSession {
    param(
        [string]$Url = 'about:blank',
        [string]$EdgePath = '',
        [string]$UserDataDir = '',
        [int[]]$WindowSize = @(1280, 900),
        [switch]$AllowFileAccess,
        [string[]]$ExtraArgs = @()
    )

    if (-not $EdgePath) { $EdgePath = Get-CdpEdgePath }
    if (-not $UserDataDir) {
        $UserDataDir = Join-Path $env:TEMP ("cake-cdp-" + [Guid]::NewGuid().ToString('N').Substring(0, 10))
    }
    New-Item -ItemType Directory -Force -Path $UserDataDir | Out-Null

    $arguments = @(
        '--headless=new'
        '--disable-gpu'
        '--disable-extensions'
        '--no-first-run'
        '--no-default-browser-check'
        '--disable-background-networking'
        '--disable-component-update'
        '--disable-sync'
        '--metrics-recording-only'
        '--mute-audio'
        '--hide-scrollbars'
        '--remote-debugging-port=0'
        ("--user-data-dir=" + $UserDataDir)
        ("--window-size=" + $WindowSize[0] + ',' + $WindowSize[1])
        'about:blank'
    )
    if ($AllowFileAccess) { $arguments = @('--allow-file-access-from-files') + $arguments }
    if ($ExtraArgs.Count -gt 0) { $arguments = $ExtraArgs + $arguments }

    $process = Start-Process -FilePath $EdgePath -ArgumentList $arguments -PassThru -WindowStyle Hidden
    $port = Get-CdpDevToolsPort -UserDataDir $UserDataDir
    $targets = Get-CdpTargetList -Port $port

    $page = $targets | Where-Object { $_.type -eq 'page' } | Select-Object -First 1
    if (-not $page) { throw 'CDP: нет page-цели после запуска браузера.' }

    $version = $null
    try {
        $version = (Invoke-WebRequest -Uri "http://127.0.0.1:$port/json/version" -UseBasicParsing -TimeoutSec 5).Content | ConvertFrom-Json
    }
    catch { }

    $session = @{
        Process        = $process
        Port           = $port
        UserDataDir    = $UserDataDir
        Socket         = (Connect-CdpSocket -WebSocketUrl $page.webSocketDebuggerUrl)
        BrowserSocket  = $null
        BrowserWsUrl   = if ($version) { $version.webSocketDebuggerUrl } else { $null }
        NextId         = 0
        Events         = New-Object System.Collections.ArrayList
        EdgePath       = $EdgePath
        BrowserVersion = if ($version) { $version.Browser } else { '' }
    }

    Invoke-Cdp -Session $session -Method 'Page.enable' | Out-Null
    Invoke-Cdp -Session $session -Method 'Runtime.enable' | Out-Null
    try { Invoke-Cdp -Session $session -Method 'Log.enable' | Out-Null } catch { }

    if ($Url -and $Url -ne 'about:blank') {
        Set-CdpNavigate -Session $session -Url $Url
    }
    return $session
}

function Get-CdpBrowserSocket {
    param([Parameter(Mandatory = $true)] $Session)
    if (-not $Session.BrowserSocket) {
        if (-not $Session.BrowserWsUrl) { throw 'CDP: неизвестен browser WebSocket URL.' }
        $Session.BrowserSocket = Connect-CdpSocket -WebSocketUrl $Session.BrowserWsUrl
    }
    return $Session.BrowserSocket
}

function Invoke-CdpBrowser {
    param(
        [Parameter(Mandatory = $true)] $Session,
        [Parameter(Mandatory = $true)] [string]$Method,
        [hashtable]$Params = @{},
        [int]$TimeoutMs = 30000
    )
    Get-CdpBrowserSocket -Session $Session | Out-Null
    return Invoke-Cdp -Session $Session -Method $Method -Params $Params -TimeoutMs $TimeoutMs -Browser
}

function Grant-CdpPermission {
    param(
        [Parameter(Mandatory = $true)] $Session,
        [Parameter(Mandatory = $true)] [string]$Origin,
        [Parameter(Mandatory = $true)] [string[]]$Permissions
    )
    return Invoke-CdpBrowser -Session $Session -Method 'Browser.grantPermissions' -Params @{
        origin           = $Origin
        permissions      = $Permissions
    }
}

function Set-CdpNavigate {
    param(
        [Parameter(Mandatory = $true)] $Session,
        [Parameter(Mandatory = $true)] [string]$Url,
        [int]$TimeoutSec = 30
    )
    $Session.Events.Clear()
    Invoke-Cdp -Session $Session -Method 'Page.navigate' -Params @{ url = $Url } | Out-Null
    # Ждём полной готовности документа, а не только load: приложение дорисовывает DOM.
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        try {
            $state = Invoke-CdpEval -Session $Session -Expression 'document.readyState' -TimeoutMs 5000
            if ($state -eq 'complete') {
                Start-Sleep -Milliseconds 250
                return
            }
        }
        catch { }
        Start-Sleep -Milliseconds 120
    }
    throw "CDP: страница не догрузилась за $TimeoutSec с: $Url"
}

function Set-CdpViewport {
    param(
        [Parameter(Mandatory = $true)] $Session,
        [Parameter(Mandatory = $true)] [int]$Width,
        [Parameter(Mandatory = $true)] [int]$Height,
        [double]$Scale = 1
    )
    Invoke-Cdp -Session $Session -Method 'Emulation.setDeviceMetricsOverride' -Params @{
        width             = $Width
        height            = $Height
        deviceScaleFactor = $Scale
        mobile            = $false
    } | Out-Null
}

function Set-CdpPrintMedia {
    param([Parameter(Mandatory = $true)] $Session, [switch]$Screen)
    $media = if ($Screen) { 'screen' } else { 'print' }
    Invoke-Cdp -Session $Session -Method 'Emulation.setEmulatedMedia' -Params @{ media = $media } | Out-Null
}

function Save-CdpScreenshot {
    param(
        [Parameter(Mandatory = $true)] $Session,
        [Parameter(Mandatory = $true)] [string]$Path,
        [int]$Width = 0,
        [int]$Height = 0,
        [switch]$FullPage
    )
    if ($Width -gt 0 -and $Height -gt 0) {
        Set-CdpViewport -Session $Session -Width $Width -Height $Height
        Start-Sleep -Milliseconds 150
    }
    $params = @{ format = 'png' }
    if ($FullPage) {
        $metrics = Invoke-Cdp -Session $Session -Method 'Page.getLayoutMetrics'
        $size = $metrics.cssContentSize
        $params.captureBeyondViewport = $true
        $params.clip = @{
            x = 0; y = 0
            width = [double]$size.width
            height = [double]$size.height
            scale = 1
        }
    }
    $result = Invoke-Cdp -Session $Session -Method 'Page.captureScreenshot' -Params $params -TimeoutMs 60000
    $directory = Split-Path -Parent $Path
    if ($directory -and -not (Test-Path $directory)) {
        New-Item -ItemType Directory -Force -Path $directory | Out-Null
    }
    [System.IO.File]::WriteAllBytes($Path, [Convert]::FromBase64String($result.data))
    return $Path
}

function Save-CdpPdf {
    param(
        [Parameter(Mandatory = $true)] $Session,
        [Parameter(Mandatory = $true)] [string]$Path,
        [switch]$NoHeaderFooter
    )
    $result = Invoke-Cdp -Session $Session -Method 'Page.printToPDF' -Params @{
        printBackground  = $true
        displayHeaderFooter = (-not $NoHeaderFooter)
        preferCSSPageSize = $true
    } -TimeoutMs 60000
    $directory = Split-Path -Parent $Path
    if ($directory -and -not (Test-Path $directory)) {
        New-Item -ItemType Directory -Force -Path $directory | Out-Null
    }
    [System.IO.File]::WriteAllBytes($Path, [Convert]::FromBase64String($result.data))
    return $Path
}

function Get-CdpImageSize {
    param([Parameter(Mandatory = $true)] [string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 24) { return $null }
    if ($bytes[0] -ne 0x89 -or $bytes[1] -ne 0x50) { return $null }
    $width = ([int]$bytes[16] -shl 24) -bor ([int]$bytes[17] -shl 16) -bor ([int]$bytes[18] -shl 8) -bor [int]$bytes[19]
    $height = ([int]$bytes[20] -shl 24) -bor ([int]$bytes[21] -shl 16) -bor ([int]$bytes[22] -shl 8) -bor [int]$bytes[23]
    return [pscustomobject]@{ Width = $width; Height = $height; Bytes = $bytes.Length }
}

function Stop-CdpSession {
    param([Parameter(Mandatory = $true)] $Session)
    foreach ($socket in @($Session.Socket, $Session.BrowserSocket)) {
        if ($socket) {
            try { $socket.Abort() } catch { }
            try { $socket.Dispose() } catch { }
        }
    }
    if ($Session.Process -and -not $Session.Process.HasExited) {
        try { Stop-Process -Id $Session.Process.Id -Force -ErrorAction SilentlyContinue } catch { }
    }
    Start-Sleep -Milliseconds 300
    if ($Session.UserDataDir -and (Test-Path $Session.UserDataDir)) {
        try { Remove-Item -LiteralPath $Session.UserDataDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    }
}
