# INTERFACE CONTRACT — «Калькулятор тортов» v1.0.0

Единый источник правды для всех агентов. Любое расхождение с этим файлом — баг.
Корневой оркестратор (`lead`) может менять контракт; все остальные читают его перед работой.

## 1. Продукт

Автономное Windows-приложение (WebView2) с офлайн-фронтендом: выбор одного из 8 тортов,
пересчёт ингредиентов «на лету» по диаметру и количеству коржей, чек-лист взвешивания,
копирование списка покупок, чистая печать, технологическая карта.
Никаких CDN, шрифтов из интернета, аналитики и сетевых запросов из фронтенда.

## 2. Владение файлами (write scopes) — НЕ ПЕРЕСЕКАТЬСЯ

| Владелец | Пути |
|---|---|
| `recipe-researcher` | `src/js/recipes.js`, `docs/RECIPES-SOURCES.md` |
| `frontend-dev` | `src/index.html`, `src/css/**`, `src/js/app.js`, `src/js/scale.js`, `src/js/storage.js`, `src/js/clipboard.js`, `src/js/format.js`, `src/assets/**` |
| `desktop-packager` | `windows/**`, `installer/**`, `scripts/build.ps1`, `scripts/*.ps1` (кроме `serve.ps1`), `artifacts/**`, `docs/BUILD.md`, `src/assets/icon.ico` (генерирует) |
| `qa-tester` | `tests/**`, `scripts/serve.ps1`, `scripts/test-*.ps1`, `docs/screenshots/**`, `docs/TEST-REPORT.md` |
| `lead` | `README.md`, `LICENSE`, `CHANGELOG.md`, `CONTRIBUTING.md`, `.gitignore`, `.gitattributes`, `.github/**`, `docs/CONTRACT.md`, финальная приёмка |

## 3. Структура репозитория

```
src/index.html            — единственная страница (классические <script>, без ES-модулей: должно работать и по file://)
src/css/base.css          — reset, токены, типографика
src/css/components.css    — UI-компоненты, адаптив
src/css/print.css         — @media print
src/js/recipes.js         — данные (WINDOW.CAKE_RECIPES), генерируется researcher
src/js/scale.js           — чистый расчёт, публикует window.CakeCalc
src/js/format.js          — форматирование чисел/чисел с ru-RU
src/js/storage.js         — localStorage
src/js/clipboard.js       — буфер обмена с fallback
src/js/app.js             — склейка UI
src/assets/icon.svg       — иконка (frontend), icon.ico — сгенерирует packager
windows/                  — C# WinForms + Microsoft.Web.WebView2
installer/                — скрипт установщика
scripts/build.ps1         — сборка publish + установщик
scripts/serve.ps1         — локальный статический сервер для тестов (HTTP, только localhost)
tests/                    — автотесты (Node-независимые: браузерные сценарии + PowerShell-проверки)
artifacts/                — готовые .exe/установщик (gitignore)
```

## 4. Схема данных `src/js/recipes.js`

```js
window.CAKE_RECIPES = [ /* ровно 8 объектов, порядок = порядок в UI */ ];
```

Объект торта (все поля обязательны):

```js
{
  id: 'medovik',                  // [a-z0-9-], уникальный
  name: 'Медовик',                // как в меню
  emoji: '🍯',                    // 1 emoji
  description: '…',               // 60–140 символов, одна строка
  shape: 'round',
  baseDiameter: 18,               // см, целое
  baseLayers: 8,                  // целое ≥1
  servings: 8,                    // целое
  ingredients: {
    layers:  [ { name: 'Мука', grams: 420, egg: false, note: '' } ],
    cream:   [ … ],
    filling: [ … ]                // «Пропитка / начинка», блок непустой
  },
  tech: {
    bakeTempC: 190,               // число или null, если без выпечки
    bakeTimeText: '6–8 мин на корж',
    assembly: '…',                // 1–2 предложения
    stabilization: '…',           // 1 предложение
    tips: ['…', '…', '…']         // ровно 2–3 пункта
  }
}
```

Правила ингредиентов:
- `grams` — число > 0, **строго в граммах** (не «шт.», не «ст. л.»); округление — только в UI.
- `egg: true` — только для яиц; яйцо С1 = 55 г. Вес в `grams` кратен 55, если рецепт целочисленный по яйцам.
- `note` — короткая ремарка («комнатной температуры», «жирность 30%») либо `''`.
- Имена ингредиентов без единиц измерения и без количества: `'Мука'`, `'Сахар'`.
- Дубликатов имён внутри ОДНОГО блока быть не должно; совпадение имён между блоками
  (например, «Мука» в коржах и в креме, «Яйца» в тесте и в креме) — допустимо и нормально.
  Ключ отметки «взвешено» = `blockKey + ':' + name` (например `layers:Мука`, `cream:Мука`).
