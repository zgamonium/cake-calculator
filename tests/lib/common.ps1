# Общие помощники автотестов: список проверок, вывод, запуск JS-сьютов через CDP.
# Файл сохранён в UTF-8 с BOM (см. требования к .ps1 в этом репозитории).

$ErrorActionPreference = 'Stop'

function New-CheckList {
    $list = New-Object System.Collections.ArrayList
    # Запятая обязательна: иначе пустой ArrayList «разворачивается» в конвейере
    # и функция вернёт $null (классическая ловушка PowerShell).
    return , $list
}

function Add-Check {
    param(
        $List,
        [string]$Id,
        [string]$Title,
        [bool]$Ok,
        [string]$Detail = ''
    )
    $status = if ($Ok) { 'PASS' } else { 'FAIL' }
    $List.Add([pscustomobject]@{ Id = $Id; Title = $Title; Status = $status; Detail = $Detail }) | Out-Null
}

function Add-CheckStatus {
    param(
        $List,
        [string]$Id,
        [string]$Title,
        [ValidateSet('PASS', 'FAIL', 'SKIP')] [string]$Status,
        [string]$Detail = ''
    )
    $List.Add([pscustomobject]@{ Id = $Id; Title = $Title; Status = $Status; Detail = $Detail }) | Out-Null
}

function Add-Fail {
    param($List, [string]$Id, [string]$Title, [string]$Detail = '')
    Add-CheckStatus -List $List -Id $Id -Title $Title -Status 'FAIL' -Detail $Detail
}

function Add-Skip {
    param($List, [string]$Id, [string]$Title, [string]$Detail = '')
    Add-CheckStatus -List $List -Id $Id -Title $Title -Status 'SKIP' -Detail $Detail
}

function Add-JsReport {
    param($List, $Report, [string]$Prefix = '')
    if ($null -eq $Report) {
        Add-Check -List $List -Id ($Prefix + 'JS') -Title 'JS-сьют вернул отчёт' -Ok $false -Detail 'отчёт пуст'
        return
    }
    foreach ($check in $Report.checks) {
        $id = if ($Prefix) { $Prefix + $check.id } else { [string]$check.id }
        Add-CheckStatus -List $List -Id $id -Title ([string]$check.title) -Status ([string]$check.status) -Detail ([string]$check.detail)
    }
}

function Invoke-JsFile {
    param(
        $Session,
        [string]$Root,
        [string]$RelativePath,
        [int]$TimeoutMs = 180000
    )
    $full = Join-Path $Root $RelativePath
    if (-not (Test-Path $full)) { throw "Нет файла JS-сьюта: $full" }
    $code = [System.IO.File]::ReadAllText($full, [System.Text.Encoding]::UTF8)
    return (Invoke-CdpEval -Session $Session -Expression $code -TimeoutMs $TimeoutMs)
}

function Write-Section {
    param([string]$Title)
    Write-Host ''
    Write-Host ('--- ' + $Title + ' ' + ('-' * [Math]::Max(0, 60 - $Title.Length))) -ForegroundColor Cyan
}

function Write-CheckLine {
    param($Check)
    $color = switch ($Check.Status) {
        'PASS' { 'Green' }
        'FAIL' { 'Red' }
        'SKIP' { 'Yellow' }
        default { 'Gray' }
    }
    Write-Host ("  [{0}] {1} — {2}" -f $Check.Status, $Check.Id, $Check.Title) -ForegroundColor $color
    if ($Check.Detail -and $Check.Status -ne 'PASS') {
        Write-Host ("         {0}" -f $Check.Detail) -ForegroundColor DarkGray
    }
    elseif ($Check.Detail -and $Check.Id -match '^(DATA|FORM-0[12]|UI-0[7-9]|UI-1[0-9]|PR-0[1-8]|PKG)') {
        Write-Host ("         {0}" -f $Check.Detail) -ForegroundColor DarkGray
    }
}

function Get-CheckSummary {
    param($List)
    # @(...) обязательно: у пустого результата Where-Object.Count = $null,
    # и в сводке появлялся пустой FAIL.
    return [pscustomobject]@{
        Total = $List.Count
        Pass  = @($List | Where-Object { $_.Status -eq 'PASS' }).Count
        Fail  = @($List | Where-Object { $_.Status -eq 'FAIL' }).Count
        Skip  = @($List | Where-Object { $_.Status -eq 'SKIP' }).Count
    }
}

# ------------------------------------------------------------------- HTTP ---
function Invoke-HttpProbe {
    param([string]$Url, [string]$Method = 'GET', [int]$TimeoutSec = 5)
    try {
        $response = Invoke-WebRequest -Uri $Url -Method $Method -UseBasicParsing -TimeoutSec $TimeoutSec
        return [pscustomobject]@{
            Status      = [int]$response.StatusCode
            ContentType = [string]$response.Headers['Content-Type']
            Length      = [int]$response.RawContentLength
            Body        = [string]$response.Content
            Error       = $null
        }
    }
    catch {
        $status = 0
        if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
        return [pscustomobject]@{ Status = $status; ContentType = ''; Length = 0; Body = ''; Error = $_.Exception.Message }
    }
}

