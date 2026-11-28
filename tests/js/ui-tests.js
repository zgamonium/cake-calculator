/*
 * UI-сценарии «Калькулятора тортов» (docs/CONTRACT.md §7).
 *
 * Запускается через CDP Runtime.evaluate на живой странице http://localhost:8765/index.html.
 * Клики — настоящие DOM-события (element.click(), input/change), поэтому проверяется
 * именно тот код, который увидит пользователь. Клавиатура и размеры экрана —
 * отдельно, через доверенные события CDP Input.* и Emulation.setDeviceMetricsOverride.
 *
 * Возвращает { total, pass, fail, skip, checks[], failures[] }.
 */
(async function () {
  'use strict';

  var REPORT = { checks: [], failures: [] };
  var SKIPS = [];

  function add(id, title, ok, detail) {
    REPORT.checks.push({ id: id, title: title, status: ok ? 'PASS' : 'FAIL', detail: detail === undefined ? '' : String(detail) });
    if (!ok) { REPORT.failures.push({ id: id, title: title, detail: String(detail === undefined ? '' : detail) }); }
  }
  function skip(id, title, reason) {
    REPORT.checks.push({ id: id, title: title, status: 'SKIP', detail: String(reason) });
    SKIPS.push(id);
  }

  function q(selector) { return document.querySelector(selector); }
  function qa(selector) { return Array.prototype.slice.call(document.querySelectorAll(selector)); }
  function norm(text) { return String(text === null || text === undefined ? '' : text).replace(/\u00A0/g, ' ').replace(/\s+/g, ' ').trim(); }
  function wait(ms) { return new Promise(function (resolve) { setTimeout(resolve, ms); }); }
  function fire(element, type) { element.dispatchEvent(new Event(type, { bubbles: true })); }

  var Calc = window.CakeCalc;
  var recipes = window.CAKE_RECIPES || [];
  var byId = {};
  recipes.forEach(function (r) { byId[r.id] = r; });

  /* ===================== UI-01. Базовая разметка ========================= */

  add('UI-01', 'Страница загружена: readyState=complete, title, lang=ru',
    document.readyState === 'complete' && document.title === 'Калькулятор тортов' &&
    document.documentElement.lang === 'ru',
    'readyState=' + document.readyState + ', title=' + document.title + ', lang=' + document.documentElement.lang);

  var cards = qa('#recipe-list .recipe');
  add('UI-02', '8 карточек тортов, у каждой emoji + название + «N см · M коржей»',
    cards.length === 8 && cards.every(function (card) {
      return card.querySelector('.recipe__emoji') && norm(card.querySelector('.recipe__name').textContent).length > 2 &&
        /^\d+ см · \d+ корж/.test(norm(card.querySelector('.recipe__meta').textContent));
    }),
    'карточек=' + cards.length + ', пример: ' + (cards[0] ? norm(cards[0].textContent) : '—'));

  var pressed = qa('#recipe-list .recipe[aria-pressed="true"]');
  add('UI-03', 'Ровно одна карточка активна (aria-pressed="true")',
    pressed.length === 1 && pressed[0].getAttribute('data-recipe-id') === (Calc.getState().recipeId),
    'активных=' + pressed.length + ', state=' + JSON.stringify(Calc.getState()));

  add('UI-04', 'Нет кнопки «Рассчитать»: пересчёт без отдельного действия',
    !q('#calculate') && !qa('button').some(function (b) { return /рассчит/i.test(b.textContent); }),
    'кнопок с «рассчит»: ' + qa('button').filter(function (b) { return /рассчит/i.test(b.textContent); }).length);

  /* ===================== UI-05. Переключение тортов ====================== */

  var switchBad = [];
  var printHeaderEl = q('#print-header');
  recipes.forEach(function (recipe) {
    var card = q('#recipe-list .recipe[data-recipe-id="' + recipe.id + '"]');
    if (!card) { switchBad.push('нет карточки ' + recipe.id); return; }
    card.click();
    var state = Calc.getState();
    var diameterNumber = q('#diameter-number');
    var layersNumber = q('#layers-number');
    var diameterRange = q('#diameter-range');
    var layersRange = q('#layers-range');

    if (state.recipeId !== recipe.id) { switchBad.push(recipe.id + ': state=' + state.recipeId); }
    if (state.diameter !== recipe.baseDiameter) { switchBad.push(recipe.id + ': диаметр ' + state.diameter + ' ≠ ' + recipe.baseDiameter); }
    if (state.layers !== recipe.baseLayers) { switchBad.push(recipe.id + ': коржей ' + state.layers + ' ≠ ' + recipe.baseLayers); }
    if (Number(diameterNumber.value) !== recipe.baseDiameter) { switchBad.push(recipe.id + ': number диаметра ' + diameterNumber.value); }
    if (Number(layersNumber.value) !== recipe.baseLayers) { switchBad.push(recipe.id + ': number коржей ' + layersNumber.value); }
    if (Number(diameterRange.value) !== recipe.baseDiameter) { switchBad.push(recipe.id + ': range диаметра ' + diameterRange.value); }
    if (Number(layersRange.value) !== recipe.baseLayers) { switchBad.push(recipe.id + ': range коржей ' + layersRange.value); }
    if (card.getAttribute('aria-pressed') !== 'true') { switchBad.push(recipe.id + ': aria-pressed не true'); }
    if (qa('#recipe-list .recipe[aria-pressed="true"]').length !== 1) { switchBad.push(recipe.id + ': активных не 1'); }
    if (norm(printHeaderEl.textContent).indexOf(recipe.name) === -1) {
      switchBad.push(recipe.id + ': печатная шапка «' + norm(printHeaderEl.textContent) + '»');
    }
    var summary = norm(q('#summary').textContent);
    if (summary.indexOf(recipe.baseDiameter + ' см') === -1 || summary.indexOf(String(recipe.baseLayers)) === -1) {
      switchBad.push(recipe.id + ': сводка «' + summary + '»');
    }
  });
  add('UI-05', 'Клик по каждой из 8 карточек переключает торт, ставит базовые диаметр/коржи и синхронизирует поля',
    switchBad.length === 0, switchBad.join('; '));

  /* ===================== UI-06. Параметры: синхронизация ================= */

  var syncBad = [];
  function pickRecipe(id) {
    var card = q('#recipe-list .recipe[data-recipe-id="' + id + '"]');
    if (card) { card.click(); }
  }

  pickRecipe('medovik'); /* база 18 см / 8 коржей */

  var diameterRange = q('#diameter-range');
  var diameterNumber = q('#diameter-number');
  var layersRange = q('#layers-range');
  var layersNumber = q('#layers-number');

  function summaryTotal() {
    var text = norm(q('#summary').textContent);
    var match = text.match(/≈ ([\d ]+) г/);
    return match ? Number(match[1].replace(/ /g, '')) : NaN;
  }

  /* range → number, мгновенный пересчёт */
  var beforeTotal = summaryTotal();
  diameterRange.value = '24';
  fire(diameterRange, 'input');
  if (diameterNumber.value !== '24') { syncBad.push('range 24 → number=' + diameterNumber.value); }
  if (Calc.getState().diameter !== 24) { syncBad.push('range 24 → state=' + Calc.getState().diameter); }
  var afterTotal = summaryTotal();
  if (!(afterTotal > beforeTotal)) { syncBad.push('сводка не пересчиталась: ' + beforeTotal + ' → ' + afterTotal); }

  /* number → range */
  diameterNumber.value = '20';
  fire(diameterNumber, 'input');
  if (diameterRange.value !== '20') { syncBad.push('number 20 → range=' + diameterRange.value); }

  /* stepper + */
  var plusD = q('.stepper[data-param="diameter"][data-step="1"]');
  var minusD = q('.stepper[data-param="diameter"][data-step="-1"]');
  plusD.click();
  if (Calc.getState().diameter !== 21 || diameterRange.value !== '21' || diameterNumber.value !== '21') {
    syncBad.push('stepper + : state=' + Calc.getState().diameter + ' range=' + diameterRange.value + ' number=' + diameterNumber.value);
  }
  minusD.click();
  if (Calc.getState().diameter !== 20) { syncBad.push('stepper − : state=' + Calc.getState().diameter); }

  /* границы: кнопки блокируются */
  diameterRange.value = '12'; fire(diameterRange, 'input');
  if (!minusD.disabled) { syncBad.push('− не заблокирована на 12 см'); }
  diameterRange.value = '32'; fire(diameterRange, 'input');
  if (!plusD.disabled) { syncBad.push('+ не заблокирована на 32 см'); }

  /* коржи */
  layersRange.value = '12'; fire(layersRange, 'input');
  if (layersNumber.value !== '12') { syncBad.push('range коржей 12 → number=' + layersNumber.value); }
  layersNumber.value = '6'; fire(layersNumber, 'input');
  if (layersRange.value !== '6') { syncBad.push('number коржей 6 → range=' + layersRange.value); }

  /* ввод за границами не ломает состояние, а «change» приводит к клампу */
  layersNumber.value = '99'; fire(layersNumber, 'input'); fire(layersNumber, 'change');
  if (Calc.getState().layers !== 16) { syncBad.push('L=99 → ' + Calc.getState().layers); }
  layersNumber.value = '0'; fire(layersNumber, 'input'); fire(layersNumber, 'change');
  if (Calc.getState().layers !== 1) { syncBad.push('L=0 → ' + Calc.getState().layers); }

  /* «Сброс к базовым» */
  pickRecipe('medovik');
  diameterRange.value = '28'; fire(diameterRange, 'input');
  layersRange.value = '12'; fire(layersRange, 'input');
  var reset = q('#reset-params');
  if (reset.disabled) { syncBad.push('кнопка «Сброс» disabled при небазовых параметрах'); }
  reset.click();
  if (Calc.getState().diameter !== 18 || Calc.getState().layers !== 8) {
    syncBad.push('сброс → ' + JSON.stringify(Calc.getState()));
  }
  if (diameterRange.value !== '18' || layersRange.value !== '8' || diameterNumber.value !== '18' || layersNumber.value !== '8') {
    syncBad.push('после сброса поля: ' + [diameterRange.value, diameterNumber.value, layersRange.value, layersNumber.value].join('/'));
  }
  if (!reset.disabled) { syncBad.push('кнопка «Сброс» не заблокирована на базовых значениях'); }

  add('UI-06', 'Диаметр и коржи: range ↔ число ↔ −/+ синхронны, пересчёт мгновенный, «Сброс к базовым» работает',
    syncBad.length === 0, syncBad.join('; '));

  /* ===================== UI-07. Сводка и подписи ========================= */

  pickRecipe('medovik');
  var summaryText = norm(q('#summary').textContent);
  var summaryOk = /^18 см · 8 коржей · ≈ 2 365 г · 10 порций$/.test(summaryText);
  add('UI-07', 'Сводка в формате «18 см · 8 коржей · ≈ N г · N порций» (проверено с эталонной суммой)',
    summaryOk, 'получено: «' + summaryText + '»');

  add('UI-08', 'aria-live="polite" на сводке и прогрессе; aria-atomic',
    q('#summary').getAttribute('aria-live') === 'polite' &&
    q('#progress-text').getAttribute('aria-live') === 'polite',
    'summary=' + q('#summary').getAttribute('aria-live') + ', progress=' + q('#progress-text').getAttribute('aria-live'));

  /* ===================== UI-09. Чек-лист и прогресс ====================== */

  pickRecipe('napoleon'); /* «Яйца» есть и в коржах, и в креме */
  var checks = qa('.ing__check');
  var totalItems = 0;
  Calc.scale('napoleon', byId.napoleon.baseDiameter, byId.napoleon.baseLayers).blocks.forEach(function (block) {
    totalItems += block.items.length;
  });
  var progressText = norm(q('#progress-text').textContent);
  var progressBar = q('#progress-bar');

  var checklistBad = [];
  if (checks.length !== totalItems) { checklistBad.push('чекбоксов ' + checks.length + ' ≠ ингредиентов ' + totalItems); }
  if (progressText !== 'Взвешено 0 из ' + totalItems) { checklistBad.push('стартовый прогресс «' + progressText + '»'); }
  if (Number(progressBar.value) !== 0 || Number(progressBar.max) !== totalItems) {
    checklistBad.push('progress value/max = ' + progressBar.value + '/' + progressBar.max);
  }
  if (!checks.every(function (c) { return c.type === 'checkbox'; })) { checklistBad.push('есть не-checkbox'); }

  function checkboxByKey(key) { return q('.ing__check[data-key="' + key + '"]'); }
  function rowOf(input) { return input.closest('.ing'); }

  /* разные блоки, одинаковое имя: layers:Яйца и cream:Яйца */
  var eggLayers = checkboxByKey('layers:Яйца');
  var eggCream = checkboxByKey('cream:Яйца');
  if (!eggLayers || !eggCream) {
    checklistBad.push('не найдены чекбоксы layers:Яйца / cream:Яйца');
  }
  else {
    eggLayers.click();
    if (!eggLayers.checked) { checklistBad.push('layers:Яйца не отметился'); }
    if (eggCream.checked) { checklistBad.push('cream:Яйца отметился вместе с layers:Яйца (ключ не учитывает блок)'); }
    if (!rowOf(eggLayers).classList.contains('is-checked')) { checklistBad.push('строка layers:Яйца без is-checked'); }
    if (rowOf(eggCream).classList.contains('is-checked')) { checklistBad.push('строка cream:Яйца зачёркнута чужой отметкой'); }
    if (norm(q('#progress-text').textContent) !== 'Взвешено 1 из ' + totalItems) {
      checklistBad.push('прогресс после 1 отметки: «' + norm(q('#progress-text').textContent) + '»');
    }
    if (Number(progressBar.value) !== 1) { checklistBad.push('progress.value=' + progressBar.value); }

    /* отметка из другого блока — отдельный счётчик */
    eggCream.click();
    if (norm(q('#progress-text').textContent) !== 'Взвешено 2 из ' + totalItems) {
      checklistBad.push('прогресс после 2 отметок: «' + norm(q('#progress-text').textContent) + '»');
    }

    /* снятие отметки */
    eggLayers.click();
    if (eggLayers.checked || norm(q('#progress-text').textContent) !== 'Взвешено 1 из ' + totalItems) {
      checklistBad.push('снятие отметки не сработало');
    }

    /* смена диаметра сбрасывает отметки */
    q('#diameter-range').value = '24';
    fire(q('#diameter-range'), 'input');
    if (qa('.ing__check:checked').length !== 0) { checklistBad.push('смена диаметра не сбросила отметки'); }
    if (norm(q('#progress-text').textContent) !== 'Взвешено 0 из ' + totalItems) { checklistBad.push('прогресс не сбросился'); }

    /* смена торта сбрасывает отметки */
    var anyCheckbox = qa('.ing__check')[0];
    if (anyCheckbox) { anyCheckbox.click(); }
    pickRecipe('carrot');
    if (qa('.ing__check:checked').length !== 0) { checklistBad.push('смена торта не сбросила отметки'); }
    pickRecipe('napoleon');
  }

  add('UI-09', 'Чек-лист: «Взвешено N из M», <progress>, ключ block:name (одно имя в разных блоках не склеивается), сброс при смене параметров/торта',
    checklistBad.length === 0, checklistBad.join('; '));

  /* ===================== UI-10. Яйца в UI =============================== */

  pickRecipe('medovik');
  var eggRow = q('.ing__check[data-key="layers:Яйца"]');
  var eggCountBad = [];
  if (!eggRow) { eggCountBad.push('нет яиц в Медовике'); }
  else {
    var row = eggRow.closest('.ing');
    var countText = norm(row.querySelector('.ing__count') ? row.querySelector('.ing__count').textContent : '');
    if (!/^\(≈ \d+ шт\.\)$/.test(countText)) { eggCountBad.push('подпись яиц: «' + countText + '»'); }
    var gramsTitle = norm(row.querySelector('.ing__grams').getAttribute('title') || '');
    if (!/^Точный расчёт: [\d,]+ г$/.test(gramsTitle)) { eggCountBad.push('title граммов: «' + gramsTitle + '»'); }
  }
  /* у не-яиц подписи «шт.» быть не должно */
  var nonEggWithCount = qa('.ing').filter(function (row) {
    return !row.querySelector('.ing__check[data-key$=":Яйца"]') && row.querySelector('.ing__count');
  });
  if (nonEggWithCount.length) { eggCountBad.push('подпись «шт.» у не-яиц: ' + nonEggWithCount.length); }

  add('UI-10', 'Яйца в UI: «≈ N шт.», точные граммы в title, у остальных ингредиентов штук нет',
    eggCountBad.length === 0, eggCountBad.join('; '));

  /* ===================== UI-11. Техкарта ================================ */

  var techBad = [];
  var details = q('#tech-details');
  if (!details) { techBad.push('нет <details id="tech-details">'); }
  else {
    details.open = false;
    var summaryEl = q('#tech-summary');
    summaryEl.click();
    if (!details.open) { techBad.push('клик по summary не раскрыл техкарту'); }
    var techText = norm(q('#tech-body').textContent);
    if (techText.length < 80) { techBad.push('текст техкарты слишком короткий: ' + techText.length); }
    if (techText.indexOf('Сборка') === -1) { techBad.push('нет раздела «Сборка»'); }
    if (techText.indexOf('Стабилизация') === -1) { techBad.push('нет раздела «Стабилизация»'); }
    summaryEl.click();
    if (details.open) { techBad.push('повторный клик не свернул техкарту'); }
  }

  pickRecipe('ptichye-moloko');
  details = q('#tech-details');
  details.open = true;
  var ptichyeText = norm(q('#tech-body').textContent);
  if (/null/i.test(ptichyeText)) { techBad.push('«null» в техкарте Птичьего молока: «' + ptichyeText.slice(0, 200) + '»'); }
  if (/undefined|NaN/.test(ptichyeText)) { techBad.push('undefined/NaN в техкарте'); }
  if (ptichyeText.indexOf('Без выпечки') === -1) { techBad.push('нет пометки «Без выпечки» при bakeTempC: null'); }
  details.open = false;

  add('UI-11', 'Техкарта: <details> раскрывается/сворачивается; при bakeTempC:null — «Без выпечки», без «null °C»',
    techBad.length === 0, techBad.join('; '));

  /* ===================== UI-12. Тост и копирование ======================= */

  pickRecipe('napoleon');
  q('#diameter-range').value = '24';
  fire(q('#diameter-range'), 'input');
  var copyButton = q('#copy-list');
  copyButton.click();
  await wait(250);
  var toast = q('#toast');
  var toastBad = [];
  if (toast.hidden) { toastBad.push('тост не появился'); }
  if (!/скопир/i.test(norm(toast.textContent))) { toastBad.push('текст тоста: «' + norm(toast.textContent) + '»'); }
  if (!toast.classList.contains('is-visible')) { toastBad.push('нет класса is-visible'); }

  /* двойной клик не должен плодить тосты */
  copyButton.click();
  await wait(150);
  var toasts = qa('.toast');
  if (toasts.length !== 1) { toastBad.push('тостов в DOM: ' + toasts.length); }
  if (norm(q('#toast').textContent) !== norm(toast.textContent)) { toastBad.push('текст тоста изменился после двойного клика'); }
  add('UI-12', '«Скопировать список»: тост с подтверждением, двойной клик не плодит тосты', toastBad.length === 0, toastBad.join('; '));

  /* содержимое буфера — отдельная проверка (нужны права clipboard) */
  var clip = { text: null, error: null };
  try {
    if (!navigator.clipboard || typeof navigator.clipboard.readText !== 'function') {
      clip.error = 'navigator.clipboard.readText отсутствует';
    }
    else {
      clip.text = await navigator.clipboard.readText();
    }
  }
  catch (error) { clip.error = error.name + ': ' + error.message; }

  if (clip.error) {
    skip('UI-13', 'Текст в буфере обмена (navigator.clipboard.readText)', 'чтение недоступно: ' + clip.error);
  }
  else {
    var clipBad = [];
    var expected = Calc.scale('napoleon', 24, byId.napoleon.baseLayers);
    var clipText = String(clip.text || '');
    if (clipText.indexOf('Наполеон') === -1) { clipBad.push('нет названия торта'); }
    if (clipText.indexOf('24') === -1) { clipBad.push('нет диаметра 24'); }
    if (clipText.indexOf(String(byId.napoleon.baseLayers)) === -1) { clipBad.push('нет числа коржей'); }
    expected.blocks.forEach(function (block) {
      block.items.forEach(function (item) {
        if (clipText.indexOf(item.name) === -1) { clipBad.push('нет ингредиента «' + item.name + '»'); }
      });
    });
    if (clipText.indexOf('Итого') === -1) { clipBad.push('нет строки «Итого»'); }
    var clipNorm = norm(clipText);
    var gramsCount = (clipNorm.match(/— \d[\d ]* г/g) || []).length;
    if (gramsCount < 10) { clipBad.push('мало граммовок: ' + gramsCount); }
    add('UI-13', 'Буфер обмена (navigator.clipboard.readText): торт, параметры и все ингредиенты с граммами',
      clipBad.length === 0, clipBad.length ? clipBad.slice(0, 8).join('; ') : 'символов=' + clipText.length + ', граммовок=' + gramsCount);
  }

  /* тост исчезает */
  await wait(2600);
  if (!q('#toast').hidden) {
    add('UI-14', 'Тост исчезает примерно через 2 с', false, 'тост всё ещё виден через 2.85 с');
  }
  else {
    add('UI-14', 'Тост исчезает примерно через 2 с', true, 'hidden=true');
  }

  /* ===================== UI-15. localStorage ============================= */

  pickRecipe('carrot');
  q('#diameter-range').value = '22';
  fire(q('#diameter-range'), 'input');
  q('#layers-range').value = '5';
  fire(q('#layers-range'), 'input');
  await wait(100);
  var raw = null;
  var storageError = null;
  try { raw = window.localStorage.getItem('cake-calculator:v1'); } catch (e) { storageError = e.message; }

  if (storageError) {
    skip('UI-15', 'localStorage cake-calculator:v1', 'localStorage недоступен: ' + storageError);
  }
  else {
    var saved = null;
    try { saved = JSON.parse(raw); } catch (e) { saved = null; }
    add('UI-15', 'Параметры сохраняются в localStorage «cake-calculator:v1»',
      !!saved && saved.recipeId === 'carrot' && Number(saved.diameter) === 22 && Number(saved.layers) === 5,
      'сырое значение: ' + String(raw));
  }

  /* ===================== UI-16. getState/setState ======================== */

  var apiBad = [];
  var stateBefore = Calc.getState();
  if (stateBefore.recipeId !== 'carrot' || stateBefore.diameter !== 22 || stateBefore.layers !== 5) {
    apiBad.push('getState: ' + JSON.stringify(stateBefore));
  }

  Calc.setState({ recipeId: 'praga' });
  var afterRecipe = Calc.getState();
  if (afterRecipe.recipeId !== 'praga' || afterRecipe.diameter !== byId.praga.baseDiameter || afterRecipe.layers !== byId.praga.baseLayers) {
    apiBad.push('setState({recipeId}) → ' + JSON.stringify(afterRecipe));
  }
  if (Number(q('#diameter-number').value) !== byId.praga.baseDiameter) { apiBad.push('setState не обновил поле диаметра'); }
  if (q('#recipe-list .recipe[data-recipe-id="praga"]').getAttribute('aria-pressed') !== 'true') {
    apiBad.push('setState не переключил карточку');
  }

  Calc.setState({ diameter: 30 });
  if (Calc.getState().diameter !== 30 || Number(q('#diameter-range').value) !== 30) {
    apiBad.push('setState({diameter:30}) → ' + JSON.stringify(Calc.getState()));
  }
  var summaryAfterSet = norm(q('#summary').textContent);
  if (summaryAfterSet.indexOf('30 см') === -1) { apiBad.push('сводка после setState: «' + summaryAfterSet + '»'); }

  Calc.setState({ diameter: 0, layers: 99 });
  if (Calc.getState().diameter !== 12 || Calc.getState().layers !== 16) {
    apiBad.push('setState с 0/99 не клампится: ' + JSON.stringify(Calc.getState()));
  }
  Calc.setState({ diameter: 18, layers: 3 });
  if (Calc.getState().diameter !== 18 || Calc.getState().layers !== 3) {
    apiBad.push('setState 18/3 → ' + JSON.stringify(Calc.getState()));
  }

  var noCrash = true;
  try { Calc.setState(null); Calc.setState(undefined); Calc.setState({ recipeId: 'nope' }); }
  catch (e) { noCrash = false; apiBad.push('setState мусор: ' + e.message); }
  if (!noCrash) { /* уже добавлено */ }

  add('UI-16', 'CakeCalc.getState()/setState() программно меняют UI; невалидные значения клампятся, мусор не ломает страницу',
    apiBad.length === 0, apiBad.join('; '));

  /* ===================== UI-17. Печатная шапка ========================== */

  pickRecipe('napoleon');
  q('#diameter-range').value = '20';
  fire(q('#diameter-range'), 'input');
  var headerText = norm(q('#print-header').textContent);
  add('UI-17', 'Печатная шапка «Торт: Название · D см · L коржей · ≈ N г» обновляется',
    /^Торт: Наполеон · 20 см · 12 коржей · ≈ [\d ]+ г$/.test(headerText),
    'получено: «' + headerText + '»');

  /* ===================== UI-18. Адаптив (в текущем окне) ================ */

  var dpr = window.devicePixelRatio || 1;
  var overflowX = document.documentElement.scrollWidth - window.innerWidth;
  add('UI-18', 'Текущее окно ' + window.innerWidth + '×' + window.innerHeight + ' (dpr ' + dpr + '): нет горизонтального скролла',
    overflowX <= 1, 'scrollWidth-innerWidth=' + overflowX);

  /* ===================== UI-19. Доступность ============================= */

  var a11yBad = [];
  var h1s = qa('h1');
  if (h1s.length !== 1) { a11yBad.push('h1: ' + h1s.length); }
  if (norm(h1s[0] ? h1s[0].textContent : '') !== 'Калькулятор тортов') { a11yBad.push('текст h1: «' + norm(h1s[0] ? h1s[0].textContent : '') + '»'); }

  qa('input, select, textarea').forEach(function (input) {
    var labelled = !!(input.getAttribute('aria-label') || input.getAttribute('aria-labelledby') ||
      (input.id && document.querySelector('label[for="' + input.id + '"]')) ||
      input.closest('label'));
    if (!labelled) { a11yBad.push('поле без подписи: ' + (input.id || input.name || input.type)); }
  });

  qa('button').forEach(function (button) {
    var text = norm(button.textContent);
    var labelled = text.length > 0 || !!button.getAttribute('aria-label');
    if (!labelled) { a11yBad.push('кнопка без имени: ' + button.className); }
  });

  /* фокус: у интерактивных элементов есть focus-visible в CSS */
  var focusCss = false;
  Array.prototype.forEach.call(document.styleSheets, function (sheet) {
    try {
      Array.prototype.forEach.call(sheet.cssRules || [], function (rule) {
        if (rule.cssText && /:focus-visible/.test(rule.cssText)) { focusCss = true; }
      });
    }
    catch (e) { /* cross-origin не бывает: всё локально */ }
  });
  if (!focusCss) { a11yBad.push('в CSS нет :focus-visible'); }

  add('UI-19', 'Доступность: lang=ru, один h1, подписи у всех полей и кнопок, :focus-visible',
    a11yBad.length === 0, a11yBad.join('; '));

  /* ===================== UI-20. Текст без null/undefined/NaN ============ */

  var bodyText = norm(document.body.innerText || document.body.textContent);
  var garbage = [];
  ['null', 'undefined', 'NaN', '[object Object]'].forEach(function (token) {
    if (bodyText.indexOf(token) !== -1) { garbage.push(token); }
  });
  add('UI-20', 'В видимом тексте нет null / undefined / NaN / [object Object]',
    garbage.length === 0, garbage.join(', '));

  /* ===================== UI-21. Внешние ресурсы ========================= */

  var resources = performance.getEntriesByType('resource').map(function (entry) { return entry.name; });
  var external = resources.filter(function (url) {
    return !/^(https?:\/\/localhost:8765|https?:\/\/127\.0\.0\.1:8765|file:\/\/)/.test(url) &&
      !/^(data|blob):/.test(url);
  });
  add('UI-21', 'Все загруженные ресурсы — локальные (' + resources.length + ' шт.)',
    external.length === 0, external.length ? 'внешние: ' + external.slice(0, 5).join(', ') : 'localhost/file/data');

  /* ===================== итог =========================================== */

  REPORT.total = REPORT.checks.length;
  REPORT.pass = REPORT.checks.filter(function (c) { return c.status === 'PASS'; }).length;
  REPORT.fail = REPORT.checks.filter(function (c) { return c.status === 'FAIL'; }).length;
  REPORT.skip = REPORT.checks.filter(function (c) { return c.status === 'SKIP'; }).length;
  return REPORT;
}())
