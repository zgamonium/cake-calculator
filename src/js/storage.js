/**
 * КАЛЬКУЛЯТОР ТОРТОВ — сохранение параметров в localStorage.
 *
 * Публикует window.CakeStorage:
 *   KEY, VERSION, isAvailable(), load(), save(state), clear()
 *
 * Ключ: «cake-calculator:v1» (docs/CONTRACT.md §7). Все обращения обёрнуты
 * в try/catch: в приватном режиме и на некоторых конфигурациях file://
 * localStorage может быть недоступен — приложение обязано работать и без него.
 */
(function (window) {
  'use strict';

  var KEY = 'cake-calculator:v1';
  var VERSION = 1;
  var available = null;

  function probe() {
    try {
      var storage = window.localStorage;
      if (!storage) {
        return false;
      }
      var testKey = '__cake_calculator_probe__';
      storage.setItem(testKey, '1');
      storage.removeItem(testKey);
      return true;
    } catch (error) {
      return false;
    }
  }

  function isAvailable() {
    if (available === null) {
      available = probe();
    }
    return available;
  }

  function toIntOrNull(value) {
    var number = Number(value);
    return isFinite(number) && number > 0 ? Math.round(number) : null;
  }

  /** Читает параметры; при любой проблеме возвращает null (без исключений). */
  function load() {
    if (!isAvailable()) {
      return null;
    }
    try {
      var raw = window.localStorage.getItem(KEY);
      if (!raw) {
        return null;
      }
      var data = JSON.parse(raw);
      if (!data || typeof data !== 'object' || data.v !== VERSION) {
        return null;
      }
      var recipeId = typeof data.recipeId === 'string' ? data.recipeId : null;
      var diameter = toIntOrNull(data.diameter);
      var layers = toIntOrNull(data.layers);
      if (!recipeId || diameter === null || layers === null) {
        return null;
      }
      return { recipeId: recipeId, diameter: diameter, layers: layers };
    } catch (error) {
      return null;
    }
  }

  /** Сохраняет параметры; возвращает true при успехе. */
  function save(state) {
    if (!isAvailable() || !state || typeof state !== 'object') {
      return false;
    }
    try {
      window.localStorage.setItem(KEY, JSON.stringify({
        v: VERSION,
        recipeId: typeof state.recipeId === 'string' ? state.recipeId : null,
        diameter: toIntOrNull(state.diameter),
        layers: toIntOrNull(state.layers)
      }));
      return true;
    } catch (error) {
      return false;
    }
  }

  function clear() {
    if (!isAvailable()) {
      return false;
    }
    try {
      window.localStorage.removeItem(KEY);
      return true;
    } catch (error) {
      return false;
    }
  }

  window.CakeStorage = {
    KEY: KEY,
    VERSION: VERSION,
    isAvailable: isAvailable,
    load: load,
    save: save,
    clear: clear
  };
}(window));
