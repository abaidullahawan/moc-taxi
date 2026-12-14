// The daily production form (daily_productions#new / #edit): its raw-material
// rows and running totals.
//
//   * Picking a formula swaps in that formula's rows, cloned from the
//     <template data-dp-formula="id"> the page rendered for it (on edit, the
//     run's own saved rows when the formula it was booked from is picked
//     again -- <template data-dp-saved>).
//   * Each row's estimate is the formula quantity x Quantity produced; it is
//     text, not a field. Actual used starts equal to it and follows it while
//     the two are the same, so changing the quantity before typing any actual
//     moves both; once an actual differs it is left as typed.
//   * Costs are at the row's rate; the totals are the raw materials (estimated
//     and actual), the operation cost (the formula's, x quantity) and their sum.
//   * In stock turns red where the run's Actual used of a material (summed
//     over its rows) is more than the material has, with a line above the
//     table saying so. A warning only: the save still goes through, as a sale
//     beyond stock does.
//
// The server works every figure out again on save (DailyProduction
// #apply_formula); this is only what the page shows while typing. Inert
// unless a form[data-daily-production-form] is on the page.
(function () {
  function all(sel, root) { return Array.prototype.slice.call((root || document).querySelectorAll(sel)); }

  function num(value) {
    var n = parseFloat(String(value == null ? '' : value).replace(/,/g, ''));
    return isNaN(n) ? 0 : n;
  }

  var moneyFmt = new Intl.NumberFormat('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  var qtyFmt = new Intl.NumberFormat('en-US', { maximumFractionDigits: 3 });
  function money(n) { return moneyFmt.format(n); }
  function qty(n) { return qtyFmt.format(n); }
  // What the Actual box is set to: no grouping, at most 3 decimals.
  function plain(n) { return String(Math.round(n * 1000) / 1000); }

  function tone(el, value) {
    if (!el) return;
    el.classList.toggle('dp-over', value > 0.0005);
    el.classList.toggle('dp-under', value < -0.0005);
  }

  function setText(root, sel, text) {
    var el = root.querySelector(sel);
    if (el) el.textContent = text;
    return el;
  }

  function init() {
    var form = document.querySelector('form[data-daily-production-form]');
    if (!form || form.dataset.dpBound === 'true') return;
    form.dataset.dpBound = 'true';

    var formula = form.querySelector('[data-dp-formula]');
    var quantity = form.querySelector('[data-dp-quantity]');
    var body = form.querySelector('[data-dp-rows]');
    var empty = form.querySelector('[data-dp-empty]');
    var page = form.closest('.crm-page') || document;
    var saved = form.querySelector('template[data-dp-saved]');
    // The operation cost of one unit, for the formula whose rows are showing.
    var unitOperation = 0;

    function units() { return num(quantity && quantity.value); }

    function estimateOf(row) { return num(row.dataset.unitQuantity) * units(); }

    // Actual used per material, over every row drawing on it.
    function checkStock() {
      var used = {};
      var rows = all('[data-dp-row][data-stock-key]', body);
      rows.forEach(function (row) {
        var input = row.querySelector('[data-dp-actual]');
        var key = row.dataset.stockKey;
        used[key] = (used[key] || 0) + num(input && input.value);
      });
      var short = {};
      rows.forEach(function (row) {
        var key = row.dataset.stockKey;
        var stock = num(row.dataset.stock);
        var over = used[key] - stock > 0.0005;
        var cell = row.querySelector('[data-dp-stock]');
        if (cell) {
          cell.classList.toggle('dp-over', over);
          cell.title = over ? 'Uses ' + qty(used[key]) + ', ' + qty(stock) + ' in stock' : '';
        }
        if (over) short[key] = row.querySelector('td').firstChild.textContent.trim();
      });
      var warning = form.querySelector('[data-dp-stock-warning]');
      if (warning) {
        var names = Object.keys(short).map(function (k) { return short[k]; });
        warning.hidden = names.length === 0;
        warning.textContent = names.length
          ? 'More than in stock: ' + names.join(', ') + '. Saving will take ' +
            (names.length === 1 ? 'its' : 'their') + ' stock below zero.'
          : '';
      }
    }

    function recalc() {
      var estimated = 0;
      var actual = 0;
      checkStock();
      all('[data-dp-row]', body).forEach(function (row) {
        var rate = num(row.dataset.costPrice);
        var est = estimateOf(row);
        var input = row.querySelector('[data-dp-actual]');
        var used = num(input && input.value);
        var estCost = Math.round(est * rate * 100) / 100;
        var usedCost = Math.round(used * rate * 100) / 100;
        estimated += estCost;
        actual += usedCost;

        setText(row, '[data-dp-estimated-qty]', qty(est));
        tone(setText(row, '[data-dp-variance-qty]', qty(used - est)), used - est);
        setText(row, '[data-dp-estimated-cost]', money(estCost));
        setText(row, '[data-dp-actual-cost]', money(usedCost));
      });

      var operation = Math.round(unitOperation * units() * 100) / 100;
      var total = actual + operation;
      var variance = actual - estimated;
      var perUnit = units() > 0 ? total / units() : 0;

      setText(form, '[data-dp-total="estimated"]', money(estimated));
      setText(form, '[data-dp-total="actual"]', money(actual));
      setText(form, '[data-dp-total="operation"]', money(operation));
      setText(form, '[data-dp-total="total"]', money(total));

      setText(page, '[data-dp-tile="estimated"]', money(estimated));
      setText(page, '[data-dp-tile="actual"]', money(actual));
      setText(page, '[data-dp-tile="operation"]', money(operation));
      setText(page, '[data-dp-tile="total"]', money(total));
      setText(page, '[data-dp-tile="unit"]', money(perUnit) + ' per unit');
      setText(page, '[data-dp-tile="variance"]',
        Math.abs(variance) < 0.005 ? 'as estimated'
          : money(Math.abs(variance)) + (variance > 0 ? ' over' : ' under') + ' estimate');
      var tile = page.querySelector('[data-dp-tile-tone]');
      if (tile) {
        tile.classList.toggle('crm-stat--rose', variance > 0.005);
        tile.classList.toggle('crm-stat--teal', variance <= 0.005);
      }
    }

    // Rows for the formula picked: its template, or the run's own saved rows
    // when it is the formula the run was booked from.
    function templateFor(id) {
      if (saved && saved.getAttribute('data-dp-saved') === String(id)) return saved;
      if (!id) return null;
      return form.querySelector('template[data-dp-formula="' + String(id).replace(/"/g, '') + '"]');
    }

    function loadFormula() {
      var tpl = templateFor(formula.value);
      body.innerHTML = '';
      unitOperation = tpl ? num(tpl.getAttribute('data-operation-cost')) : 0;
      if (tpl) body.appendChild(tpl.content.cloneNode(true));
      var fromSaved = tpl && tpl === saved;
      all('[data-dp-row]', body).forEach(function (row) {
        var input = row.querySelector('[data-dp-actual]');
        // A formula's template has no actuals yet: they start at the estimate.
        if (input && (!fromSaved || input.value === '')) input.value = plain(estimateOf(row));
      });
      if (empty) empty.hidden = body.querySelector('[data-dp-row]') !== null;
      recalc();
    }

    // The rows on the page at load are the run's (or the re-rendered form's):
    // take the operation cost from their formula without touching the rows.
    var current = templateFor(formula && formula.value);
    unitOperation = current ? num(current.getAttribute('data-operation-cost')) : 0;
    // The estimate before this quantity change, so actuals still equal to it
    // can follow it.
    var lastUnits = units();

    if (formula) formula.addEventListener('change', loadFormula);

    if (quantity) {
      quantity.addEventListener('input', function () {
        all('[data-dp-row]', body).forEach(function (row) {
          var input = row.querySelector('[data-dp-actual]');
          if (!input) return;
          var before = num(row.dataset.unitQuantity) * lastUnits;
          if (input.value === '' || Math.abs(num(input.value) - before) < 0.0005) {
            input.value = plain(estimateOf(row));
          }
        });
        lastUnits = units();
        recalc();
      });
    }

    body.addEventListener('input', function (e) {
      if (e.target.matches('[data-dp-actual]')) recalc();
    });

    recalc();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
