/**
 * Калькулятор тортов — склейка UI (docs/CONTRACT.md §7).
 *
 * Задачи файла:
 *   • рендер карточек тортов строго из window.CAKE_RECIPES (данные может
 *     дописывать researcher — любое количество записей, без хардкодов);
 *   • мгновенный пересчёт по scale.js при изменении диаметра/коржей;
 *   • чек-лист «взвешено» с прогрессом, сброс отметок при смене параметров;
 *   • копирование списка в буфер, печать (WebView2 → postMessage('print'));
 *   • сохранение параметров в localStorage (ключ cake-calculator:v1);
 *   • дорисовка window.CakeCalc.getState/setState после инициализации UI.
 *
 * Безопасность: пользовательские данные попадают в DOM только через
 * textContent/createElement — innerHTML не используется.
 */
(function (window, document) {
  'use strict';

  var Calc = window.CakeCalc;
  var Fmt = window.CakeFormat;
  var Storage = window.CakeStorage;
  var Clipboard = window.CakeClipboard;

  if (!Calc || !Fmt) {
    /* Крайний случай: базовые скрипты не загрузились. Сообщаем и выходим. */
    var failure = document.createElement('p');
    failure.className = 'wrap';
    failure.textContent = 'Ошибка загрузки: скрипты калькулятора недоступны.';
    document.body.insertBefore(failure, document.body.firstChild);
    return;
  }

  var LIMITS = {
    diameter: { min: 12, max: 32 },
    layers: { min: 1, max: 16 }
  };

  var TOAST_MS = 2000;
  var KEY_SEPARATOR = ':'; /* §4: ключ отметки «взвешено» = blockKey + ':' + name */
  var BLOCK_LABELS = ['корж', 'коржа', 'коржей'];
  var SERVING_LABELS = ['порция', 'порции', 'порций'];

  var state = {
    recipeId: null,
    diameter: 18,
    layers: 8
  };

  /** Отметки «взвешено»: ключ «блок + имя». Сбрасываются при смене параметров. */
  var checks = Object.create(null);
  var current = null;
  var toastTimer = 0;
  var toastHideTimer = 0;
  var techWasOpen = null;
  var dom = {};

  /* ------------------------------------------------------------- утилиты */

  function clampInt(value, limits, fallback) {
    var number = Number(value);
    if (!isFinite(number)) {
      number = Number(fallback);
    }
    if (!isFinite(number)) {
      return limits.min;
    }
    number = Math.round(number);
    if (number < limits.min) {
      return limits.min;
    }
    if (number > limits.max) {
      return limits.max;
    }
    return number;
  }

  function getRecipes() {
    return Array.isArray(window.CAKE_RECIPES) ? window.CAKE_RECIPES : [];
  }

  function findRecipe(recipeId) {
    var list = getRecipes();
    for (var i = 0; i < list.length; i += 1) {
      if (list[i] && list[i].id === recipeId) {
        return list[i];
      }
    }
    return null;
  }

  function checkKey(blockKey, name) {
    return blockKey + KEY_SEPARATOR + name;
  }

  function clearChecks() {
    checks = Object.create(null);
  }

  function joinSummary(result) {
    return [
      result.params.diameter + '\u00A0см',
      Fmt.countOf(result.params.layers, BLOCK_LABELS),
      '≈\u00A0' + Fmt.grams(result.total),
      Fmt.countOf(result.servings, SERVING_LABELS)
    ].join(' · ');
  }

  function lineFor(result) {
    return 'Торт: ' + result.recipe.name + ' · ' +
      result.params.diameter + '\u00A0см · ' +
      Fmt.countOf(result.params.layers, BLOCK_LABELS) + ' · ' +
      '≈\u00A0' + Fmt.grams(result.total);
  }

  function eggText(item) {
    return ' (≈\u00A0' + Fmt.number(item.count) + '\u00A0шт.)';
  }

  /* ------------------------------------------------------------ DOM-кэш */

  function cacheDom() {
    dom.versionBadge = document.getElementById('version-badge');
    dom.banner = document.getElementById('data-banner');
    dom.bannerList = document.getElementById('data-banner-list');
    dom.recipeList = document.getElementById('recipe-list');
    dom.diameterRange = document.getElementById('diameter-range');
    dom.diameterNumber = document.getElementById('diameter-number');
    dom.layersRange = document.getElementById('layers-range');
    dom.layersNumber = document.getElementById('layers-number');
    dom.resetButton = document.getElementById('reset-params');
    dom.summary = document.getElementById('summary');
    dom.summaryMeta = document.getElementById('summary-meta');
    dom.progressWrap = document.getElementById('progress-wrap');
    dom.progressText = document.getElementById('progress-text');
    dom.progressBar = document.getElementById('progress-bar');
    dom.blocks = document.getElementById('blocks');
    dom.copyButton = document.getElementById('copy-list');
    dom.printButton = document.getElementById('print-page');
    dom.techDetails = document.getElementById('tech-details');
    dom.techSummary = document.getElementById('tech-summary');
    dom.techBody = document.getElementById('tech-body');
    dom.printHeader = document.getElementById('print-header');
    dom.toast = document.getElementById('toast');
    dom.paramsPanel = document.querySelector('.panel--params');
  }

  function clearNode(node) {
    while (node.firstChild) {
      node.removeChild(node.firstChild);
    }
  }

  function makeElement(tag, className, text) {
    var element = document.createElement(tag);
    if (className) {
      element.className = className;
    }
    if (typeof text === 'string') {
      element.textContent = text;
    }
    return element;
  }

  /* -------------------------------------------------------------- баннер */

  function renderBanner(errors) {
    if (!dom.banner || !dom.bannerList) {
      return;
    }
    var list = Array.isArray(errors) ? errors : [];
    if (list.length === 0) {
      dom.banner.hidden = true;
      clearNode(dom.bannerList);
      return;
    }

    clearNode(dom.bannerList);
    var shown = list.slice(0, 8);
    shown.forEach(function (message) {
      dom.bannerList.appendChild(makeElement('li', '', String(message)));
    });
    if (list.length > shown.length) {
      var rest = list.length - shown.length;
      dom.bannerList.appendChild(makeElement(
        'li',
        '',
        'и ещё ' + Fmt.number(rest) + ' ' +
          Fmt.plural(rest, ['замечание', 'замечания', 'замечаний'])
      ));
    }
    dom.banner.hidden = false;
  }

  /* --------------------------------------------------------- карточки UI */

  function renderRecipes(recipes) {
    clearNode(dom.recipeList);

    if (recipes.length === 0) {
      dom.recipeList.appendChild(makeElement(
        'p',
        'recipes__empty',
        'Рецепты не загружены. Проверьте данные и обновите страницу.'
      ));
      return;
    }

    recipes.forEach(function (recipe) {
      var card = makeElement('button', 'recipe');
      card.type = 'button';
      card.setAttribute('data-recipe-id', recipe.id);
      card.setAttribute('aria-pressed', 'false');
      if (recipe.description) {
        card.setAttribute('title', recipe.description);
      }

      var emoji = makeElement('span', 'recipe__emoji', recipe.emoji || '🍰');
      emoji.setAttribute('aria-hidden', 'true');

      var name = makeElement('span', 'recipe__name', recipe.name || recipe.id);
      var meta = makeElement(
        'span',
        'recipe__meta',
        (recipe.baseDiameter || 0) + '\u00A0см · ' +
          Fmt.countOf(recipe.baseLayers || 0, BLOCK_LABELS)
      );

      card.appendChild(emoji);
      card.appendChild(name);
      card.appendChild(meta);
      dom.recipeList.appendChild(card);
    });
  }

  function updateRecipeButtons() {
    var buttons = dom.recipeList.querySelectorAll('.recipe');
    Array.prototype.forEach.call(buttons, function (button) {
      var isActive = button.getAttribute('data-recipe-id') === state.recipeId;
      button.setAttribute('aria-pressed', isActive ? 'true' : 'false');
    });
  }

  function syncControls() {
    dom.diameterRange.value = String(state.diameter);
    dom.diameterNumber.value = String(state.diameter);
    dom.layersRange.value = String(state.layers);
    dom.layersNumber.value = String(state.layers);

    var steppers = dom.paramsPanel.querySelectorAll('.stepper');
    Array.prototype.forEach.call(steppers, function (stepper) {
      var param = stepper.getAttribute('data-param');
      var step = Number(stepper.getAttribute('data-step'));
      var limits = param === 'layers' ? LIMITS.layers : LIMITS.diameter;
      var value = param === 'layers' ? state.layers : state.diameter;
      stepper.disabled = step < 0 ? value <= limits.min : value >= limits.max;
    });

    updateRecipeButtons();

    if (dom.resetButton) {
      var recipe = findRecipe(state.recipeId);
      dom.resetButton.disabled = !recipe || (recipe.baseDiameter === state.diameter &&
        recipe.baseLayers === state.layers);
    }
  }

  /* ------------------------------------------------------------ результат */

  function renderBlocks(result) {
    clearNode(dom.blocks);

    result.blocks.forEach(function (block) {
      var section = makeElement('section', 'block');
      var title = makeElement('h3', 'block__title');
      title.appendChild(makeElement('span', 'block__title-text', block.title));
      title.appendChild(makeElement('span', 'block__total', Fmt.grams(block.total)));
      section.appendChild(title);

      var list = makeElement('ul', 'ing-list');

      if (block.items.length === 0) {
        var empty = makeElement('li', 'ing ing--empty');
        empty.appendChild(makeElement('span', 'ing__label', 'Нет данных для этого блока'));
        list.appendChild(empty);
      }

      block.items.forEach(function (item) {
        var key = checkKey(block.key, item.name);
        var checked = checks[key] === true;

        var row = makeElement('li', 'ing' + (checked ? ' is-checked' : ''));
        var label = makeElement('label', 'ing__label');

        var input = document.createElement('input');
        input.type = 'checkbox';
        input.className = 'ing__check';
        input.setAttribute('data-key', key);
        input.checked = checked;

        var text = makeElement('span', 'ing__text');
        text.appendChild(makeElement('span', 'ing__name', item.name));
        if (item.note) {
          text.appendChild(makeElement('span', 'ing__note', item.note));
        }

        var grams = makeElement('span', 'ing__grams', Fmt.grams(item.grams));
        grams.setAttribute('title', 'Точный расчёт: ' + Fmt.exactGrams(item.gramsExact));
        if (item.egg) {
          grams.appendChild(makeElement('span', 'ing__count', eggText(item)));
        }

        label.appendChild(input);
        label.appendChild(text);
        label.appendChild(grams);
        row.appendChild(label);
        list.appendChild(row);
      });

      section.appendChild(list);
      dom.blocks.appendChild(section);
    });
  }

  function updateProgress() {
    var total = 0;
    var done = 0;

    if (current) {
      current.blocks.forEach(function (block) {
        block.items.forEach(function (item) {
          total += 1;
          if (checks[checkKey(block.key, item.name)]) {
            done += 1;
          }
        });
      });
    }

    dom.progressText.textContent = 'Взвешено ' + Fmt.number(done) + ' из ' + Fmt.number(total);
    dom.progressBar.max = total > 0 ? total : 1;
    dom.progressBar.value = done;
    dom.progressBar.setAttribute('aria-valuetext',
      'Взвешено ' + Fmt.number(done) + ' из ' + Fmt.number(total));
    dom.progressWrap.classList.toggle('is-complete', total > 0 && done === total);
  }

  function buildTechGroup(title, text) {
    if (!text) {
      return null;
    }
    var group = makeElement('div', 'tech__group');
    group.appendChild(makeElement('h4', '', title));
    group.appendChild(makeElement('p', '', text));
    return group;
  }

  function renderTech(recipe) {
    clearNode(dom.techBody);

    if (!recipe) {
      dom.techSummary.textContent = 'Показать техкарту';
      dom.techBody.appendChild(makeElement('p', 'tech__empty', 'Нет данных о технологической карте.'));
      return;
    }

    var tech = recipe.tech || {};
    dom.techSummary.textContent = 'Технологическая карта — ' + recipe.name;

    var bakeText;
    if (tech.bakeTempC) {
      bakeText = tech.bakeTempC + '\u00A0°C' + (tech.bakeTimeText ? ' · ' + tech.bakeTimeText : '');
    } else {
      bakeText = 'Без выпечки' + (tech.bakeTimeText ? ' · ' + tech.bakeTimeText : '');
    }

    var groups = [
      buildTechGroup('Выпечка', bakeText),
      buildTechGroup('Сборка', tech.assembly),
      buildTechGroup('Стабилизация', tech.stabilization)
    ];

    groups.forEach(function (group) {
      if (group) {
        dom.techBody.appendChild(group);
      }
    });

    if (Array.isArray(tech.tips) && tech.tips.length > 0) {
      var tipsGroup = makeElement('div', 'tech__group');
      tipsGroup.appendChild(makeElement('h4', '', 'Нюансы'));
      var tips = makeElement('ul', 'tech__tips');
      tech.tips.forEach(function (tip) {
        tips.appendChild(makeElement('li', '', String(tip)));
      });
      tipsGroup.appendChild(tips);
      dom.techBody.appendChild(tipsGroup);
    }
  }

  function renderEmpty(message) {
    current = null;
    dom.summary.textContent = '—';
    dom.summaryMeta.textContent = message || 'Нет данных о рецептах.';
    clearNode(dom.blocks);
    dom.blocks.appendChild(makeElement('p', 'tech__empty', message || 'Нет данных о рецептах.'));
    dom.progressText.textContent = 'Взвешено 0 из 0';
    dom.progressBar.max = 1;
    dom.progressBar.value = 0;
    dom.progressWrap.classList.remove('is-complete');
    dom.printHeader.textContent = 'Торт: —';
    dom.copyButton.disabled = true;
    dom.printButton.disabled = true;
    renderTech(null);
  }

  function renderResult() {
    var result = state.recipeId ? Calc.scale(state.recipeId, state.diameter, state.layers) : null;
    current = result;

    if (!result) {
      renderEmpty();
      return;
    }

    dom.summary.textContent = joinSummary(result);
    dom.summaryMeta.textContent =
      'Тесто на 1 корж ≈ ' + Fmt.grams(result.perLayer) +
      ' · коэффициент площади ×' + Fmt.fixed(result.kArea, 2) +
      ' · коэффициент крема ×' + Fmt.fixed(result.factors.cream, 2);

    renderBlocks(result);
    updateProgress();
    renderTech(result.recipe);
    dom.printHeader.textContent = lineFor(result);
    dom.copyButton.disabled = false;
    dom.printButton.disabled = false;
  }

  /* ------------------------------------------------------------- состояние */

  function persist() {
    if (Storage && typeof Storage.save === 'function') {
      Storage.save(state);
    }
  }

  function applyState(next, options) {
    var opts = options || {};
    var recipe = findRecipe(next.recipeId);
    var previous = {
      recipeId: state.recipeId,
      diameter: state.diameter,
      layers: state.layers
    };

    state.recipeId = recipe ? recipe.id : null;
    state.diameter = clampInt(next.diameter, LIMITS.diameter,
      recipe ? recipe.baseDiameter : previous.diameter);
    state.layers = clampInt(next.layers, LIMITS.layers,
      recipe ? recipe.baseLayers : previous.layers);

    var changed = state.recipeId !== previous.recipeId ||
      state.diameter !== previous.diameter ||
      state.layers !== previous.layers;

    if (changed) {
      clearChecks();
    }

    syncControls();
    renderResult();

    if (opts.persist !== false && state.recipeId) {
      persist();
    }
  }

  function selectRecipe(recipeId) {
    var recipe = findRecipe(recipeId);
    if (!recipe) {
      return;
    }
    applyState({
      recipeId: recipe.id,
      diameter: recipe.baseDiameter,
      layers: recipe.baseLayers
    });
  }

  /* -------------------------------------- публичные getState / setState */

  function getState() {
    return {
      recipeId: state.recipeId,
      diameter: state.diameter,
      layers: state.layers
    };
  }

  function setState(patch) {
    if (!patch || typeof patch !== 'object') {
      return;
    }
    var next = {
      recipeId: state.recipeId,
      diameter: state.diameter,
      layers: state.layers
    };

    if (typeof patch.recipeId === 'string' && patch.recipeId !== state.recipeId) {
      var recipe = findRecipe(patch.recipeId);
      if (recipe) {
        next.recipeId = recipe.id;
        next.diameter = recipe.baseDiameter;
        next.layers = recipe.baseLayers;
      }
    }
    if (patch.diameter !== undefined && patch.diameter !== null) {
      next.diameter = Number(patch.diameter);
    }
    if (patch.layers !== undefined && patch.layers !== null) {
      next.layers = Number(patch.layers);
    }

    applyState(next);
  }

  /* --------------------------------------------------------------- тост */

  function showToast(message) {
    if (!dom.toast) {
      return;
    }
    window.clearTimeout(toastTimer);
    window.clearTimeout(toastHideTimer);
    dom.toast.textContent = message;
    dom.toast.hidden = false;
    /* даём браузеру применить hidden=false перед анимацией */
    void dom.toast.offsetWidth;
    dom.toast.classList.add('is-visible');
    toastTimer = window.setTimeout(function () {
      dom.toast.classList.remove('is-visible');
      toastHideTimer = window.setTimeout(function () {
        dom.toast.hidden = true;
        dom.toast.textContent = '';
      }, 250);
    }, TOAST_MS);
  }

  /* ---------------------------------------------------------- копирование */

  function buildCopyText(result) {
    var lines = [lineFor(result), ''];

    result.blocks.forEach(function (block) {
      lines.push(block.title + ' — ' + Fmt.grams(block.total) + ':');
      if (block.items.length === 0) {
        lines.push('  (нет ингредиентов)');
      }
      block.items.forEach(function (item) {
        lines.push('  • ' + item.name + ' — ' + Fmt.grams(item.grams) +
          (item.egg ? eggText(item) : ''));
      });
      lines.push('');
    });

    lines.push('Итого: ' + Fmt.grams(result.total));
    return lines.join('\n');
  }

  function handleCopy() {
    if (!current) {
      showToast('Нет данных для копирования');
      return;
    }
    if (!Clipboard || typeof Clipboard.copyText !== 'function') {
      showToast('Копирование недоступно');
      return;
    }
    Clipboard.copyText(buildCopyText(current)).then(function (ok) {
      showToast(ok ? 'Список скопирован' : 'Не удалось скопировать список');
    });
  }

  /* -------------------------------------------------------------- печать */

  function openTechDetails() {
    if (dom.techDetails && !dom.techDetails.open) {
      techWasOpen = false;
      dom.techDetails.open = true;
    } else if (dom.techDetails) {
      techWasOpen = true;
    }
  }

  function restoreTechDetails() {
    if (dom.techDetails && techWasOpen === false) {
      dom.techDetails.open = false;
    }
    techWasOpen = null;
  }

  function handlePrint() {
    /* печать обязана видеть раскрытую техкарту */
    if (dom.techDetails) {
      techWasOpen = dom.techDetails.open === true ? true : false;
      dom.techDetails.open = true;
    }
    var webview = window.chrome && window.chrome.webview;
    if (webview && typeof webview.postMessage === 'function') {
      webview.postMessage('print');
      return;
    }
    window.print();
  }

  /* ------------------------------------------------------------ события */

  function onRecipeListClick(event) {
    var button = event.target && event.target.closest ? event.target.closest('.recipe') : null;
    if (!button) {
      return;
    }
    selectRecipe(button.getAttribute('data-recipe-id'));
  }

  function onStepperClick(event) {
    var stepper = event.target && event.target.closest ? event.target.closest('.stepper') : null;
    if (!stepper || stepper.disabled) {
      return;
    }
    var param = stepper.getAttribute('data-param');
    var step = Number(stepper.getAttribute('data-step'));
    if (param !== 'diameter' && param !== 'layers') {
      return;
    }
    var limits = LIMITS[param];
    var value = clampInt((param === 'diameter' ? state.diameter : state.layers) + step, limits, state[param]);
    var next = { recipeId: state.recipeId, diameter: state.diameter, layers: state.layers };
    next[param] = value;
    applyState(next);
  }

  function applyParam(param, value) {
    var next = { recipeId: state.recipeId, diameter: state.diameter, layers: state.layers };
    next[param] = value;
    applyState(next);
  }

  function onRangeInput(param, input) {
    applyParam(param, Number(input.value));
  }

  function onNumberInput(param, input) {
    var raw = String(input.value).trim();
    if (!/^\d{1,2}$/.test(raw)) {
      return; /* пусто или мусор — ждём change */
    }
    var number = parseInt(raw, 10);
    var limits = LIMITS[param];
    if (number < limits.min || number > limits.max) {
      return; /* не дёргаем состояние на полпути ввода */
    }
    applyParam(param, number);
  }

  function onNumberCommit(param, input) {
    var limits = LIMITS[param];
    var currentValue = param === 'diameter' ? state.diameter : state.layers;
    applyParam(param, clampInt(input.value, limits, currentValue));
    /* перерисовываем поле даже если состояние не изменилось */
    syncControls();
  }

  function onCheckChange(event) {
    var target = event.target;
    if (!target || target.type !== 'checkbox' || !target.classList.contains('ing__check')) {
      return;
    }
    var key = target.getAttribute('data-key');
    if (!key) {
      return;
    }
    if (target.checked) {
      checks[key] = true;
    } else {
      delete checks[key];
    }
    var row = target.closest ? target.closest('.ing') : null;
    if (row) {
      row.classList.toggle('is-checked', target.checked);
    }
    updateProgress();
  }

  function onResetClick() {
    var recipe = findRecipe(state.recipeId);
    if (!recipe) {
      return;
    }
    applyState({
      recipeId: recipe.id,
      diameter: recipe.baseDiameter,
      layers: recipe.baseLayers
    });
    showToast('Параметры сброшены к базовым');
  }

  function bindEvents() {
    dom.recipeList.addEventListener('click', onRecipeListClick);
    if (dom.paramsPanel) {
      dom.paramsPanel.addEventListener('click', onStepperClick);
    }

    dom.diameterRange.addEventListener('input', function () {
      onRangeInput('diameter', dom.diameterRange);
    });
    dom.layersRange.addEventListener('input', function () {
      onRangeInput('layers', dom.layersRange);
    });

    dom.diameterNumber.addEventListener('input', function () {
      onNumberInput('diameter', dom.diameterNumber);
    });
    dom.layersNumber.addEventListener('input', function () {
      onNumberInput('layers', dom.layersNumber);
    });

    dom.diameterNumber.addEventListener('change', function () {
      onNumberCommit('diameter', dom.diameterNumber);
    });
    dom.layersNumber.addEventListener('change', function () {
      onNumberCommit('layers', dom.layersNumber);
    });

    dom.resetButton.addEventListener('click', onResetClick);
    dom.copyButton.addEventListener('click', handleCopy);
    dom.printButton.addEventListener('click', handlePrint);

    dom.blocks.addEventListener('change', onCheckChange);

    window.addEventListener('beforeprint', openTechDetails);
    window.addEventListener('afterprint', restoreTechDetails);
  }

  /* ---------------------------------------------------------------- init */

  function readInitialState() {
    var recipes = getRecipes();
    var saved = Storage && typeof Storage.load === 'function' ? Storage.load() : null;

    if (saved && findRecipe(saved.recipeId)) {
      return {
        recipeId: saved.recipeId,
        diameter: clampInt(saved.diameter, LIMITS.diameter, findRecipe(saved.recipeId).baseDiameter),
        layers: clampInt(saved.layers, LIMITS.layers, findRecipe(saved.recipeId).baseLayers)
      };
    }

    if (recipes.length > 0 && recipes[0] && recipes[0].id) {
      return {
        recipeId: recipes[0].id,
        diameter: Number(recipes[0].baseDiameter) || 18,
        layers: Number(recipes[0].baseLayers) || 8
      };
    }

    return null;
  }

  function init() {
    cacheDom();

    dom.versionBadge.textContent = 'v' + Calc.VERSION;
    document.title = 'Калькулятор тортов';

    if (dom.printButton) {
      dom.printButton.setAttribute('type', 'button');
    }

    renderBanner(Calc.validateData().errors);

    var recipes = getRecipes();
    renderRecipes(recipes);

    var initial = readInitialState();
    if (!initial) {
      syncControls();
      renderEmpty('Рецепты не загружены. Проверьте файл данных.');
      bindEvents();
      return;
    }

    state.recipeId = initial.recipeId;
    state.diameter = initial.diameter;
    state.layers = initial.layers;

    syncControls();
    renderResult();
    bindEvents();

    /* Публичные методы состояния появляются только после инициализации UI;
       до этого в scale.js работают безопасные заглушки. */
    Calc.getState = getState;
    Calc.setState = setState;
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
}(window, document));
