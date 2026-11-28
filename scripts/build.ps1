# Сборка «Калькулятора тортов» одной командой (без прав администратора).
#
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\build.ps1
#
# Шаги: иконка (при отсутствии) -> очистка -> dotnet publish (single-file) ->
#       установщик Inno Setup -> SHA256SUMS.txt -> снимок окна -> печать путей.
[CmdletBinding()]
param(
    [string]$Version = '1.0.0',
    [switch]$SkipInstaller,
    [switch]$SkipPreview,
    [switch]$SkipPrintTest,
    [switch]$SkipIcon,
    [switch]$FullClean,
    [string]$InstallerTool = 'auto'   # auto | inno | none
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$Root = Split-Path -Parent $PSScriptRoot
$ProjectDir = Join-Path $Root 'windows\CakeCalculator'
$ProjectFile = Join-Path $ProjectDir 'CakeCalculator.csproj'
$SrcDir = Join-Path $Root 'src'
$IconPath = Join-Path $SrcDir 'assets\icon.ico'
$Artifacts = Join-Path $Root 'artifacts'
$PublishDir = Join-Path $Artifacts "CakeCalculator-$Version-win-x64"
$SetupPath = Join-Path $Artifacts "CakeCalculator-Setup-$Version.exe"
$SumsPath = Join-Path $Artifacts 'SHA256SUMS.txt'
$PreviewPath = Join-Path $Artifacts 'preview-window.png'
$ExePath = Join-Path $PublishDir 'CakeCalculator.exe'

function Write-Step {
    param([string]$Text)
    Write-Host ''
    Write-Host "=== $Text ===" -ForegroundColor Cyan
}

# ---------------------------------------------------------------- .NET SDK ---
function Resolve-Dotnet {
    $candidates = New-Object System.Collections.Generic.List[string]
    if ($env:DOTNET_ROOT) { $candidates.Add((Join-Path $env:DOTNET_ROOT 'dotnet.exe')) }
    $local = Join-Path $env:LOCALAPPDATA 'dotnet-sdk\dotnet.exe'
    if (Test-Path $local) { $candidates.Add($local) }
    $onPath = Get-Command dotnet -ErrorAction SilentlyContinue
    if ($onPath) { $candidates.Add($onPath.Source) }

    foreach ($c in $candidates) {
        if (-not $c -or -not (Test-Path $c)) { continue }
        # Берём список SDK, а не `dotnet --version`: на машине с SDK 9/10/11
        # последний по умолчанию, но net8.0-windows собирается и ими.
        $lines = & $c --list-sdks 2>$null
        if ($LASTEXITCODE -ne 0) { continue }
        $versions = @()
        foreach ($line in $lines) {
            if ("$line" -match '^(\d+)\.(\d+)\.(\d+)') {
                if ([int]$Matches[1] -ge 8) { $versions += "$($Matches[1]).$($Matches[2]).$($Matches[3])" }
            }
        }
        if ($versions.Count -eq 0) { continue }
        $ordered = @($versions | Sort-Object { [version]$_ } -Descending)
        $pick = $ordered | Where-Object { $_ -like '8.*' } | Select-Object -First 1
        if (-not $pick) { $pick = $ordered[0] }
        return [pscustomobject]@{ Path = $c; Version = $pick }
    }

    throw @"
Не найден .NET SDK 8.x (или новее). Установите SDK 8 per-user:
  `$dir = "`$env:LOCALAPPDATA\dotnet-sdk"
  Invoke-WebRequest https://dot.net/v1/dotnet-install.ps1 -OutFile "`$env:TEMP\dotnet-install.ps1"
  powershell.exe -NoProfile -File "`$env:TEMP\dotnet-install.ps1" -Channel 8.0 -InstallDir `$dir -NoPath
"@
}

function Find-Iscc {
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'),
        (Join-Path $env:ProgramFiles 'Inno Setup 6\ISCC.exe')
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    return $null
}

$sw = [Diagnostics.Stopwatch]::StartNew()

# ------------------------------------------------------------------ иконка ---
Write-Step '1/6 Иконка приложения'
if ((Test-Path $IconPath) -and -not $SkipIcon) {
    $ico = Get-Item $IconPath
    Write-Host ("src/assets/icon.ico уже есть: {0} байт ({1})" -f $ico.Length, $ico.LastWriteTime)
}
elseif ($SkipIcon) {
    if (-not (Test-Path $IconPath)) { throw 'Иконка отсутствует, а -SkipIcon указан.' }
    Write-Host 'генерация иконки пропущена (-SkipIcon)'
}
else {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'new-icon.ps1') -Out $IconPath | Write-Host
    if (-not (Test-Path $IconPath)) { throw 'Не удалось сгенерировать иконку.' }
}

# ---------------------------------------------------------------- проверки ---
Write-Step '2/6 Проверка исходников фронтенда'
$required = @('index.html', 'css\base.css', 'css\components.css', 'css\print.css',
    'js\recipes.js', 'js\scale.js', 'js\format.js', 'js\storage.js', 'js\clipboard.js', 'js\app.js')
$missing = @()
foreach ($rel in $required) {
    if (-not (Test-Path (Join-Path $SrcDir $rel))) { $missing += $rel }
}
if ($missing.Count -gt 0) {
    throw ('Не хватает файлов фронтенда: ' + ($missing -join ', '))
}
Write-Host ("src/: {0} файлов" -f (Get-ChildItem -Recurse -File $SrcDir).Count)

$dotnet = Resolve-Dotnet
Write-Host ("dotnet: {0} (SDK {1})" -f $dotnet.Path, $dotnet.Version)
$env:DOTNET_ROOT = Split-Path -Parent $dotnet.Path
$env:PATH = (Split-Path -Parent $dotnet.Path) + ';' + $env:PATH
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
$env:DOTNET_NOLOGO = '1'
$env:DOTNET_SKIP_FIRST_TIME_EXPERIENCE = '1'

# ------------------------------------------------------------------ очистка --
Write-Step '3/6 Очистка'
foreach ($p in @($PublishDir, $SetupPath)) {
    if (Test-Path $p) {
        Remove-Item $p -Recurse -Force
        Write-Host "удалено: $p"
    }
}
if ($FullClean) {
    foreach ($p in @((Join-Path $ProjectDir 'bin'), (Join-Path $ProjectDir 'obj'))) {
        if (Test-Path $p) { Remove-Item $p -Recurse -Force; Write-Host "удалено: $p" }
    }
}
if (-not (Test-Path $Artifacts)) { New-Item -ItemType Directory -Force -Path $Artifacts | Out-Null }

# ------------------------------------------------------------------ publish --
Write-Step '4/6 dotnet publish (win-x64, self-contained, single-file)'
Push-Location $Root
try {
    & $dotnet.Path publish $ProjectFile -c Release -o $PublishDir --nologo /p:Version=$Version
    if ($LASTEXITCODE -ne 0) { throw "dotnet publish завершился с кодом $LASTEXITCODE" }
}
finally {
    Pop-Location
}

if (-not (Test-Path $ExePath)) { throw "Не найден $ExePath" }
$leftovers = @(Get-ChildItem $PublishDir -File | Where-Object { $_.Name -ne 'CakeCalculator.exe' })
if ($leftovers.Count -gt 0) {
    throw ('В каталоге публикации лишние файлы: ' + ($leftovers.Name -join ', '))
}
$exe = Get-Item $ExePath
Write-Host ("CakeCalculator.exe: {0:N1} МБ ({1} байт)" -f ($exe.Length / 1MB), $exe.Length)

# --------------------------------------------------------------- установщик --
Write-Step '5/6 Установщик'
if ($SkipInstaller -or $InstallerTool -eq 'none') {
    Write-Host 'сборка установщика пропущена'
}
else {
    $iscc = Find-Iscc
    if (-not $iscc) {
        Write-Host 'Inno Setup 6 (ISCC.exe) не найден.' -ForegroundColor Yellow
        Write-Host 'Установка per-user (без прав администратора):' -ForegroundColor Yellow
        Write-Host '  Invoke-WebRequest https://github.com/jrsoftware/issrc/releases/download/is-6_7_4/innosetup-6.7.4.exe -OutFile $env:TEMP\innosetup-6.7.4.exe' -ForegroundColor Yellow
        Write-Host '  $env:TEMP\innosetup-6.7.4.exe /VERYSILENT /CURRENTUSER /SUPPRESSMSGBOXES /NORESTART /SP-' -ForegroundColor Yellow
        throw 'Нет компилятора установщика: установите Inno Setup 6 или запустите с -SkipInstaller.'
    }
    Write-Host "ISCC: $iscc"
    $iss = Join-Path $Root 'installer\CakeCalculator.iss'
    & $iscc "/DAppVersion=$Version" $iss
    if ($LASTEXITCODE -ne 0) { throw "ISCC завершился с кодом $LASTEXITCODE" }
    if (-not (Test-Path $SetupPath)) { throw "Не найден $SetupPath" }
    $setup = Get-Item $SetupPath
    Write-Host ("CakeCalculator-Setup-{0}.exe: {1:N1} МБ ({2} байт)" -f $Version, ($setup.Length / 1MB), $setup.Length)
}

# ------------------------------------------------------------------ SHA256 ---
Write-Step '6/6 SHA256SUMS.txt и снимок окна'
$lines = New-Object System.Collections.Generic.List[string]
$filesForHash = New-Object System.Collections.Generic.List[object]
$filesForHash.Add([pscustomobject]@{ File = $exe; Rel = "CakeCalculator-$Version-win-x64/CakeCalculator.exe" })
if ((Test-Path $SetupPath) -and -not $SkipInstaller -and $InstallerTool -ne 'none') {
    $filesForHash.Add([pscustomobject]@{ File = (Get-Item $SetupPath); Rel = "CakeCalculator-Setup-$Version.exe" })
}
foreach ($item in $filesForHash) {
    $hash = (Get-FileHash $item.File.FullName -Algorithm SHA256).Hash
    $lines.Add("$hash  $($item.Rel)")
}
[System.IO.File]::WriteAllText($SumsPath, (($lines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
Write-Host "SHA256SUMS.txt записан"

if (-not $SkipPreview) {
    try {
        $json = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'capture-window.ps1') -Exe $ExePath -Out $PreviewPath
        Write-Host ("снимок окна: $PreviewPath")
        Write-Host ("  " + $json)
    }
    catch {
        Write-Host ("не удалось снять снимок окна: " + $_.Exception.Message) -ForegroundColor Yellow
    }
}

if (-not $SkipPrintTest) {
    try {
        $printOut = Join-Path $Artifacts 'preview-print.png'
        $printJson = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'test-print.ps1') -Exe $ExePath -Out $printOut
        $printResult = ($printJson | ConvertFrom-Json)
        if ($printResult.pass) {
            Write-Host ("печать (postMessage -> ShowPrintUI): PASS, снимок $printOut")
        }
        else {
            Write-Host 'печать (postMessage -> ShowPrintUI): FAIL' -ForegroundColor Yellow
        }
    }
    catch {
        Write-Host ("проверка печати не удалась: " + $_.Exception.Message) -ForegroundColor Yellow
    }
}

$sw.Stop()

Write-Host ''
Write-Host '================ РЕЗУЛЬТАТ ================' -ForegroundColor Green
Write-Host ("Версия:        {0}" -f $Version)
Write-Host ("SDK:           {0}" -f $dotnet.Version)
Write-Host ("EXE:           {0}  ({1:N1} МБ)" -f $ExePath, ($exe.Length / 1MB))
if (Test-Path $SetupPath) {
    $s = Get-Item $SetupPath
    Write-Host ("Setup:         {0}  ({1:N1} МБ)" -f $SetupPath, ($s.Length / 1MB))
}
Write-Host ("SHA256SUMS:    {0}" -f $SumsPath)
if (Test-Path $PreviewPath) { Write-Host ("Preview:       {0}" -f $PreviewPath) }
Write-Host ("Время сборки:  {0:N1} c" -f $sw.Elapsed.TotalSeconds)
Get-Content $SumsPath | ForEach-Object { Write-Host ("  " + $_) }
Write-Host '==========================================' -ForegroundColor Green
