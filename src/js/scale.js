/**
 * КАЛЬКУЛЯТОР ТОРТОВ — чистый расчёт по docs/CONTRACT.md §5.
 *
 * Публикует window.CakeCalc (docs/CONTRACT.md §6):
 *   VERSION, RECIPES, validateData(), scale(), getState(), setState(),
 *   roundGrams(), _rules.
 *
 * ВАЖНО: getState()/setState() здесь — только безопасные заглушки.
 * Фактические реализации добавляет src/js/app.js после инициализации UI
 * (там они читают/меняют состояние страницы и перерисовывают её).
 *
 * Файл не обращается к DOM и не зависит от UI: может использоваться и в тестах.
 */
(function (window) {
  'use strict';

  var VERSION = '1.0.0';

  var LIMITS = {
    diameter: { min: 12, max: 32 },
    layers: { min: 1, max: 16 }
  };

  var RULES = {
    eggGrams: 55,
    creamInterlayerShare: 0.7
  };

  var BLOCKS = [
    { key: 'layers', title: 'Коржи', factor: 'layers' },
    { key: 'cream', title: 'Крем', factor: 'cream' },
    { key: 'filling', title: 'Пропитка / начинка', factor: 'filling' }
  ];

  /* ---------------------------------------------------------------- утилиты */

  function isFiniteNumber(value) {
    return typeof value === 'number' && isFinite(value);
  }

  function clampInt(value, min, max, fallback) {
    var number = Number(value);
    if (!isFinite(number)) {
      number = fallback;
    }
    number = Math.round(number);
    if (!isFinite(number)) {
      return min;
    }
    if (number < min) {
      return min;
    }
    if (number > max) {
      return max;
    }
    return number;
  }

  /** Округление к показу (§5): < 50 → до грамма, иначе до 5 г. */
  function roundGrams(g) {
    var number = Number(g);
    if (!isFinite(number)) {
      return 0;
    }
    return number < 50 ? Math.round(number) : Math.round(number / 5) * 5;
  }

  function round3(value) {
    return Math.round(value * 1000) / 1000;
  }

  function recipes() {
    return Array.isArray(window.CAKE_RECIPES) ? window.CAKE_RECIPES : null;
  }

  function findRecipe(recipeId) {
    var list = recipes();
    if (!list) {
      return null;
    }
    for (var i = 0; i < list.length; i += 1) {
      if (list[i] && list[i].id === recipeId) {
        return list[i];
      }
    }
    return null;
  }

  /* ------------------------------------------------------------ валидация */

  var DESCRIPTION_MIN = 60;
  var DESCRIPTION_MAX = 140;

  function charLength(text) {
    try {
      return Array.from(String(text)).length;
    } catch (error) {
      return String(text).length;
    }
  }

  function isNonEmptyString(value) {
    return typeof value === 'string' && value.trim() !== '';
  }

  function validateIngredients(recipe, where, errors) {
    var ingredients = recipe.ingredients;
    if (!ingredients || typeof ingredients !== 'object') {
      errors.push(where + ': отсутствует объект ingredients');
      return;
    }

    BLOCKS.forEach(function (block) {
      var items = ingredients[block.key];
      if (!Array.isArray(items)) {
        errors.push(where + ': ingredients.' + block.key + ' должен быть массивом');
        return;
      }
      if (block.key === 'filling' && items.length === 0) {
        errors.push(where + ': блок «Пропитка / начинка» не должен быть пустым');
      }
      /* §4: имена уникальны только внутри блока; между блоками повторы допустимы,
         потому что ключ отметки «взвешено» = blockKey + ':' + name. */
      var seenNames = Object.create(null);
      items.forEach(function (item, index) {
        var itemWhere = where + ' → ' + block.key + '[' + index + ']';
        if (!item || typeof item !== 'object') {
          errors.push(itemWhere + ': не объект');
          return;
        }
        if (!isNonEmptyString(item.name)) {
          errors.push(itemWhere + ': пустое имя ингредиента');
        } else if (seenNames[item.name]) {
          errors.push(itemWhere + ': дубликат имени «' + item.name +
            '» внутри блока ' + block.key);
        } else {
          seenNames[item.name] = true;
        }
        if (!isFiniteNumber(item.grams) || item.grams <= 0) {
          errors.push(itemWhere + ': grams должно быть числом > 0');
        }
        if (typeof item.egg !== 'boolean') {
          errors.push(itemWhere + ': egg должно быть boolean');
        }
        if (typeof item.note !== 'string') {
          errors.push(itemWhere + ': note должно быть строкой');
        }
      });
    });
  }

  function validateTech(recipe, where, errors) {
    var tech = recipe.tech;
    if (!tech || typeof tech !== 'object') {
      errors.push(where + ': отсутствует объект tech');
      return;
    }
    if (tech.bakeTempC !== null && !isFiniteNumber(tech.bakeTempC)) {
      errors.push(where + ': tech.bakeTempC должно быть числом или null');
    }
    if (!isNonEmptyString(tech.bakeTimeText)) {
      errors.push(where + ': пустое tech.bakeTimeText');
    }
    if (!isNonEmptyString(tech.assembly)) {
      errors.push(where + ': пустое tech.assembly');
    }
    if (!isNonEmptyString(tech.stabilization)) {
      errors.push(where + ': пустое tech.stabilization');
    }
    if (!Array.isArray(tech.tips) || tech.tips.length < 2 || tech.tips.length > 3) {
      errors.push(where + ': tech.tips должен содержать 2–3 пункта');
    } else {
      tech.tips.forEach(function (tip, index) {
        if (!isNonEmptyString(tip)) {
          errors.push(where + ': пустой пункт tech.tips[' + index + ']');
        }
      });
    }
  }

  /** Проверка схемы §4 по всем тортам. */
  function validateData() {
    var errors = [];
    var list = recipes();

    if (!list) {
      errors.push('window.CAKE_RECIPES не загружен или не является массивом');
      return { ok: false, errors: errors };
    }
    if (list.length !== 8) {
      errors.push('Ожидалось 8 тортов, найдено ' + list.length);
    }

    var seenIds = Object.create(null);

    list.forEach(function (recipe, index) {
      var where = 'Торт[' + index + ']';
      if (!recipe || typeof recipe !== 'object') {
        errors.push(where + ': не объект');
        return;
      }
      if (isNonEmptyString(recipe.id)) {
        where += ' (' + recipe.id + ')';
      }

      if (typeof recipe.id !== 'string' || !/^[a-z0-9-]+$/.test(recipe.id)) {
        errors.push(where + ': id должен соответствовать [a-z0-9-]');
      } else if (seenIds[recipe.id]) {
        errors.push(where + ': дубликат id «' + recipe.id + '»');
      } else {
        seenIds[recipe.id] = true;
      }

      if (!isNonEmptyString(recipe.name)) {
        errors.push(where + ': пустое имя торта');
      }
      if (!isNonEmptyString(recipe.emoji) || charLength(recipe.emoji) > 3) {
        errors.push(where + ': emoji должен быть одним символом');
      }
      if (typeof recipe.description !== 'string') {
        errors.push(where + ': description должно быть строкой');
      } else {
        var length = charLength(recipe.description);
        if (length < DESCRIPTION_MIN || length > DESCRIPTION_MAX) {
          errors.push(where + ': description длиной ' + length + ' символов, нужно ' +
            DESCRIPTION_MIN + '–' + DESCRIPTION_MAX);
        }
      }
      if (!isNonEmptyString(recipe.shape)) {
        errors.push(where + ': пустое поле shape');
      }
      if (!isFiniteNumber(recipe.baseDiameter) || recipe.baseDiameter % 1 !== 0 ||
          recipe.baseDiameter < LIMITS.diameter.min || recipe.baseDiameter > LIMITS.diameter.max) {
        errors.push(where + ': baseDiameter должен быть целым ' +
          LIMITS.diameter.min + '–' + LIMITS.diameter.max);
      }
      if (!isFiniteNumber(recipe.baseLayers) || recipe.baseLayers % 1 !== 0 || recipe.baseLayers < 1) {
        errors.push(where + ': baseLayers должен быть целым ≥ 1');
      }
      if (!isFiniteNumber(recipe.servings) || recipe.servings % 1 !== 0 || recipe.servings < 1) {
        errors.push(where + ': servings должен быть целым ≥ 1');
      }

      validateIngredients(recipe, where, errors);
      validateTech(recipe, where, errors);
    });

    return { ok: errors.length === 0, errors: errors };
  }

  /* --------------------------------------------------------------- расчёт */

  function computeFactors(baseDiameter, baseLayers, diameter, layers) {
    var kArea = Math.pow(diameter / baseDiameter, 2);
    var kL = layers / baseLayers;
    /* §5: 70 % крема — межкоржевые слои (L−1 промежутков), ровно 30 % — покрытие.
       Доли записаны литералами 0.7/0.3, чтобы результат совпадал с эталоном до 3 знаков. */
    var cream = baseLayers > 1
      ? kArea * (RULES.creamInterlayerShare * ((layers - 1) / (baseLayers - 1)) + 0.3)
      : kArea * kL;
    return {
      kArea: kArea,
      kL: kL,
      layers: kArea * kL,
      cream: cream,
      filling: kArea * kL
    };
  }

  function scaleBlock(recipe, block, factors) {
    var source = recipe.ingredients && Array.isArray(recipe.ingredients[block.key])
      ? recipe.ingredients[block.key]
      : [];
    var factor = factors[block.factor];
    var items = source.map(function (item) {
      var exact = round3(Number(item.grams) * factor);
      var isEgg = item.egg === true;
      return {
        name: String(item.name),
        grams: roundGrams(exact),
        gramsExact: exact,
        egg: isEgg,
        count: isEgg ? Math.max(1, Math.round(exact / RULES.eggGrams)) : 0,
        note: typeof item.note === 'string' ? item.note : ''
      };
    });
    var total = items.reduce(function (sum, item) {
      return sum + item.grams;
    }, 0);
    return { key: block.key, title: block.title, items: items, total: total };
  }

  /**
   * Пересчёт торта. Возвращает null, если рецепт не найден или данные непригодны
   * (UI обязан не падать в этом случае).
   */
  function scale(recipeId, diameter, layers) {
    var recipe = findRecipe(recipeId);
    if (!recipe) {
      return null;
    }
    var baseDiameter = Number(recipe.baseDiameter);
    var baseLayers = Number(recipe.baseLayers);
    if (!(baseDiameter > 0) || !(baseLayers > 0)) {
      return null;
    }

    var safeDiameter = clampInt(diameter, LIMITS.diameter.min, LIMITS.diameter.max, baseDiameter);
    var safeLayers = clampInt(layers, LIMITS.layers.min, LIMITS.layers.max, baseLayers);
    var factors = computeFactors(baseDiameter, baseLayers, safeDiameter, safeLayers);

    var blocks = BLOCKS.map(function (block) {
      return scaleBlock(recipe, block, factors);
    });

    var total = blocks.reduce(function (sum, block) {
      return sum + block.total;
    }, 0);
    var layersTotal = blocks[0].total;

    return {
      recipe: recipe,
      params: { diameter: safeDiameter, layers: safeLayers },
      blocks: blocks,
      total: total,
      perLayer: safeLayers > 0 ? Math.round(layersTotal / safeLayers) : 0,
      servings: Number(recipe.servings) || 0,
      kArea: factors.kArea,
      kL: factors.kL,
      factors: { layers: factors.layers, cream: factors.cream, filling: factors.filling },
      /* Итоги по блокам (§5) — дублируют blocks[i].total для удобства тестов. */
      layersTotal: layersTotal,
      creamTotal: blocks[1].total,
      fillingTotal: blocks[2].total
    };
  }

  /* --------------------------- заглушки состояния (переопределяет app.js) */

  function getStateStub() {
    return { recipeId: null, diameter: LIMITS.diameter.min, layers: LIMITS.layers.min };
  }

  function setStateStub() {
    /* Реализация появляется в app.js после инициализации UI. */
  }

  /* ---------------------------------------------------------- публичный API */

  window.CakeCalc = {
    VERSION: VERSION,

    get RECIPES() {
      return window.CAKE_RECIPES;
    },

    validateData: validateData,
    scale: scale,

    /* app.js заменяет эти методы реальными (см. комментарий в шапке файла). */
    getState: getStateStub,
    setState: setStateStub,

    roundGrams: roundGrams,

    _rules: {
      eggGrams: RULES.eggGrams,
      creamInterlayerShare: RULES.creamInterlayerShare
    },

    /* Границы параметров — используются UI, не являются частью §6, но полезны. */
    _limits: {
      diameter: { min: LIMITS.diameter.min, max: LIMITS.diameter.max },
      layers: { min: LIMITS.layers.min, max: LIMITS.layers.max }
    }
  };
}(window));
