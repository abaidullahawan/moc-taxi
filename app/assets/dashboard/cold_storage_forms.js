/*
 * Cold-storage document forms — gate entry, storage receipt, gate pass and
 * storage issue (v2/coldstorage/shared/_crm_form and each document's
 * partials/_crm_line_fields).
 *
 * Ported from the jQuery the Bootstrap forms carried inline
 * (shared/_form_shell, shared/_lot_cascade and the line partials); none of
 * jQuery, Chosen or cocoon's jQuery events load on the Tailwind shell.
 *
 *   running stock total              [data-cs-qty] -> [data-cs-stock-total]
 *   stock_qty -> quantity twin       [data-cs-twin] -> [data-cs-twin-of]
 *   wage per unit <-> total          [data-cs-wage-rate] / [data-cs-wage-total]
 *   remaining bill                   [data-cs-bill] - [data-cs-paid]
 *   party balance                    [data-cs-party] -> [data-cs-party-balance]
 *   add N lots at once               [data-cs-add-count] clicks [data-cs-add]
 *   duplicate challan (gate entry)   [data-cs-dup] -> [data-cs-dup-warning]
 *   lot cascade (outward forms)      party -> [data-cs-lot=product|marka|challan]
 *                                    -> [data-cs-available]; over-issue check
 *
 * Rows are added and removed by crm_scaffold.js (initNestedFields), which
 * fires no event; a MutationObserver on the rows body picks both up.
 *
 * Vanilla DOM only.
 */
