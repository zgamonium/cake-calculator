# BUILD — «Калькулятор тортов» (Windows-контейнер, сборка, установщик)

Документ для воспроизведения артефактов с нуля. Связанные документы:
[`CONTRACT.md`](CONTRACT.md) (§8 Windows-контейнер); тестовый отчёт ведёт QA (`docs/TEST-REPORT.md`).
Все операции выполняются **per-user, без прав администратора** (UAC не запрашивается).

## 1. Итоговый стек (что выбрано и почему)

| Слой | Решение | Почему |
|---|---|---|
| Контейнер | C# `net8.0-windows`, WinForms | требование контракта §8; WinForms даёт нативный HWND и минимальный оверхед |
| Браузер | `Microsoft.Web.WebView2` **1.0.4370.26** (последняя стабильная на NuGet) | единственный поддерживаемый движок; Runtime 158 уже стоит в системе |
| Доставка фронтенда | **EmbeddedResource** + `WebResourceRequested` | один `.exe` без папки `wwwroot`; MIME выставляется вручную, `https://app.local` — secure context |
| Публикация | `win-x64`, self-contained, single-file, compression, `InvariantGlobalization=false` | на целевой машине нет .NET 8 SDK/Runtime; ru-RU формат чисел обязателен |
| Иконка | `src/assets/icon.ico`, генерируется скриптом (PNG-кадры 16/32/48/256) | не нужен внешний инструмент, иконка воспроизводима |
| Установщик | **Inno Setup 6.7.4** (per-user, `PrivilegesRequired=lowest`) | нативный «Программы и компоненты», русский язык, ярлыки, деинсталлятор; ставится per-user без UAC |
| Сборка | `scripts/build.ps1` | идемпотентно, одна команда, печатает пути и SHA256 |

Альтернативы и почему не выбраны:

- **wwwroot + `SetVirtualHostNameToFolderMapping`** — рабочий вариант, но пришлось бы тащить папку с файлами рядом с exe (или в установочный каталог). Embedded-вариант проверен: 12 ресурсов, MIME `text/html|text/css|application/javascript|image/svg+xml`; ошибок MIME/URL в WebView2 нет.
- **NSIS / WiX / свой bootstrapper** — не понадобились: Inno поставился тихо per-user (`exit 0`) и собрал установщик. WiX-требование dotnet tool + MSI не даёт ничего сверх этого.
- **Trimming/AOT** — отключено: `PublishTrimmed=false`, `PublishReadyToRun=false`; WebView2 использует COM/reflection-сценарии, тримминг здесь только риск.

## 2. Точные версии инструментов (проверено в этой сборке)

| Инструмент | Версия | Путь / источник |
|---|---|---|
| Windows | Windows 11 Pro, x64 (build 26200) | — |
| .NET SDK | **8.0.428** | `%LOCALAPPDATA%\dotnet-sdk` (dotnet-install.ps1) |
| .NET Runtime на машине | 6.0.36 (machine-wide) — для сборки не используется | `C:\Program Files\dotnet` |
| Microsoft.Web.WebView2 | **1.0.4370.26** | NuGet (`~/.nuget/packages`) |
| WebView2 Runtime | **158.0.4370.45** | уже установлен в системе |
| Inno Setup | **6.7.4** (`ISCC 6.7.4`) | `%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe` |
| Inno Setup installer | sha256 `A549929319F9120716677C685535CA4671E4B937B5FDC87E2585F32D8EB30E8C` | GitHub-ассет `jrsoftware/issrc` is-6_7_4 |
| PowerShell | 5.1.26100.9549 (Windows PowerShell) + `pwsh` | для P/Invoke, скриншотов, GDI+ |

Особенности сети/окружения, проверенные на практике:

- `https://aka.ms/...` и `https://files.jrsoftware.org/is/6/innosetup-6.7.4.exe` **недоступны** (404/блокировка);
  `https://dot.net/v1/dotnet-install.ps1` и GitHub-релизы работают — используйте их.
- Node/npm/git/7z/python/Inno Setup изначально отсутствуют. Git нужен только для репозитория (MinGit: `%LOCALAPPDATA%\mingit\cmd\git.exe`).

## 3. Воспроизведение с нуля (чистая машина)

