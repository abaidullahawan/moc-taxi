// What each line of a sale / purchase return may still take back: what the
// party was sold -- or what was bought from them -- less what came back
// already, and, for a return made from an invoice, what that invoice carried;
// a purchase return no more than is in stock, party or no party yet.
// Shown on the line's Qty label ("max 3") and held against the quantity as it
// is typed: past it, the line says why under the field and the save is held
// (setCustomValidity), as billing_totals.js's checkLineLimit does for a price
// below cost.
//
// The figures are ReturnLimit's, asked of the server (ReturnLimitLookup), and
// the save is checked the same way (VoucherReturnLimit), so a request that
// skips this is still refused. Several lines of one product share its limit.
// An edit may keep what the return held as saved (`held`), even past a limit,
// as the save allows.
//
// Inert unless the form carries [data-return-limit] (the shared voucher form
// renders it for sale and purchase returns only).
(function () {
  var EPS = 1e-6;
  // { context => { key => limit } }; context is party|invoice|voucher.
  var cache = {};
  var asked = {};
  var timer = null;
  var observer = null;

  function all(sel, root) { return Array.prototype.slice.call((root || document).querySelectorAll(sel)); }
  function num0(v) { return parseFloat(v) || 0; }
  function fmtQty(n) { return String(Math.round(n * 100) / 100); }

  function config() {
    var box = document.querySelector('[data-return-limit]');
    if (!box) return null;
    var form = box.closest('form');
    var field = function (name) {
      var el = form && form.querySelector('[name="' + name + '"]');
      return el ? el.value : '';
    };
    var cfg = {
      form: form,
      url: box.getAttribute('data-url'),
      voucher: box.getAttribute('data-voucher-id') || '',
      party: field(box.getAttribute('data-party-field')),
      source: field(box.getAttribute('data-source-field')),
      // The voucher's branch (shared/_branch_field): a purchase return is
      // held to that branch's stock.
      branch: (function () {
        var sel = form && form.querySelector('select[data-branch-select]');
        return sel ? sel.value : '';
      })(),
      verb: box.getAttribute('data-verb') || 'sold',
      // "returned" on a return, "claimed damaged" on a Damage / Settlement.
      action: box.getAttribute('data-action') || 'returned'
    };
    cfg.context = [cfg.party, cfg.source, cfg.voucher, cfg.branch].join('|');
    return cfg;
  }

  // Lines that count: not removed (cocoon hides a removed row and ticks its
  // _destroy), not inside a hidden section, and not an invoice line left
  // unticked (billing_totals.js, "Lines picked from the invoice") -- which,
  // +withUnticked+, is still shown its max.
  function liveRows(form, withUnticked) {
    return all('[data-line-row]', form).filter(function (row) {
      if (row.hidden || row.closest('[hidden]') || row.style.display === 'none') return false;
      if (!withUnticked && row.hasAttribute('data-line-skipped')) return false;
      var destroy = row.querySelector('input[name*="_destroy"]');
      return !(destroy && (destroy.value === '1' || destroy.value === 'true'));
    });
  }

  // "product_id:12" / "item_id:5", as ReturnLimit.parse_key reads it.
  function rowKey(row) {
    var product = row.querySelector('select[name$="[product_id]"]');
    if (product && product.value) return 'product_id:' + product.value;
    var item = row.querySelector('select[name$="[item_id]"]');
    if (item && item.value) return 'item_id:' + item.value;
    return null;
  }

  // Ask for the keys not known yet for this party and invoice, then check.
  function refresh() {
    var cfg = config();
    if (!cfg) return;
    check(cfg);
    // Asked with no party too: a purchase return is held to stock regardless.
    if (!cfg.url) return;

    var known = cache[cfg.context] = cache[cfg.context] || {};
    var pending = asked[cfg.context] = asked[cfg.context] || {};
    var missing = [];
    liveRows(cfg.form, true).forEach(function (row) {
      var key = rowKey(row);
      if (key && !known[key] && !pending[key] && missing.indexOf(key) === -1) missing.push(key);
    });
    if (!missing.length) return;

    var params = new URLSearchParams({ sys_user_id: cfg.party, source_id: cfg.source, voucher_id: cfg.voucher,
                                       branch_id: cfg.branch });
    missing.forEach(function (key) { params.append('keys[]', key); pending[key] = true; });
    fetch(cfg.url + '?' + params.toString(), {
      credentials: 'same-origin',
      headers: { 'Accept': 'application/json', 'X-Requested-With': 'XMLHttpRequest' }
    }).then(function (r) { return r.ok ? r.json() : Promise.reject(r.status); })
      .then(function (result) {
        Object.keys(result.limits || {}).forEach(function (key) { known[key] = result.limits[key]; });
      })
      .catch(function () { /* no limit shown; the save still checks */ })
      .then(function () {
        missing.forEach(function (key) { delete pending[key]; });
        check(config());
      });
  }

  // Mark every line against what is known: the "max" on its label, and the
  // reason under its Qty when the lines of its product take back more.
  function check(cfg) {
    if (!cfg) return;
    var known = cache[cfg.context] || {};
    var rows = liveRows(cfg.form);
    var shown = liveRows(cfg.form, true);
    var totals = {};
    var count = {};
    rows.forEach(function (row) {
      var key = rowKey(row);
      var qty = row.querySelector('.quantity-price');
      if (!key || !qty) return;
      totals[key] = (totals[key] || 0) + num0(qty.value);
      count[key] = (count[key] || 0) + 1;
    });

    all('[data-line-row]', cfg.form).forEach(function (row) {
      var qty = row.querySelector('.quantity-price');
      if (!qty) return;
      var key = shown.indexOf(row) === -1 ? null : rowKey(row);
      var limit = key && known[key];
      var msg = '';
      if (limit && rows.indexOf(row) !== -1) {
        var total = totals[key];
        if (total > limit.returnable + EPS && total > num0(limit.held) + EPS) {
          if (limit.stock) {
            msg = limit.returnable <= EPS ? 'None in stock' + (cfg.action === 'returned' ? ' to return.' : '.')
              : 'Only ' + fmtQty(limit.returnable) + ' in stock' + (count[key] > 1 ? ' across these lines' : '') + '.';
          } else if (limit.out <= EPS) {
            msg = 'None ' + cfg.verb + ' ' + limit.where + '.';
          } else if (limit.returnable <= EPS) {
            msg = 'Nothing left to ' + (cfg.action === 'returned' ? 'return' : 'claim damaged') +
                  ' (' + limit.basis + ').';
          } else {
            msg = 'Only ' + fmtQty(limit.returnable) + ' can be ' + cfg.action +
                  (count[key] > 1 ? ' across these lines' : '') + ' (' + limit.basis + ').';
          }
        }
      }
      mark(qty, limit, msg);
    });
  }

  function mark(qty, limit, msg) {
    var field = qty.closest('.crm-line-field') || qty.parentNode;
    var label = field.querySelector('.crm-line-label');
    var max = label && label.querySelector('[data-return-max]');
    var maxText = limit ? ' · max ' + fmtQty(Math.max(limit.returnable, num0(limit.held))) : '';
    if (label && !max && maxText) {
      max = document.createElement('span');
      max.setAttribute('data-return-max', '');
      label.appendChild(max);
    }
    if (max && max.textContent !== maxText) max.textContent = maxText;
    var title = limit ? limit.basis.charAt(0).toUpperCase() + limit.basis.slice(1) : '';
    if (qty.title !== title) qty.title = title;

    // Only the validity this file set is cleared: checkLineLimit owns the rest.
    if (msg) {
      if (qty.validationMessage !== msg) qty.setCustomValidity(msg);
      qty.dataset.returnLimited = '1';
      qty.classList.add('is-invalid');
    } else if (qty.dataset.returnLimited) {
      qty.setCustomValidity('');
      delete qty.dataset.returnLimited;
      qty.classList.toggle('is-invalid', !qty.validity.valid);
    }

    // Its own note, not checkLineLimit's .crm-line-error, so neither one
    // clears what the other says.
    var note = field.querySelector('.crm-line-return-error');
    if (msg && !note) {
      note = document.createElement('span');
      note.className = 'crm-line-return-error';
      note.setAttribute('role', 'alert');
      field.appendChild(note);
    }
    if (note) {
      if (note.textContent !== msg) note.textContent = msg;
      note.hidden = !msg;
    }
  }

  function soon() {
    window.clearTimeout(timer);
    timer = window.setTimeout(refresh, 60);
  }

  // The billing code sets a line's quantity itself (1 on a product pick) and
  // rewrites the bill total whenever the lines change, so the total is
  // watched to check again after it.
  function watchTotals() {
    if (observer) observer.disconnect();
    if (!document.querySelector('[data-return-limit]')) return;
    observer = new MutationObserver(soon);
    all('.purchase_sale_detail_total_bill').forEach(function (el) {
      observer.observe(el, { childList: true, characterData: true, subtree: true });
    });
  }

  // Typing in Qty: checked at once. After billing_totals.js's own input
  // handler (registered first), whose checkLineLimit clears the field's
  // custom validity.
  document.addEventListener('input', function (e) {
    if (e.target.matches && e.target.matches('[data-line-row] .quantity-price')) check(config());
  });

  // A line's product or item, the party, or the invoice changing asks for its
  // limits. The invoice is fixed on a return; a Damage / Settlement picks it
  // in its "Against invoice" field.
  document.addEventListener('change', function (e) {
    if (!e.target.matches) return;
    var box = document.querySelector('[data-return-limit]');
    var source = box && box.getAttribute('data-source-field');
    if (e.target.matches('[data-line-row] select[name$="[product_id]"], [data-line-row] select[name$="[item_id]"]') ||
        e.target.matches('select[name$="[sys_user_id]"]') || e.target.matches('select[data-branch-select]') ||
        (source && e.target.getAttribute('name') === source)) {
      soon();
    }
  });

  // An invoice line ticked or unticked takes or frees what it holds.
  document.addEventListener('line-pick:change', soon);

  // Removing a line frees what it took. crm_scaffold.js removes the row on the
  // same click, so check once that handler has run. Save checks again first,
  // in case a figure was set without an event.
  document.addEventListener('click', function (e) {
    if (!e.target.closest || !document.querySelector('[data-return-limit]')) return;
    if (e.target.closest('[data-line-row] .remove_fields')) window.setTimeout(refresh, 0);
    if (e.target.closest('input[type="submit"], button[type="submit"]')) check(config());
  }, true);

  function prime() {
    watchTotals();
    refresh();
  }
  document.addEventListener('turbolinks:load', prime);
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', prime);
  } else {
    prime();
  }
})();
