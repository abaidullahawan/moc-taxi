// The stock transfer form (stock_transfers/_form). Returns at once unless
// form#stock-transfer-form is on the page.
//
//   * Each product picker's hint is the From branch's stock; one with none
//     there is not listed (the line's own pick stays). The line's Stock
//     column is its pick's stock in From.
//   * To is never From: From's branch is greyed out in To, and picking the To
//     branch as From swaps the two.
//   * A product tracked by serial opens its line's Serials box. What the box
//     holds is checked with the server (stock_transfers/serial_check, the
//     save's own SerialStock check) once the keys stop (SERIAL_CHECK_PAUSE),
//     on Enter (a scanner), on leaving the box, when the line's product,
//     its quantity or the From branch changes, and on load. Every serial the line cannot
//     move is taken out of the box, the note under it naming each and why:
//     another product's, one never in stock, one in stock in another branch
//     or not in stock in From, one entered twice or already on another line,
//     and one past the line's quantity. Nothing refused stays in the box.
//   * As on a sale or purchase, a product (or raw item) goes on one line:
//     picked again on another, that picker goes back and the cursor goes to
//     the first line's Qty.
//   * As on a sale or purchase, a pick starts an empty Qty at 1, a pick on
//     the last line adds the next line (cursor to its product search), and
//     the empty line that leaves at the end is dropped on Move stock / Save.
//   * Move stock waits for the check of what was typed since the last one,
//     and goes on only if nothing was taken out. Then, under the field it is
//     about, what the save would refuse: a serial count that is not one per
//     unit, and (on a new transfer: an edit gives its own stock back first)
//     more of a product than From holds. Nothing is sent until it is fixed.
(function () {
  'use strict';

  var form = document.getElementById('stock-transfer-form');
  if (!form) return;

  var isNew = form.getAttribute('data-new-record') === 'true';
  var transferId = form.getAttribute('data-transfer-id') || '';
  var checkUrl = form.getAttribute('data-serial-check-url');
  // How long the box waits after the last key before checking what was
  // typed or pasted: a scanner types a whole serial well inside it.
  var SERIAL_CHECK_PAUSE = 800;
  var NONE = { taken: {}, owners: {}, unseen: {}, away: {} };

  function all(sel) { return Array.prototype.slice.call(form.querySelectorAll(sel)); }
  function fmt(n) { return String(Math.round(n * 100) / 100); }
  function plural(n, word) { return fmt(n) + ' ' + word + (Number(n) === 1 ? '' : 's'); }

  function fromSelect() { return form.querySelector('select[data-branch-select]'); }
  function fromBranch() { var s = fromSelect(); return s ? s.value : ''; }
  function fromName() {
    var s = fromSelect();
    return s && s.selectedIndex >= 0 ? s.options[s.selectedIndex].textContent.trim() : 'From';
  }

  function postJSON(url, params) {
    var meta = document.querySelector('meta[name="csrf-token"]');
    return fetch(url, {
      method: 'POST',
      credentials: 'same-origin',
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/x-www-form-urlencoded',
        'X-Requested-With': 'XMLHttpRequest',
        'X-CSRF-Token': meta ? meta.content : ''
      },
      body: new URLSearchParams(params).toString()
    }).then(function (r) { return r.ok ? r.json() : Promise.reject(r.status); });
  }

  // --- Stock hints and To ------------------------------------------------------

  function paint() {
    var branch = fromBranch();
    all('option[data-branch-stock]').forEach(function (o) {
      var stocks = {};
      try { stocks = JSON.parse(o.getAttribute('data-branch-stock')); } catch (e) { /* none */ }
      var n = Number(stocks[branch] || 0);
      o.setAttribute('data-hint', 'Stock ' + fmt(n));
      if (n <= 0) o.setAttribute('data-hint-tone', 'danger'); else o.removeAttribute('data-hint-tone');
      o.hidden = o.disabled = n <= 0 && !o.selected;
    });
    rows().forEach(showStock);
  }

  // The line's Stock column: its pick's stock in From (a raw item before a
  // product, as the save takes it), or a dash while nothing is picked.
  function showStock(row) {
    var out = row.querySelector('[data-transfer-stock]');
    if (!out) return;
    var pick = picked(row);
    var n = pick ? Number(pick.stocks[fromBranch()] || 0) : null;
    out.textContent = n === null ? '' : n.toLocaleString(undefined, { maximumFractionDigits: 2 });
    out.parentNode.title = n === null ? '' : 'Stock in ' + fromName();
  }

  var lastFrom = fromBranch();
  function guardTo() {
    var to = document.getElementById('stock_transfer_to_branch_id');
    if (!to) return;
    var from = fromBranch();
    Array.prototype.forEach.call(to.options, function (o) { o.disabled = o.value !== '' && o.value === from; });
    if (to.value === from) {
      var opts = Array.prototype.slice.call(to.options);
      var other = opts.find(function (o) { return o.value === lastFrom && o.value !== from; }) ||
                  opts.find(function (o) { return o.value !== '' && !o.disabled; });
      to.value = other ? other.value : '';
      to.dispatchEvent(new Event('change', { bubbles: true }));
    }
    lastFrom = from;
  }

  // --- Lines ---------------------------------------------------------------------

  // The lines that will post: a removed saved line is only hidden.
  function rows() { return all('[data-crm-nested-rows] .nested-fields').filter(function (r) { return !r.hidden; }); }
  function qtyField(row) { return row.querySelector('input[name$="[quantity]"]'); }
  function qtyOf(row) { var q = qtyField(row); return Number(q && q.value) || 0; }
  function productOf(row) { var s = row.querySelector('select[name$="[product_id]"]'); return s ? s.value : ''; }
  // The line's Serials box, while its product is tracked by serial.
  function serialBox(row) {
    var wrap = row.querySelector('[data-transfer-serials]');
    return wrap && !wrap.hidden ? wrap.querySelector('textarea') : null;
  }

  function toggleSerials(row) {
    var sel = row.querySelector('select[name$="[product_id]"]');
    var opt = sel && sel.options[sel.selectedIndex];
    var wrap = row.querySelector('[data-transfer-serials]');
    if (wrap) wrap.hidden = !(opt && opt.hasAttribute('data-serial'));
    updateCount(row);
  }

  // One per line, as entered (repeats kept, for the check to name).
  function serialLines(text) {
    return text.split(/\r?\n/).map(function (s) { return s.trim(); }).filter(Boolean);
  }
  // As the save counts them (WarrantySerials.serial_lines): a repeat once.
  function uniqueSerials(text) {
    var seen = {};
    return serialLines(text).filter(function (s) {
      var key = s.toUpperCase();
      if (seen[key]) return false;
      seen[key] = true;
      return true;
    });
  }

  function updateCount(row) {
    var out = row.querySelector('[data-serial-count]');
    var box = serialBox(row);
    if (!out) return;
    var have = box ? uniqueSerials(box.value).length : 0;
    var want = qtyOf(row);
    out.textContent = box && (have || want) ? '· ' + have + ' of ' + fmt(want) : '';
  }

  // A note under a field: 'error' is what stops the save (also drawn by the
  // server, _line_error), 'removed' what a check took out of the box.
  function setNote(field, kind, msg) {
    var holder = field.parentNode;
    var note = holder.querySelector('[data-line-note="' + kind + '"]');
    if (!msg) { if (note) note.remove(); return; }
    if (!note) {
      note = document.createElement('p');
      note.className = 'crm-field-note crm-field-note--warn';
      note.setAttribute('data-line-note', kind);
      note.setAttribute('role', 'alert');
      if (kind === 'removed') field.insertAdjacentElement('afterend', note); else holder.appendChild(note);
    }
    note.textContent = msg;
  }

  // --- Serial check --------------------------------------------------------------

  function group(map, key, serial) { (map[key] = map[key] || []).push(serial); }

  // Sort a box's lines: kept, each once in its order, or taken out -- refused
  // at the box's last check (row.serialFound), on another line, entered
  // twice, or past the line's quantity (the later ones go). refused says
  // which and why, '' when nothing.
  function sortSerials(row, lines) {
    var found = row.serialFound || NONE;
    var others = {};
    rows().forEach(function (r) {
      var b = r === row ? null : serialBox(r);
      if (b) serialLines(b.value).forEach(function (s) { others[s.toUpperCase()] = true; });
    });
    var qty = qtyOf(row);
    var seen = {}, kept = [], twice = [], elsewhere = [], used = [], unseen = [], over = [];
    var ofOther = {}, atBranch = {};
    lines.forEach(function (s) {
      var key = s.toUpperCase();
      if (seen[key]) { if (twice.indexOf(s) === -1) twice.push(s); return; }
      seen[key] = true;
      if (others[key]) { elsewhere.push(s); return; }
      if (found.owners[key]) { group(ofOther, found.owners[key], s); return; }
      if (found.unseen[key]) { unseen.push(s); return; }
      if (found.away[key]) { group(atBranch, found.away[key], s); return; }
      if (found.taken[key]) { used.push(s); return; }
      if (qty > 0 && kept.length >= qty) { over.push(s); return; }
      kept.push(s);
    });

    var parts = [];
    Object.keys(ofOther).forEach(function (owner) {
      parts.push('of ' + owner + ', not this product: ' + ofOther[owner].join(', '));
    });
    if (unseen.length) parts.push('not in stock — check the serial: ' + unseen.join(', '));
    Object.keys(atBranch).forEach(function (branch) {
      parts.push('in stock at ' + branch + ', not ' + fromName() + ': ' + atBranch[branch].join(', '));
    });
    if (used.length) parts.push('not in stock in ' + fromName() + ': ' + used.join(', '));
    if (elsewhere.length) parts.push('already on another line: ' + elsewhere.join(', '));
    if (twice.length) parts.push('entered twice: ' + twice.join(', '));
    if (over.length) parts.push('more than the ' + plural(qty, 'unit') + ' moving, raise the quantity first: ' + over.join(', '));
    return { kept: kept, refused: parts.join('; ') };
  }

  function readFound(result) {
    var found = { taken: {}, owners: {}, unseen: {}, away: {} };
    if (!result) return found;
    (result.taken || []).forEach(function (s) { found.taken[String(s).toUpperCase()] = true; });
    Object.keys(result.owners || {}).forEach(function (s) { found.owners[s.toUpperCase()] = result.owners[s]; });
    (result.unseen || []).forEach(function (s) { found.unseen[String(s).toUpperCase()] = true; });
    Object.keys(result.branches || {}).forEach(function (s) { found.away[s.toUpperCase()] = result.branches[s]; });
    return found;
  }

  // Check a line's box with the server, then take out what the line cannot
  // move and say under the box what went and why. That note goes once a
  // later check of a changed box finds nothing wrong, or the box is emptied.
  // Resolves to what was taken out ('' when nothing), once the box holds
  // what was checked (row.serialsChecked).
  function checkBox(row) {
    var box = serialBox(row);
    if (!box) return Promise.resolve('');
    window.clearTimeout(row.serialTimer);
    // One check at a time per box (a scanner sends an Enter per serial):
    // asked again while one is out, it runs once more when that one answers,
    // on what the box, the quantity and From are then.
    if (row.serialChecking) {
      row.serialAgain = true;
      return row.serialChecking;
    }
    var before = box.value;
    var lines = serialLines(before);
    var product = productOf(row);
    var ask = lines.length && product && checkUrl
      ? postJSON(checkUrl, { product_id: product, serials: lines.join('\n'), from_branch_id: fromBranch(), id: transferId })
          .catch(function () { return null; })
      : Promise.resolve(null);
    row.serialChecking = ask.then(function (result) {
      row.serialChecking = null;
      var again = row.serialAgain;
      row.serialAgain = false;
      // Typed into, or asked again, while the server was asked.
      if (again || box.value !== before) return checkBox(row);
      // A phone scanned by its IMEI 2 is checked, and kept, as its IMEI 1.
      var aliases = (result && result.aliases) || {};
      if (Object.keys(aliases).length) {
        lines = lines.map(function (s) { return aliases[s.toUpperCase()] || s; });
        box.value = lines.join('\n') + '\n';
        before = box.value;
      }
      row.serialFound = readFound(result);
      var sorted = sortSerials(row, lines);
      if (sorted.refused) {
        box.value = sorted.kept.length ? sorted.kept.join('\n') + '\n' : '';
        setNote(box, 'removed', 'Taken out — ' + sorted.refused + '.');
        row.serialsAfterTakeOut = box.value;
      } else if (row.serialsAfterTakeOut != null && box.value !== row.serialsAfterTakeOut) {
        setNote(box, 'removed', '');
        row.serialsAfterTakeOut = null;
      }
      row.serialsChecked = box.value;
      updateCount(row);
      return sorted.refused;
    });
    return row.serialChecking;
  }

  // The boxes holding what no check has seen yet.
  function uncheckedRows() {
    return rows().filter(function (row) {
      var box = serialBox(row);
      return box && serialLines(box.value).length > 0 && row.serialsChecked !== box.value;
    });
  }

  // --- Before it goes --------------------------------------------------------------

  function check() {
    var ok = true;
    var wanted = {};
    var stocked = [];
    rows().forEach(function (row) {
      var qf = qtyField(row);
      var qty = qtyOf(row);
      var box = serialBox(row);
      if (box) {
        var n = uniqueSerials(box.value).length;
        var msg = n !== qty ? plural(n, 'serial') + ' for ' + plural(qty, 'unit') + ' — one per unit.' : '';
        setNote(box, 'error', msg);
        if (msg) ok = false;
      }
      var pick = picked(row);
      if (isNew && pick && qf) {
        wanted[pick.key] = (wanted[pick.key] || 0) + qty;
        stocked.push({ field: qf, pick: pick });
      }
    });
    stocked.forEach(function (line) {
      var have = Number(line.pick.stocks[fromBranch()] || 0);
      var over = wanted[line.pick.key] > have + 1e-6;
      setNote(line.field, 'error', over ? 'Only ' + fmt(have) + ' in ' + fromName() + '.' : '');
      if (over) ok = false;
    });
    return ok;
  }

  // The line's pick, as the save takes it: a raw item before a product.
  function picked(row) {
    var item = row.querySelector('select[name$="[item_id]"]');
    var sel = item && item.value ? item : row.querySelector('select[name$="[product_id]"]');
    if (!sel || !sel.value) return null;
    var stocks = {};
    try { stocks = JSON.parse(sel.options[sel.selectedIndex].getAttribute('data-branch-stock')) || {}; } catch (e) { /* none */ }
    return { key: (sel === item ? 'item ' : 'product ') + sel.value, stocks: stocks };
  }

  function focusFirstNote() {
    var note = form.querySelector('[data-line-note]');
    var field = note && note.parentNode.querySelector('textarea, input:not([type="hidden"])');
    if (field) field.focus();
  }

  // --- One line per product ------------------------------------------------------

  // As on a sale or purchase (billing_totals lineAlreadyHas): a product, or a
  // raw item, goes on one line, and more of it is that line's quantity.
  // Picking one another line holds puts this picker back to what it held,
  // says which line has it, and puts the cursor in that line's Qty. The save
  // refuses the same (StockTransfer#each_product_on_one_line). Returns true
  // when the pick was refused.
  //
  // The picker's own previous value is kept in data-line-pick: by the time
  // change runs, the select already holds the new one.
  function lineAlreadyHas(select) {
    var field = /\[item_id\]$/.test(select.name) ? 'item_id' : 'product_id';
    var live = rows();
    var other = select.value && live.filter(function (r) {
      var s = r.querySelector('select[name$="[' + field + ']"]');
      return s && s !== select && s.value === select.value;
    })[0];
    if (!other) {
      select.dataset.linePick = select.value;
      return false;
    }

    var picked = select.options[select.selectedIndex];
    var title = picked ? picked.textContent.split('⟶')[0].trim() : 'This product';
    var previous = select.dataset.linePick;
    if (previous === undefined) {
      var saved = Array.prototype.filter.call(select.options, function (o) { return o.defaultSelected; })[0];
      previous = saved ? saved.value : '';
    }
    // No change event: the picker repaints itself once change is done
    // (crm_scaffold choose).
    select.value = previous;

    var message = title + ' is already on line ' + (live.indexOf(other) + 1) + ' — change the quantity there.';
    if (window.crmToast) window.crmToast(message, 'bad'); else window.alert(message);
    // After the picker takes the cursor back.
    window.setTimeout(function () {
      var qty = qtyField(other);
      if (qty) { qty.focus(); qty.select(); }
    }, 0);
    return true;
  }

  // --- Next line -------------------------------------------------------------------

  // As on a sale or purchase: a product (or raw item) picked on the last line
  // adds the next, empty one, so a transfer of many products never stops for
  // Add line, and the cursor goes to the new line's product search -- only if
  // it is still on the picker just used, so someone who has already moved on
  // keeps their place.
  function addNextLine(row, picker) {
    if (!picker.value || last() !== row) return;
    // After this change event: the picker closes and takes the cursor back
    // once its listeners are done (crm_scaffold choose).
    window.setTimeout(function () {
      var add = form.querySelector('a.add_fields');
      if (!add || last() !== row) return;
      var active = document.activeElement;
      var wrap = picker.closest('.crm-cs') || picker;
      var onPicker = !active || active === document.body || active === picker || wrap.contains(active);
      add.click();
      if (!onPicker) return;
      var sel = last().querySelector('select[name$="[product_id]"]');
      var cs = sel && sel.closest('.crm-cs');
      var target = (cs && cs.querySelector('.crm-cs-field')) || sel;
      if (!target) return;
      // .is-active draws the focus ring: :focus-visible does not match focus a
      // script sets after a mouse click (as billing_totals focusNextLine).
      target.classList.add('is-active');
      target.addEventListener('blur', function off() {
        target.classList.remove('is-active');
        target.removeEventListener('blur', off);
      });
      target.focus();
    }, 0);
  }

  function last() { var live = rows(); return live[live.length - 1]; }

  // As on a sale, a pick starts the line at 1. Only an empty Qty: a quantity
  // typed, or the serials scanned for it, stay when the product is changed.
  function startAtOne(row, picker) {
    var qty = qtyField(row);
    if (picker.value && qty && !qty.value) qty.value = '1';
  }

  // A new line with nothing on it: no product or raw item, no quantity, no
  // serials. A saved line (its remove link is cocoon's .existing) never is.
  function blankNewLine(row) {
    if (row.querySelector('.remove_fields.existing')) return false;
    var item = row.querySelector('select[name$="[item_id]"]');
    var serial = row.querySelector('textarea[name$="[serial]"]');
    var qty = qtyField(row);
    return !productOf(row) && !(item && item.value) && !(qty && qty.value) &&
           !(serial && serial.value.trim());
  }

  // The empty line Next line leaves at the end is not sent. Its Qty is
  // required, so it goes on the button's click, before the browser checks the
  // form (Enter in a field clicks the button too); the server skips a line
  // with nothing picked anyway (StockTransfer's reject_if). Not when every
  // line is empty: then the browser says what is missing.
  form.addEventListener('click', function (e) {
    var btn = e.target.closest('[type="submit"]');
    if (!btn || btn.form !== form) return;
    var live = rows();
    var blank = live.filter(blankNewLine);
    if (blank.length === live.length) return;
    blank.forEach(function (row) { row.parentNode.removeChild(row); });
  }, true);

  form.addEventListener('submit', function (e) {
    var pending = uncheckedRows();
    if (!pending.length && check()) return;
    e.preventDefault();
    // Not on to the scaffold's submit handler, which would lock the button on
    // "Saving..." for a form that never went.
    e.stopPropagation();
    if (!pending.length) { focusFirstNote(); return; }
    var submitter = e.submitter || undefined;
    Promise.all(pending.map(checkBox)).then(function (out) {
      // Something was taken out: the user sees what before anything goes.
      if (out.some(Boolean) || !check()) { focusFirstNote(); return; }
      form.requestSubmit(submitter);
    });
  });

  // --- Events ----------------------------------------------------------------------

  form.addEventListener('input', function (e) {
    var t = e.target;
    var row = t.closest('.nested-fields');
    if (!row) return;
    if (t.matches('input[name$="[quantity]"]')) {
      setNote(t, 'error', '');
      updateCount(row);
    } else if (t.matches('textarea[name$="[serial]"]')) {
      setNote(t, 'error', '');
      if (!serialLines(t.value).length) { setNote(t, 'removed', ''); row.serialsAfterTakeOut = null; }
      updateCount(row);
      // Typed or pasted, then left alone: checked once the keys stop.
      window.clearTimeout(row.serialTimer);
      row.serialTimer = window.setTimeout(function () { checkBox(row); }, SERIAL_CHECK_PAUSE);
    }
  });

  // A scanner sends Enter after each serial: checked at once.
  form.addEventListener('keydown', function (e) {
    if (e.key !== 'Enter' || !e.target.matches('textarea[name$="[serial]"]')) return;
    var row = e.target.closest('.nested-fields');
    window.setTimeout(function () { checkBox(row); }, 0);
  });

  form.addEventListener('change', function (e) {
    var t = e.target;
    if (t.matches('select[data-branch-select]')) {
      paint();
      guardTo();
      // Stock is the From branch's: every box again.
      rows().forEach(function (row) { checkBox(row); });
      return;
    }
    var row = t.closest('.nested-fields');
    if (!row) return;
    if (t.matches('select[name$="[product_id]"]')) {
      if (lineAlreadyHas(t)) return;
      startAtOne(row, t);
      toggleSerials(row);
      showStock(row);
      checkBox(row);
      addNextLine(row, t);
    } else if (t.matches('select[name$="[item_id]"]')) {
      if (lineAlreadyHas(t)) return;
      startAtOne(row, t);
      showStock(row);
      addNextLine(row, t);
    } else if (t.matches('textarea[name$="[serial]"]')) {
      checkBox(row);
    } else if (t.matches('input[name$="[quantity]"]')) {
      // Lowered below the serials entered: the later ones go.
      checkBox(row);
    }
  });

  new MutationObserver(function () { paint(); rows().forEach(toggleSerials); })
    .observe(form.querySelector('[data-crm-nested-rows]'), { childList: true });

  paint();
  guardTo();
  rows().forEach(function (row) {
    toggleSerials(row);
    // Whatever the box holds on load (a save refused, an edit) is checked too.
    if (serialBox(row) && serialLines(serialBox(row).value).length) checkBox(row);
  });
})();