```powershell
# 0) рабочая папка
cd C:\Users\<user>\Desktop\торт

# 1) .NET SDK 8 per-user (SDK в системе не требуется)
$dir = "$env:LOCALAPPDATA\dotnet-sdk"
Invoke-WebRequest https://dot.net/v1/dotnet-install.ps1 -OutFile "$env:TEMP\dotnet-install.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:TEMP\dotnet-install.ps1" -Channel 8.0 -InstallDir $dir -NoPath
& "$dir\dotnet.exe" --version          # ожидается 8.0.x

# 2) Inno Setup 6 per-user (без UAC)
Invoke-WebRequest https://github.com/jrsoftware/issrc/releases/download/is-6_7_4/innosetup-6.7.4.exe -OutFile "$env:TEMP\innosetup-6.7.4.exe"
Start-Process "$env:TEMP\innosetup-6.7.4.exe" -ArgumentList '/VERYSILENT','/CURRENTUSER','/SUPPRESSMSGBOXES','/NORESTART','/SP-' -Wait

# 3) сборка одной командой: иконка -> очистка -> publish -> установщик -> SHA256 -> снимки
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\build.ps1

# 4) проверка установщика (установка -> ярлыки -> запуск -> удаление)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\install-test.ps1

# 5) сквозная проверка печати (postMessage('print') -> ShowPrintUI)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\test-print.ps1
```

### 3.1. Что делает `scripts/build.ps1`

```
1/6 иконка      — использует src/assets/icon.ico; при отсутствии генерирует через scripts/new-icon.ps1
2/6 проверка    — обязательные файлы src/index.html, css/*.css, js/*.js; поиск SDK 8.x
3/6 очистка     — удаляет artifacts\CakeCalculator-<ver>-win-x64 и старый Setup (-FullClean: плюс windows/.../bin,obj)
4/6 publish     — dotnet publish -c Release (single-file, self-contained, win-x64)
5/6 установщик  — ISCC /DAppVersion=<ver> installer\CakeCalculator.iss
6/6 артефакты   — artifacts\SHA256SUMS.txt, artifacts\preview-window.png, artifacts\preview-print.png
```

Параметры: `-Version 1.0.0` (по умолчанию), `-SkipInstaller`, `-SkipPreview`, `-SkipPrintTest`,
`-SkipIcon`, `-FullClean`, `-InstallerTool auto|none`.
Внешние требования: .NET SDK 8.x, Inno Setup 6 (для установщика). Env-переменные не обязательны —
скрипт сам выставляет `DOTNET_ROOT`/`PATH` из найденного `dotnet.exe`.
Время полной сборки на этой машине: **~25 с** (NuGet-кэш тёплый; на чистой ~60–90 с).

Кириллица в пути (`...\Desktop\торт`) проблем не создаёт: restore/publish/ISCC отработали штатно,
ASCII-копия в `%TEMP%` не понадобилась.

## 4. Структура контейнера

```
windows/CakeCalculator/
  CakeCalculator.csproj      net8.0-windows, ApplicationIcon=..\..\src\assets\icon.ico,
                             EmbeddedResource Include="..\..\src\**\*.*" LogicalName="frontend/%(RecursiveDir)%(Filename)%(Extension)"
  app.manifest               asInvoker, dpiAware=true/pm + dpiAwareness=PerMonitorV2, longPathAware, activeCodePage=UTF-8
  Program.cs                 входная точка; DPI PerMonitorV2; разбор --capture/--scroll-top/--print-test
  MainForm.cs                окно 1240x860 (MinimumSize 900x620), WebView2, виртуальный хост, печать, снимок
  EmbeddedFrontend.cs        карта встроенных ресурсов + MIME
  WindowGeometry.cs          %APPDATA%\CakeCalculator\window.json
  AppPaths.cs                %LOCALAPPDATA%\CakeCalculator\WebView2, %APPDATA%\CakeCalculator
  AppIcon.cs                 иконка окна из встроенного icon.ico
installer/CakeCalculator.iss Inno Setup: per-user, русский+английский, проверка WebView2 Runtime
scripts/build.ps1            полная сборка
scripts/new-icon.ps1         генерация src/assets/icon.ico (GDI+, PNG-кадры 16/32/48/256)
scripts/capture-window.ps1   снимок окна (PrintWindow PW_RENDERFULLCONTENT, резерв CopyFromScreen)
scripts/test-print.ps1       сквозная проверка печати
scripts/install-test.ps1     тихая установка/проверки/тихое удаление
```

Ключевые свойства публикации (в csproj): `RuntimeIdentifier=win-x64`, `SelfContained=true`,
`PublishSingleFile=true`, `IncludeNativeLibrariesForSelfExtract=true`,
`EnableCompressionInSingleFile=true`, `DebugType=none`, `PublishReadyToRun=false`,
`PublishTrimmed=false`, `InvariantGlobalization=false`, `AllowedReferenceRelatedFileExtensions=none`
(без этого рядом с exe появлялись `.xml` от WebView2).

### 4.1. Как работает загрузка фронтенда

- `CoreWebView2.AddWebResourceRequestedFilter("https://app.local/*", All)` + `WebResourceRequested`:
  каждый запрос (`/index.html`, `/css/base.css`, `/js/app.js`, `/assets/icon.svg`) отдаётся из памяти
  с правильным `Content-Type` и `Cache-Control: no-store`; отсутствующий файл → `404`.
