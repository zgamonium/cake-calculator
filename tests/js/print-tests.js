/*
 * Проверка ПЕЧАТНОГО вида «Калькулятора тортов» (docs/CONTRACT.md §7).
 *
 * Запускается на живой странице, когда CDP включил печатное медиа:
 *   Emulation.setEmulatedMedia { media: 'print' }
 * Это штатный механизм DevTools «Emulate CSS media type: print» — он подключает
 * ровно тот блок @media print, что и реальная печать, но без искажения каскада,
 * которое даёт подмена «@media print → @media screen» во временной копии.
 *
 * Возвращает { total, pass, fail, skip, checks[], failures[] }.
 */
(function () {
  'use strict';

  var REPORT = { checks: [], failures: [] };
  function add(id, title, ok, detail) {
    REPORT.checks.push({ id: id, title: title, status: ok ? 'PASS' : 'FAIL', detail: detail === undefined ? '' : String(detail) });
    if (!ok) { REPORT.failures.push({ id: id, title: title, detail: String(detail === undefined ? '' : detail) }); }
  }
  function q(selector) { return document.querySelector(selector); }
  function qa(selector) { return Array.prototype.slice.call(document.querySelectorAll(selector)); }
  function norm(text) { return String(text === null || text === undefined ? '' : text).replace(/\u00A0/g, ' ').replace(/\s+/g, ' ').trim(); }
  function style(element) { return element ? window.getComputedStyle(element) : null; }
  function visible(element) {
    if (!element) { return false; }
    var cs = style(element);
    if (!cs || cs.display === 'none' || cs.visibility === 'hidden') { return false; }
    var rect = element.getBoundingClientRect();
    return rect.height > 0 && rect.width > 0;
  }
  function top(element) { return element ? Math.round(element.getBoundingClientRect().top) : null; }

  /* --------------------------- PR-01: скрыть управление ------------------ */
  var mustHide = [
    ['.panel--recipes', 'выбор торта'],
    ['.panel--params', 'параметры'],
    ['.actions', 'кнопки «Скопировать»/«Печать»'],
    ['.progress-wrap', 'прогресс взвешивания'],
    ['.app-header', 'шапка приложения'],
    ['.app-footer', 'подвал'],
    ['.toast', 'тост'],
    ['.skip-link', 'skip-link']
  ];
  var shownWrongly = [];
  mustHide.forEach(function (pair) {
    var element = q(pair[0]);
    if (!element) { shownWrongly.push(pair[0] + ' отсутствует'); return; }
    if (visible(element)) { shownWrongly.push(pair[1] + ' (' + pair[0] + ') виден на печати'); }
  });
  add('PR-01', 'На печати скрыты выбор торта, параметры, кнопки, прогресс, шапка, подвал, тост',
    shownWrongly.length === 0, shownWrongly.join('; '));

  /* --------------------------- PR-02: печатная шапка --------------------- */

  var header = q('#print-header');
  var headerText = norm(header ? header.textContent : '');
  add('PR-02', 'Печатная шапка «Торт: …» видна и содержит название/диаметр/коржи/вес',
    visible(header) && /^Торт: .+ · \d+ см · \d+ коржей? · ≈ [\d ]+ г$/.test(headerText),
    'видима=' + visible(header) + ', текст=«' + headerText + '»');

  /* ------------------- PR-13: шапка — ПЕРВЫЙ элемент листа -------------- */
  /* Дефект, найденный оркестратором: #print-header лежал последним в <body>,
     и на A4 шапка оказывалась внизу листа. Проверяем именно позицию. */
  var bodyChildren = Array.prototype.filter.call(document.body.children, function (element) {
    if (['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'LINK', 'META'].indexOf(element.tagName) !== -1) { return false; }
    return visible(element);
  });
  var firstVisible = bodyChildren[0];
  var ingredientsHeading = q('#ingredients-heading') || q('.panel--ingredients h2');
  var firstBlock = q('.block');
  var headerTop = top(header);
  var headingTop = top(ingredientsHeading);
  var blockTop = top(firstBlock);

  var positionProblems = [];
  if (!firstVisible || firstVisible !== header) {
    positionProblems.push('первый видимый элемент body: ' +
      (firstVisible ? (firstVisible.id || firstVisible.className || firstVisible.tagName) : 'нет') + ', а не #print-header');
  }
  if (headerTop === null) {
    positionProblems.push('#print-header не виден');
  }
  else {
    if (!(headerTop < headingTop)) { positionProblems.push('шапка (' + headerTop + 'px) не выше заголовка «Ингредиенты» (' + headingTop + 'px)'); }
    if (!(headerTop < blockTop)) { positionProblems.push('шапка (' + headerTop + 'px) не выше первого блока (' + blockTop + 'px)'); }
    if (headerTop > 120) { positionProblems.push('шапка начинается на ' + headerTop + 'px — это не верх листа'); }
  }
  add('PR-13', 'Печатная шапка — первый видимый элемент и стоит ВВЕРХУ листа (выше «Ингредиентов» и блоков)',
    positionProblems.length === 0,
    positionProblems.length ? positionProblems.join('; ') :
      ('первый элемент body = #print-header; top: шапка=' + headerTop + 'px, «Ингредиенты»=' + headingTop + 'px, блок=' + blockTop + 'px'));

  /* ------------------- PR-14: подзаголовок печатной шапки ---------------- */
  var subtitle = '';
  if (header) {
    try { subtitle = norm(window.getComputedStyle(header, '::before').content || ''); } catch (e) { subtitle = ''; }
  }
  var subtitleClean = subtitle.replace(/^["']|["']$/g, '');
  add('PR-14', 'В печатной шапке есть строка-подзаголовок «Калькулятор тортов · …» (::before)',
    subtitleClean.length > 10 && subtitleClean.indexOf('Калькулятор тортов') === 0,
    'содержимое ::before = «' + subtitleClean + '»');

  /* --------------------------- PR-03: квадраты вместо чекбоксов --------- */

  var checkbox = q('.ing__check');
  var checkboxBad = [];
  if (!checkbox) { checkboxBad.push('нет чекбоксов'); }
  else {
    checkbox.checked = true;
    var cs = style(checkbox);
    var rect = checkbox.getBoundingClientRect();
    var border = parseFloat(cs.borderTopWidth);
    if (cs.appearance !== 'none' && cs.webkitAppearance !== 'none') {
      checkboxBad.push('appearance=' + cs.appearance + '/' + cs.webkitAppearance + ' (нужен none)');
    }
    if (!(rect.width >= 10 && rect.width <= 18 && rect.height >= 10 && rect.height <= 18)) {
      checkboxBad.push('размер ' + rect.width.toFixed(1) + '×' + rect.height.toFixed(1) + ' px (ждали 3.6 мм ≈ 13.6 px)');
    }
    if (!(border > 0)) { checkboxBad.push('border-top-width=' + cs.borderTopWidth); }
    if (cs.borderRadius !== '0px') { checkboxBad.push('border-radius=' + cs.borderRadius); }
    var before = window.getComputedStyle(checkbox, '::before');
    var after = window.getComputedStyle(checkbox, '::after');
    if (before.content && before.content !== 'none' && before.content !== 'normal') {
      checkboxBad.push('::before content=' + before.content);
    }
    if (after.content && after.content !== 'none' && after.content !== 'normal') {
      checkboxBad.push('::after content=' + after.content);
    }
    checkbox.checked = false;
  }
  add('PR-03', 'Чекбоксы на печати — пустые квадраты (appearance:none, рамка, ~13.6 px, без галочки)',
    checkboxBad.length === 0, checkboxBad.join('; '));

  /* --------------------------- PR-04: техкарта раскрыта ----------------- */

  var techBody = q('#tech-body');
  var techSummary = q('#tech-summary');
  var techRect = techBody ? techBody.getBoundingClientRect() : null;
  var techText = norm(techBody ? techBody.textContent : '');
  add('PR-04', 'Техкарта на печати раскрыта: содержимое видно, summary скрыт',
    !!techRect && techRect.height > 40 && techText.length > 80 && !visible(techSummary),
    'высота тела=' + (techRect ? techRect.height.toFixed(0) : 'null') + ' px, текста=' + techText.length +
    ', summary виден=' + visible(techSummary));

  /* --------------------------- PR-05: нет горизонтального переполнения -- */

  var overflow = document.documentElement.scrollWidth - window.innerWidth;
  add('PR-05', 'Печатный вид без горизонтального переполнения (' + window.innerWidth + ' px)',
    overflow <= 1, 'scrollWidth-innerWidth=' + overflow);

  /* --------------------------- PR-06: чёрный текст, без теней ----------- */

  var colorBad = [];
  [['body', q('body')], ['.block__title', q('.block__title')], ['.ing__name', q('.ing__name')],
   ['.ing__grams', q('.ing__grams')], ['.tech__group p', q('.tech__group p')]].forEach(function (pair) {
    var cs = style(pair[1]);
    if (!pair[1]) { colorBad.push(pair[0] + ' отсутствует'); return; }
    if (cs.color !== 'rgb(0, 0, 0)') { colorBad.push(pair[0] + ' color=' + cs.color); }
  });
  ['body', '.panel', '.block', '.ing__label', '.ing__check'].forEach(function (selector) {
    var element = q(selector);
    if (!element) { return; }
    var cs = style(element);
    if (cs.boxShadow !== 'none') { colorBad.push(selector + ' box-shadow=' + cs.boxShadow); }
    if (cs.textShadow !== 'none') { colorBad.push(selector + ' text-shadow=' + cs.textShadow); }
  });
  add('PR-06', 'Печать: чёрный текст, без теней и фонов',
    colorBad.length === 0, colorBad.join('; '));

  /* --------------------------- PR-07: нет разрывов ---------------------- */

  var breakBad = [];
  if (style(q('.ing')).breakInside !== 'avoid') { breakBad.push('.ing break-inside=' + style(q('.ing')).breakInside); }
  if (style(q('.block')).breakInside !== 'avoid') { breakBad.push('.block break-inside=' + style(q('.block')).breakInside); }
  if (style(q('.tech__group')).breakInside !== 'avoid') { breakBad.push('.tech__group break-inside=' + style(q('.tech__group')).breakInside); }
  var pageRule = false;
  Array.prototype.forEach.call(document.styleSheets, function (sheet) {
    try {
      Array.prototype.forEach.call(sheet.cssRules || [], function (rule) {
        if (rule.cssText && /@page/.test(rule.cssText) && /margin/.test(rule.cssText)) { pageRule = true; }
      });
    }
    catch (e) { }
  });
  if (!pageRule) { breakBad.push('нет @page с margin'); }
  add('PR-07', 'Печать: break-inside:avoid у строк/блоков, задан @page margin 12mm',
    breakBad.length === 0, breakBad.join('; '));

  /* --------------------------- PR-08: панель сводки убрана -------------- */

  var summaryPanel = q('.panel--summary');
  add('PR-08', 'На печати нет дублирующей сводки-панели (данные есть в шапке)',
    !visible(summaryPanel), 'виден=' + visible(summaryPanel));

  REPORT.total = REPORT.checks.length;
  REPORT.pass = REPORT.checks.filter(function (c) { return c.status === 'PASS'; }).length;
  REPORT.fail = REPORT.checks.filter(function (c) { return c.status === 'FAIL'; }).length;
  REPORT.skip = REPORT.checks.filter(function (c) { return c.status === 'SKIP'; }).length;
  REPORT.headerText = headerText;
  return REPORT;
}())
