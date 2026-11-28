/*
 * НЕЗАВИСИМЫЙ эталон модели пересчёта «Калькулятора тортов» (docs/CONTRACT.md §5).
 *
 * ВАЖНО:
 *   1) этот файл НЕ вызывает CakeCalc.scale() за ожидаемыми значениями — формулы §5
 *      реализованы здесь заново, по тексту контракта;
 *   2) арифметика — ТОЧНАЯ (BigInt-рациональные числа), а не double.
 *      Причина: 750 * (28/20)² / 12 в double даёт 122.49999999999999 вместо 122.5,
 *      и наивный эталон «на float» ошибочно «находит» расхождения там, где
 *      приложение считает верно. Точная арифметика убирает этот класс ложных FAIL.
 *
 * Запуск (через CDP): Runtime.evaluate(текст файла, awaitPromise, returnByValue).
 * Возвращает отчёт { total, pass, fail, skip, checks[], failures[], baseSums[] }.
 */
(function () {
  'use strict';

  var REPORT = { checks: [], failures: [], baseSums: [] };

  function add(id, title, ok, detail) {
    REPORT.checks.push({
      id: id, title: title, status: ok ? 'PASS' : 'FAIL',
      detail: detail === undefined ? '' : String(detail)
    });
    if (!ok) {
      REPORT.failures.push({ id: id, title: title, detail: String(detail === undefined ? '' : detail) });
    }
  }

  /* ======================= точная арифметика (рациональные) ============== */

  var ZERO = BigInt(0);
  var ONE = BigInt(1);
  var TWO = BigInt(2);

  function rat(n, d) {
    return { n: BigInt(n), d: BigInt(d === undefined ? 1 : d) };
  }

  function mul(a, b) { return { n: a.n * b.n, d: a.d * b.d }; }

  function cmp(a, b) {
    var left = a.n * b.d;
    var right = b.n * a.d;
    return left < right ? -1 : (left > right ? 1 : 0);
  }

  function toNumber(r) { return Number(r.n) / Number(r.d); }

  /** floor(n/d + 1/2) — округление половины вверх, как Math.round для положительных. */
  function roundHalfUp(r) {
    var num = r.n * TWO + r.d;
    var den = r.d * TWO;
    return num / den; /* BigInt-деление усекает к нулю; значения положительные */
  }

  function round3Rational(r) {
    var scaled = { n: r.n * BigInt(1000), d: r.d };
    return { n: roundHalfUp(scaled), d: BigInt(1000) };
  }

  /** §5: g < 50 → 1 г; иначе → 5 г. */
  function displayGramsRational(r) {
    if (cmp(r, rat(50, 1)) < 0) {
      return Number(roundHalfUp(r));
    }
    return Number(roundHalfUp({ n: r.n, d: r.d * BigInt(5) })) * 5;
  }

  var REF = {
    DIAMETERS: [12, 15, 18, 20, 24, 28, 32],
    LAYERS: [1, 2, 3, 6, 8, 12, 16],
    EGG_GRAMS: 55,
    INTERLAYER_SHARE: 0.7
  };

  /**
   * Коэффициенты §5 как ТОЧНЫЕ дроби.
   *   kArea = D²/bD²;  kL = L/bL
   *   cream = kArea * (0.7*(L-1)/(bL-1) + 0.3)  при bL > 1
   *         = kArea * kL                          при bL = 1
   */
  function refFactorsExact(baseD, baseL, D, L) {
    var kArea = rat(D * D, baseD * baseD);
    var kL = rat(L, baseL);
    var cream;
    if (baseL > 1) {
      /* 0.7*(L-1)/(bL-1) + 0.3 = (7(L-1) + 3(bL-1)) / (10(bL-1)) */
      var share = rat(7 * (L - 1) + 3 * (baseL - 1), 10 * (baseL - 1));
      cream = mul(kArea, share);
    } else {
      cream = mul(kArea, kL);
    }
    return {
      kArea: kArea,
      kL: kL,
      layers: mul(kArea, kL),
      cream: cream,
      filling: mul(kArea, kL)
    };
  }

  /** Блок: точные и показываемые значения по каждому ингредиенту. */
  function refBlock(recipe, blockKey, factor) {
    var rows = recipe.ingredients[blockKey].map(function (item) {
      var trueValue = mul(rat(item.grams, 1), factor);
      var exact3 = round3Rational(trueValue);
      var isEgg = item.egg === true;
      var exactNumber = toNumber(exact3);
      return {
        name: item.name,
        trueValue: trueValue,
        exact: exactNumber,
        exactRational: exact3,
        grams: displayGramsRational(trueValue),
        gramsFromExact3: displayGramsRational(exact3),
        egg: isEgg,
        count: isEgg ? Math.max(1, Math.round(exactNumber / REF.EGG_GRAMS)) : 0
      };
    });
    var total = rows.reduce(function (sum, row) { return sum + row.grams; }, 0);
    return { items: rows, total: total };
  }

  function refScale(recipe, D, L) {
    var f = refFactorsExact(recipe.baseDiameter, recipe.baseLayers, D, L);
    var layers = refBlock(recipe, 'layers', f.layers);
    var cream = refBlock(recipe, 'cream', f.cream);
    var filling = refBlock(recipe, 'filling', f.filling);
    return {
      factors: f,
      blocks: { layers: layers, cream: cream, filling: filling },
      total: layers.total + cream.total + filling.total,
      layersTotal: layers.total,
      creamTotal: cream.total,
      fillingTotal: filling.total,
      perLayer: L > 0 ? Math.round(layers.total / L) : 0
    };
  }

  /* ============================ доступ к приложению ====================== */

  var Calc = window.CakeCalc;
  if (!Calc || typeof Calc.scale !== 'function') {
    add('API-01', 'window.CakeCalc.scale существует', false, 'CakeCalc недоступен');
    REPORT.total = 1; REPORT.pass = 0; REPORT.fail = 1; REPORT.skip = 0;
    return REPORT;
  }

  var recipes = window.CAKE_RECIPES || [];

  /* ============================ A. Данные ================================ */

  var EXPECTED_IDS = ['medovik', 'napoleon', 'red-velvet', 'praga',
    'milk-girl', 'sponge-cheesecake', 'carrot', 'ptichye-moloko'];

  add('DATA-01', 'window.CAKE_RECIPES — массив из 8 тортов',
    Array.isArray(recipes) && recipes.length === 8,
    'найдено: ' + (Array.isArray(recipes) ? recipes.length : typeof recipes));

  var actualIds = recipes.map(function (r) { return r && r.id; });
  add('DATA-02', 'Порядок id совпадает с §4',
    actualIds.join(',') === EXPECTED_IDS.join(','),
    'факт: ' + actualIds.join(','));

  var validation = null;
  try { validation = Calc.validateData(); }
  catch (e) { validation = { ok: false, errors: ['исключение: ' + e.message] }; }
  add('DATA-03', 'validateData() → { ok: true, errors: [] }',
    validation && validation.ok === true && Array.isArray(validation.errors) && validation.errors.length === 0,
    'ok=' + (validation && validation.ok) + ', errors=' + JSON.stringify((validation && validation.errors) || []).slice(0, 600));

  add('API-02', 'VERSION === 1.0.0, _rules = { eggGrams: 55, creamInterlayerShare: 0.7 }',
    Calc.VERSION === '1.0.0' && Calc._rules && Calc._rules.eggGrams === 55 &&
    Math.abs(Calc._rules.creamInterlayerShare - 0.7) < 1e-12,
    'VERSION=' + Calc.VERSION + ', rules=' + JSON.stringify(Calc._rules));

  /* ============================ B. Сетка 8×7×7 ========================== */

  var combos = 0;
  var issue = [];          /* любое структурное/числовое расхождение */
  var gramsBad = 0;
  var exactBad = 0;
  var factorBad = 0;
  var totalBad = 0;
  var perLayerBad = 0;
  var countBad = 0;
  var eggBad = 0;
  var roundingAmbiguity = 0;
  var ambiguitySample = [];
  var blockKeys = ['layers', 'cream', 'filling'];
  var factorKeyByBlock = { layers: 'layers', cream: 'cream', filling: 'filling' };

  recipes.forEach(function (recipe) {
    REF.DIAMETERS.forEach(function (D) {
      REF.LAYERS.forEach(function (L) {
        combos += 1;
        var actual;
        try { actual = Calc.scale(recipe.id, D, L); }
        catch (e) {
          issue.push({ recipe: recipe.id, D: D, L: L, what: 'исключение', got: e.message });
          return;
        }
        var expected = refScale(recipe, D, L);

        if (!actual || !Array.isArray(actual.blocks) || actual.blocks.length !== 3) {
          issue.push({ recipe: recipe.id, D: D, L: L, what: 'blocks', got: actual ? 'не 3 блока' : 'null' });
          return;
        }
        if (!actual.params || actual.params.diameter !== D || actual.params.layers !== L) {
          issue.push({ recipe: recipe.id, D: D, L: L, what: 'params', got: JSON.stringify(actual.params) });
        }

        var pairs = [
          ['kArea', actual.kArea, expected.factors.kArea],
          ['kL', actual.kL, expected.factors.kL],
          ['factors.layers', actual.factors && actual.factors.layers, expected.factors.layers],
          ['factors.cream', actual.factors && actual.factors.cream, expected.factors.cream],
          ['factors.filling', actual.factors && actual.factors.filling, expected.factors.filling]
        ];
        pairs.forEach(function (pair) {
          if (typeof pair[1] !== 'number' || Math.abs(pair[1] - toNumber(pair[2])) > 1e-9) {
            factorBad += 1;
            if (issue.length < 40) {
              issue.push({ recipe: recipe.id, D: D, L: L, what: pair[0], want: toNumber(pair[2]), got: pair[1] });
            }
          }
        });

        blockKeys.forEach(function (key, index) {
          var block = actual.blocks[index];
          if (!block || block.key !== key) {
            issue.push({ recipe: recipe.id, D: D, L: L, what: 'block.key[' + index + ']', got: block && block.key });
            return;
          }
          var refBlockData = expected.blocks[key];
          if (block.items.length !== refBlockData.items.length) {
            issue.push({ recipe: recipe.id, D: D, L: L, what: key + '.items.length', want: refBlockData.items.length, got: block.items.length });
            return;
          }
          block.items.forEach(function (item, itemIndex) {
            var refItem = refBlockData.items[itemIndex];
            if (refItem.grams !== refItem.gramsFromExact3) {
              roundingAmbiguity += 1;
              if (ambiguitySample.length < 10) {
                ambiguitySample.push({
                  recipe: recipe.id, D: D, L: L, item: key + '.' + item.name,
                  fromTrue: refItem.grams, fromExact3: refItem.gramsFromExact3
                });
              }
            }
            if (item.name !== refItem.name) {
              issue.push({ recipe: recipe.id, D: D, L: L, what: key + '[' + itemIndex + '].name', want: refItem.name, got: item.name });
            }
            if (item.grams !== refItem.grams) {
              gramsBad += 1;
              if (issue.length < 40) {
                issue.push({ recipe: recipe.id, D: D, L: L, what: key + '.' + item.name + '.grams', want: refItem.grams, got: item.grams });
              }
            }
            if (typeof item.gramsExact !== 'number' || Math.abs(item.gramsExact - refItem.exact) > 0.001 + 1e-9) {
              exactBad += 1;
              if (issue.length < 40) {
                issue.push({ recipe: recipe.id, D: D, L: L, what: key + '.' + item.name + '.gramsExact', want: refItem.exact, got: item.gramsExact });
              }
            }
            if (item.egg !== refItem.egg) {
              eggBad += 1;
              if (issue.length < 40) {
                issue.push({ recipe: recipe.id, D: D, L: L, what: key + '.' + item.name + '.egg', want: refItem.egg, got: item.egg });
              }
            }
            if (refItem.egg && item.count !== refItem.count) {
              countBad += 1;
              if (issue.length < 40) {
                issue.push({ recipe: recipe.id, D: D, L: L, what: key + '.' + item.name + '.count', want: refItem.count, got: item.count });
              }
            }
            if (!refItem.egg && item.count !== 0) {
              countBad += 1;
              if (issue.length < 40) {
                issue.push({ recipe: recipe.id, D: D, L: L, what: key + '.' + item.name + '.count(не яйцо)', want: 0, got: item.count });
              }
            }
          });
          if (block.total !== refBlockData.total) {
            totalBad += 1;
            if (issue.length < 40) {
              issue.push({ recipe: recipe.id, D: D, L: L, what: key + '.total', want: refBlockData.total, got: block.total });
            }
          }
        });

        if (actual.total !== expected.total) {
          totalBad += 1;
          if (issue.length < 40) {
            issue.push({ recipe: recipe.id, D: D, L: L, what: 'total', want: expected.total, got: actual.total });
          }
        }
        ['layersTotal', 'creamTotal', 'fillingTotal', 'perLayer'].forEach(function (field) {
          var got = actual[field];
          if (got === undefined && field !== 'perLayer') {
            var idx = field === 'layersTotal' ? 0 : (field === 'creamTotal' ? 1 : 2);
            got = actual.blocks[idx].total;
          }
          if (got !== expected[field]) {
            if (field === 'perLayer') { perLayerBad += 1; } else { totalBad += 1; }
            if (issue.length < 40) {
              issue.push({ recipe: recipe.id, D: D, L: L, what: field, want: expected[field], got: got });
            }
          }
        });
        if (actual.servings !== recipe.servings) {
          issue.push({ recipe: recipe.id, D: D, L: L, what: 'servings', want: recipe.servings, got: actual.servings });
        }
      });
    });
  });

  add('FORM-01', 'Сетка ' + combos + ' комбинаций (8 тортов × D=12/15/18/20/24/28/32 × L=1/2/3/6/8/12/16): grams = эталон §5',
    gramsBad === 0 && issue.length === 0,
    'комбинаций=' + combos + ', grams-расхождений=' + gramsBad + ', всего замечаний=' + issue.length +
    (issue.length ? '; примеры: ' + JSON.stringify(issue.slice(0, 6)) : ''));

  add('FORM-02', 'gramsExact совпадает с эталоном (±0.001)',
    exactBad === 0, 'расхождений=' + exactBad + ' из ' + (combos * 22) + ' значений');

  add('FORM-03', 'kArea / kL / factors.layers / factors.cream / factors.filling = эталон',
    factorBad === 0, 'расхождений=' + factorBad + ' из ' + (combos * 5));

  add('FORM-04', 'block.total, total, layersTotal/creamTotal/fillingTotal = эталон',
    totalBad === 0, 'расхождений=' + totalBad);

  add('FORM-05', 'perLayer = round(layersTotal / L)',
    perLayerBad === 0, 'расхождений=' + perLayerBad);

  add('FORM-06', 'Яйца: count = max(1, round(gramsExact/55)); egg:true только у яиц, у прочих count = 0',
    countBad === 0 && eggBad === 0,
    'count-расхождений=' + countBad + ', egg-расхождений=' + eggBad);

  add('FORM-07', 'Округление не зависит от порядка «до/после 3 знаков» (нет спорных значений)',
    roundingAmbiguity === 0,
    'спорных значений=' + roundingAmbiguity + (ambiguitySample.length ? '; ' + JSON.stringify(ambiguitySample) : ''));

  /* ============================ C. Округление ============================ */

  function displayGramsDouble(g) { return g < 50 ? Math.round(g) : Math.round(g / 5) * 5; }

  var roundSamples = [0, 0.4, 0.5, 1, 12.4, 49.4, 49.5, 49.9, 50, 50.1, 52.4, 52.5, 74.9, 75, 77.5,
    100, 100.1, 1234.5, 2027.5, 2750, 4399.9];
  var roundBad = [];
  roundSamples.forEach(function (value) {
    var expected = displayGramsDouble(value);
    var actual;
    try { actual = Calc.roundGrams(value); } catch (e) { actual = 'исключение: ' + e.message; }
    if (actual !== expected) { roundBad.push(value + ' → ждали ' + expected + ', получили ' + actual); }
  });
  add('FORM-08', 'roundGrams(): <50 → 1 г, ≥50 → 5 г (21 контрольная точка)',
    roundBad.length === 0, roundBad.join('; '));

  /* ============================ D. Клампинг ============================== */

  function safeScale(id, D, L) {
    try { return Calc.scale(id, D, L); } catch (e) { return { error: e.message }; }
  }

  var clampBad = [];
  [
    { D: 5, L: 8, wantD: 12, wantL: 8, label: 'D=5' },
    { D: 99, L: 8, wantD: 32, wantL: 8, label: 'D=99' },
    { D: 18, L: 0, wantD: 18, wantL: 1, label: 'L=0' },
    { D: 18, L: 99, wantD: 18, wantL: 16, label: 'L=99' },
    { D: -10, L: -5, wantD: 12, wantL: 1, label: 'D=-10, L=-5' },
    { D: 5, L: 99, wantD: 12, wantL: 16, label: 'D=5, L=99' }
  ].forEach(function (testCase) {
    var result = safeScale('medovik', testCase.D, testCase.L);
    if (result.error) { clampBad.push(testCase.label + ': ' + result.error); return; }
    if (!result.params || result.params.diameter !== testCase.wantD || result.params.layers !== testCase.wantL) {
      clampBad.push(testCase.label + ': получили ' + JSON.stringify(result.params) +
        ', ждали ' + testCase.wantD + '/' + testCase.wantL);
    }
  });

  ['abc', null, undefined, NaN, '', {}, []].forEach(function (bad) {
    var result = safeScale('medovik', bad, bad);
    if (result && result.error) { clampBad.push('вход ' + String(bad) + ': ' + result.error); return; }
    if (!result || !result.params) { clampBad.push('вход ' + String(bad) + ': нет результата'); return; }
    var d = result.params.diameter;
    var l = result.params.layers;
    if (!(d >= 12 && d <= 32 && d % 1 === 0)) { clampBad.push('вход ' + String(bad) + ': диаметр ' + d); }
    if (!(l >= 1 && l <= 16 && l % 1 === 0)) { clampBad.push('вход ' + String(bad) + ': коржи ' + l); }
  });

  var unknown = safeScale('no-such-cake', 18, 8);
  if (unknown !== null) {
    clampBad.push('неизвестный id вернул не null: ' + JSON.stringify(unknown && unknown.params));
  }

  add('FORM-09', 'Клампинг: D=5→12, D=99→32, L=0→1, L=99→16, мусор/NaN/null/{} без исключений',
    clampBad.length === 0, clampBad.join('; '));

  /* ============================ E. Базовые суммы ========================= */

  var sumBad = [];
  recipes.forEach(function (recipe) {
    var baseResult = Calc.scale(recipe.id, recipe.baseDiameter, recipe.baseLayers);
    var rawTotal = 0;
    blockKeys.forEach(function (key, index) {
      var rawBlock = recipe.ingredients[key].reduce(function (sum, item) {
        return sum + displayGramsRational(rat(item.grams, 1));
      }, 0);
      rawTotal += rawBlock;
      if (baseResult.blocks[index].total !== rawBlock) {
        sumBad.push(recipe.id + '.' + key + ': ' + baseResult.blocks[index].total + ' ≠ ' + rawBlock);
      }
    });
    if (baseResult.total !== rawTotal) {
      sumBad.push(recipe.id + '.total: ' + baseResult.total + ' ≠ ' + rawTotal);
    }
    REPORT.baseSums.push({
      id: recipe.id, baseD: recipe.baseDiameter, baseL: recipe.baseLayers,
      total: baseResult.total, gramsInRecipe: rawTotal,
      plausibility: baseResult.total >= 900 && baseResult.total <= 3500
    });
    if (baseResult.total < 900 || baseResult.total > 3500) {
      sumBad.push(recipe.id + ': базовый вес ' + baseResult.total + ' г вне 900…3500');
    }
    /* §4: масса теста на корж ≥ 40 г (для тонких коржей Наполеона ≥ 30 г) */
    var perLayerMin = recipe.id === 'napoleon' ? 30 : 40;
    if (baseResult.perLayer < perLayerMin) {
      sumBad.push(recipe.id + ': теста на корж ' + baseResult.perLayer + ' г < ' + perLayerMin);
    }
  });
  add('FORM-10', 'База (D=bD, L=bL): суммы блоков/торта = сумме рецепта; вес 900–3500 г; тесто на корж ≥ 30/40 г',
    sumBad.length === 0, sumBad.join('; '));

  /* ============================ F. Особые случаи ========================= */

  var oneLayerRecipes = recipes.filter(function (r) { return r.baseLayers === 1; });
  var creamBad = [];
  oneLayerRecipes.forEach(function (recipe) {
    REF.DIAMETERS.forEach(function (D) {
      REF.LAYERS.forEach(function (L) {
        var expected = toNumber(refFactorsExact(recipe.baseDiameter, 1, D, L).cream); /* fallback kArea*kL */
        var actual = Calc.scale(recipe.id, D, L).factors.cream;
        if (Math.abs(actual - expected) > 1e-9) {
          creamBad.push(recipe.id + ' D=' + D + ' L=' + L + ': ' + actual + ' ≠ ' + expected);
        }
      });
    });
  });
  add('FORM-11', 'baseLayers = 1 (Птичье молоко): cream = kArea*kL (fallback §5)',
    oneLayerRecipes.length > 0 && creamBad.length === 0,
    'тортов с одним коржом: ' + oneLayerRecipes.length + (creamBad.length ? '; ' + creamBad.slice(0, 5).join('; ') : ''));

  var multiLayer = recipes.filter(function (r) { return r.baseLayers > 1; });
  var creamProportionBad = [];
  multiLayer.forEach(function (recipe) {
    var base = Calc.scale(recipe.id, recipe.baseDiameter, recipe.baseLayers);
    if (Math.abs(base.factors.cream - base.kArea) > 1e-9) {
      creamProportionBad.push(recipe.id + ': ' + base.factors.cream + ' ≠ kArea ' + base.kArea);
    }
  });
  add('FORM-12', 'baseLayers > 1: при L=bL крем-коэффициент ровно kArea (70/30 не искажает базу)',
    creamProportionBad.length === 0,
    'тортов проверено: ' + multiLayer.length + (creamProportionBad.length ? '; ' + creamProportionBad.join('; ') : ''));

  var eggNameBad = [];
  recipes.forEach(function (recipe) {
    blockKeys.forEach(function (key) {
      recipe.ingredients[key].forEach(function (item) {
        if (item.egg === true && !/яйц/i.test(item.name)) {
          eggNameBad.push(recipe.id + '.' + key + '.' + item.name + ': egg:true у не-яйца');
        }
        if (item.name === 'Яйца' && item.egg !== true) {
          eggNameBad.push(recipe.id + '.' + key + '.' + item.name + ': нет egg:true');
        }
      });
    });
  });
  add('FORM-13', 'egg === true только у яиц; «Яйца» всегда egg:true',
    eggNameBad.length === 0, eggNameBad.join('; '));

  var edgeBad = [];
  [['napoleon', 12, 32, 1], ['napoleon', 12, 12, 16], ['napoleon', 12, 12, 1],
   ['ptichye-moloko', 1, 32, 16], ['ptichye-moloko', 1, 12, 1], ['ptichye-moloko', 1, 32, 1]].forEach(function (edge) {
    var recipe = recipes.filter(function (r) { return r.id === edge[0]; })[0];
    if (!recipe) { edgeBad.push('нет торта ' + edge[0]); return; }
    var D = edge[2];
    var L = edge[3];
    var expected = refScale(recipe, D, L);
    var actual = Calc.scale(edge[0], D, L);
    if (actual.total !== expected.total) {
      edgeBad.push(edge[0] + ' D=' + D + ' L=' + L + ': total ' + actual.total + ' ≠ ' + expected.total);
    }
    if (actual.perLayer !== expected.perLayer) {
      edgeBad.push(edge[0] + ' D=' + D + ' L=' + L + ': perLayer ' + actual.perLayer + ' ≠ ' + expected.perLayer);
    }
    if (actual.params.diameter !== D || actual.params.layers !== L) {
      edgeBad.push(edge[0] + ': params ' + JSON.stringify(actual.params));
    }
  });
  add('FORM-14', 'Крайние точки: Наполеон (12 коржей) × D=12/32 × L=1/12/16, Птичье молоко (1 корж) × L=1/16',
    edgeBad.length === 0, edgeBad.join('; '));

  REPORT.total = REPORT.checks.length;
  REPORT.pass = REPORT.checks.filter(function (c) { return c.status === 'PASS'; }).length;
  REPORT.fail = REPORT.checks.filter(function (c) { return c.status === 'FAIL'; }).length;
  REPORT.skip = REPORT.checks.filter(function (c) { return c.status === 'SKIP'; }).length;
  REPORT.combos = combos;
  REPORT.issueSample = issue.slice(0, 20);
  return REPORT;
}())