- Навигация: `https://app.local/index.html`; `NewWindowRequested` блокируется; DevTools и контекстное
  меню выключены; `AreBrowserAcceleratorKeysEnabled=false` (чтобы Ctrl+P не открывал печать Chromium в обход обработчика).
- `chrome.webview.postMessage('print')` → `CoreWebView2.ShowPrintUI(CoreWebView2PrintDialogKind.Browser)`.
  Проверено: открывается встроенное окно печати («Печать», «Всего: 1 лист бумаги», принтер, копии,
  книжная/альбомная, диапазон страниц) и макет печати с чекбоксами-квадратами и техкартой.
- `UserDataFolder` = `%LOCALAPPDATA%\CakeCalculator\WebView2`; геометрия окна = `%APPDATA%\CakeCalculator\window.json`
  (пишется при `FormClosing`, `ResizeEnd` и через 3 с после показа; при повреждённом файле — игнорируется).
- Нет WebView2 Runtime → `MessageBox` с объяснением и предложением открыть страницу загрузки
  (`MicrosoftEdgeWebview2Setup`), приложение не падает.

## 5. Артефакты (последняя сборка)

| Файл | Размер | Примечание |
|---|---|---|
| `artifacts/CakeCalculator-1.0.0-win-x64/CakeCalculator.exe` | **66 828 156 байт (63,7 МБ)** | один файл, папки `wwwroot` нет |
| `artifacts/CakeCalculator-Setup-1.0.0.exe` | **61 829 926 байт (59,0 МБ)** | Inno Setup 6.7.4, LZMA2/ultra64 |
| `artifacts/SHA256SUMS.txt` | — | две строки, формат `sha256␠␠путь` |
| `artifacts/preview-window.png` | 152 009 байт | окно приложения (PrintWindow), 1546×1063 |
| `artifacts/preview-installed.png` | 152 264 байт | то же из **установленного** экземпляра |
| `artifacts/preview-print.png` | 189 708 байт | окно печати, вызванное из страницы |

`SHA256SUMS.txt` (на момент этой сборки):

```
BAD6F78310A2AF2E62750219F2886A77BE19CABE9959B6E7BEC75FF686BF3946  CakeCalculator-1.0.0-win-x64/CakeCalculator.exe
57E7164823BF86C0D8B75086CF8F566CAD418F156C902ACBBAC431E3DA050B17  CakeCalculator-Setup-1.0.0.exe
```

> Хеши зависят от содержимого `src/**` (встраивается в exe) и от времени компиляции установщика.
> После любых правок фронтенда пересоберите: `scripts\build.ps1` — и берите значения из свежего `SHA256SUMS.txt`.

Проверка целостности: `Get-Content artifacts\SHA256SUMS.txt | ForEach-Object { ... }` или
`certutil -hashfile <файл> SHA256`.

## 6. Установщик: что именно ставится

