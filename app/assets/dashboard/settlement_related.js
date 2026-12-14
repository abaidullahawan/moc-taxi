// A Damage / Settlement's pickers, narrowed to the party chosen:
//   * "Against invoice" lists that party's own invoices;
//   * each line's Product (or Item) lists the goods on the invoice picked,
//     else those sold to / bought from the party -- what the damage can be
//     held against (ReturnLimit#carried_keys, asked of the server: <settlements>/related).
// Nothing chosen: every option, as the page rendered them.
//
// An option already chosen always stays, so an edit, or a line picked before
// the party, keeps what it had (return_limits.js then says why it is over).
// Changing the party drops an invoice of another party; picking an invoice
// with no party yet takes the invoice's party.
//
// The pickers are crm_scaffold's single selects, which draw their list from
// the native <select>'s options each time it opens, so the options are what
// is narrowed. Inert unless the form carries [data-settlement-related].
(function () {
  // select -> its options as the page rendered them.
  var masters = new WeakMap();
  // { "product_id:12": true } the lines may name, or null for every one.
  var allowed = null;
  var token = 0;
  var observer = null;

  var LINE_SELECT = '[data-line-row] select[name$="[product_id]"], [data-line-row] select[name$="[item_id]"]';

  function all(sel, root) { return Array.prototype.slice.call((root || document).querySelectorAll(sel)); }

  function config() {
    var box = document.querySelector('[data-settlement-related]');
    var form = box && box.closest('form');
    if (!form) return null;
    var field = function (name) { return name ? form.querySelector('[name="' + name + '"]') : null; };
    return {
      box: box,
      form: form,
      party: field(box.getAttribute('data-party-field')),
      source: field(box.getAttribute('data-source-field'))
    };
  }

  function master(sel) {
    if (!masters.has(sel)) masters.set(sel, Array.prototype.slice.call(sel.options));
    return masters.get(sel);
  }

  // Puts +options+ in the select, keeping its value; untouched when they are
  // the ones already there.
  function setOptions(sel, options) {
    var now = sel.options;
    var same = now.length === options.length && options.every(function (o, i) { return now[i] === o; });
    if (same) return;
    var value = sel.value;
    while (sel.firstChild) sel.removeChild(sel.firstChild);
    options.forEach(function (o) { sel.appendChild(o); });
    sel.value = value;
  }

  function keyOf(sel, value) {
    return (/\[product_id\]$/.test(sel.name) ? 'product_id:' : 'item_id:') + value;
  }

  function narrowLine(sel) {
    var value = sel.value;
    setOptions(sel, master(sel).filter(function (o) {
      return !allowed || o.value === '' || o.value === value || allowed[keyOf(sel, o.value)];
    }));
  }

  // The party's invoices, or the page's list with no party. The one chosen
  // stays: changing the party clears an invoice of another party before this
  // runs (onParty), so one still here is the saved link.
  function narrowInvoices(cfg, invoices) {
    var sel = cfg.source;
    if (!sel) return;
    var page = master(sel);
    if (!invoices) { setOptions(sel, page); return; }

    var value = sel.value;
    var options = page.filter(function (o) { return o.value === ''; });
    var listed = {};
    invoices.forEach(function (inv) {
      var id = String(inv[1]);
      // The page's own option where there is one, so it is not drawn twice.
      var o = page.filter(function (p) { return p.value === id; })[0];
      if (!o) {
        o = new Option(inv[0], id);
        if (inv[2] && inv[2]['data-party'] != null) o.setAttribute('data-party', inv[2]['data-party']);
      }
      listed[id] = true;
      options.push(o);
    });
    if (value && !listed[value]) {
      var current = page.filter(function (p) { return p.value === value; })[0];
      if (current) options.splice(1, 0, current);
    }
    setOptions(sel, options);
  }

  // "Only what was bought from PYRAMID (14 products)." and the like.
  function note(cfg, keys) {
    var el = cfg.form.querySelector('[data-settlement-related-note]');
    if (!el) return;
    if (!keys) { el.hidden = true; el.textContent = ''; return; }

    var box = cfg.box;
    var lines = all(LINE_SELECT, cfg.form);
    var noun = lines.length && /\[item_id\]$/.test(lines[0].name) ? 'item' : 'product';
    var count = keys.filter(function (k) { return k.indexOf(noun + '_id:') === 0; }).length;
    var source = cfg.source && cfg.source.value;
    var where;
    if (source) {
      where = 'on ' + box.getAttribute('data-invoice') + ' #' + source;
    } else {
      var opt = cfg.party && cfg.party.options[cfg.party.selectedIndex];
      where = box.getAttribute('data-verb') + ' ' + box.getAttribute('data-preposition') + ' ' +
              (opt ? opt.textContent.trim() : 'this party');
    }
    el.textContent = count
      ? 'Listing only what was ' + where + ' (' + count + ' ' + noun + (count === 1 ? '' : 's') + ').'
      : 'Nothing was ' + where + ', so there is nothing to list.';
    el.hidden = false;
  }

  function apply(cfg, result) {
    var keys = result && result.keys;
    allowed = null;
    if (keys) {
      allowed = {};
      keys.forEach(function (k) { allowed[k] = true; });
    }
    narrowInvoices(cfg, result && result.invoices);
    all(LINE_SELECT, cfg.form).forEach(narrowLine);
    note(cfg, keys);
  }

  // Ask what the party and invoice now chosen allow; the last answer wins.
  function sync() {
    var cfg = config();
    if (!cfg) return;
    var party = cfg.party ? cfg.party.value : '';
    var source = cfg.source ? cfg.source.value : '';
    var mine = ++token;
    if (!party && !source) { apply(cfg, null); return; }

    var params = new URLSearchParams({ sys_user_id: party, source_id: source });
    fetch(cfg.box.getAttribute('data-url') + '?' + params.toString(), {
      credentials: 'same-origin',
      headers: { 'Accept': 'application/json', 'X-Requested-With': 'XMLHttpRequest' }
    }).then(function (r) { return r.ok ? r.json() : Promise.reject(r.status); })
      .then(function (result) { if (mine === token) apply(config(), result); })
      .catch(function () { /* the lists stay as they are; the save still checks */ });
  }

  function changed(sel) {
    sel.dispatchEvent(new Event('change', { bubbles: true }));
  }

  // A new party: an invoice of another party goes (its change asks again).
  function onParty(cfg) {
    var inv = cfg.source;
    var opt = inv && inv.options[inv.selectedIndex];
    if (opt && opt.value && cfg.party.value && opt.getAttribute('data-party') !== cfg.party.value) {
      inv.value = '';
      changed(inv);
      return;
    }
    sync();
  }

  // An invoice picked with no party yet brings its party (whose change asks
  // again, and shows its balance).
  function onSource(cfg) {
    var opt = cfg.source.options[cfg.source.selectedIndex];
    var party = opt && opt.value && opt.getAttribute('data-party');
    if (party && cfg.party && !cfg.party.value) {
      cfg.party.value = party;
      if (cfg.party.value === party) { changed(cfg.party); return; }
    }
    sync();
  }

  document.addEventListener('change', function (e) {
    var cfg = config();
    if (!cfg || !e.target || !cfg.form.contains(e.target)) return;
    if (e.target === cfg.party) onParty(cfg);
    else if (e.target === cfg.source) onSource(cfg);
  });

  // A line added (Add line, or Enter on the last figure) opens with every
  // product: narrow it to what is allowed now.
  function watchLines(cfg) {
    if (observer) observer.disconnect();
    observer = new MutationObserver(function (records) {
      records.forEach(function (record) {
        Array.prototype.forEach.call(record.addedNodes, function (node) {
          if (node.nodeType !== 1) return;
          var found = node.matches && node.matches(LINE_SELECT) ? [node] : all(LINE_SELECT, node);
          found.forEach(narrowLine);
        });
      });
    });
    all('.crm-line-rows [data-crm-nested-rows]', cfg.form).forEach(function (rows) {
      observer.observe(rows, { childList: true });
    });
  }

  function prime() {
    var cfg = config();
    if (!cfg) return;
    if (cfg.source) master(cfg.source);
    all(LINE_SELECT, cfg.form).forEach(master);
    watchLines(cfg);
    sync();
  }
  document.addEventListener('turbolinks:load', prime);
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', prime);
  } else {
    prime();
  }
})();
