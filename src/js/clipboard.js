/**
 * КАЛЬКУЛЯТОР ТОРТОВ — копирование текста в буфер обмена.
 *
 * Публикует window.CakeClipboard:
 *   copyText(text) → Promise<boolean>
 *
 * Порядок: асинхронный Clipboard API (работает в WebView2 и на https/localhost),
 * затем fallback через скрытую textarea + document.execCommand('copy')
 * (нужен для file://, где navigator.clipboard может быть недоступен).
 */
(function (window, document) {
  'use strict';

  function copyWithNavigator(text) {
    var clipboard = window.navigator && window.navigator.clipboard;
    if (!clipboard || typeof clipboard.writeText !== 'function') {
      return Promise.reject(new Error('Clipboard API недоступен'));
    }
    return clipboard.writeText(text);
  }

  function copyWithTextarea(text) {
    return new Promise(function (resolve, reject) {
      var area = document.createElement('textarea');
      area.value = text;
      area.setAttribute('readonly', 'readonly');
      area.setAttribute('aria-hidden', 'true');
      area.style.position = 'fixed';
      area.style.top = '0';
      area.style.left = '-9999px';
      area.style.opacity = '0';
      document.body.appendChild(area);

      var succeeded = false;
      try {
        area.focus();
        area.select();
        if (typeof area.setSelectionRange === 'function') {
          area.setSelectionRange(0, area.value.length);
        }
        succeeded = document.execCommand('copy');
      } catch (error) {
        succeeded = false;
      }

      document.body.removeChild(area);
      if (succeeded) {
        resolve(true);
      } else {
        reject(new Error('execCommand("copy") не сработал'));
      }
    });
  }

  /** Копирует текст. Никогда не бросает: при неудаче резолвится в false. */
  function copyText(text) {
    var payload = String(text == null ? '' : text);
    if (payload === '') {
      return Promise.resolve(false);
    }
    return copyWithNavigator(payload).then(function () {
      return true;
    }, function () {
      return copyWithTextarea(payload).then(function () {
        return true;
      }, function () {
        return false;
      });
    });
  }

  window.CakeClipboard = { copyText: copyText };
}(window, document));
