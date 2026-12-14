/*
 * Kiln daily-book forms — Pathair (moulding), Khakar (carrying, from a
 * Pathair book or from the yard) and Nakasi (unloading).
 *
 * These forms compute the wage and quantity fields the server saves. The
 * arithmetic lived in app/assets/javascripts/common.js as jQuery functions
 * called from inline onchange/onkeyup attributes:
 *
 *   daily_book_update()               Pathair           -> pathair()
 *   daily_book_khakar_update()        Khakar from book  -> khakar()
 *   daily_book_khakar_stock_update()  Khakar from yard  -> khakar()
 *   cal_product_quantity()            Nakasi            -> nakasi()
 *   paakiRate / daily_*_rate          "apply to all"    -> [data-kiln-apply]
 *   set_khakar_info()                 staff wage lookup -> [data-kiln-staff]
 *   rohraQuantity()                   stock after rohra -> stockLeft()
 *
 * common.js reaches a page only through application.js, i.e. the Bootstrap
 * shell, so on the Tailwind shell those forms had no arithmetic at all. That
 * is not cosmetic: every computed field (wages, set-down quantity, what is
 * left on the ground) is a hidden input the server saves, rendered as 0.00
 * and filled in by this code. Without it a saved book records zero wages.
 *
 * The formulas are ported unchanged, rounding included — the figures a
 * crew is paid on must not move because the page was redesigned. What is
 * new: every form recalculates once on load. The old Khakar-from-yard edit
 * form never did, so saving it untouched wrote its rows' zeroed hidden
 * fields over the real figures.
 *
 * Markup contract (see the daily_books views):
 *   form[data-kiln-form="pathair|khakar|khakar-stock|nakasi"]
 *   tr[data-kiln-row]                  one crew member's line
 *   [data-k="<role>"]                  an input the formula reads or writes
 *   [data-show="<role>"]               a cell that displays a computed value
 *   [data-kiln-total="<key>"]          a running total (tiles and footers)
 *   [data-kiln-apply="<role>"]         "rate for everyone" input
 *   [data-kiln-kat]                    Khakar kat % (share lost in carrying)
 *   [data-kiln-staff]                  carrier select; fetches their rate
 *   [data-kiln-stock]                  stock-left readout (data-rp, data-stock)
 *
 * Vanilla DOM only: jQuery is not loaded on this shell.
 */
