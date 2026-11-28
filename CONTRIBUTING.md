# Участие в разработке

Спасибо за интерес к проекту! Ниже — как запустить, проверить и собрать «Калькулятор тортов».

## Что внутри

| Каталог | Что там |
|---|---|
| `src/` | Автономный фронтенд: HTML, CSS, Vanilla JS. Никаких зависимостей, CDN и сборщиков. |
| `windows/` | C# WinForms-контейнер на `Microsoft.Web.WebView2` (.NET 8). |
| `installer/` | Скрипт установщика (per-user, без прав администратора). |
| `scripts/` | `build.ps1` — сборка exe и установщика; `serve.ps1` — локальный сервер для тестов. |
| `tests/` | Автотесты: браузерные сценарии, проверки упаковки. |
| `docs/` | Контракт интерфейсов, источники рецептов, отчёт тестирования, скриншоты. |

## Быстрый старт (фронтенд)

```powershell
# вариант 1: просто открыть страницу
start src\index.html

# вариант 2: локальный сервер (нужен для некоторых браузерных проверок)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\serve.ps1 -Port 8765
# затем http://localhost:8765/index.html
```

Фронтенд обязан работать и по `file://`, и с виртуального хоста `https://app.local/` —
поэтому только относительные пути и классические `<script>`, без ES-модулей.

## Сборка приложения

Требования: Windows 10/11 x64, .NET 8 SDK, установленный WebView2 Runtime
(в Windows 11 он есть из коробки; иначе — [Evergreen Bootstrapper](https://developer.microsoft.com/microsoft-edge/webview2/)).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build.ps1
```

Результат — в `artifacts/`: папка с `CakeCalculator.exe` и установщик. Подробности,
версии инструментов и обходные пути — в [`docs/BUILD.md`](docs/BUILD.md).

## Добавление или правка рецепта

Рецепты — это данные, а не код: `src/js/recipes.js` (схема — [`docs/CONTRACT.md`](docs/CONTRACT.md), §4).

Правила:
1. **Только граммы.** Яйцо С1 = 55 г, вес яиц в рецепте кратен 55. Ложки/щепотки — в `note`.
2. Три непустых блока: `layers` (коржи), `cream` (крем), `filling` (пропитка/начинка).
3. Базовая конфигурация (`baseDiameter`, `baseLayers`, `servings`) — традиционная для этого торта.
4. Техкарта: температура и время выпечки, сборка, стабилизация, 2–3 реальных нюанса.
5. Суммарный вес в базовой конфигурации — 900–3500 г.
6. Укажите источники в [`docs/RECIPES-SOURCES.md`](docs/RECIPES-SOURCES.md) (минимум два на торт).

После правки данных запустите проверку:

```powershell
# в консоли браузера на странице приложения
CakeCalc.validateData()   // → { ok: true, errors: [] }
```

## Тесты

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\serve.ps1 -Port 8765      # в отдельном окне
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-all.ps1                 # браузерные + упаковочные проверки
```

Сценарии и статусы — в [`docs/TEST-REPORT.md`](docs/TEST-REPORT.md).

## Стиль кода

- JS: `'use strict'`, `const`/`let`, `addEventListener`, никакого `innerHTML` для данных,
  DOM собирается узлами; имена переменных — по-английски, тексты UI — по-русски.
- CSS: БЭМ-подобные классы, CSS-переменные в `:root`, без `!important` (кроме печати).
- C#: nullable enabled, без варнингов сборки, `async` там, где есть ввод-вывод.
- Кодировка UTF-8, переводы строк — по `.editorconfig`.

## Pull request

1. Одна логическая правка на PR.
2. `CakeCalc.validateData().ok === true` и `tests\run-all.ps1` — зелёные.
3. Скриншот до/после, если менялся UI.
4. Обновите `CHANGELOG.md` в разделе `Unreleased`.

## Публикация

Репозиторий: <https://github.com/zgamonium/cake-calculator>.

Релиз 1.0.0 собран и выложен вручную. Для следующих релизов удобен CI: workflow лежит
в [`docs/ci/build.yml`](docs/ci/build.yml) — скопируйте его в `.github/workflows/build.yml`,
и push тега `vX.Y.Z` будет собирать `.exe`, установщик и `SHA256SUMS.txt` и прикладывать
их к GitHub Release. В `.github/workflows/` файл не лежит, потому что push workflow-файлов
требует у токена scope `workflow` (через веб-интерфейс GitHub файл добавляется без него).

Для своего форка замените логин `zgamonium` в `README.md`, `CHANGELOG.md` и
`installer/CakeCalculator.iss` (`AppPublisherURL`, `AppSupportURL`), пересоберите
установщик (`scripts\build.ps1`) и обновите `docs/BUILD.md` (размеры и хеши
артефактов) — они привязаны к конкретной сборке.

## Лицензия

Отправляя код, вы соглашаетесь с лицензией [MIT](LICENSE).