- Каталог: `%LOCALAPPDATA%\Programs\CakeCalculator` (`CakeCalculator.exe`, `README.md`, `LICENSE`, `unins000.exe`).
- Ярлыки: `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Калькулятор тортов\`
  («Калькулятор тортов» → exe, «Деинсталлировать Калькулятор тортов» → `unins000.exe`).
  Ярлык на рабочем столе — необязательная задача (`desktopicon`, по умолчанию **выключена**; в тихой установке не создаётся).
- «Программы и компоненты»: `HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\{7C3A61B2-9B4E-4F2A-9E51-5F1C2A7D8E10}_is1`
  (`DisplayName=Калькулятор тортов`, `DisplayVersion=1.0.0`, `DisplayIcon`, `UninstallString`).
- Языки: русский (основной) + английский; `PrivilegesRequired=lowest`, `ArchitecturesAllowed=x64compatible`,
  `MinVersion=10.0.17763`.
- Проверка WebView2 Runtime: `[Code]` читает `pv` из `Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}`
  (HKCU, HKLM, HKLM32). Если Runtime нет — предупреждение с ссылкой и возможностью продолжить установку.
- **Удаление очищает и данные приложения**: `%LOCALAPPDATA%\CakeCalculator` (кэш WebView2, localStorage)
  и `%APPDATA%\CakeCalculator` (геометрия окна) — через `[UninstallDelete]`. Это сделано намеренно,
  чтобы после удаления не оставалось «хвостов»; сохранённые параметры пользователя при удалении теряются.

Тихие команды:

```powershell
# установка
artifacts\CakeCalculator-Setup-1.0.0.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-
# удаление
"%LOCALAPPDATA%\Programs\CakeCalculator\unins000.exe" /VERYSILENT /SUPPRESSMSGBOXES /NORESTART
```

## 7. Выполненные проверки (эта сборка)

| Проверка | Результат |
|---|---|
| `dotnet --version` из локального SDK | 8.0.428 |
| `dotnet publish` (Cyrillic path, single-file) | exit 0, в каталоге ровно 1 файл (`CakeCalculator.exe`) |
| Запуск exe | процесс жив ≥5 с (`elapsedSec 5.6`), `MainWindowTitle = «Калькулятор тортов»` |
| Отрисовка UI | снимок окна (PrintWindow) — видны 8 карточек, сводка, ингредиенты, техкарта; белого экрана нет |
| Встроенные ресурсы | 12 файлов, `page ready=complete`, `h1 = «Калькулятор тортов»`, `bg rgb(255,251,243)` |
| Печать `postMessage('print')` → `ShowPrintUI(Browser)` | PASS (`print-requested: True`), окно печати на снимке `preview-print.png` |
| DPI | манифест PerMonitorV2, `deviceDpi=120` (125 %); окно 1546×1063 физических = 1240×860 логических |
| Тихая установка per-user | exit 0, ~3 с; файлы, 2 ярлыка, запись в «Программах и компонентах» — на месте |
| Запуск установленного приложения | окно и заголовок те же, ресурсы видны (`preview-installed.png`) |
| Тихая деинсталляция | exit 0; каталог, папка «Пуск», реестр, `%LOCALAPPDATA%\CakeCalculator`, `%APPDATA%\CakeCalculator` — удалены |

`scripts\install-test.ps1` в этой сборке: **27/27 PASS, exit 0** (`ИТОГО: ВСЕ ПРОВЕРКИ PASS`).

Диагностические ключи приложения (для автоматизации, не влияют на обычный запуск):

- `--capture <png>` — дождаться загрузки, сохранить PNG области WebView2 и `<png>.txt` (title/ready/размер текста), выйти.
- `--scroll-top` — принудительно прокрутить страницу в начало после загрузки (детерминированные снимки).
- `--print-test <txt>` — страница сама отправляет `postMessage('print')`, отчёт о вызове `ShowPrintUI` пишется в файл.

## 8. Известные ограничения

1. **Нужен WebView2 Runtime** (Evergreen). В этой системе стоит 158.0.4370.45. Без него приложение
   показывает диалог с объяснением и не запускается; установщик предупреждает об этом.
2. **Подписи кода нет.** `.exe` и установщик не подписаны (сертификата нет) → SmartScreen при первом
   запуске может показать «Неизвестный издатель». Для продакшена нужен code-signing сертификат (EV/OV)
   и `signtool` на этапе CI; сейчас размер/хеши приведены для неподписанных файлов.
3. **Single-file** распаковывает нативные библиотеки (WebView2Loader.dll и др.) в
   `%TEMP%\.net\<AssemblyName>\<hash>\` при первом запуске — это поведение .NET 8
   (`IncludeNativeLibrariesForSelfExtract=true`), а не мусор установщика.
4. Установщик требует **Windows 10 1809+** (`MinVersion=10.0.17763`); x64 (или ARM64 с эмуляцией x64).
5. Удаление приложения удаляет пользовательские данные (см. §6) — если это нежелательно, уберите
   блок `[UninstallDelete]` из `installer/CakeCalculator.iss`.
6. Пакет WebView2 на NuGet и Runtime в системе обновляются независимо; для гарантированной поддержки
   можно позже добавить фиксированный Evergreen Bootstrapper в установщик (`[Files]` + `[Run]`).
7. Скриншоты снимаются через `PrintWindow(PW_RENDERFULLCONTENT)`; встроенное окно печати WebView2
   в `CapturePreviewAsync` не попадает (это browser-UI слой), поэтому для печати снимается всё окно через Win32.

## 9. Для CI (краткая шпаргалка)

- Обязательный внешний инструмент: **.NET SDK 8.x** (per-user в `%LOCALAPPDATA%\dotnet-sdk` или в PATH) и
  **Inno Setup 6** (ISCC). Всё остальное — скриптами репозитория.
- Один шаг сборки: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\build.ps1`
  → artifacts (exe + setup + SHA256SUMS + снимки), exit code 0 = успех.
- Проверки для CI: `scripts\install-test.ps1` (нужен интерактивный рабочий стол? нет — установка/удаление
  идут тихо, но проверка окна и снимки требуют сессии пользователя), `scripts\test-print.ps1`.
- `build.ps1` не требует env-переменных и не пишет за пределы репозитория, кроме `%TEMP%` и NuGet-кэша.
- Workflow: `.github/workflows/build.yml` — на `main` собирает и гоняет тесты, на теге `v*`
  дополнительно публикует `.exe`, установщик и `SHA256SUMS.txt` в GitHub Release
  (`softprops/action-gh-release`). Запуск вручную — `workflow_dispatch`.
  Push workflow-файлов требует у PAT scope `workflow`.