- 8 тортов строго: Медовик, Наполеон, Красный бархат, Прага, Молочная девочка,
  Классический бисквит с крем-чизом, Морковный, Птичье молоко (id на латинице, см. researcher).
- Правдоподобность: суммарный вес торта в базовой конфигурации 900–3500 г; масса теста на один
  корж ≥ 40 г (для тонких коржей Наполеона — ≥ 30 г).

## 5. Модель пересчёта (обязательна к точному исполнению)

Входы: `D` — диаметр (см, 12…32, целое), `L` — число коржей (1…16, целое).
База рецепта: `bD = baseDiameter`, `bL = baseLayers`.

```
kArea   = (D / bD) ** 2
kL      = L / bL
layerK  = kArea * kL                                            // коржи
creamK  = kArea * (0.7 * ((L-1) / (bL-1)) + 0.3)  при bL > 1
        = kArea * kL                                при bL === 1
fillK   = kArea * kL                                            // пропитка/начинка
```

Обоснование (в README): 70 % крема уходит в межкоржевые слои (пропорционально числу
промежутков L−1), 30 % — на покрытие (только от площади). Коржи и пропитка — объёмные.

Округление к показу: `g < 50 → Math.round(g)`, иначе `Math.round(g / 5) * 5`.
Точное значение доступно в `item.gramsExact` (3 знака после запятой) для подсказки `title`.

Яйца (`egg: true`): `count = Math.max(1, Math.round(gramsExact / 55))`;
в UI: `«Яйца — 220 г (≈ 4 шт.)»`.

Итоги: сумма по блоку (`block.total`) и по торту (`total`) — по уже округлённым значениям.
`block.layersTotal`, `block.creamTotal`, `block.fillingTotal` — то же.
Дополнительно: `perLayer = layersTotal / L` (округлить до целого) — «тесто на 1 корж».

## 6. Публичный тестовый API (обязателен для QA)

`src/js/scale.js` публикует `window.CakeCalc`:

```js
window.CakeCalc = {
  VERSION: '1.0.0',
  RECIPES: window.CAKE_RECIPES,                       // ссылка
  validateData(): { ok: boolean, errors: string[] },  // проверяет §4 по всем 8 тортам
  scale(recipeId, diameter, layers): {
    recipe, params: { diameter, layers },
    blocks: [ { key:'layers'|'cream'|'filling', title, items:[
        { name, grams, gramsExact, egg, count, note } ], total } ],
    total, perLayer, servings, kArea, kL, factors: { layers, cream, filling }
  },
  getState(): { recipeId, diameter, layers },
  setState({ recipeId?, diameter?, layers? }): void,   // программный ввод = как действия пользователя
  roundGrams(g): number,
  _rules: { eggGrams: 55, creamInterlayerShare: 0.7 }  // для проверок
};
```

`app.js` обязан выставить `window.CakeCalc` ещё до первого рендера и вызывать `validateData()`;
при ошибке данных — видимый баннер «Данные рецептов повреждены», но страница не должна падать.

## 7. UI/UX (frontend-dev)

- Заголовок: «Калькулятор тортов», подзаголовок + бейдж `v1.0.0`.
- Выбор торта: сетка карточек (emoji, название, «18 см · 8 коржей»), `aria-pressed`, клавиатура.
- Параметры: диаметр — range + число + `−`/`+`; коржей — range + число + `−`/`+`;
  кнопка «Сброс» к базовым значениям рецепта. Пересчёт мгновенный (`input`/`change`).
- Сводка: `18 см · 8 коржей · ≈ 1 480 г · 8 порций`.
- Ингредиенты: три блока, у каждого заголовок и сумма; строка = чекбокс «взвешено»
  (label целиком кликабельна), имя, граммы; для яиц — `(≈ N шт.)`.
  Прогресс: «Взвешено 3 из 14» + `<progress>`/полоса. Отметки сбрасываются при смене
  рецепта/диаметра/коржей; параметры сохраняются в localStorage (ключ `cake-calculator:v1`).
- Кнопки: «Скопировать список» (текст с тортом, параметрами и всеми ингредиентами с граммами;
  подтверждение-тост 2 с), «Печать».
  В WebView2 печать: если `window.chrome?.webview` → `postMessage('print')`, иначе `window.print()`.
- Техкарта: сворачиваемая (`<details>`) с выпечкой, сборкой, стабилизацией, нюансами.
- Адаптив: ≥980 px — две колонки (параметры / результат), <980 px — одна колонка,
  <480 px — крупные тап-таргеты (≥44 px), без горизонтального скролла на 360 px.
- Доступность: `lang="ru"`, заголовки h1/h2, `aria-live="polite"` на сводке и прогрессе,
  focus-visible, контраст ≥ 4.5:1, чекбоксы — настоящие `<input type=checkbox>`.
