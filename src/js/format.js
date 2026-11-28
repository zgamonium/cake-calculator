/**
 * КАЛЬКУЛЯТОР ТОРТОВ — форматирование чисел в русской локали.
 *
 * Публикует window.CakeFormat:
 *   number(value)            — 2028 → «2 028» (неразрывный пробел)
 *   grams(value)             — 2028 → «2 028 г»
 *   exactGrams(value)        — 293.3333 → «293,333 г» (для title)
 *   fixed(value, digits)     — 1.7777, 2 → «1,78»
 *   plural(value, forms)     — «корж», «коржа», «коржей» по числу
 *   format(value, options)   — произвольный Intl.NumberFormat('ru-RU')
 *
 * Никаких внешних зависимостей; при отсутствии Intl используется ручной fallback.
 */
(function (window) {
  'use strict';

  var NBSP = '\u00A0';
  var formatters = Object.create(null);
  var intlAvailable = (function () {
    try {
      return typeof Intl !== 'undefined' && typeof Intl.NumberFormat === 'function';
    } catch (error) {
      return false;
    }
  }());

  function getFormatter(minimumFractionDigits, maximumFractionDigits) {
    var key = String(minimumFractionDigits) + ':' + String(maximumFractionDigits);
    if (Object.prototype.hasOwnProperty.call(formatters, key)) {
      return formatters[key];
    }
    var formatter = null;
    if (intlAvailable) {
      try {
        formatter = new Intl.NumberFormat('ru-RU', {
          minimumFractionDigits: minimumFractionDigits,
          maximumFractionDigits: maximumFractionDigits
        });
      } catch (error) {
        formatter = null;
      }
    }
    formatters[key] = formatter;
    return formatter;
  }

  function toNumber(value) {
    var number = Number(value);
    return isFinite(number) ? number : 0;
  }

  function groupThousands(text) {
    var negative = text.charAt(0) === '-';
    var digits = negative ? text.slice(1) : text;
    var grouped = digits.replace(/\B(?=(\d{3})+(?!\d))/g, NBSP);
    return negative ? '-' + grouped : grouped;
  }

  function fallbackFormat(number, minimumFractionDigits, maximumFractionDigits) {
    var digits = typeof maximumFractionDigits === 'number' ? maximumFractionDigits : 0;
    var fixedText = Math.abs(number).toFixed(digits);
    var parts = fixedText.split('.');
    var integerPart = groupThousands(parts[0]);
    var fractionPart = parts.length > 1 ? ',' + parts[1] : '';
    return (number < 0 ? '-' : '') + integerPart + fractionPart;
  }

  /** Число с разделителями тысяч: 2028 → «2 028». */
  function number(value, maximumFractionDigits) {
    var numberValue = toNumber(value);
    var digits = typeof maximumFractionDigits === 'number' ? maximumFractionDigits : 0;
    var formatter = getFormatter(0, digits);
    if (formatter) {
      return formatter.format(numberValue);
    }
    return fallbackFormat(numberValue, 0, digits);
  }

  /** Число с фиксированным количеством знаков после запятой. */
  function fixed(value, digits) {
    var numberValue = toNumber(value);
    var count = typeof digits === 'number' ? digits : 0;
    var formatter = getFormatter(count, count);
    if (formatter) {
      return formatter.format(numberValue);
    }
    return fallbackFormat(numberValue, count, count);
  }

  /** Показываемые граммы: «2 028 г». */
  function grams(value) {
    return number(value) + NBSP + 'г';
  }

  /** Точное значение для подсказки title: «293,333 г». */
  function exactGrams(value) {
    return fixed(value, 3) + NBSP + 'г';
  }

  /**
   * Русская форма множественного числа.
   * plural(2, ['корж', 'коржа', 'коржей']) → «коржа»
   */
  function plural(value, forms) {
    var count = Math.abs(Math.round(toNumber(value)));
    if (!Array.isArray(forms) || forms.length < 3) {
      return '';
    }
    var mod10 = count % 10;
    var mod100 = count % 100;
    if (mod10 === 1 && mod100 !== 11) {
      return forms[0];
    }
    if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
      return forms[1];
    }
    return forms[2];
  }

  /** «8 коржей», «1 корж». */
  function countOf(value, forms) {
    return number(value) + NBSP + plural(value, forms);
  }

  window.CakeFormat = {
    number: number,
    fixed: fixed,
    grams: grams,
    exactGrams: exactGrams,
    plural: plural,
    countOf: countOf
  };
}(window));