(function () {
  'use strict';

  function num(v) { var n = parseFloat(v); return isNaN(n) ? 0 : n; }
  function fmt(n) { return Number(n).toLocaleString(undefined, { maximumFractionDigits: 2 }); }
  function toast(msg, kind) { if (window.crmToast) window.crmToast(msg, kind || 'bad'); else window.alert(msg); }

  function live(form) {
    return Array.prototype.filter.call(form.querySelectorAll('[data-cs-line]'), function (row) {
      var d = row.querySelector('input[name$="[_destroy]"]');
      return !row.hidden && !(d && (d.value === '1' || d.value === 'true'));
    });
  }

  function getJSON(url, params) {
    var q = new URLSearchParams();
    Object.keys(params).forEach(function (k) { if (params[k] != null && params[k] !== '') q.append(k, params[k]); });
    return fetch(url + (url.indexOf('?') === -1 ? '?' : '&') + q.toString(), {
      credentials: 'same-origin', headers: { 'Accept': 'application/json' }
    }).then(function (r) { return r.ok ? r.json() : Promise.reject(r.status); });
  }

  // Replace a select's options, keeping the current value if still offered.
  // `quiet` stops the cascade reacting to its own refill; the change event
  // still fires so the crm select widget repaints its label.
  function fill(select, rows, blank, value, label) {
    if (!select || select.disabled) return;
    var keep = select.value;
    select.innerHTML = '';
    select.appendChild(new Option(blank, ''));
    rows.forEach(function (r) { select.appendChild(new Option(label(r), value(r))); });
    if (keep && Array.prototype.some.call(select.options, function (o) { return o.value === keep; })) select.value = keep;
    select.dataset.csQuiet = '1';
    select.dispatchEvent(new Event('change', { bubbles: true }));
    delete select.dataset.csQuiet;
  }

  function setup(form) {
    if (form.dataset.csReady) return;
    form.dataset.csReady = '1';
    var party = form.querySelector('[data-cs-party]');

    // --- totals ---------------------------------------------------------------
    function stockTotal() {
      return live(form).reduce(function (t, row) {
        var q = row.querySelector('[data-cs-qty]');
        return t + (q ? num(q.value) : 0);
      }, 0);
    }

    function recalc() {
      var total = stockTotal();
      form.querySelectorAll('[data-cs-stock-total]').forEach(function (el) { el.textContent = fmt(total); });
      // A per-unit wage re-applies when the lots change under it.
      form.querySelectorAll('[data-cs-wage-rate]').forEach(function (rate) {
        if (rate.value === '' || total <= 0) return;
        var tot = form.querySelector('[data-cs-wage-total="' + rate.dataset.csWageRate + '"]');
        if (tot) tot.value = Math.round(num(rate.value) * total * 100) / 100;
      });
    }

    function remaining() {
      var bill = form.querySelector('[data-cs-bill]');
      var paid = form.querySelector('[data-cs-paid]');
      var out = form.querySelector('[data-cs-remaining]');
      if (!bill || !out) return;
      var r = num(bill.value) - num(paid && paid.value);
      out.textContent = fmt(r);
      out.classList.toggle('cs-due', r > 0);
      out.classList.toggle('cs-over', r < 0);
    }

    function balance() {
      var out = form.querySelector('[data-cs-party-balance]');
      if (!out || !party) return;
      if (!party.value) { out.textContent = '—'; return; }
      getJSON('/sys_users/sys_user_balance.json', { sys_user_id: party.value })
        .then(function (d) { out.textContent = fmt(d.balance || 0); })
        .catch(function () { out.textContent = '—'; });
    }

    // Seed the per-unit boxes from saved totals.
    (function seedRates() {
      var total = stockTotal();
      form.querySelectorAll('[data-cs-wage-total]').forEach(function (tot) {
        var rate = form.querySelector('[data-cs-wage-rate="' + tot.dataset.csWageTotal + '"]');
        if (rate && total > 0 && num(tot.value) > 0) rate.value = (num(tot.value) / total).toFixed(2);
      });
    })();

    // --- lot cascade (outward forms) ---------------------------------------------
    var cascade = form.hasAttribute('data-cs-cascade');
    var optionsUrl = form.dataset.csOptionsUrl;
    var stockUrl = form.dataset.csStockUrl;
    var blockOver = form.hasAttribute('data-cs-block-over');

    function lot(row, step) { return row.querySelector('[data-cs-lot="' + step + '"]'); }

    function loadProducts(row) {
      if (!cascade || !party || !party.value) return;
      getJSON(optionsUrl, { step: 'products', party_id: party.value }).then(function (rows) {
        fill(lot(row, 'product'), rows, 'Product…', function (p) { return p.id; },
             function (p) { return p.code ? p.title + ' · ' + p.code : p.title; });
      }).catch(function () {});
    }

    // Markas and challans arrive as plain values, or [value, "(received date)"]
    // so two same-numbered lots can be told apart.
    function valueOf(v) { return Array.isArray(v) ? v[0] : v; }
    function labelOf(v) { return Array.isArray(v) ? v.join(' ') : v; }

    function loadMarkas(row) {
      var product = lot(row, 'product');
      if (!party || !party.value || !product || !product.value) return;
      getJSON(optionsUrl, { step: 'markas', party_id: party.value, product_id: product.value }).then(function (rows) {
        fill(lot(row, 'marka'), rows, 'Marka', valueOf, labelOf);
      }).catch(function () {});
    }

    function loadChallans(row) {
      var product = lot(row, 'product'), marka = lot(row, 'marka');
      if (!party || !party.value || !product || !product.value || !marka || !marka.value) return;
      getJSON(optionsUrl, { step: 'challans', party_id: party.value, product_id: product.value, marka_id: marka.value })
        .then(function (rows) { fill(lot(row, 'challan'), rows, 'Challan', valueOf, labelOf); })
        .catch(function () {});
    }

    function loadStock(row) {
      var product = lot(row, 'product');
      var out = row.querySelector('[data-cs-available]');
      if (!cascade || !party || !party.value || !product || !product.value) return Promise.resolve(null);
      return getJSON(stockUrl, {
        party_id: party.value, product_id: product.value,
        marka_no: lot(row, 'marka') && lot(row, 'marka').value,
        challan_no: lot(row, 'challan') && lot(row, 'challan').value
      }).then(function (d) {
        var available = num(d.stock);
        row.dataset.csAvailable = String(available);
        if (out) out.textContent = fmt(available);
        return available;
      }).catch(function () { return null; });
    }

    // The racked issue refuses more than the lot holds (legacy alerted and
    // cleared the field); both outwards store what is left.
    function checkQty(row) {
      var qty = row.querySelector('[data-cs-qty]');
      if (!qty || qty.value === '') return;
      loadStock(row).then(function (available) {
        if (available == null) return;
        var entered = num(qty.value);
        if (blockOver && qty.hasAttribute('data-cs-check-over') && entered > available) {
          toast('Only ' + fmt(available) + ' left in this lot — you cannot issue ' + fmt(entered) + '.');
          qty.value = '';
          twin(row);
        }
        var rem = row.querySelector('[data-cs-remaining]');
        if (rem) rem.value = qty.value === '' ? '' : Math.max(available - num(qty.value), 0);
        recalc();
      });
    }

    // --- duplicate challan (gate entry) -----------------------------------------
    var dupUrl = form.dataset.csDuplicateUrl;
    function checkDuplicate(row) {
      var warn = row.querySelector('[data-cs-dup-warning]');
      if (!dupUrl || !warn) return;
      var product = row.querySelector('select[data-cs-dup]');
      var marka = row.querySelector('input[name$="[marka]"]');
      var challan = row.querySelector('input[name$="[challan_no]"]');
      if (!party || !party.value || !product || !product.value || !challan || !challan.value) { warn.hidden = true; return; }
      getJSON(dupUrl, { party_id: party.value, product_id: product.value, marka_no: marka && marka.value, challan_no: challan.value })
        .then(function (d) { warn.hidden = !(d.duplicates && d.duplicates.length); })
        .catch(function () { warn.hidden = true; });
    }

    function twin(row) {
      row.querySelectorAll('[data-cs-twin]').forEach(function (src) {
        var dst = row.querySelector('[data-cs-twin-of="' + src.dataset.csTwin + '"]');
        if (dst) dst.value = src.value;
      });
    }

    // --- events ----------------------------------------------------------------
    form.addEventListener('input', function (e) {
      var t = e.target;
      if (t.matches('[data-cs-qty]')) { twin(t.closest('[data-cs-line]')); recalc(); }
      else if (t.matches('[data-cs-wage-rate]')) {
        var tot = form.querySelector('[data-cs-wage-total="' + t.dataset.csWageRate + '"]');
        if (tot) tot.value = Math.round(num(t.value) * stockTotal() * 100) / 100;
      } else if (t.matches('[data-cs-wage-total]')) {
        var rate = form.querySelector('[data-cs-wage-rate="' + t.dataset.csWageTotal + '"]');
        var total = stockTotal();
        if (rate) rate.value = total > 0 ? (num(t.value) / total).toFixed(2) : '';
      } else if (t.matches('[data-cs-bill], [data-cs-paid]')) remaining();
    });

    form.addEventListener('change', function (e) {
      var t = e.target;
      if (t.dataset.csQuiet) return;
      var row = t.closest('[data-cs-line]');
      if (t === party) {
        balance();
        if (cascade) live(form).forEach(function (r) { loadProducts(r); loadStock(r); });
        live(form).forEach(checkDuplicate);
        return;
      }
      if (!row) return;
      var step = t.getAttribute('data-cs-lot');
      if (step === 'product') { loadMarkas(row); loadStock(row); }
      else if (step === 'marka') { loadChallans(row); loadStock(row); }
      else if (step === 'challan') { loadStock(row); }
      else if (t.matches('[data-cs-qty]') && cascade) { checkQty(row); }
      if (t.matches('[data-cs-dup]')) checkDuplicate(row);
    });

    // "10" + Enter adds ten lots: stores book many identical lots at once.
    var count = form.querySelector('[data-cs-add-count]');
    var add = form.querySelector('[data-cs-add]');
    if (count && add) {
      count.addEventListener('keydown', function (e) {
        if (e.key !== 'Enter') return;
        e.preventDefault();
        var n = Math.min(parseInt(count.value, 10) || 0, 100);
        for (var i = 0; i < n; i++) add.click();
        count.value = '';
      });
    }

    // Rows added or removed by crm_scaffold: new rows get the party's lots.
    var body = form.querySelector('[data-cs-lines]');
    if (body && window.MutationObserver) {
      new MutationObserver(function (muts) {
        muts.forEach(function (m) {
          Array.prototype.forEach.call(m.addedNodes, function (n) {
            if (n.nodeType === 1 && n.matches('[data-cs-line]')) loadProducts(n);
          });
        });
        recalc();
      }).observe(body, { childList: true, subtree: true, attributes: true, attributeFilter: ['hidden'] });
    }

    // First paint: totals, remaining, balance, and what each existing lot
    // holds. The quantity twins are NOT rewritten here: an edit keeps each
    // line's saved quantity until its stock figure is actually changed.
    recalc();
    remaining();
    balance();
    if (cascade) live(form).forEach(function (r) { loadStock(r); });
  }

  function boot() {
    document.querySelectorAll('form[data-cs-form]').forEach(setup);
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
  else boot();
})();