function Send-KeyChord {
    param(
        $Session,
        [ValidateSet('Tab', 'Enter', 'Space', 'Escape')] [string]$Key,
        [switch]$Shift
    )
    $modifiers = if ($Shift) { 8 } else { 0 }
    switch ($Key) {
        'Tab' {
            $common = @{ key = 'Tab'; code = 'Tab'; windowsVirtualKeyCode = 9; nativeVirtualKeyCode = 9; modifiers = $modifiers }
            Invoke-Cdp -Session $Session -Method 'Input.dispatchKeyEvent' -Params (@{ type = 'rawKeyDown' } + $common) | Out-Null
            Invoke-Cdp -Session $Session -Method 'Input.dispatchKeyEvent' -Params (@{ type = 'keyUp' } + $common) | Out-Null
        }
        'Enter' {
            $common = @{ key = 'Enter'; code = 'Enter'; windowsVirtualKeyCode = 13; nativeVirtualKeyCode = 13; text = "`r"; unmodifiedText = "`r"; modifiers = $modifiers }
            Invoke-Cdp -Session $Session -Method 'Input.dispatchKeyEvent' -Params (@{ type = 'keyDown' } + $common) | Out-Null
            Invoke-Cdp -Session $Session -Method 'Input.dispatchKeyEvent' -Params (@{ type = 'keyUp' } + $common) | Out-Null
        }
        'Space' {
            $common = @{ key = ' '; code = 'Space'; windowsVirtualKeyCode = 32; nativeVirtualKeyCode = 32; text = ' '; unmodifiedText = ' '; modifiers = $modifiers }
            Invoke-Cdp -Session $Session -Method 'Input.dispatchKeyEvent' -Params (@{ type = 'keyDown' } + $common) | Out-Null
            Invoke-Cdp -Session $Session -Method 'Input.dispatchKeyEvent' -Params (@{ type = 'keyUp' } + $common) | Out-Null
        }
        'Escape' {
            $common = @{ key = 'Escape'; code = 'Escape'; windowsVirtualKeyCode = 27; nativeVirtualKeyCode = 27; modifiers = $modifiers }
            Invoke-Cdp -Session $Session -Method 'Input.dispatchKeyEvent' -Params (@{ type = 'rawKeyDown' } + $common) | Out-Null
            Invoke-Cdp -Session $Session -Method 'Input.dispatchKeyEvent' -Params (@{ type = 'keyUp' } + $common) | Out-Null
        }
    }
}

# --------------------------------------------------------------- сервер -----
function Start-TestServer {
    param(
        [string]$Root,
        [int]$Port = 8765,
        [switch]$Quiet
    )
    $script = Join-Path $Root 'scripts\serve.ps1'
    $log = Join-Path $env:TEMP ("cake-serve-{0}.log" -f $Port)
    $errLog = Join-Path $env:TEMP ("cake-serve-{0}.err.log" -f $Port)
    Remove-Item $log, $errLog -Force -ErrorAction SilentlyContinue
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script, '-Port', $Port)
    if ($Quiet) { $arguments += '-Quiet' }
    $process = Start-Process -FilePath 'powershell.exe' -ArgumentList $arguments `
        -WorkingDirectory $Root -RedirectStandardOutput $log -RedirectStandardError $errLog `
        -PassThru -WindowStyle Hidden
    return [pscustomobject]@{ Process = $process; Port = $Port; Log = $log; ErrLog = $errLog; Root = $Root }
}

function Wait-TestServer {
    param([int]$Port, [int]$TimeoutSec = 20)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $probe = Invoke-HttpProbe -Url "http://localhost:$Port/index.html" -TimeoutSec 2
        if ($probe.Status -eq 200) { return $true }
        Start-Sleep -Milliseconds 200
    }
    return $false
}

function Stop-TestServer {
    param($Server)
    if ($Server -and $Server.Process -and -not $Server.Process.HasExited) {
        Stop-Process -Id $Server.Process.Id -Force -ErrorAction SilentlyContinue
        try { $Server.Process.WaitForExit(3000) | Out-Null } catch { }
    }
}

# Свободный TCP-порт: подбирается ОС, поэтому не конфликтует со «залипшими»
# регистрациями HttpListener от предыдущих упавших прогонов.
function Get-FreeTcpPort {
    $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
    $listener.Stop()
    return $port
}

# Подметает все процессы serve.ps1, которые остались от тестов (по диапазону портов
# или по временному корню). Нужно, чтобы прогон не оставлял за собой серверов.
function Stop-AllTestServers {
    param([int]$PortRangeStart = 0)
    $killed = 0
    $processes = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue
    foreach ($process in $processes) {
        if ($process.ProcessId -eq $PID) { continue }
        $commandLine = [string]$process.CommandLine
        if ($commandLine -notmatch 'serve\.ps1') { continue }
        $isTestServer = $false
        if ($commandLine -match '-Root\s+\S*cake-(mime|serve|cdp)') { $isTestServer = $true }
        if ($PortRangeStart -gt 0 -and $commandLine -match ('-Port\s+(\d+)')) {
            $port = [int]$Matches[1]
            if ($port -ge $PortRangeStart -and $port -le ($PortRangeStart + 40)) { $isTestServer = $true }
        }
        if ($isTestServer) {
            Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue
            $killed += 1
        }
    }
    return $killed
}