- Печать (`@page { margin: 12mm }`): скрыть выбор торта, кнопки, тосты; показать
  «Торт: Наполеон · 20 см · 12 коржей · ≈ 2 100 г»; ингредиенты с пустыми чекбоксами-квадратами;
  техкарта всегда раскрыта; `break-inside: avoid` для строк и блоков; чёрный текст, без теней.
- Стиль: тёплая кондитерская палитра (крем/карамель/шоколад), системные шрифты,
  `prefers-reduced-motion`, тёмная тема — опционально (не ломать печать).
- Никаких внешних URL, `@import`, шрифтов, иконок из сети. Только относительные пути.

## 8. Windows-контейнер (desktop-packager)

- C# `net8.0-windows`, WinForms, `Microsoft.Web.WebView2` (последняя стабильная на NuGet).
- Фронтенд грузится с виртуального хоста `https://app.local/index.html`
  (`SetVirtualHostNameToFolderMapping` из `wwwroot` ИЛИ embedded-ресурсы + `WebResourceRequested`;
  предпочтительно — embedded, чтобы exe был один; допустим и вариант с папкой `wwwroot`, если
  он стабильнее — выбор фиксируется в `docs/BUILD.md`).
- Окно: заголовок «Калькулятор тортов», 1240×860 по центру, `MinimumSize` 900×620,
  положение/размер запоминаются в `%APPDATA%\CakeCalculator\window.json`, UserDataFolder —
  `%LOCALAPPDATA%\CakeCalculator\WebView2`.
- Иконка приложения — `src/assets/icon.ico` (генерируется packager’ом из `icon.svg`-палитры).
- `postMessage('print')` от страницы → `CoreWebView2.ShowPrintUI(Browser)`.
- Публикация: `win-x64`, self-contained, single-file, compression on, `PublishReadyToRun=false`,
  `InvariantGlobalization=false` (нужен ru-RU формат чисел).
- Установщик: per-user (`%LOCALAPPDATA%\Programs\CakeCalculator`), ярлыки в меню «Пуск» и на рабочем
  столе (опционально), деинсталлятор, запись в «Программы и компоненты», иконка, русский язык.
  Инструмент выбирается по факту доступности: Inno Setup → NSIS (portable zip) → WiX/MSI → свой
  bootstrapper. Использованный инструмент фиксируется в `docs/BUILD.md`.
- Артефакты: `artifacts/CakeCalculator-1.0.0-win-x64/CakeCalculator.exe`,
  `artifacts/CakeCalculator-Setup-1.0.0.exe` (или `.msi`), `artifacts/SHA256SUMS.txt`.
- `scripts/build.ps1` — одна команда: чистка → publish → установщик → SHA256 → печать путей.
  Должен быть идемпотентным и не требовать прав администратора.

## 9. Тестирование (qa-tester)

- `scripts/serve.ps1 -Port 8765` — статический сервер (HttpListener), MIME для html/css/js/svg/ico.
- Сценарии в браузере через `dsh_browser_*` на `http://localhost:8765/index.html`:
  1) нет ошибок в консоли; 2) все 8 карточек; 3) `validateData().ok === true`;
  4) для каждого торта `scale(id, bD, bL)` = базовые граммы; 5) смена диаметра 12/18/24/32 и
  коржей 1/3/8/16 — формулы §5 сходятся до грамма (эталон считается в тесте независимо);
  6) отметка чекбоксов и прогресс; 7) копирование (проверить текст в буфере через `readText`);
  8) печать: Edge headless `--print-to-pdf` → PDF > 20 КБ, отрендерить PDF в браузере и снять скриншот;
  9) `file://`-запуск (relative paths); 10) отсутствие сетевых запросов на внешние домены
  (проверка по исходникам + перехват в браузере); 11) адаптив 360/768/1280 px — нет h-scroll.
- Упаковка: запуск `artifacts\...\CakeCalculator.exe`, ожидание окна, скриншот окна
  (`PrintWindow` через P/Invoke), процесс жив, заголовок окна; установщик — тихая установка,
  проверка файлов/ярлыка/деинсталлятора, затем удаление.
- Отчёт: `docs/TEST-REPORT.md` — таблица проверок со статусами PASS/FAIL, найденные дефекты,
  что исправлено; скриншоты в `docs/screenshots/`.

## 10. Definition of Done

- [ ] 8 рецептов, `validateData().ok`
- [ ] пересчёт совпадает с §5 во всех проверенных точках
- [ ] UI соответствует §7, печать читаемая, адаптив без h-scroll
- [ ] `artifacts` содержит рабочие `.exe` и установщик, установка/удаление проходят
- [ ] `README.md` с описанием, скриншотами, формулой и инструкцией сборки
- [ ] репозиторий инициализирован git, нет мусора в индексе, `.gitignore` корректен
- [ ] `docs/TEST-REPORT.md` без незакрытых FAIL