(function () {
  'use strict';

  function num(el) {
    if (!el) return 0;
    var v = Number(el.value);
    return isNaN(v) ? 0 : v;
  }

  // parseFloat-based "has the user entered anything", matching the old
  // `!isNaN(parseFloat(x.value))` guards: blank rows are skipped, not zeroed.
  function filled(el) {
    return !!el && !isNaN(parseFloat(el.value));
  }

  function fmt(n, dp) {
    return Number(n).toLocaleString(undefined, {
      minimumFractionDigits: dp || 0, maximumFractionDigits: dp || 0
    });
  }

  function rows(form) {
    return Array.prototype.filter.call(form.querySelectorAll('[data-kiln-row]'), function (row) {
      // A row cocoon has removed is flagged for destroy; it no longer counts.
      var destroy = row.querySelector('input[name$="[_destroy]"]');
      return !(destroy && (destroy.value === '1' || destroy.value === 'true'));
    });
  }

  function k(row, role) { return row.querySelector('[data-k="' + role + '"]'); }

  function show(row, role, text) {
    var el = row.querySelector('[data-show="' + role + '"]');
    if (el) el.textContent = text;
  }

  function total(form, key, value, dp) {
    var page = form.closest('.crm-page') || document;
    page.querySelectorAll('[data-kiln-total="' + key + '"]').forEach(function (el) {
      el.textContent = fmt(value, dp);
    });
  }

  // --- Pathair (daily_book_update) --------------------------------------
  function pathair(form) {
    var t = { raw: 0, qty: 0, wast: 0, ready: 0, debit: 0, amount: 0 };
    rows(form).forEach(function (row) {
      var raw = k(row, 'raw'), qty = k(row, 'qty');
      if (!filled(raw) && !filled(qty)) return;

      var rawQ = num(raw), q = num(qty), wast = num(k(row, 'wast'));
      var debit = rawQ * num(k(row, 'raw-rate'));
      var amount = q * num(k(row, 'rate'));
      var gift = rawQ * num(k(row, 'gift-rate'));
      var covQ = q === 0 ? rawQ : q;
      var cov = covQ * num(k(row, 'cov-rate'));

      // What the old code wrote, field for field. Note remaining = quantity,
      // not quantity - wast: that is how Khakar has always been offered the
      // book, and changing it would change what carriers are booked against.
      set(k(row, 'remaining'), q);
      set(k(row, 'debit'), debit.toFixed(0));
      set(k(row, 'amount'), amount.toFixed(0));
      set(k(row, 'gift-pay'), gift.toFixed(0));
      set(k(row, 'cov-pay'), cov.toFixed(0));
      show(row, 'ready', fmt(q - wast));
      show(row, 'amount', fmt(amount));

      t.raw += rawQ; t.qty += q; t.wast += wast; t.ready += q - wast;
      t.debit += debit; t.amount += amount;
    });
    total(form, 'qty', t.qty);
    total(form, 'wast', t.wast);
    total(form, 'ready', t.ready);
    total(form, 'amount', t.amount);
    total(form, 'wast-pct', t.qty ? (t.wast / t.qty) * 100 : 0, 1);
  }

  // --- Khakar (daily_book_khakar_update / _stock_update) ---------------
  function khakar(form) {
    var kat = num(form.querySelector('[data-kiln-kat]'));
    // Factory tenants enter rates per brick; batha enters them per thousand.
    var perThousand = form.getAttribute('data-kiln-per-thousand') !== 'false';
    var t = { available: 0, qty: 0, kat: 0, wast: 0, setdown: 0, left: 0, debit: 0, credit: 0 };

    rows(form).forEach(function (row) {
      var qty = k(row, 'qty');
      if (!filled(qty)) return;

      var q = num(qty), wast = num(k(row, 'wast'));
      var dr = num(k(row, 'raw-rate')), cr = num(k(row, 'rate'));
      if (perThousand) { dr = dr / 1000; cr = cr / 1000; }

      var katQ = q / 100 * kat;
      var setdown = q - katQ - wast;
      var debit = dr * setdown, credit = cr * setdown;

      set(k(row, 'setdown'), setdown.toFixed(0));
      set(k(row, 'debit'), debit.toFixed(0));
      set(k(row, 'credit'), credit.toFixed(0));
      show(row, 'kat', fmt(katQ));
      show(row, 'setdown', fmt(setdown));
      show(row, 'credit', fmt(credit));

      // Collected from a Pathair book: what that book has left afterwards.
      var avail = row.getAttribute('data-available');
      if (avail !== null) {
        var left = Number(avail) - q;
        set(k(row, 'left'), left.toFixed(0));
        show(row, 'left', fmt(left));
        qty.setCustomValidity(left < 0 ? 'More than is on the ground (' + fmt(avail) + ').' : '');
        row.classList.toggle('is-over', left < 0);
        t.available += Number(avail);
        t.left += left;
      }

      t.qty += q; t.kat += katQ; t.wast += wast; t.setdown += setdown;
      t.debit += debit; t.credit += credit;
    });

    total(form, 'available', t.available);
    total(form, 'qty', t.qty);
    total(form, 'kat', t.kat);
    total(form, 'wast', t.wast);
    total(form, 'setdown', t.setdown);
    total(form, 'left', t.left);
    total(form, 'debit', t.debit);
    total(form, 'credit', t.credit);
    stockLeft(form, function (rp) {
      // Yard stock drawn by this book, per item.
      var used = 0;
      rows(form).forEach(function (row) {
        var sel = k(row, 'item');
        if (sel && String(sel.value) === String(rp)) used += num(k(row, 'qty'));
      });
      return used;
    });
  }

  // --- Nakasi (cal_product_quantity) -------------------------------------
  function nakasi(form) {
    var cols = {}, t = { qty: 0, debit: 0, credit: 0 };
    rows(form).forEach(function (row) {
      var count = 0;
      row.querySelectorAll('[data-k="grade"]').forEach(function (inp) {
        var v = num(inp);
        count += v;
        var pid = inp.getAttribute('data-product');
        cols[pid] = (cols[pid] || 0) + v;
      });
      // Same expression the old code used: (count/1000)*(rate*1000).
      var debit = ((Number(count.toFixed(0)) / 1000) * (num(k(row, 'raw-rate')) * 1000)).toFixed(2);
      var credit = ((Number(count.toFixed(0)) / 1000) * (num(k(row, 'rate')) * 1000)).toFixed(2);
      set(k(row, 'debit'), debit);
      set(k(row, 'amount'), credit);
      show(row, 'count', fmt(count));
      show(row, 'amount', fmt(Number(credit)));
      t.qty += count; t.debit += Number(debit); t.credit += Number(credit);
    });
    Object.keys(cols).forEach(function (pid) { total(form, 'grade-' + pid, cols[pid]); });
    total(form, 'qty', t.qty);
    total(form, 'amount', t.credit);

    var rohra = 0;
    form.querySelectorAll('[data-kiln-rohra]').forEach(function (inp) { rohra += num(inp); });
    total(form, 'rohra', rohra);
    total(form, 'out', t.qty + rohra);

    stockLeft(form, function (rp) {
      var used = 0;
      form.querySelectorAll('[data-kiln-rohra][data-rp="' + rp + '"]').forEach(function (inp) { used += num(inp); });
      form.querySelectorAll('[data-k="grade"][data-rp="' + rp + '"]').forEach(function (inp) { used += num(inp); });
      return used;
    });
  }

  // Stock left after this book, per raw product. `data-stock` is the balance
  // as saved; on an edit form that balance already has this book taken out,
  // so what the book drew when the page loaded is added back first.
  function stockLeft(form, usedFor) {
    var page = form.closest('.crm-page') || document;
    page.querySelectorAll('[data-kiln-stock]').forEach(function (el) {
      var rp = el.getAttribute('data-rp');
      var used = usedFor(rp);
      if (!el.hasAttribute('data-initial')) el.setAttribute('data-initial', String(used));
      var left = Number(el.getAttribute('data-stock')) + Number(el.getAttribute('data-initial')) - used;
      el.textContent = fmt(left);
      el.classList.toggle('dbk-neg', left < 0);
    });
  }

  function set(el, value) { if (el) el.value = value; }

  var CALC = { pathair: pathair, khakar: khakar, 'khakar-stock': khakar, nakasi: nakasi };

  function recalc(form) {
    var fn = CALC[form.getAttribute('data-kiln-form')];
    if (fn) fn(form);
  }

  // A carrier's rate comes from their staff record (set_khakar_info). Batha
  // stores it per brick and the form works per thousand, hence * 1000.
  function loadStaffRate(select) {
    var form = select.closest('[data-kiln-form]');
    var row = select.closest('[data-kiln-row]');
    if (!select.value || !row) return;
    fetch('/staffs/' + encodeURIComponent(select.value) + '/salary_info.json', {
      headers: { Accept: 'application/json' }, credentials: 'same-origin'
    })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (data) {
        if (!data) return;
        if (form.getAttribute('data-kiln-per-thousand') !== 'false') {
          set(k(row, 'rate'), Number(data.wage_rate || 0) * 1000);
        }
        recalc(form);
      })
      .catch(function () {});
  }

  function boot() {
    var forms = document.querySelectorAll('form[data-kiln-form]');
    if (!forms.length) return;

    document.addEventListener('input', function (e) {
      var form = e.target.closest && e.target.closest('form[data-kiln-form]');
      if (!form) return;

      // "Rate for everyone": copy into every row's matching field first.
      var apply = e.target.getAttribute('data-kiln-apply');
      if (apply) {
        rows(form).forEach(function (row) {
          // Hidden rows are lines with nothing to book (a moulder with
          // nothing left on the ground). Giving them a carrier would save an
          // empty load for each: nested attributes only skip rows WITHOUT one.
          if (row.hidden) return;
          var target = k(row, apply);
          set(target, e.target.value);
          // A carrier chosen for everyone brings each row that carrier's
          // rate, exactly as choosing them row by row does.
          if (target && target.hasAttribute('data-kiln-staff')) loadStaffRate(target);
        });
      }
      recalc(form);
    });

    document.addEventListener('change', function (e) {
      var form = e.target.closest && e.target.closest('form[data-kiln-form]');
      if (!form) return;
      if (e.target.hasAttribute('data-kiln-staff')) loadStaffRate(e.target);

      // Pick-up date drives the (hidden) book date on the yard form.
      var sync = e.target.getAttribute('data-kiln-sync');
      if (sync) {
        var target = form.querySelector(sync);
        if (target) target.value = e.target.value;
      }
      recalc(form);
    });

    // Rows added or removed through crm_scaffold's cocoon replacement.
    document.addEventListener('click', function (e) {
      if (!e.target.closest || !e.target.closest('.add_fields, .remove_fields')) return;
      var form = e.target.closest('form[data-kiln-form]');
      if (form) setTimeout(function () { recalc(form); }, 0);
    });

    // Number inputs change value on wheel-scroll over them, which silently
    // edited a crew member's count while the user scrolled the table.
    // (hover.js did this on the Bootstrap shell.)
    document.addEventListener('wheel', function (e) {
      if (e.target.matches && e.target.matches('form[data-kiln-form] input[type=number]') &&
          document.activeElement === e.target) {
        e.target.blur();
      }
    }, { passive: true });

    forms.forEach(recalc);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot);
  } else {
    boot();
  }
})();
