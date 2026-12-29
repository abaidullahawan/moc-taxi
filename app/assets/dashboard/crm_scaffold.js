// Client-side behaviour for the CRM index pages on the Tailwind shell.
//
// Those pages used to rely on four jQuery/Bootstrap plugins that are NOT loaded
// here (see ApplicationController#tailwind_shell?): Alpine for the tab strip,
// Chosen for the multi-selects, bootstrap-table for in-page search/sort, and
// the Bootstrap dropdown/modal plugins. Everything below replaces them with
// plain DOM code so the pages keep working without Bootstrap or jQuery.
//
// Server-side behaviour is deliberately untouched: the Ransack search form, the
// pagination limit, bulk delete/restore and the CSV/PDF export links all still
// submit to the same endpoints they always did.
(function () {
  'use strict';

  // Re-run the initialisers over markup that arrived after page load (a lazily
  // loaded tab, a remote filter submit, remote pagination). Defined here and
  // used above; initAll is declared further down and hoists.
  function rescan() {
    try { initAll(document); } catch (e) { /* nothing to re-scan */ }
  }

  // --- Lazy tab content ----------------------------------------------------
  // The Logs and Analytics tabs load their content from an endpoint that only
  // responds to JS (crms#view_history, logs#index, analytics#index — each
  // renders a .js.erb). They were `remote: true` links driven by rails-ujs,
  // which is not loaded on this shell; clicking one directly would navigate the
  // browser there and hit ActionController::UnknownFormat. Fetch it as JS and
  // execute it instead, which is what rails-ujs did.
  function loadLazy(link) {
    var href = link.getAttribute('href');
    if (!href) return;
    link.classList.add('is-loading');

    fetch(href, {
      credentials: 'same-origin',
      headers: {
        'Accept': 'text/javascript, application/javascript, */*;q=0.01',
        'X-Requested-With': 'XMLHttpRequest'
      }
    })
      .then(function (r) { return r.ok ? r.text() : Promise.reject(r.status); })
      .then(function (js) {
        try { (0, eval)(js); } catch (e) { /* the response wasn't runnable JS */ }
        link.hidden = true;
        // The markup just injected has never been through the initialisers, so
        // its multi-selects, tables and bulk checkboxes are still raw. Every
        // init guards on a per-element flag, so re-scanning cannot double-bind.
        rescan();
      })
      .catch(function () {
        link.dataset.crmLoaded = 'false';   // let the user retry
        link.textContent = 'Could not load — click to retry';
      })
      .finally(function () { link.classList.remove('is-loading'); });
  }

  // Clicking the link itself must not navigate either.
  document.addEventListener('click', function (e) {
    var link = e.target.closest('[data-crm-lazy]');
    if (!link) return;
    e.preventDefault();
    if (link.dataset.crmLoaded === 'true') return;
    link.dataset.crmLoaded = 'true';
    loadLazy(link);
  });

  // --- Repeatable remote links ---------------------------------------------
  // Same fetch-and-run as loadLazy, for a link that is an ACTION rather than a
  // one-shot load: the template forms' "Load default" button, whose .js.erb
  // fills the form's fields in place. loadLazy hides its link once it has run,
  // which is right for a tab that has arrived and wrong for a button you may
  // want to press again after typing over what it wrote.
  //
  // Same reason as loadLazy for existing at all: these were `remote: true`
  // links driven by rails-ujs, which is not loaded on this shell.
  function initDataRemoteLinks() {
    document.addEventListener('click', function (e) {
      var link = e.target.closest('[data-crm-remote]');
      if (!link) return;
      e.preventDefault();
      var href = link.getAttribute('href');
      if (!href || link.classList.contains('is-loading')) return;

      link.classList.add('is-loading');
      fetch(href, {
        credentials: 'same-origin',
        headers: {
          'Accept': 'text/javascript, application/javascript, */*;q=0.01',
          'X-Requested-With': 'XMLHttpRequest'
        }
      })
        .then(function (r) { return r.ok ? r.text() : Promise.reject(r.status); })
        .then(function (js) {
          // Guarded so a response that is not runnable JS cannot take the
          // rescan() below down with it, and cannot surface as the fetch
          // failure message when the request itself succeeded.
          try { (0, eval)(js); } catch (err) { /* not runnable JS */ }
          rescan();
        })
        .catch(function () { flash('That could not be loaded.', false); })
        .finally(function () { link.classList.remove('is-loading'); });
    });
  }

  // --- Tabs ----------------------------------------------------------------
  // Replaces x-data="{ activeTab }" / x-show. The active tab is mirrored onto
  // the container as data-active-tab so CSS and the row menus can react to it
  // (the row action menu shows different items on the archived tab).
  // Reload the current page with ?tab=<name>, so the server re-renders both
  // listings and marks that pane active. Used when a pane's table is known to be
  // out of date (see markPaneStale).
  function reloadOnTab(name) {
    try {
      var url = new URL(window.location.href);
      url.searchParams.set('tab', name);
      window.location.href = url.toString();
    } catch (e) {
      window.location.reload();
    }
  }

  // Adjust a tab pill's count in place. Without this the "All records" /
  // "Archived" numbers keep whatever the page was rendered with, which is the
  // giveaway that nothing reloaded.
  function bumpTabCount(key, by) {
    var tab = document.querySelector('[data-crm-tab="' + key + '"] .crm-tab-count');
    if (!tab) return;
    var n = parseInt(tab.textContent.replace(/[^\d-]/g, ''), 10);
    if (isNaN(n)) return;
    tab.textContent = Math.max(0, n + by);
  }

  // A voucher's line items live in their own <tr data-crm-row-detail> right
  // behind its row (purchase_returns/_returns_table). Removing only #row_<id>
  // left that panel on screen -- still expanded, now under the row above --
  // until the page was reloaded. Whatever takes a row out takes its detail too.
  function removeRow(row) {
    var detail = row.nextElementSibling;
    if (detail && detail.hasAttribute('data-crm-row-detail')) detail.remove();
    row.remove();
  }

  // Figures the server drew at page load -- a table's "Total (all N matching)"
  // row, "Displaying N", the stat cards -- carry data-crm-refresh="<key>".
  // Removing a row on the client left them counting it ("all 1 matching" over
  // an empty table) until a reload. After a row action, fetch this same page
  // (same filters, same page) and swap each one for its fresh copy. A key with
  // no fresh copy means that list is now empty and the server draws an empty
  // state instead of the table: reload to show it.
  function refreshServerFigures() {
    var targets = document.querySelectorAll('[data-crm-refresh]');
    if (!targets.length) return;
    fetch(window.location.href, {
      credentials: 'same-origin',
      headers: { 'Accept': 'text/html,application/xhtml+xml' }
    })
      .then(function (r) { return r.ok ? r.text() : Promise.reject(r.status); })
      .then(function (html) {
        var doc = new DOMParser().parseFromString(html, 'text/html');
        var emptied = false;
        Array.prototype.forEach.call(targets, function (el) {
          if (!el.isConnected) return;
          var key = el.getAttribute('data-crm-refresh');
          var fresh = doc.querySelector('[data-crm-refresh="' + key + '"]');
          if (fresh) el.replaceWith(document.importNode(fresh, true));
          else emptied = true;
        });
        if (emptied) window.location.reload();
        else rescan();
      })
      .catch(function () { /* the figures stay as they were; a reload fixes them */ });
  }

  // The row actions' .js.erb responses remove the row themselves
  // ($("#row_<id>").fadeOut(...).remove()) and know nothing of the detail row.
  // Note which row each detail belongs to before running one, then drop the
  // details whose row is gone.
  function detailOwners() {
    var details = document.querySelectorAll('.crm-page tr[data-crm-row-detail]');
    return Array.prototype.map.call(details, function (d) {
      return [d, d.previousElementSibling];
    });
  }

  function dropOrphanDetails(pairs) {
    pairs.forEach(function (p) {
      if (p[1] && !p[1].isConnected && p[0].isConnected) p[0].remove();
    });
  }

  // Flag the pane a row has just moved INTO. Its table was rendered server-side
  // at page load and cannot show the row without a round trip; activate() does
  // that reload the first time the pane is opened.
  function markPaneStale(name) {
    var panes = document.querySelectorAll('[data-crm-pane="' + name + '"]');
    Array.prototype.forEach.call(panes, function (p) {
      p.dataset.crmStale = 'true';
    });
  }

  function initTabs(root) {
    var containers = (root || document).querySelectorAll('[data-crm-tabs]');
    Array.prototype.forEach.call(containers, function (box) {
      if (box.dataset.crmTabsInit === 'true') return;
      box.dataset.crmTabsInit = 'true';

      // Only <button data-crm-tab> panes are switched here. Tabs rendered as
      // links are server-side filters — they reload the page, and their pane is
      // whichever one the server marked active.
      var btns = box.querySelectorAll('button[data-crm-tab]');
      var panes = box.querySelectorAll('[data-crm-pane]');

      // Link tabs are server-side scopes; the server marks the current one
      // active. Once a client-side tab takes over they must all go dim, or the
      // page shows two highlighted tabs at once.
      var linkTabs = box.querySelectorAll('a.crm-tab');

      function activate(name, fromClick) {
        box.dataset.activeTab = name;
        Array.prototype.forEach.call(btns, function (b) {
          var on = b.getAttribute('data-crm-tab') === name;
          b.classList.toggle('is-active', on);
          b.setAttribute('aria-selected', on ? 'true' : 'false');
        });
        if (fromClick) {
          Array.prototype.forEach.call(linkTabs, function (a) {
            a.classList.remove('is-active');
          });
        }
        Array.prototype.forEach.call(panes, function (p) {
          p.hidden = p.getAttribute('data-crm-pane') !== name;
        });
        // Lazy tabs (Logs / Analytics) fetch on first open only.
        var pane = box.querySelector('[data-crm-pane="' + name + '"]');
        var lazy = pane && pane.querySelector('[data-crm-lazy]');
        if (lazy && lazy.dataset.crmLoaded !== 'true') {
          lazy.dataset.crmLoaded = 'true';
          loadLazy(lazy);
        }

        // Records and Archived are both rendered server-side at page load, so a
        // row deleted (or restored) afterwards is removed from the pane it was
        // in and its tab COUNT is bumped -- but the other pane's table still
        // holds whatever the server sent. That is the "archived says 1 but the
        // table is empty until I refresh" case. markPaneStale flags the pane the
        // row moved to; opening it reloads once, on that tab, so the table and
        // the count agree.
        if (fromClick && pane && pane.dataset.crmStale === 'true') {
          pane.dataset.crmStale = 'false';
          reloadOnTab(name);
        }
      }

      Array.prototype.forEach.call(btns, function (b) {
        b.addEventListener('click', function () {
          activate(b.getAttribute('data-crm-tab'), true);
        });
      });

      // Exposed so initRequiredGuard can open the tab holding the first field
      // it rejected — otherwise the form refuses to submit and the reason is on
      // a pane the user cannot see.
      box.crmActivateTab = activate;

      // Step buttons: the products form is a five-step wizard whose Previous /
      // Next moved between panes. The tabs above are clickable in their own
      // right, so these are just a second way to the same panes.
      //
      // They sit in .crm-form-foot, which is a sibling of the tabs container
      // rather than a child of it — so searching `box` alone found nothing and
      // both buttons stayed hidden for good. Fall back to the enclosing form.
      var steps = box.querySelectorAll('[data-crm-step]');
      if (!steps.length) {
        var form = box.closest('form');
        if (form) steps = form.querySelectorAll('[data-crm-step]');
      }
      function syncSteps() {
        var names = Array.prototype.map.call(btns, function (b) {
          return b.getAttribute('data-crm-tab');
        });
        var at = names.indexOf(box.dataset.activeTab);
        Array.prototype.forEach.call(steps, function (btn) {
          var back = btn.getAttribute('data-crm-step') === 'prev';
          btn.hidden = back ? at <= 0 : at < 0 || at >= names.length - 1;
        });
      }
      Array.prototype.forEach.call(steps, function (btn) {
        btn.addEventListener('click', function () {
          var names = Array.prototype.map.call(btns, function (b) {
            return b.getAttribute('data-crm-tab');
          });
          var at = names.indexOf(box.dataset.activeTab);
          var next = at + (btn.getAttribute('data-crm-step') === 'prev' ? -1 : 1);
          if (next < 0 || next >= names.length) return;
          activate(names[next], true);
          syncSteps();
        });
      });
      Array.prototype.forEach.call(btns, function (b) {
        b.addEventListener('click', syncSteps);
      });
      if (steps.length) syncSteps();

      // Initial pass only syncs the panes — it must not clear the link tab the
      // server highlighted for the current scope.
      activate(box.dataset.activeTab || (btns[0] && btns[0].getAttribute('data-crm-tab')), false);
    });
  }

  // --- Multi-select --------------------------------------------------------
  // Replaces Chosen. Wraps a native <select multiple> in a token field: the
  // real <select> stays in the DOM (hidden) so the form still submits exactly
  // the same params — only the presentation changes.
  //
  // A tag input: the search box sits in the field after the chosen tags.
  // Clicking the field (or the caret, or ArrowDown on the empty box) opens the
  // whole list to browse, and it stays open for several picks; typing narrows
  // it (TAPO -> the matches), and opens it if it was closed. A pick from a
  // typed search clears the box and closes the list, so the next product is
  // typed straight away. Enter on the empty box runs the filter (a GET form),
  // as Enter does in its text boxes -- unless an option was arrowed to, which
  // it toggles. Tabbing in does not open the list.
  //
  // A barcode scan into the box that matches a record exactly (its code, or
  // any part of its "title ⟶ code" label) selects it and clears the box for
  // the next scan, with or without the scanner's Enter -- see takeScan.
  var SCAN_GAP = 50;   // ms: a scanner types every character faster than this
  var SCAN_IDLE = 100; // ms: and is done once the box is this quiet
  var SCAN_MIN = 3;    // characters, so a stray keystroke is never a scan
  function initMultiSelect(root) {
    var sels = (root || document).querySelectorAll('select[multiple][data-crm-multi]');
    Array.prototype.forEach.call(sels, function (sel) {
      if (sel.dataset.crmMultiInit === 'true') return;
      sel.dataset.crmMultiInit = 'true';

      var placeholder = sel.getAttribute('data-placeholder') || 'Select…';
      var wrap = document.createElement('div');
      wrap.className = 'crm-ms';
      sel.parentNode.insertBefore(wrap, sel);
      sel.classList.add('crm-ms-native');
      wrap.appendChild(sel);

      var field = document.createElement('div');
      field.className = 'crm-ms-field';
      wrap.appendChild(field);

      var search = document.createElement('input');
      search.type = 'text';
      search.className = 'crm-ms-input';
      search.autocomplete = 'off';
      search.setAttribute('role', 'combobox');
      search.setAttribute('aria-autocomplete', 'list');
      search.setAttribute('aria-expanded', 'false');
      search.setAttribute('aria-label', placeholder);
      if (sel.id) {
        // The <label for> of the hidden select: clicking it types here.
        var label = document.querySelector('label[for="' + sel.id + '"]');
        if (label) label.addEventListener('click', function (e) { e.preventDefault(); search.focus(); });
      }
      field.appendChild(search);

      var caret = document.createElement('button');
      caret.type = 'button';
      caret.className = 'crm-ms-caret';
      caret.tabIndex = -1;
      caret.setAttribute('aria-label', 'Show all options');
      field.appendChild(caret);

      var panel = document.createElement('div');
      panel.className = 'crm-ms-panel';
      panel.hidden = true;
      panel.innerHTML = '<ul class="crm-ms-list" role="listbox" aria-multiselectable="true"></ul>';
      wrap.appendChild(panel);

      var list = panel.querySelector('.crm-ms-list');

      // Remote-search mode (the leads filters): options are fetched from
      // data-search-url as the user types, in the same
      // GET ?term=… -> { results: [{id, text}] } contract select2 used. Results
      // are appended to the real <select> so the form still submits ids.
      var searchUrl = sel.getAttribute('data-search-url');
      var minChars = parseInt(sel.getAttribute('data-min-chars'), 10);
      if (isNaN(minChars)) minChars = searchUrl ? 1 : 0;
      var fetchTimer = null;
      var lastTerm = null;
      // The term the remote list on show answers. Until a new term's results
      // are in, the list (and its highlight) is the last search's.
      var listTerm = null;
      // data-scan-batch (the warranty pages' Serial filter): several serials
      // pasted, or scanned without a pause, in one go are each taken -- the
      // search answers a batch with the exact match of each.
      var batchScan = sel.hasAttribute('data-scan-batch');
      // The keyboard-highlighted option, by value (see setActive below).
      var activeValue = null;
      // Opened from the caret / ArrowDown to browse, not by typing: stays open
      // across picks, and an empty box does not close it.
      var browsing = false;
      // How the box's text arrived: { at, slow, pasted }. Every keystroke
      // within SCAN_GAP of the one before, or a paste, is a scan.
      var burst = null;
      var scanTimer = null;
      var pendingScan = null;   // a scanned term waiting on remote results
      var arrowed = false;      // the highlight was moved by hand since typing
      var swallowEnterUntil = 0;

      function options() {
        return Array.prototype.filter.call(sel.options, function (o) { return o.value !== ''; });
      }

      function ensureOption(id, text) {
        var found = Array.prototype.filter.call(sel.options, function (o) { return o.value === String(id); })[0];
        if (!found) {
          found = new Option(text, id, false, false);
          sel.add(found);
        } else if (text && !found.textContent.trim()) {
          found.textContent = text;
        }
        return found;
      }

      function remoteSearch(term) {
        if (!searchUrl) return;
        if (term.length < minChars) {
          list.innerHTML = '<li class="crm-ms-none">Type to search…</li>';
          return;
        }
        if (term === lastTerm) return;
        lastTerm = term;
        list.innerHTML = '<li class="crm-ms-none">Searching…</li>';
        var sep = searchUrl.indexOf('?') >= 0 ? '&' : '?';
        fetch(searchUrl + sep + 'term=' + encodeURIComponent(term), {
          credentials: 'same-origin',
          headers: { Accept: 'application/json', 'X-Requested-With': 'XMLHttpRequest' }
        })
          .then(function (r) { if (!r.ok) throw new Error(r.statusText); return r.json(); })
          .then(function (data) {
            // Typed on, or closed, while this was in flight.
            if (term !== lastTerm || panel.hidden) return;
            listTerm = term;
            var results = (data && data.results) || [];
            results.forEach(function (row) { ensureOption(row.id, row.text); });
            build(results.map(function (row) { return String(row.id); }));
            if (!results.length) list.innerHTML = '<li class="crm-ms-none">No results found</li>';
            if (pendingScan !== null && pendingScan === term.trim()) {
              var batch = batchScan ? scanTokens(pendingScan) : [];
              if (batch.length > 1) { pendingScan = null; takeBatch(batch); return; }
              var hit = exactMatch(pendingScan);
              pendingScan = null;
              if (hit) { takeScan(hit); return; }
            }
            setActive(list.querySelector('.crm-ms-opt:not(.is-on)'));
          })
          .catch(function () {
            list.innerHTML = '<li class="crm-ms-none">Could not load results</li>';
          });
      }

      // The tags, rebuilt in front of the box; the box itself is kept, so it
      // holds its focus and whatever is being typed.
      function paint() {
        var chosen = options().filter(function (o) { return o.selected; });
        Array.prototype.forEach.call(field.querySelectorAll('.crm-ms-tag'), function (t) { t.remove(); });
        chosen.forEach(function (o) {
          var tag = document.createElement('span');
          tag.className = 'crm-ms-tag';
          tag.textContent = o.textContent.trim();
          var x = document.createElement('span');
          x.className = 'crm-ms-x';
          x.setAttribute('role', 'button');
          x.setAttribute('aria-label', 'Remove ' + o.textContent.trim());
          x.textContent = '×';
          x.addEventListener('click', function (ev) {
            ev.stopPropagation();
            unpick(o);
          });
          tag.appendChild(x);
          field.insertBefore(tag, search);
        });
        search.placeholder = chosen.length ? '' : placeholder;
      }

      // onlyIds limits the list to the most recent remote results (plus whatever
      // is currently selected), so stale options from earlier searches do not
      // linger in the dropdown.
      function build(onlyIds) {
        var term = (search.value || '').trim().toLowerCase();
        list.innerHTML = '';
        var any = false;
        options().forEach(function (o) {
          var label = o.textContent.trim();
          if (onlyIds && onlyIds.indexOf(o.value) === -1 && !o.selected) return;
          if (!searchUrl && term && label.toLowerCase().indexOf(term) === -1) return;
          any = true;
          var li = document.createElement('li');
          li.className = 'crm-ms-opt' + (o.selected ? ' is-on' : '');
          if (o.value === activeValue) li.className += ' is-active';
          li.setAttribute('role', 'option');
          li.setAttribute('data-value', o.value);
          li.setAttribute('aria-selected', o.selected ? 'true' : 'false');
          li.textContent = label;
          li.addEventListener('click', function () { pick(o); });
          li.addEventListener('mousemove', function () { setActive(li); });
          list.appendChild(li);
        });
        if (!any) {
          var none = document.createElement('li');
          none.className = 'crm-ms-none';
          none.textContent = 'No matches';
          list.appendChild(none);
        }
      }

      function changed() {
        sel.dispatchEvent(new Event('change', { bubbles: true }));
        paint();
      }

      // Toggles an option. Picked from the whole list: it stays open for the
      // next pick. Typed to: the box empties and the list closes, so typing
      // starts the next search. Either way Enter next runs the filter.
      function pick(o) {
        activeValue = o.value;
        arrowed = false;
        o.selected = !o.selected;
        changed();
        if (browsing && !search.value.trim()) build();
        else open(false);
        search.focus();
      }

      function unpick(o) {
        o.selected = false;
        changed();
        if (!panel.hidden) build();
      }

      // The record a term names exactly: its whole label, or one part of a
      // "title ⟶ code" label (arrow_label) -- a scanned barcode is the code.
      function exactMatch(term) {
        term = (term || '').trim().toLowerCase();
        if (!term) return null;
        return options().filter(function (o) {
          return o.textContent.split('\u27F6').some(function (part) {
            return part.trim().toLowerCase() === term;
          });
        })[0] || null;
      }

      function isScan() {
        return !!burst && search.value.trim().length >= SCAN_MIN && (burst.pasted || !burst.slow);
      }

      // A scanned record: selected (a second scan of it never takes it off),
      // the box emptied and the list closed for the next scan. The scanner's
      // own Enter, when it comes after this, must not run the filter.
      function takeScan(o) {
        if (scanTimer) { clearTimeout(scanTimer); scanTimer = null; }
        pendingScan = null;
        activeValue = o.value;
        if (!o.selected) { o.selected = true; changed(); }
        open(false);
        swallowEnterUntil = Date.now() + 400;
        search.focus();
      }

      // A batch's terms: split on commas and lines, and on spaces except in a
      // record named whole with its spaces -- "VIP S/N: 202602270561" is one
      // serial, not three.
      function scanTokens(text) {
        return String(text || '').split(/[\r\n,]+/).reduce(function (all, chunk) {
          chunk = chunk.trim();
          if (!chunk) return all;
          return all.concat(exactMatch(chunk) ? [chunk] : chunk.split(/\s+/));
        }, []);
      }

      // Every record a batch names exactly, taken at once; how many were.
      function takeBatch(tokens) {
        var hits = tokens.map(exactMatch).filter(Boolean);
        if (!hits.length) return 0;
        if (scanTimer) { clearTimeout(scanTimer); scanTimer = null; }
        pendingScan = null;
        hits.forEach(function (o) { o.selected = true; });
        activeValue = hits[hits.length - 1].value;
        changed();
        open(false);
        swallowEnterUntil = Date.now() + 400;
        search.focus();
        return hits.length;
      }

      // The box has gone quiet after a scan: take the record it names. Remote
      // results may not be in yet; remoteSearch takes it when they are.
      function checkScan() {
        scanTimer = null;
        if (!isScan()) return;
        var term = search.value.trim();
        var hit = exactMatch(term);
        if (hit) takeScan(hit);
        else if (searchUrl) pendingScan = term;
      }

      // Shows what the box holds: its matches, or every option when browsing.
      function refresh() {
        var term = search.value || '';
        if (searchUrl) {
          if (fetchTimer) clearTimeout(fetchTimer);
          if (!term && minChars > 0) {
            lastTerm = null;
            listTerm = term;
            build([]);
            list.innerHTML = '<li class="crm-ms-none">Type to search…</li>';
            return;
          }
          // Debounced, matching the 300ms select2 used.
          fetchTimer = setTimeout(function () { remoteSearch(term); }, 300);
          return;
        }
        build();
        // Typed: the first match not yet picked is ready for Enter, which adds
        // it. One already picked is only taken off by arrowing to it.
        if (term.trim()) setActive(list.querySelector('.crm-ms-opt:not(.is-on)'));
      }

      function open(on) {
        if (!on) {
          browsing = false;
          search.value = '';
          burst = null;
          pendingScan = null;
          wrap.classList.remove('has-term');
          lastTerm = null;
          listTerm = null;
          if (fetchTimer) clearTimeout(fetchTimer);
        }
        panel.hidden = !on;
        search.setAttribute('aria-expanded', on ? 'true' : 'false');
        wrap.classList.toggle('is-open', on);
        if (on) refresh();
      }

      function browse() {
        browsing = true;
        open(true);
        search.focus();
      }

      // Anywhere on the field but a tag's x or the caret puts the cursor in
      // the box and opens the list. Pressing on the list or the caret must not
      // take focus from the box either, or picking would blur it.
      field.addEventListener('mousedown', function (e) {
        if (e.target === search || e.target.closest('.crm-ms-x')) return;
        e.preventDefault();
        search.focus();
      });
      field.addEventListener('click', function (e) {
        if (e.target === caret || e.target.closest('.crm-ms-x')) return;
        if (panel.hidden) browse();
      });
      panel.addEventListener('mousedown', function (e) { e.preventDefault(); });
      caret.addEventListener('click', function () {
        if (panel.hidden) browse(); else { open(false); search.focus(); }
      });

      search.addEventListener('input', function (e) {
        var now = Date.now();
        var pasted = e.inputType === 'insertFromPaste';
        arrowed = false;
        if (!search.value) burst = null;
        else if (!burst) burst = { at: now, slow: false, pasted: pasted };
        else {
          if (now - burst.at > SCAN_GAP) burst.slow = true;
          burst.at = now;
          burst.pasted = burst.pasted || pasted;
        }
        if (scanTimer) clearTimeout(scanTimer);
        scanTimer = isScan() ? setTimeout(checkScan, SCAN_IDLE) : null;

        wrap.classList.toggle('has-term', !!search.value);
        if (search.value.trim()) {
          if (panel.hidden) open(true); else refresh();
        } else if (browsing) {
          refresh();
        } else {
          open(false);
        }
      });

      function setActive(li) {
        var cur = list.querySelector('.crm-ms-opt.is-active');
        if (cur) cur.classList.remove('is-active');
        activeValue = li ? li.getAttribute('data-value') : null;
        if (!li) return;
        li.classList.add('is-active');
        var r = li.getBoundingClientRect(), box = list.getBoundingClientRect();
        if (r.top < box.top) list.scrollTop -= box.top - r.top;
        else if (r.bottom > box.bottom) list.scrollTop += r.bottom - box.bottom;
      }

      // Enter on the empty box runs a filter form's search through its default
      // button, as the browser's own Enter-to-submit would, so its name/value
      // still post. A record form is never submitted from here.
      function submitFilter() {
        var form = sel.form;
        if (!form || (form.getAttribute('method') || 'get').toLowerCase() !== 'get') return;
        var btn = form.querySelector('button[type="submit"], button:not([type]), input[type="submit"]');
        if (btn && btn.disabled) return;
        if (form.requestSubmit) form.requestSubmit(btn || undefined);
        else if (btn) btn.click();
        else form.submit();
      }

      search.addEventListener('keydown', function (e) {
        var opts = list.querySelectorAll('.crm-ms-opt');
        var cur = list.querySelector('.crm-ms-opt.is-active');
        var i = Array.prototype.indexOf.call(opts, cur);
        if (e.key === 'ArrowDown') {
          e.preventDefault();
          arrowed = true;
          if (panel.hidden) browse();
          else setActive(opts[Math.min(i + 1, opts.length - 1)]);
        } else if (e.key === 'ArrowUp') {
          e.preventDefault();
          arrowed = true;
          if (!panel.hidden) setActive(opts[Math.max(i - 1, 0)]);
        } else if (e.key === 'Enter') {
          e.preventDefault();
          var typed = search.value.trim();
          // Several serials typed, then Enter: take them all, or wait for the
          // search to find them.
          if (batchScan && searchUrl && scanTokens(typed).length > 1) {
            if (!takeBatch(scanTokens(typed))) pendingScan = typed;
            return;
          }
          // A scanner's Enter (it usually beats the quiet timer), or a code
          // typed whole: the record it names exactly, unless an option was
          // arrowed to.
          var hit = typed && !arrowed ? exactMatch(typed) : null;
          if (hit) { takeScan(hit); return; }
          // A remote list still showing the last search is not an answer:
          // its highlight is an earlier pick (selected), and clicking it took
          // that serial off instead of adding the one typed -- the scanner's
          // Enter always beats the search. Wait for the results instead.
          if (cur && searchUrl && !arrowed && listTerm !== search.value) cur = null;
          if (typed && searchUrl && !cur) { pendingScan = typed; return; }
          // On the empty box the highlight is only acted on once arrowed to:
          // after a pick it still sits on that option, and Enter then is to
          // run the filter, not to take the pick back off.
          if (!panel.hidden && cur && (typed || arrowed)) { cur.click(); return; }
          if (!typed) {
            // The scanner's Enter arriving just after its scan was taken.
            if (Date.now() < swallowEnterUntil) return;
            open(false);
            submitFilter();
          }
        } else if (e.key === 'Backspace' && !search.value) {
          // Backspace on the empty box takes off the last tag.
          var chosen = options().filter(function (o) { return o.selected; });
          if (chosen.length) { e.preventDefault(); unpick(chosen[chosen.length - 1]); }
        } else if (e.key === 'Escape') {
          if (!panel.hidden) { e.preventDefault(); open(false); }
        } else if (e.key === 'Tab') {
          open(false);
        }
      });
      // isConnected: toggling an option rebuilds the list, so by the time the
      // click reaches document its target has been detached -- and a detached
      // node is not "inside" wrap.
      document.addEventListener('click', function (e) {
        if (e.target.isConnected && !wrap.contains(e.target) && !panel.hidden) open(false);
      });
      // Leaving the box (Tab, or a click elsewhere) drops a half-typed search.
      search.addEventListener('blur', function () {
        if (!panel.hidden) return;
        search.value = '';
        burst = null;
        wrap.classList.remove('has-term');
      });

      paint();
    });
  }

  // --- Select-all / bulk actions ------------------------------------------
  // Single <select> needs no JS replacement — a native select is already
  // keyboard- and screen-reader friendly, and .crm-input styles it. This only
  // marks empty-valued selects so CSS can grey out the placeholder option.
  // Both spellings are in the templates: data-crm-select on the filter bars,
  // data-crm-single on the record forms. They mean the same thing, and only the
  // first was matched, so the forms' placeholder options never greyed out.

  // How much vertical space a drop-down popover has before the viewport, the
  // next route line, or a scrolling card edge cuts it off.
  function popoverRoomBelow(anchor, rect) {
    var gap = 6;
    var vh = document.documentElement.clientHeight || window.innerHeight;
    var room = vh - rect.bottom - 8;
    var line = anchor.closest('.taxi-route-line');
    if (line) {
      var sib = line.nextElementSibling;
      if (sib && sib.getBoundingClientRect) {
        var sr = sib.getBoundingClientRect();
        if (sr.top > rect.bottom) room = Math.min(room, sr.top - rect.bottom - gap);
      }
    }
    var clip = anchor.closest('.crm-lineitems-scroll, .crm-dialog-body');
    if (clip) {
      var cr = clip.getBoundingClientRect();
      room = Math.min(room, cr.bottom - rect.bottom - gap);
    }
    return room;
  }

  function initSingleSelect(root) {
    var scope = root || document;
    var seen = [];
    function add(list) {
      Array.prototype.forEach.call(list, function (el) {
        if (seen.indexOf(el) === -1) seen.push(el);
      });
    }
    // The opted-in ones, plus every other single select on a converted page --
    // filter bars, per-page, the form fields that never carried the attribute.
    // "Custom everywhere" is the point; the exclusions below are the selects
    // that are either already handled or are not really controls.
    add(scope.querySelectorAll('select[data-crm-select], select[data-crm-single]'));
    // initAll is also called with a fragment as root after a pane swaps in
    // (only_credit, only_debit, the lazy tabs). There .crm-page is an ANCESTOR
    // of root, not a descendant, so the descendant selector below would match
    // nothing and that pane would keep its native dropdowns.
    var inPage = scope.closest ? scope.closest('.crm-page') : null;
    add(scope.querySelectorAll(inPage ? 'select' : '.crm-page select'));

    seen.forEach(function (sel) {
      if (sel.multiple) return;                                   // initMultiSelect owns these
      if (sel.size > 1) return;                                   // a list box, not a dropdown
      if (sel.hasAttribute('data-crm-plain')) return;             // explicit opt-out
      if (sel.closest('.crm-dtp-pop')) return;                    // the date picker's own chrome
      if (sel.closest('.rails-bootstrap-forms-datetime-select')) return; // hidden Rails fallback
      // A date_select part -- model[created_at(1i)] and friends. The wrapper
      // above catches these when bootstrap_form rendered them, but the name is
      // what actually identifies one, and initDateTimeField owns them.
      if (/\(\d+i\)/.test(sel.name || '')) return;
      if (sel.dataset.crmSelectInit === 'true') return;
      sel.dataset.crmSelectInit = 'true';

      var wrap = document.createElement('div');
      wrap.className = 'crm-cs';
      sel.parentNode.insertBefore(wrap, sel);
      sel.classList.add('crm-cs-native');
      wrap.appendChild(sel);

      var field = document.createElement('button');
      field.type = 'button';
      field.className = 'crm-cs-field';
      field.setAttribute('aria-haspopup', 'listbox');
      field.setAttribute('aria-expanded', 'false');
      field.innerHTML = '<span class="crm-cs-text"></span><span class="crm-cs-caret" aria-hidden="true"></span>';
      wrap.appendChild(field);

      var panel = document.createElement('div');
      panel.className = 'crm-cs-panel';
      panel.hidden = true;
      panel.innerHTML =
        '<input type="text" class="crm-cs-search" placeholder="Search…" aria-label="Filter options">' +
        '<ul class="crm-cs-list" role="listbox"></ul>';
      wrap.appendChild(panel);

      var search = panel.querySelector('.crm-cs-search');
      var list = panel.querySelector('.crm-cs-list');
      var text = field.querySelector('.crm-cs-text');
      // A short list is faster to scan than to type into -- unless the select
      // carries data-crm-searchable: a list that grows with the records (the
      // staff picker on Pay Advance) is searched however short it is today.
      function wantsSearch() {
        return sel.hasAttribute('data-crm-searchable') || sel.options.length > 8;
      }
      var searchable = wantsSearch();
      if (!searchable) search.hidden = true;

      // The blank first option Rails renders for :prompt / :include_blank is
      // the placeholder, not a real choice -- but it stays selectable, because
      // clearing an optional filter has to remain possible.
      function placeholder() {
        var first = sel.options[0];
        if (sel.getAttribute('data-placeholder')) return sel.getAttribute('data-placeholder');
        if (first && first.value === '') return first.textContent.trim() || 'Select…';
        return 'Select…';
      }

      function paint() {
        var o = sel.selectedIndex >= 0 ? sel.options[sel.selectedIndex] : null;
        var empty = !o || o.value === '';
        text.textContent = empty ? placeholder() : o.textContent.trim();
        field.classList.toggle('is-placeholder', empty);
        field.disabled = sel.disabled;
        sel.classList.toggle('is-placeholder', empty);
      }

      // The visible control is `field`, a <button>; the native <select> is only
      // the value. Anything that disables the select while a request is in
      // flight -- initSubmitOnChange does exactly this for the inline agent and
      // status pickers -- therefore has to be mirrored onto the button, or the
      // cell stays dead after the request finishes and only a page refresh
      // brings it back. paint() runs on VALUE changes, which a re-enable is
      // not, so watch the attribute itself.
      if (window.MutationObserver) {
        new MutationObserver(function () {
          field.disabled = sel.disabled;
        }).observe(sel, { attributes: true, attributeFilter: ['disabled'] });
      }

      function build(term) {
        term = (term || '').trim().toLowerCase();
        list.innerHTML = '';
        var shown = 0;
        Array.prototype.forEach.call(sel.options, function (o, i) {
          // A hidden option is not offered at all (the sale and transfer line
          // pickers hide what the branch holds none of).
          if (o.hidden) return;
          var label = o.textContent.trim();
          if (term && label.toLowerCase().indexOf(term) === -1) return;
          var li = document.createElement('li');
          li.className = 'crm-cs-opt';
          li.setAttribute('role', 'option');
          li.setAttribute('data-index', String(i));
          li.setAttribute('aria-selected', o.selected ? 'true' : 'false');
          if (o.selected) li.className += ' is-selected';
          if (o.disabled) li.className += ' is-disabled';
          if (o.value === '') li.className += ' is-blank';
          var group = o.parentNode && o.parentNode.tagName === 'OPTGROUP'
            ? o.parentNode.getAttribute('label') : null;
          // data-hint: a secondary figure drawn muted at the right of the option
          // (the voucher form's product picker: stock and sale price). Only in
          // the list -- the label alone is searched and shown once chosen.
          var hint = o.getAttribute('data-hint');
          if (hint) {
            var name = document.createElement('span');
            name.className = 'crm-cs-opt-label';
            name.textContent = label;
            var aside = document.createElement('span');
            aside.className = 'crm-cs-hint';
            var tone = o.getAttribute('data-hint-tone');
            if (tone) aside.className += ' is-' + tone;
            aside.textContent = hint;
            li.className += ' has-hint';
            li.appendChild(name);
            li.appendChild(aside);
          } else {
            li.textContent = label;
          }
          if (group) li.setAttribute('data-group', group);
          list.appendChild(li);
          shown++;
        });
        if (!shown) {
          var none = document.createElement('li');
          none.className = 'crm-cs-none';
          none.textContent = 'No matches';
          list.appendChild(none);
        }
      }

      // The option to start on after a search: one with a part of its
      // "title ⟶ code" label (arrow_label) equal to the term, else the first.
      // A scanned code then lands on its own product, not on one whose name
      // merely contains those digits, and the scanner's Enter picks it.
      function bestMatch(term) {
        var opts = list.querySelectorAll('.crm-cs-opt');
        term = (term || '').trim().toLowerCase();
        if (term) {
          for (var i = 0; i < opts.length; i++) {
            var o = sel.options[parseInt(opts[i].getAttribute('data-index'), 10)];
            var parts = o ? o.textContent.split('⟶') : [];
            for (var j = 0; j < parts.length; j++) {
              if (parts[j].trim().toLowerCase() === term) return opts[i];
            }
          }
        }
        return opts[0];
      }

      function active() { return list.querySelector('.crm-cs-opt.is-active'); }
      function setActive(li) {
        var cur = active();
        if (cur) cur.classList.remove('is-active');
        if (!li) return;
        li.classList.add('is-active');

        // Scroll the list by hand rather than with scrollIntoView. "nearest"
        // stops the instant the option's own box is inside the viewport, which
        // left the row ABOVE it sliced in half at the top edge -- it reads as a
        // rendering fault rather than as a scrolled list. Snapping to whole
        // rows keeps every visible option intact.
        //
        // Measured with getBoundingClientRect, not offsetTop: .crm-cs-list is
        // position:static, so an option's offsetParent is the PANEL and its
        // offsetTop carries the search box's height.
        var h = li.offsetHeight || 1;
        var top = li.getBoundingClientRect().top - list.getBoundingClientRect().top + list.scrollTop;
        var bottom = top + h;
        if (top < list.scrollTop) {
          list.scrollTop = Math.floor(top / h) * h;
        } else if (bottom > list.scrollTop + list.clientHeight) {
          list.scrollTop = Math.ceil((bottom - list.clientHeight) / h) * h;
        }
      }

      // Inside a horizontally scrolling table the panel cannot be positioned
      // against its cell: the wrapper clips it, and lifting the wrapper's
      // overflow to let it out both releases the scrolled table over the page
      // chrome AND resets scrollLeft to 0, which snapped the table back to the
      // left and carried the just-opened panel off-screen.
      //
      // Pin it to the viewport instead. Nothing about the scroll container has
      // to change, so the table keeps its scroll position and its clipping.
      //
      // A .crm-dialog-body clips the same way, for the same reason: it carries
      // overflow-y:auto so a long dialog scrolls, which cropped an open picker
      // to a sliver at the body's edge. It needs the fixed treatment whether or
      // not it currently overflows -- the panel opens BELOW the field, so it
      // escapes the body's bounds even when the body itself is short.
      function inScroller() {
        // Taxi voucher route rows (.crm-lineitems-scroll) use overflow-x:auto
        // for wide line grids; that also clips a absolutely positioned panel
        // opening below the Vehicle / Product pickers at the card's bottom edge.
        var lineScroll = field.closest('.crm-lineitems-scroll');
        if (lineScroll) return lineScroll;
        var wrap = field.closest('.crm-table-wrap');
        if (wrap && wrap.scrollWidth > wrap.clientWidth) return wrap;
        return field.closest('.crm-dialog-body');
      }
      function placeFixed() {
        if (!inScroller()) return;
        var r = field.getBoundingClientRect();
        panel.style.position = 'fixed';
        panel.style.left = 'auto';
        panel.style.right = 'auto';
        panel.style.minWidth = Math.max(r.width, 192) + 'px';
        var h = panel.offsetHeight || 220;
        var gap = 4;
        var below = popoverRoomBelow(field, r);
        var top = r.bottom + gap;
        if (h + gap > below && r.top - h - gap >= 8) top = r.top - h - gap;
        panel.style.top = top + 'px';
        // Keep it on screen when the field is near the right edge.
        var w = panel.offsetWidth || Math.max(r.width, 192);
        var left = Math.min(r.left, document.documentElement.clientWidth - w - 8);
        panel.style.left = Math.max(8, left) + 'px';
      }
      function clearFixed() {
        panel.style.position = '';
        panel.style.left = '';
        panel.style.right = '';
        panel.style.top = '';
        panel.style.minWidth = '';
      }

      // position:fixed is relative to the VIEWPORT, so the coordinates
      // placeFixed() captured at open time go stale the moment anything
      // scrolls: the row moves and the panel stays put, leaving it hovering
      // over unrelated rows several hundred pixels away. Re-anchor while it is
      // open, and close it if its field scrolls out of sight entirely.
      //
      // Capture-phase and on window, so it also fires for scrolls of the table
      // wrapper and any other scrollable ancestor, which do not bubble.
      function reanchor() {
        if (panel.hidden) return;
        var r = field.getBoundingClientRect();
        if (r.bottom < 0 || r.top > document.documentElement.clientHeight) {
          close();
          return;
        }
        placeFixed();
      }

      function bindReanchor(on) {
        var fn = on ? 'addEventListener' : 'removeEventListener';
        window[fn]('scroll', reanchor, true);
        window[fn]('resize', reanchor);
      }

      function open() {
        if (sel.disabled) return;
        // Re-decided per open: a select filled after load (the voucher form's
        // serial picker starts with one option) needs search once it is long.
        searchable = wantsSearch();
        search.hidden = !searchable;
        panel.hidden = false;
        field.setAttribute('aria-expanded', 'true');
        build('');
        placeFixed();
        bindReanchor(true);
        if (searchable) { search.value = ''; search.focus(); }
        setActive(list.querySelector('.crm-cs-opt.is-selected') || list.querySelector('.crm-cs-opt'));
      }
      function close() {
        panel.hidden = true;
        clearFixed();
        bindReanchor(false);
        field.setAttribute('aria-expanded', 'false');
      }

      // The native <select> stays the value: it is what serialises, and
      // dispatching change on it keeps every existing listener working --
      // inline onchange attributes, initBalancePreview's account watcher,
      // initSubmitOnChange, and anything else bound before this ran.
      function choose(li) {
        if (!li || li.classList.contains('is-disabled')) return;
        var i = parseInt(li.getAttribute('data-index'), 10);
        if (isNaN(i)) return;
        if (sel.selectedIndex !== i) {
          sel.selectedIndex = i;
          sel.dispatchEvent(new Event('input', { bubbles: true }));
          sel.dispatchEvent(new Event('change', { bubbles: true }));
        }
        paint();
        close();
        field.focus();
      }

      field.addEventListener('click', function (e) {
        e.preventDefault();
        if (panel.hidden) open(); else close();
      });
      // Arrow / Enter / Escape / Tab while the list is open. Shared by the
      // panel (focus in the search box) and the field: a list of 8 or fewer has
      // no search box, so focus STAYS on the field when it opens -- and the
      // field's handler used to treat every ArrowDown/Enter as "open", which
      // re-opened the list at the current value instead of moving or choosing.
      // Arrow keys did nothing on every short dropdown.
      function navKey(e) {
        var opts = list.querySelectorAll('.crm-cs-opt');
        var cur = active();
        var i = Array.prototype.indexOf.call(opts, cur);
        if (e.key === 'ArrowDown') { e.preventDefault(); setActive(opts[Math.min(i + 1, opts.length - 1)]); }
        else if (e.key === 'ArrowUp') { e.preventDefault(); setActive(opts[Math.max(i - 1, 0)]); }
        // Home/End only from the field: in the search box they move the caret.
        else if (e.key === 'Home' && e.target === field) { e.preventDefault(); setActive(opts[0]); }
        else if (e.key === 'End' && e.target === field) { e.preventDefault(); setActive(opts[opts.length - 1]); }
        // In a filter, Enter on an option picks it AND runs the search (see
        // submitFilter): type "991", Enter, results. Space and a mouse click
        // only pick, so several filters can still be set before searching.
        else if (e.key === 'Enter') {
          e.preventDefault();
          var picked = cur && !cur.classList.contains('is-disabled');
          choose(cur);
          if (picked) submitFilter();
        }
        else if (e.key === ' ' && e.target === field) { e.preventDefault(); choose(cur); }
        else if (e.key === 'Escape') { e.preventDefault(); close(); field.focus(); }
        else if (e.key === 'Tab') { close(); }
        else return false;
        return true;
      }

      // In a filter (a GET search form), Enter runs the search, as it does in
      // the form's text boxes: on an option it picks it and submits (navKey);
      // on the closed field it submits what is already picked — it used to
      // re-open the list instead. The submit goes through the form's default
      // button, as the browser's own Enter-to-submit does, so its name/value
      // still post. Arrow keys, Space and typing still open the list; record
      // forms keep Enter-to-open and Enter-to-pick only.
      function submitFilter() {
        var form = sel.form;
        if (!form || (form.getAttribute('method') || 'get').toLowerCase() !== 'get') return false;
        var btn = form.querySelector('button[type="submit"], button:not([type]), input[type="submit"]');
        if (btn && btn.disabled) return true;
        if (form.requestSubmit) form.requestSubmit(btn || undefined);
        else if (btn) btn.click();
        else form.submit();
        return true;
      }

      field.addEventListener('keydown', function (e) {
        if (!panel.hidden && navKey(e)) return;
        if (panel.hidden && e.key === 'Enter' && submitFilter()) {
          e.preventDefault();
          return;
        }
        if (panel.hidden && (e.key === 'ArrowDown' || e.key === 'ArrowUp' || e.key === 'Enter' || e.key === ' ')) {
          e.preventDefault(); open();
          return;
        }
        // Typing on the closed field starts a search with that character, as
        // Chosen did -- the voucher form moves focus onto the next line's
        // product picker after each pick, so the next product is just typed.
        if (e.key.length === 1 && !e.ctrlKey && !e.metaKey && !e.altKey &&
            wantsSearch()) {
          open();
          if (panel.hidden) return;
          e.preventDefault();
          search.value = e.key;
          build(e.key);
          setActive(list.querySelector('.crm-cs-opt'));
        }
      });

      list.addEventListener('click', function (e) {
        var li = e.target.closest ? e.target.closest('.crm-cs-opt') : null;
        if (li) { e.preventDefault(); choose(li); }
      });
      list.addEventListener('mousemove', function (e) {
        var li = e.target.closest ? e.target.closest('.crm-cs-opt') : null;
        if (li) setActive(li);
      });

      panel.addEventListener('keydown', navKey);
      search.addEventListener('input', function () {
        build(search.value);
        setActive(bestMatch(search.value));
      });

      document.addEventListener('click', function (e) {
        if (!panel.hidden && !wrap.contains(e.target)) close();
      });

      // Anything that sets the value programmatically -- the balance preview's
      // account preselect, a .js.erb pane swap, another script -- repaints.
      sel.addEventListener('change', paint);

      paint();
    });
  }

  // --- Table search + sort -------------------------------------------------
  // Replaces bootstrap-table's client-side box. Filters and sorts only the rows
  // already on the page; the server-side Ransack form still owns real querying.
  // The free-text field of the server filter form nearest to a table's search
  // box: a visible text/search input named q[..._cont] (or d[...] on archived
  // tabs) in a GET form. Nearest first, walking out from the box, so each tab
  // pane finds its own form. A combined field (name_or_bill_or_..._cont) is
  // the page's real search, so it wins over a single-column one.
  function findServerSearchField(box) {
    var pane = box.closest('[data-crm-pane]');
    for (var el = box.parentElement; el; el = el.parentElement) {
      var found = Array.prototype.filter.call(
        el.querySelectorAll('input[name*="_cont]"]'),
        function (i) {
          // Never the other tab's form (active vs archived).
          var p = i.closest('[data-crm-pane]');
          if (p && p !== pane) return false;
          return (i.type === 'search' || i.type === 'text') && i.form &&
                 (i.form.method || 'get').toLowerCase() === 'get' &&
                 !i.closest('[data-crm-table]');
        });
      if (found.length) {
        return found.filter(function (i) { return i.name.indexOf('_or_') !== -1; })[0] || found[0];
      }
      if (el.classList && el.classList.contains('crm-page')) break;
    }
    return null;
  }

  function initTables(root) {
    var tables = (root || document).querySelectorAll('table[data-crm-table]');
    Array.prototype.forEach.call(tables, function (tbl) {
      if (tbl.dataset.crmTableInit === 'true') return;
      tbl.dataset.crmTableInit = 'true';

      var body = tbl.tBodies[0];
      if (!body) return;
      var scope = tbl.closest('[data-crm-pane]') || tbl.parentNode;
      var box = scope.querySelector('[data-crm-filter]');
      var empty = scope.querySelector('[data-crm-empty]');

      function rows() {
        return Array.prototype.filter.call(body.rows, function (r) {
          // data-crm-row-detail marks the expandable panel that belongs to the
          // row above it (the voucher accordion on purchase_sale_details). Its
          // own text is not what the user is searching, and an empty detail row
          // matches every term — so it is not a row in its own right here, and
          // follows whatever happens to its parent instead.
          // data-crm-group-row marks a structural row inside the body -- a
          // group heading or a subtotal (the trial balance groups its accounts
          // by type). It is not a record, so it must not be matched against
          // the term, and it must not count towards "nothing matched".
          return !r.hasAttribute('data-crm-empty-row') &&
                 !r.hasAttribute('data-crm-row-detail') &&
                 !r.hasAttribute('data-crm-group-row');
        });
      }

      function apply() {
        var term = (box && box.value || '').trim().toLowerCase();
        var shown = 0;
        rows().forEach(function (r) {
          var hit = !term || r.textContent.toLowerCase().indexOf(term) !== -1;
          r.hidden = !hit;
          // Carry the detail row with the row it details, or filtering leaves
          // a run of blank rows where the hidden vouchers used to be.
          var next = r.nextElementSibling;
          if (next && next.hasAttribute('data-crm-row-detail')) next.hidden = !hit;
          if (hit) shown++;
        });

        // Group headings and subtotals follow their members: a heading left
        // standing over nothing, or a subtotal for rows the filter just hid,
        // reads as a bug. Hidden whenever no data row between this group row
        // and the next one survived.
        var groupRows = body.querySelectorAll('[data-crm-group-row]');
        Array.prototype.forEach.call(groupRows, function (g) {
          if (!term) { g.hidden = false; return; }
          var any = false;
          for (var n = g.nextElementSibling; n; n = n.nextElementSibling) {
            if (n.hasAttribute('data-crm-group-row')) break;
            if (!n.hidden) { any = true; break; }
          }
          // A subtotal closes its group rather than opening one, so it looks
          // backwards for the rows it sums.
          if (!any && g.hasAttribute('data-crm-group-foot')) {
            for (var p = g.previousElementSibling; p; p = p.previousElementSibling) {
              if (p.hasAttribute('data-crm-group-row')) break;
              if (!p.hidden) { any = true; break; }
            }
          }
          g.hidden = !any;
        });

        // The "no results" state belongs to the filter, so it only appears when
        // a search actually hid everything — not when the table is simply empty.
        if (empty) empty.hidden = !(term && shown === 0);
      }

      // Server search. A search box over ONE page of a paginated list found
      // nothing on the other pages, so a record that existed "could not be
      // found". Where the page has a server (Ransack) filter form with a
      // free-text field, the box drives THAT field instead: Enter submits the
      // form, so the search covers every record, keeps the other filters, and
      // starts again from page 1. Only pages without one keep filtering the
      // rows on screen.
      var serverField = box && findServerSearchField(box);
      if (serverField) {
        box.value = serverField.value;
        box.placeholder = 'Search all records, then press Enter';
        box.setAttribute('aria-label', 'Search all records');
        var submitSearch = function () {
          serverField.value = box.value.trim();
          var form = serverField.form;
          if (form.requestSubmit) form.requestSubmit(); else form.submit();
        };
        box.addEventListener('keydown', function (e) {
          if (e.key === 'Enter') { e.preventDefault(); submitSearch(); }
        });
        // The clear (x) button of a type=search box: clearing a search that
        // is applied should show everything again, not wait for Enter.
        box.addEventListener('search', function () {
          if (!box.value && serverField.value) submitSearch();
        });
      } else if (box) {
        box.addEventListener('input', apply);
      }

      var headers = tbl.querySelectorAll('th[data-crm-sort]');
      Array.prototype.forEach.call(headers, function (th) {
        th.addEventListener('click', function () {
          var idx = Array.prototype.indexOf.call(th.parentNode.cells, th);
          var dir = th.dataset.crmDir === 'asc' ? 'desc' : 'asc';
          Array.prototype.forEach.call(headers, function (h) {
            delete h.dataset.crmDir;
            h.classList.remove('is-asc', 'is-desc');
          });
          th.dataset.crmDir = dir;
          th.classList.add(dir === 'asc' ? 'is-asc' : 'is-desc');

          var numeric = th.getAttribute('data-crm-sort') === 'num';
          rows().sort(function (a, b) {
            var x = (a.cells[idx] && a.cells[idx].textContent || '').trim();
            var y = (b.cells[idx] && b.cells[idx].textContent || '').trim();
            var r = numeric
              ? (parseFloat(x.replace(/[^0-9.-]/g, '')) || 0) - (parseFloat(y.replace(/[^0-9.-]/g, '')) || 0)
              : x.localeCompare(y, undefined, { numeric: true, sensitivity: 'base' });
            return dir === 'asc' ? r : -r;
          }).forEach(function (r) {
            // Re-append the detail row immediately behind its parent, or
            // sorting shuffles the panels away from the rows they belong to
            // and an accordion opens somebody else's line items.
            var detail = r.nextElementSibling;
            body.appendChild(r);
            if (detail && detail.hasAttribute('data-crm-row-detail')) body.appendChild(detail);
          });
        });
      });

      apply();
    });
  }

  // --- Select-all / bulk actions ------------------------------------------
  // The bulk buttons post the checked ids; this only wires the master checkbox
  // and keeps the action buttons disabled while nothing is selected.
  function initBulk(root) {
    var scopes = (root || document).querySelectorAll('[data-crm-bulk]');
    Array.prototype.forEach.call(scopes, function (scope) {
      if (scope.dataset.crmBulkInit === 'true') return;
      scope.dataset.crmBulkInit = 'true';

      var master = scope.querySelector('[data-crm-check-all]');
      function boxes() {
        return Array.prototype.filter.call(
          scope.querySelectorAll('input[name="object_ids[]"]'),
          function (c) { var r = c.closest('tr'); return !r || !r.hidden; }
        );
      }
      function sync() {
        var all = boxes();
        var on = all.filter(function (c) { return c.checked; });
        if (master) {
          master.checked = all.length > 0 && on.length === all.length;
          master.indeterminate = on.length > 0 && on.length < all.length;
        }
        Array.prototype.forEach.call(scope.querySelectorAll('[data-crm-needs-selection]'), function (b) {
          b.disabled = on.length === 0;
        });
        // Selection actions (bulk status / assign) are not merely disabled with
        // an empty selection: they are absent from the toolbar until there is
        // something to act on, so the default toolbar stays short.
        Array.prototype.forEach.call(scope.querySelectorAll('[data-crm-selection-only]'), function (b) {
          b.hidden = on.length === 0;
        });
      }
      if (master) {
        master.addEventListener('change', function () {
          boxes().forEach(function (c) { c.checked = master.checked; });
          sync();
        });
      }
      scope.addEventListener('change', function (e) {
        if (e.target.name === 'object_ids[]') sync();
      });
      sync();
    });
  }

  // Taxi sale list: Company Bill row checkboxes (not object_ids[] bulk).
  function initCompanyBillSelect(root) {
    var scope = root && root.querySelector ? root : document;
    var master = scope.querySelector('#master-company-bill');
    if (!master || master.dataset.crmCompanyBillInit === 'true') return;
    master.dataset.crmCompanyBillInit = 'true';

    function rowBoxes() {
      var table = master.closest('table');
      if (!table || !table.tBodies[0]) return [];
      return Array.prototype.filter.call(
        table.tBodies[0].querySelectorAll('input.company-bill-select'),
        function (cb) {
          var row = cb.closest('tr');
          return row && !row.hidden && !row.hasAttribute('data-crm-row-detail');
        }
      );
    }

    master.addEventListener('change', function () {
      var checked = master.checked;
      rowBoxes().forEach(function (cb) { cb.checked = checked; });
    });
  }

  // --- Date range -----------------------------------------------------------
  // Replaces the jQuery daterangepicker on the leads filters. That widget was
  // purely a front-end for two hidden Ransack fields (*_gteq / *_lteq, format
  // "YYYY-MM-DD HH:MM:SS"); this writes exactly the same values, so the server
  // side is untouched. Presets mirror the old `ranges` list.
  function initDateRange(root) {
    var fields = (root || document).querySelectorAll('[data-crm-range]');
    Array.prototype.forEach.call(fields, function (box) {
      if (box.dataset.crmRangeInit === 'true') return;
      box.dataset.crmRangeInit = 'true';

      var from = box.querySelector('[data-crm-range-from]');
      var to = box.querySelector('[data-crm-range-to]');
      var gteq = document.getElementById(box.getAttribute('data-crm-range-gteq'));
      var lteq = document.getElementById(box.getAttribute('data-crm-range-lteq'));
      var preset = box.querySelector('[data-crm-range-preset]');
      var clear = box.querySelector('[data-crm-range-clear]');
      if (!from || !to || !gteq || !lteq) return;

      function pad(n) { return (n < 10 ? '0' : '') + n; }
      function ymd(d) {
        return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate());
      }

      // Two formats are in play. The leads filters expect Ransack datetime
      // bounds ("YYYY-MM-DD HH:MM:SS"); the /crms filter historically stored
      // plain "YYYY/MM/DD" from its daterangepicker. data-crm-range-format
      // picks the one this field needs so each page's query is unchanged.
      var fmt = box.getAttribute('data-crm-range-format') || 'datetime';

      function sync() {
        if (fmt === 'slash') {
          gteq.value = from.value ? from.value.replace(/-/g, '/') : '';
          lteq.value = to.value ? to.value.replace(/-/g, '/') : '';
        } else {
          gteq.value = from.value ? from.value + ' 00:00:00' : '';
          lteq.value = to.value ? to.value + ' 23:59:59' : '';
        }
        if (clear) clear.hidden = !(from.value || to.value);
      }

      function applyPreset(key) {
        var now = new Date();
        var s = null, e = new Date();
        switch (key) {
          case 'today': s = new Date(); break;
          case 'yesterday':
            s = new Date(); s.setDate(s.getDate() - 1);
            e = new Date(s); break;
          case 'last7':  s = new Date(); s.setDate(s.getDate() - 6); break;
          case 'last30': s = new Date(); s.setDate(s.getDate() - 29); break;
          case 'month':
            s = new Date(now.getFullYear(), now.getMonth(), 1);
            e = new Date(now.getFullYear(), now.getMonth() + 1, 0); break;
          case 'lastmonth':
            s = new Date(now.getFullYear(), now.getMonth() - 1, 1);
            e = new Date(now.getFullYear(), now.getMonth(), 0); break;
          case 'year':
            s = new Date(now.getFullYear(), 0, 1);
            e = new Date(now.getFullYear(), 11, 31); break;
          case 'lastyear':
            s = new Date(now.getFullYear() - 1, 0, 1);
            e = new Date(now.getFullYear() - 1, 11, 31); break;
          case 'year1':  s = new Date(); s.setFullYear(s.getFullYear() - 1); break;
          case 'year2':  s = new Date(); s.setFullYear(s.getFullYear() - 2); break;
          case 'year5':  s = new Date(); s.setFullYear(s.getFullYear() - 5); break;
          default: return;
        }
        from.value = ymd(s);
        to.value = ymd(e);
        announce();
        sync();
      }

      // Setting .value in script fires nothing, so the two inputs are told
      // explicitly. Nothing here listens for it -- sync() is still called
      // directly, below -- but initDateInput's picker sits over these inputs
      // and repaints its caption from exactly this event.
      function announce() {
        [from, to].forEach(function (input) {
          input.dispatchEvent(new Event('input', { bubbles: true }));
        });
      }

      from.addEventListener('change', sync);
      to.addEventListener('change', sync);
      if (preset) {
        preset.addEventListener('change', function () {
          if (preset.value) applyPreset(preset.value);
          preset.value = '';
        });
      }
      if (clear) {
        clear.addEventListener('click', function (e) {
          e.preventDefault();
          from.value = ''; to.value = '';
          announce();
          sync();
        });
      }
      sync();
    });
  }

  // --- Toasts --------------------------------------------------------------
  // The toast itself is crm_toast.js (loaded first, on both shells), so the
  // Bootstrap-shell pages raise the same one. flash(message, ok) keeps its old
  // signature -- every existing call site passes a boolean -- and gains an
  // optional opts argument for the cases that want a different tone or dwell
  // time.
  function toast(message, kind, opts) {
    return window.crmToast(message, kind, opts);
  }

  function flash(message, ok, opts) {
    return toast(message, ok ? 'ok' : 'bad', opts);
  }

  // --- Confirm dialog ------------------------------------------------------
  // The Bootstrap pages ask through the data-confirm-modal gem ("Please
  // confirm" / "Yes, I'm sure" — app/assets/javascripts/chechbox-index.js).
  // That gem is jQuery-based and is not loaded here, so this used to fall
  // through to window.confirm, which the browser draws as its own chrome box
  // titled with the hostname. Same wording and same choices, drawn in the page.
  //
  // Returns a Promise so callers can keep their existing flow; window.confirm
  // was synchronous, so every call site awaits this instead of branching on it.
  function crmConfirm(opts) {
    opts = opts || {};
    var text   = opts.text || 'Are you sure?';
    var title  = opts.title || 'Please confirm';
    var commit = opts.commit || "Yes, I'm sure";
    var danger = opts.danger !== false;
    // FontAwesome is stylesheet-only here (see layouts/application.html.erb), so
    // an <i> is all an icon needs. The caller names the action's own icon; the
    // fallbacks say which KIND of question this is when it has none.
    var icon   = opts.icon || (danger ? 'fa-triangle-exclamation' : 'fa-circle-question');

    // <dialog> is what the downloads dock already uses. If it is unavailable,
    // fall back rather than silently dropping the confirmation step.
    var dlg = document.createElement('dialog');
    if (typeof dlg.showModal !== 'function') {
      return Promise.resolve(window.confirm(text));
    }

    dlg.className = 'crm-dialog crm-dialog--confirm';
    dlg.innerHTML =
      '<div class="crm-dialog-head">' +
        '<h2 class="crm-dialog-title"></h2>' +
        '<button type="button" class="crm-dialog-x" data-crm-confirm="no" aria-label="Close">&times;</button>' +
      '</div>' +
      '<div class="crm-dialog-body crm-dialog-body--confirm">' +
        '<span class="crm-confirm-icon" aria-hidden="true"><i class="fas"></i></span>' +
        '<div class="crm-confirm-copy">' +
          '<p class="crm-dialog-text"></p>' +
          '<p class="crm-dialog-sub" hidden></p>' +
        '</div>' +
      '</div>' +
      '<div class="crm-dialog-foot">' +
        '<button type="button" class="crm-btn crm-btn--ghost" data-crm-confirm="no"></button>' +
        '<button type="button" class="crm-btn" data-crm-confirm="yes">' +
          '<i class="fas" aria-hidden="true"></i><span></span>' +
        '</button>' +
      '</div>';

    var badge = dlg.querySelector('.crm-confirm-icon');
    badge.firstChild.classList.add(icon);
    if (danger) badge.classList.add('crm-confirm-icon--danger');

    // textContent, not innerHTML: the message can carry a record title.
    dlg.querySelector('.crm-dialog-title').textContent = title;
    dlg.querySelector('.crm-dialog-text').textContent = text;
    if (opts.sub) {
      var sub = dlg.querySelector('.crm-dialog-sub');
      sub.textContent = opts.sub;
      sub.hidden = false;
    }
    dlg.querySelector('[data-crm-confirm="no"].crm-btn').textContent = opts.cancel || 'Cancel';

    var yes = dlg.querySelector('[data-crm-confirm="yes"]');
    yes.querySelector('i').classList.add(icon);
    yes.querySelector('span').textContent = commit;
    yes.classList.add(danger ? 'crm-btn--danger' : 'crm-btn--primary');

    // .crm-btn is scoped under .crm-page, so the dialog has to live inside one.
    (document.querySelector('.crm-page') || document.body).appendChild(dlg);

    return new Promise(function (resolve) {
      var done = false;
      function finish(ok) {
        if (done) return;
        done = true;
        resolve(ok);
        if (dlg.open) dlg.close();
        if (dlg.parentNode) dlg.parentNode.removeChild(dlg);
      }

      dlg.addEventListener('click', function (e) {
        var b = e.target.closest('[data-crm-confirm]');
        if (b) finish(b.getAttribute('data-crm-confirm') === 'yes');
      });
      // Esc resolves as a cancel. A backdrop click deliberately does not — the
      // question these dialogs ask is destructive, so dismissing it takes a
      // deliberate Cancel or ×, the same as the modal on the Bootstrap pages.
      dlg.addEventListener('cancel', function (e) { e.preventDefault(); finish(false); });

      dlg.showModal();
      yes.focus();
    });
  }

  function csrf() {
    var m = document.querySelector('meta[name="csrf-token"]');
    return m ? m.getAttribute('content') : '';
  }

  function postForm(url, params) {
    var body = new URLSearchParams();
    Object.keys(params).forEach(function (k) {
      var v = params[k];
      if (Array.isArray(v)) v.forEach(function (x) { body.append(k + '[]', x); });
      else body.append(k, v);
    });
    return fetch(url, {
      method: 'POST',
      credentials: 'same-origin',
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        'Accept': 'application/json',
        'X-Requested-With': 'XMLHttpRequest',
        'X-CSRF-Token': csrf()
      },
      body: body.toString()
    });
  }

  function checkedIds(scope) {
    return Array.prototype.map.call(
      (scope || document).querySelectorAll('input[name="object_ids[]"]:checked'),
      function (c) { return c.value; }
    );
  }

  // --- Bulk export ----------------------------------------------------------
  // [data-crm-export-selected] buttons (the voucher lists' Export PDF / Export
  // CSV) carry the report's URL; the ticked ids go along as one comma-joined
  // ?ids=, which the controller narrows the report to. A PDF opens in a new
  // tab (data-crm-export-target="_blank"); a CSV is an attachment, so loading
  // it here downloads it and leaves the list where it is.
  //
  // An a[data-crm-with-selection] (the order lists' Download report) is the
  // whole filtered list when nothing is ticked and the ticked rows when some
  // are: its href gets ?ids= just before the browser follows it, so its own
  // target and modifier-clicks behave as they always did. A link outside the
  // table it reports on (the voucher lists' Print list, in the page header)
  // names where its ticks are in data-crm-selection-scope, so the Archived
  // tab's do not count.
  //
  // Either one with data-crm-export-in-place goes through exportInPlace
  // instead of being followed.
  function initBulkExport() {
    document.addEventListener('click', function (e) {
      var link = e.target.closest('a[data-crm-with-selection]');
      if (link) {
        var base = link.getAttribute('data-crm-base-href') || link.getAttribute('href');
        link.setAttribute('data-crm-base-href', base);
        var scopeSel = link.getAttribute('data-crm-selection-scope');
        var scope = (scopeSel && document.querySelector(scopeSel)) || link.closest('[data-crm-bulk]') || document;
        var picked = checkedIds(scope);
        var target = new URL(base, window.location.origin);
        if (picked.length) target.searchParams.set('ids', picked.join(','));
        link.setAttribute('href', target.pathname + target.search);
        if (link.hasAttribute('data-crm-export-in-place')) {
          e.preventDefault();
          var menu = link.closest('details[open]');
          if (menu) menu.removeAttribute('open');
          exportInPlace(target.toString());
        }
        return;
      }

      var btn = e.target.closest('[data-crm-export-selected]');
      if (!btn) return;
      e.preventDefault();

      var ids = checkedIds(btn.closest('[data-crm-bulk]') || document);
      if (!ids.length) return flash('Please select some records first.', false);

      var url = new URL(btn.getAttribute('data-url'), window.location.origin);
      url.searchParams.set('ids', ids.join(','));
      if (btn.hasAttribute('data-crm-export-in-place')) {
        exportInPlace(url.toString());
      } else if (btn.getAttribute('data-crm-export-target') === '_blank') {
        window.open(url.toString(), '_blank');
      } else {
        window.location.assign(url.toString());
      }
    });
  }

  // An export that leaves the page as it is. Followed, an export link ends in
  // a redirect back to the page, which reopens it as the server first drew it:
  // the users' / staff's Payables and Receivables panes are loaded by script,
  // so that put the user on All records with the pane's filters gone. Asked
  // for as JSON instead, the controller answers with the queued export's token
  // (ApplicationController#export_queued), and the navbar's Downloads tray
  // fetches the file when it is ready. Without a tray, or when the answer is
  // not that JSON (a refused permission answers 406), the link is followed
  // as before, so the user still sees why.
  function exportInPlace(url) {
    if (!window.dzExports || !window.dzExports.ready()) {
      window.location.assign(url);
      return;
    }
    fetch(url, { credentials: 'same-origin', headers: { 'Accept': 'application/json' } })
      .then(function (r) {
        if ((r.headers.get('Content-Type') || '').indexOf('application/json') === -1) return Promise.reject();
        return r.json().then(function (data) { return { ok: r.ok, data: data || {} }; });
      })
      .then(function (res) {
        if (!res.ok || !res.data.token) {
          flash(res.data.error || 'That export could not be started.', false);
          return;
        }
        window.dzExports.watch(res.data.token);
        flash(res.data.notice || 'Your export is being prepared.', true);
      }, function () { window.location.assign(url); });
  }

  // --- Bulk delete / restore ------------------------------------------------
  // app/assets/javascripts/chechbox-index.js implements these with jQuery +
  // dataConfirmModal, and is NOT loaded on this shell — without the code below
  // the bulk buttons would render but do nothing. Same endpoints, same params.
  // A button with data-url posts there instead (the order lists, whose
  // deletes have rules of their own); an answer naming `ids` is the ones that
  // went, and only their rows leave the table.
  function initBulkActions() {
    document.addEventListener('click', function (e) {
      var btn = e.target.closest('.delete-selected, .restore-selected');
      if (!btn || !btn.closest('.crm-index-page')) return;
      e.preventDefault();

      var scope = btn.closest('[data-crm-bulk]') || document;
      var ids = checkedIds(scope);
      if (!ids.length) return flash('Please select some records first.', false);

      var restoring = btn.classList.contains('restore-selected');
      var hard = btn.getAttribute('data-delete-type') === 'hard';
      var word = restoring ? 'restore' : (hard ? 'permanently delete' : 'delete');

      crmConfirm({
        text: 'Are you sure you want to ' + word + ' ' + ids.length + ' record(s)?',
        // Soft delete is the Archived tab, which has a Restore action; hard
        // delete is really_destroy. Worth saying which one is about to happen.
        sub: restoring ? null
           : hard ? 'This cannot be undone.'
           : 'They move to Archived, where they can be restored.',
        commit: restoring ? 'Yes, restore' : "Yes, I'm sure",
        icon: restoring ? 'fa-rotate-left' : 'fa-trash',
        danger: !restoring
      }).then(function (ok) {
        if (!ok) return;

        btn.disabled = true;
        postForm(btn.getAttribute('data-url') || (restoring ? '/bulk_restore_data' : '/bulk_delete_data'), {
          ids: ids,
          table_name: btn.value,
          delete_type: btn.getAttribute('data-delete-type') || 'soft'
        })
          .then(function (r) { return r.json(); })
          .then(function (res) {
            if (res.status === 'ok') {
              var done = Array.isArray(res.ids) ? res.ids.map(String) : ids;
              done.forEach(function (id) {
                var row = document.getElementById('row_' + id);
                if (row) removeRow(row);
              });

              // Same two problems the single-row actions had: the tab counts
              // kept the numbers the page was rendered with, and the pane the
              // rows moved to still holds the server's original table. A hard
              // delete removes them outright, so it only decrements.
              var n = done.length;
              if (restoring)  { bumpTabCount('archived', -n); bumpTabCount('records', n);
                                markPaneStale('records'); }
              else if (hard)  { bumpTabCount('archived', -n); }
              else            { bumpTabCount('records', -n); bumpTabCount('archived', n);
                                markPaneStale('archived'); }
              refreshServerFigures();
            }
            // Some went and some were refused: the reasons are the news.
            flash(res.message || 'Done.', res.status === 'ok' && !res.refused);
          })
          .catch(function () { flash("Records couldn't be updated.", false); })
          .finally(function () { btn.disabled = false; });
      });
    });
  }

  // --- Leads: bulk assign agent / auto assign pool -------------------------
  function initLeadAssign() {
    document.addEventListener('click', function (e) {
      var btn = e.target.closest('#confirmBulkAssign, #confirmAutoAssign');
      if (!btn) return;
      e.preventDefault();

      var auto = btn.id === 'confirmAutoAssign';
      var dlg = document.getElementById(auto ? 'autoAssignPoolModal' : 'bulkAssignAgentModal');
      var sel = document.getElementById(auto ? 'autoAssignPoolSelect' : 'bulkAgentSelect');
      var ids = checkedIds(document);

      if (!sel || !sel.value) {
        return flash(auto ? 'Please select a pool.' : 'Please select an agent.', false);
      }
      if (!auto && !ids.length) return flash('Please select at least one lead first.', false);

      // /crms renders this modal without the data attribute and relied on the
      // same default the old jQuery handler used.
      var url = (dlg && dlg.getAttribute(auto ? 'data-auto-assign-url' : 'data-bulk-assign-url') || '').trim();
      if (!url && !auto) url = '/crms/bulk_assign_agent';
      if (!url) return flash('Assignment endpoint is unavailable.', false);

      btn.disabled = true;
      var params = auto ? { pool_id: sel.value, ids: ids } : { ids: ids, agent_id: sel.value };
      postForm(url, params)
        .then(function (r) { return r.json().then(function (b) { return { ok: r.ok, body: b }; }); })
        .then(function (res) {
          if (res.ok && (!res.body.status || res.body.status === 'ok')) {
            if (dlg && dlg.open) dlg.close();
            flash(res.body.message || 'Leads assigned.', true);
            setTimeout(function () { window.location.reload(); }, 1200);
          } else {
            flash(res.body.message || 'Could not assign leads.', false);
            btn.disabled = false;
          }
        })
        .catch(function () {
          flash('Could not assign leads.', false);
          btn.disabled = false;
        });
    });

    // Keep the modal's scope note in step with the current selection.
    document.addEventListener('click', function (e) {
      if (!e.target.closest('[data-dz-modal="autoAssignPoolModal"], [data-dz-modal="bulkAssignAgentModal"]')) return;
      var n = checkedIds(document).length;
      var scope = document.getElementById('autoAssignScope');
      if (scope) {
        scope.innerHTML = n > 0
          ? 'The <strong>' + n + '</strong> selected lead(s) will be distributed across the pool’s members.'
          : 'All <strong>unassigned</strong> leads will be distributed across the pool’s members.';
      }
      var count = document.getElementById('selectedLeadsCount');
      if (count) {
        count.textContent = n > 0
          ? n + ' lead(s) selected.'
          : 'Please select at least one lead first.';
      }
    });
  }

  // --- Leads: bulk lead/deal status ----------------------------------------
  // Both dialogs share one handler and one endpoint; the dialog's
  // data-status-field says which column the server writes.
  function initBulkStatus() {
    document.addEventListener('click', function (e) {
      var btn = e.target.closest('[data-bulk-status-confirm]');
      if (!btn) return;
      e.preventDefault();

      var dlg = btn.closest('dialog');
      var sel = document.getElementById(btn.getAttribute('data-bulk-status-confirm'));
      var ids = checkedIds(document);

      if (!ids.length) return flash('Please select at least one lead first.', false);
      if (!sel || !sel.value) return flash('Please select a status.', false);

      var url = (dlg && dlg.getAttribute('data-bulk-status-url') || '').trim();
      var field = (dlg && dlg.getAttribute('data-status-field') || '').trim();
      if (!url || !field) return flash('Status endpoint is unavailable.', false);

      btn.disabled = true;
      postForm(url, { ids: ids, status_id: sel.value, field: field })
        .then(function (r) { return r.json().then(function (b) { return { ok: r.ok, body: b }; }); })
        .then(function (res) {
          if (res.ok && (!res.body.status || res.body.status === 'ok')) {
            if (dlg && dlg.open) dlg.close();
            flash(res.body.message || 'Statuses updated.', true);
            setTimeout(function () { window.location.reload(); }, 1200);
          } else {
            flash(res.body.message || 'Could not update statuses.', false);
            btn.disabled = false;
          }
        })
        .catch(function () {
          flash('Could not update statuses.', false);
          btn.disabled = false;
        });
    });

    // Same scope note as the assign dialog: say how many rows are selected.
    document.addEventListener('click', function (e) {
      var opener = e.target.closest('[data-dz-modal="bulkDealStatusModal"], [data-dz-modal="bulkClientStatusModal"], [data-dz-modal="bulkProjectModal"]');
      if (!opener) return;
      var dlg = document.getElementById(opener.getAttribute('data-dz-modal'));
      var note = dlg && dlg.querySelector('[data-bulk-status-count]');
      if (!note) return;
      var n = checkedIds(document).length;
      note.textContent = n > 0
        ? n + ' lead(s) selected.'
        : 'Please select at least one lead first.';
    });
  }

  // --- data-confirm links --------------------------------------------------
  // rails-ujs is not loaded here, so row links carrying data-confirm /
  // data-method (Edit, Delete, Restore) need their own handler.
  //
  // Scoped to .crm-page rather than .crm-index-page: the record screens run on
  // this shell too now, and their headers carry the same links.
  function initDataLinks() {
    document.addEventListener('click', function (e) {
      var a = e.target.closest('a[data-confirm], a[data-method], a[data-remote="true"]');
      if (!a || !a.closest('.crm-page')) return;
      // The lazy tab links have their own handler further up; letting this one
      // see them too would fire the same request twice.
      if (a.hasAttribute('data-crm-lazy')) return;

      // Let the browser own modifier- and middle-clicks (open in a new tab) and
      // anything aimed at another target, exactly as it did before this ran.
      if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey || e.button !== 0) return;
      if (a.target && a.target !== '_self') return;

      var method = a.getAttribute('data-method');
      var needsForm = method && method.toLowerCase() !== 'get';
      var msg = a.getAttribute('data-confirm');

      // The original behaviour: a real form post, which navigates.
      function navigate() {
        var form = document.createElement('form');
        form.method = 'post';
        form.action = a.href;
        form.style.display = 'none';
        [['_method', method], ['authenticity_token', csrf()]].forEach(function (pair) {
          var i = document.createElement('input');
          i.type = 'hidden'; i.name = pair[0]; i.value = pair[1];
          form.appendChild(i);
        });
        document.body.appendChild(form);
        form.submit();
      }

      // Delete / Restore / Delete permanently are `remote: true` links. Under
      // rails-ujs they were XHRs whose .js.erb removed the row in place; with
      // rails-ujs absent this handler was posting a form instead, so every row
      // action reloaded the whole list. Fetch and run the response the way
      // rails-ujs did, and fall back to navigating if the request fails, so a
      // server error still surfaces rather than being swallowed.
      function remote() {
        // Guards a second click while the first is still in flight — the row is
        // still on screen until the response comes back.
        if (a.dataset.crmBusy === 'true') return;
        a.dataset.crmBusy = 'true';
        fetch(a.href, {
          method: (method || 'GET').toUpperCase(),
          credentials: 'same-origin',
          headers: {
            'Accept': 'text/javascript, application/javascript, */*;q=0.01',
            'X-Requested-With': 'XMLHttpRequest',
            'X-CSRF-Token': csrf()
          }
        })
          .then(function (r) { return r.ok ? r.text() : Promise.reject(r.status); })
          .then(function (js) {
            var owners = detailOwners();
            (0, eval)(js);
            dropOrphanDetails(owners);
            rescan();
            // A row action (delete / restore / delete permanently) changed
            // what the totals count; a sort or page link did not.
            if (needsForm) refreshServerFigures();
          })
          .catch(function () {
            // A failed row action falls back to the real form post, so the
            // server error surfaces as a page rather than being swallowed. A
            // failed sort or pagination link must not: posting a form at a GET
            // action would 404, and following the link lands on the action's
            // empty .html.erb. Say so in place instead.
            if (needsForm) { navigate(); return; }
            flash('Could not load that. Please try again.', false);
          })
          .finally(function () { a.dataset.crmBusy = 'false'; });
      }

      function go() {
        // remote: true covers two shapes here — the row actions (DELETE/PATCH,
        // handled above) and the pagination/sort links inside a lazily loaded
        // pane, which are plain GETs whose .js.erb re-renders the pane. Both
        // have to be fetched rather than followed.
        if (a.getAttribute('data-remote') === 'true') { remote(); return; }
        if (!needsForm) { window.location.href = a.href; return; }
        navigate();
      }

      if (!msg) {
        // Nothing to ask. Two kinds of link still need taking over: the non-GET
        // ones that need the form rewrite, and the remote GETs — the sort and
        // pagination links inside a lazily loaded pane, whose .js.erb re-renders
        // that pane. Those carry no data-method and no data-confirm, so without
        // the data-remote test here the browser followed them and landed on the
        // action's empty .html.erb instead.
        if (a.getAttribute('data-remote') === 'true' || needsForm) {
          e.preventDefault();
          go();
        }
        return;
      }

      // crmConfirm resolves on a later tick, so the navigation cannot be left
      // to the browser — it is replayed in go() once the answer is in.
      e.preventDefault();

      // The row menu is a <details>; leaving it open behind the dialog reads as
      // two overlapping popups.
      var menu = a.closest('details[open]');
      if (menu) menu.open = false;

      // The menu item draws its own icon (fa-trash, fa-rotate-left); reusing it
      // is what ties the dialog to the row you clicked.
      var glyph = a.querySelector('i');
      var icon = glyph && (glyph.className.match(/\bfa-[\w-]+/) || [])[0];

      // data-title / data-commit are the data-confirm-modal options the row
      // menu already sets for the Bootstrap pages — honoured here so the same
      // link asks the same question on either shell.
      crmConfirm({
        text: msg,
        title: a.getAttribute('data-title') || undefined,
        commit: a.getAttribute('data-commit') || undefined,
        icon: icon || undefined,
        danger: a.classList.contains('crm-menu-item--danger') || /delete/i.test(method || '')
      }).then(function (ok) { if (ok) go(); });
    });
  }

  // --- Recalculate a row's balance -----------------------------------------
  // sys_users and staffs each shipped an inline jQuery handler ($.ajax PATCH,
  // then write the returned figure back into the row). jQuery is not loaded on
  // this shell, so it is reimplemented here against the same markup: the link
  // carries data-model-object-id and data-url, and the figure lives in
  // #updated-model-object-balance-<id>. Same endpoint, same JSON.
  function initBalanceUpdate() {
    document.addEventListener('click', function (e) {
      var a = e.target.closest('.model-object-balance');
      if (!a || !a.closest('.crm-page')) return;
      e.preventDefault();

      if (a.dataset.crmBusy === 'true') return;
      a.dataset.crmBusy = 'true';

      var id = a.getAttribute('data-model-object-id');
      var url = a.getAttribute('data-url');
      var cell = document.getElementById('updated-model-object-balance-' + id);

      fetch(url, {
        method: 'PATCH',
        credentials: 'same-origin',
        headers: {
          'Accept': 'application/json',
          'X-Requested-With': 'XMLHttpRequest',
          'X-CSRF-Token': csrf()
        }
      })
        .then(function (r) { return r.ok ? r.json() : Promise.reject(r.status); })
        .then(function (data) {
          if (cell && data && data.updated_balance !== undefined) {
            cell.textContent = data.updated_balance;
          }
          // The row is reconciled now, so the button becomes the settled tick.
          var ok = document.createElement('span');
          ok.className = 'crm-balance-ok';
          ok.title = 'Balance is up to date';
          ok.innerHTML = '<i class="fas fa-check"></i>';
          a.replaceWith(ok);
        })
        .catch(function () {
          flash("That balance couldn't be updated.", false);
          a.dataset.crmBusy = 'false';
        });
    });
  }

  // --- Remote forms --------------------------------------------------------
  // The payables and receivables filter bars submit with remote: true and let
  // their .js.erb re-render the pane in place. rails-ujs did that; without it
  // the form would navigate to an endpoint that only answers JS.
  function initRemoteForms() {
    document.addEventListener('submit', function (e) {
      var form = e.target;
      if (!form.matches || !form.matches('form[data-remote="true"]')) return;
      if (!form.closest('.crm-page')) return;
      e.preventDefault();

      var method = (form.getAttribute('method') || 'get').toUpperCase();
      var data = new FormData(form);
      // The submit button's own name/value carries meaning (search_submit).
      if (e.submitter && e.submitter.name) data.append(e.submitter.name, e.submitter.value || '');

      var url = form.getAttribute('action') || window.location.pathname;
      var opts = {
        credentials: 'same-origin',
        headers: {
          'Accept': 'text/javascript, application/javascript, */*;q=0.01',
          'X-Requested-With': 'XMLHttpRequest',
          'X-CSRF-Token': csrf()
        }
      };

      if (method === 'GET') {
        var qs = new URLSearchParams();
        data.forEach(function (v, k) { qs.append(k, v); });
        url += (url.indexOf('?') === -1 ? '?' : '&') + qs.toString();
        opts.method = 'GET';
      } else {
        opts.method = method;
        opts.body = data;
      }

      fetch(url, opts)
        .then(function (r) { return r.ok ? r.text() : Promise.reject(r.status); })
        .then(function (js) { (0, eval)(js); rescan(); })
        .catch(function () { flash("That filter could not be applied.", false); });
    });
  }

  // --- Required-field guard (tabbed record forms) --------------------------
  // sys_users, staffs and products each shipped a jQuery pass that blocked
  // submit on an empty required field, marked it, and jumped to the tab it was
  // on. jQuery is not loaded on this shell, so this is the same behaviour in
  // plain JS: same .required convention plus the native [required] attribute.
  //
  // It only runs on a form that opts in with data-crm-validate, so nothing else
  // on the page changes behaviour.
  function initRequiredGuard() {
    document.addEventListener('submit', function (e) {
      var form = e.target;
      if (!form || form.tagName !== 'FORM') return;
      if (!form.hasAttribute('data-crm-validate')) return;

      var fields = form.querySelectorAll('[required], .required');
      var bad = [];

      Array.prototype.forEach.call(fields, function (el) {
        // Labels carry .required for styling, and a disabled or hidden input
        // has nothing for the user to fill in.
        if (!/^(INPUT|SELECT|TEXTAREA)$/.test(el.tagName)) return;
        if (el.type === 'hidden' || el.disabled) return;
        // A file input on an edit form is satisfied by the existing attachment.
        if (el.type === 'file' && el.dataset.crmHasFile === 'true') return;
        // A checkbox always carries a value; required means it must be ticked.
        if (el.type === 'checkbox' || el.type === 'radio') {
          if (el.checked) return;
        } else if (String(el.value || '').trim() !== '') return;
        bad.push(el);
      });

      // Clear the previous pass before deciding, so a field that has since been
      // filled in stops looking wrong.
      Array.prototype.forEach.call(form.querySelectorAll('.is-invalid'), function (el) {
        el.classList.remove('is-invalid');
      });
      var box = form.closest('[data-crm-tabs]') || form.querySelector('[data-crm-tabs]');
      if (box) {
        Array.prototype.forEach.call(box.querySelectorAll('button[data-crm-tab]'), function (b) {
          b.classList.remove('is-invalid');
        });
      }

      // A field the live uniqueness check (initUniqueCheck) found taken, where
      // the duplicate would be refused on save anyway.
      var message = 'Please fill in the highlighted fields before saving.';
      if (!bad.length) {
        bad = Array.prototype.filter.call(form.querySelectorAll('[data-crm-unique-url]'), function (el) {
          return el.dataset.crmUniqueBlocking === 'true';
        });
        if (bad.length) message = bad[0].dataset.crmUniqueMessage || 'That value is already taken.';
      }
      // A pane the form will not save without the user having opened it
      // (data-crm-must-visit, e.g. a new product's Serial & image): nothing
      // in it is required, but the choice in it has to be made on purpose.
      if (!bad.length && box) {
        var unseen = Array.prototype.filter.call(box.querySelectorAll('[data-crm-must-visit]'), function (pane) {
          return pane.dataset.crmVisited !== 'true';
        })[0];
        if (unseen) {
          e.preventDefault();
          e.stopPropagation();
          var name = unseen.getAttribute('data-crm-pane');
          var tabBtn = box.querySelector('button[data-crm-tab="' + name + '"]');
          if (tabBtn) tabBtn.classList.add('is-invalid');
          if (typeof box.crmActivateTab === 'function') box.crmActivateTab(name, true);
          flash(unseen.getAttribute('data-crm-must-visit') || 'Please check this tab before saving.', false);
          return;
        }
      }

      if (!bad.length) return;

      e.preventDefault();
      e.stopPropagation();

      bad.forEach(function (el) { el.classList.add('is-invalid'); });

      // Flag every tab that holds a rejected field, then open the first.
      var firstPane = null;
      if (box) {
        bad.forEach(function (el) {
          var pane = el.closest('[data-crm-pane]');
          if (!pane) return;
          var name = pane.getAttribute('data-crm-pane');
          if (!firstPane) firstPane = name;
          var btn = box.querySelector('button[data-crm-tab="' + name + '"]');
          if (btn) btn.classList.add('is-invalid');
        });
        if (firstPane && typeof box.crmActivateTab === 'function') {
          box.crmActivateTab(firstPane, true);
        }
      }

      flash(message, false);

      // The pane has to be visible before the field can take focus.
      var target = firstPane
        ? bad.filter(function (el) {
            var p = el.closest('[data-crm-pane]');
            return p && p.getAttribute('data-crm-pane') === firstPane;
          })[0]
        : bad[0];
      if (target) window.setTimeout(function () { target.focus(); }, 60);
    }, true);
  }

  // --- Panes that must be opened before saving ----------------------------
  // [data-crm-must-visit] on a [data-crm-pane]: marked visited (data-crm-
  // visited) the first time it is shown, however it is shown — its tab, the
  // Next button, or the required guard opening it. initRequiredGuard holds the
  // submit until every such pane has been seen.
  function initMustVisitPanes(root) {
    Array.prototype.forEach.call((root || document).querySelectorAll('[data-crm-must-visit]'), function (pane) {
      if (pane.dataset.crmVisitInit === 'true') return;
      pane.dataset.crmVisitInit = 'true';
      function check() { if (!pane.hidden) pane.dataset.crmVisited = 'true'; }
      check();
      new MutationObserver(check).observe(pane, { attributes: true, attributeFilter: ['hidden'] });
    });
  }

  // --- Live "already exists" check ------------------------------------------
  // [data-crm-unique-url] on a text field: as it is typed (debounced), GET
  // <url>?<data-crm-unique-param>=value&id=<data-crm-unique-id> and show what
  // comes back under the field. The endpoint answers
  //   { exists, blocking, product: { title, code, archived } }
  // (ProductsController#title_check). A blocking duplicate also marks the
  // field, and initRequiredGuard refuses the submit with the same message.
  function initUniqueCheck() {
    function messageFor(res, value) {
      var p = res.product || {};
      var code = p.code ? ' (code ' + p.code + ')' : '';
      if (!res.blocking) {
        return 'Note: a product titled “' + value + '” already exists' + code + '. Duplicate titles are allowed for this company.';
      }
      return p.archived
        ? 'An archived product is already titled “' + value + '”' + code + '. Restore it from the Archived tab, or choose another title.'
        : 'A product titled “' + value + '” already exists' + code + '. Choose another title.';
    }

    function show(input, text, blocking) {
      var holder = input.parentNode;
      var msg = holder.querySelector('.crm-unique-msg');
      if (!text) {
        if (msg) msg.remove();
        input.classList.remove('is-invalid');
        input.removeAttribute('aria-invalid');
        return;
      }
      if (!msg) {
        msg = document.createElement('p');
        msg.className = 'crm-unique-msg';
        msg.setAttribute('role', 'status');
        input.insertAdjacentElement('afterend', msg);
      }
      msg.textContent = text;
      msg.classList.toggle('is-blocking', !!blocking);
      input.classList.toggle('is-invalid', !!blocking);
      if (blocking) input.setAttribute('aria-invalid', 'true'); else input.removeAttribute('aria-invalid');
    }

    // The dropdown of existing values holding what was typed (the endpoint's
    // `matches`), on a field with data-crm-unique-suggest. Picking one fills
    // the field — to adjust from, since an exact copy is then flagged above.
    function closeSuggest(input) {
      var list = input._crmSuggest;
      if (list) { list.remove(); input._crmSuggest = null; }
      input.setAttribute('aria-expanded', 'false');
    }

    function pick(input, value) {
      input.value = value;
      closeSuggest(input);
      input.focus();
      check(input, true);
    }

    function renderSuggest(input, matches) {
      closeSuggest(input);
      if (!input.hasAttribute('data-crm-unique-suggest') || document.activeElement !== input) return;
      if (!matches.length) return;
      var host = input.parentNode;
      host.classList.add('crm-suggest-host');
      var list = document.createElement('ul');
      list.className = 'crm-suggest';
      list.setAttribute('role', 'listbox');
      var head = document.createElement('li');
      head.className = 'crm-suggest-head';
      head.textContent = 'Existing products';
      list.appendChild(head);
      matches.forEach(function (m) {
        var li = document.createElement('li');
        li.className = 'crm-suggest-item';
        li.setAttribute('role', 'option');
        li.setAttribute('data-value', m.title);
        var t = document.createElement('span');
        t.className = 'crm-suggest-title';
        t.textContent = m.title;
        li.appendChild(t);
        if (m.code) {
          var c = document.createElement('span');
          c.className = 'crm-suggest-code';
          c.textContent = m.code;
          li.appendChild(c);
        }
        // mousedown, not click: the field's blur would close the list first.
        li.addEventListener('mousedown', function (ev) { ev.preventDefault(); pick(input, m.title); });
        list.appendChild(li);
      });
      input.insertAdjacentElement('afterend', list);
      // position:fixed against the field, because the form card clips
      // overflow and an absolute list was cut off at its bottom edge. Still
      // inside .crm-page, so the crm styles and theme colours reach it.
      var box = input.getBoundingClientRect();
      list.style.top = (box.bottom + 4) + 'px';
      list.style.left = box.left + 'px';
      list.style.width = box.width + 'px';
      list.style.maxHeight = Math.max(160, Math.min(288, window.innerHeight - box.bottom - 16)) + 'px';
      input._crmSuggest = list;
      input.setAttribute('aria-expanded', 'true');
    }

    // A fixed list would drift off its field as the page moves.
    ['scroll', 'resize'].forEach(function (evt) {
      window.addEventListener(evt, function (e) {
        if (e.target && e.target.closest && e.target.closest('.crm-suggest')) return; // scrolling the list itself
        Array.prototype.forEach.call(document.querySelectorAll('[data-crm-unique-url]'), function (input) {
          if (input._crmSuggest) closeSuggest(input);
        });
      }, true);
    });

    function check(input, keepClosed) {
      var value = String(input.value || '').trim();
      var seq = (input._crmUniqueSeq || 0) + 1;
      input._crmUniqueSeq = seq;
      input.dataset.crmUniqueBlocking = 'false';
      input.dataset.crmUniqueMessage = '';
      if (!value) { show(input, null); closeSuggest(input); return; }

      var qs = new URLSearchParams();
      qs.set(input.getAttribute('data-crm-unique-param') || 'value', value);
      if (input.getAttribute('data-crm-unique-id')) qs.set('id', input.getAttribute('data-crm-unique-id'));
      var url = input.getAttribute('data-crm-unique-url');
      fetch(url + (url.indexOf('?') === -1 ? '?' : '&') + qs.toString(), {
        headers: { Accept: 'application/json' }, credentials: 'same-origin'
      })
        .then(function (r) { return r.ok ? r.json() : Promise.reject(r.status); })
        .then(function (res) {
          if (input._crmUniqueSeq !== seq) return; // a later keystroke owns the field now
          if (!keepClosed) renderSuggest(input, res.matches || []);
          if (!res.exists) { show(input, null); return; }
          var text = messageFor(res, value);
          input.dataset.crmUniqueBlocking = res.blocking ? 'true' : 'false';
          input.dataset.crmUniqueMessage = res.blocking ? text : '';
          show(input, text, res.blocking);
        })
        .catch(function () { /* the save still validates; say nothing rather than guess */ });
    }

    document.addEventListener('input', function (e) {
      var input = e.target.closest && e.target.closest('[data-crm-unique-url]');
      if (!input) return;
      window.clearTimeout(input._crmUniqueTimer);
      // Shorter wait than a plain check would need: the dropdown should keep
      // up with typing.
      input._crmUniqueTimer = window.setTimeout(function () { check(input); }, 250);
    });

    // Arrow keys move through the dropdown, Enter picks, Escape closes it —
    // and Enter with the list open picks rather than submitting the form.
    document.addEventListener('keydown', function (e) {
      var input = e.target.closest && e.target.closest('[data-crm-unique-url]');
      var list = input && input._crmSuggest;
      if (!list) return;
      var items = Array.prototype.slice.call(list.querySelectorAll('.crm-suggest-item'));
      var at = items.findIndex(function (li) { return li.classList.contains('is-active'); });
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        if (at >= 0) items[at].classList.remove('is-active');
        at = e.key === 'ArrowDown' ? (at + 1) % items.length : (at <= 0 ? items.length - 1 : at - 1);
        items[at].classList.add('is-active');
        items[at].scrollIntoView({ block: 'nearest' });
      } else if (e.key === 'Enter' && at >= 0) {
        e.preventDefault();
        pick(input, items[at].getAttribute('data-value'));
      } else if (e.key === 'Escape') {
        closeSuggest(input);
      }
    });

    document.addEventListener('focusout', function (e) {
      var input = e.target.closest && e.target.closest('[data-crm-unique-url]');
      if (input) window.setTimeout(function () { closeSuggest(input); }, 120);
    });
    document.addEventListener('focusin', function (e) {
      var input = e.target.closest && e.target.closest('[data-crm-unique-url][data-crm-unique-suggest]');
      if (input && String(input.value || '').trim()) check(input);
    });

    // A form re-rendered after a failed save already holds the value.
    function initial() {
      Array.prototype.forEach.call(document.querySelectorAll('[data-crm-unique-url]'), function (input) {
        if (String(input.value || '').trim()) check(input);
      });
    }
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', initial);
    else initial();
  }

  function defaultExpenseCommentFromContext(contextEl) {
    if (!contextEl) return '';
    var host = contextEl.closest
      ? contextEl.closest('[data-default-expense-comment]')
      : null;
    if (!host && contextEl.getAttribute &&
        contextEl.getAttribute('data-default-expense-comment')) {
      host = contextEl;
    }
    return host ? String(host.getAttribute('data-default-expense-comment') || '').trim() : '';
  }

  function applyDefaultExpenseEntryComment(rowOrNode, contextEl) {
    if (!rowOrNode) return;
    var row = rowOrNode.matches && rowOrNode.matches('.nested-fields')
      ? rowOrNode
      : (rowOrNode.querySelector
        ? (rowOrNode.querySelector('.nested-fields') || rowOrNode)
        : rowOrNode);
    if (!row.querySelector || !row.querySelector('.expense')) return;
    var comment = row.querySelector(
      'textarea[name*="[comment]"], input[name*="[comment]"]'
    );
    if (!comment) return;
    var text = defaultExpenseCommentFromContext(contextEl || row);
    if (!text) return;
    var current = String(comment.value || '').trim();
    if (!current || current === 'Voucher') comment.value = text;
  }

  function applyDefaultExpenseEntryComments(root) {
    var scope = root || document;
    if (!scope.querySelectorAll) return;
    scope.querySelectorAll('[data-default-expense-comment]').forEach(function (section) {
      section.querySelectorAll('.nested-fields').forEach(function (row) {
        applyDefaultExpenseEntryComment(row, section);
      });
    });
  }

  // --- Nested fields (cocoon) ----------------------------------------------
  // The staff form adds and removes raw-product rows through cocoon, whose
  // add/remove links are driven by its own jQuery script — not loaded here.
  // Same behaviour against the same markup contract:
  //
  //   a.add_fields     carries the row's HTML in data-association-insertion-
  //                    template, with "new_<data-associations>" standing in for
  //                    the child index
  //   a.remove_fields  drops an unsaved row outright; for a saved one it ticks
  //                    the _destroy field and hides the row, so the record is
  //                    deleted on submit rather than only disappearing on screen
  function initNestedFields() {
    document.addEventListener('click', function (e) {
      var add = e.target.closest('.add_fields');
      if (add && add.closest('.crm-page')) {
        e.preventDefault();
        var tpl = add.getAttribute('data-association-insertion-template');
        var assoc = add.getAttribute('data-associations');
        if (!tpl || !assoc) return;

        // A timestamp is what cocoon uses too: unique per click, and never
        // collides with the indexes already on the page.
        var html = tpl.split('new_' + assoc).join(String(new Date().getTime()));

        // Prefer an explicit rows container; otherwise fall back to cocoon's
        // default of inserting ahead of the link's own wrapper.
        var group = add.closest('[data-crm-nested]');
        var rows = group && group.querySelector('[data-crm-nested-rows]');

        // The template has to be parsed in the RIGHT CONTEXT. A partial whose
        // root is <tr> (the returns form's Expense Entries and Product
        // Warranties tables) is silently discarded by `div.innerHTML = html` —
        // the parser drops table-section elements that have no table ancestor
        // and keeps only their inner content. The row's inputs then survived,
        // so the fields submitted correctly and the bug looked cosmetic, but
        // the <tr> itself was gone and the row rendered as loose fields.
        //
        // <template> parses any fragment without that rule. It is used where
        // available and the tbody-context fallback covers the rest.
        var fresh;
        var wantsRow = rows && /^(TBODY|THEAD|TFOOT|TABLE)$/.test(rows.tagName);
        if ('content' in document.createElement('template')) {
          var t = document.createElement('template');
          t.innerHTML = html;
          fresh = Array.prototype.slice.call(t.content.childNodes);
        } else {
          var holder = document.createElement(wantsRow ? 'tbody' : 'div');
          if (wantsRow) {
            var tbl = document.createElement('table');
            tbl.appendChild(holder);
          }
          holder.innerHTML = html;
          fresh = Array.prototype.slice.call(holder.childNodes);
        }
        if (rows) {
          fresh.forEach(function (n) { rows.appendChild(n); });
        } else {
          var anchor = add.parentNode;
          fresh.forEach(function (n) { anchor.parentNode.insertBefore(n, anchor); });
        }
        rescan();

        fresh.forEach(function (node) {
          applyDefaultExpenseEntryComment(node, group);
        });

        // Adding a line does not change the total by itself (the new row is
        // empty), but it DOES change the matched-set indexes the billing code
        // pairs by, and an edit form can insert a row that already carries
        // figures. Recomputing here keeps the header honest either way.
        fresh.forEach(recalcTotalsFor);
        return;
      }

      var rm = e.target.closest('.remove_fields');
      if (!rm || !rm.closest('.crm-page')) return;
      e.preventDefault();
      var row = rm.closest('.nested-fields');
      if (!row) return;
      var destroy = row.querySelector('input[name*="_destroy"]');
      // cocoon renders a _destroy field for UNSAVED rows too, marking their
      // link `.dynamic` (saved rows get `.existing`). Hiding an unsaved row
      // left its blank required fields in the form, where they silently
      // blocked submit with nothing visible to fix. Unsaved rows go outright.
      if (destroy && !rm.classList.contains('dynamic')) {
        destroy.value = '1';
        row.hidden = true;
      } else {
        row.parentNode.removeChild(row);
      }

      recalcTotalsFor(row);
    });
  }

  // Recompute whatever running total the given row feeds.
  //
  // Removing a row changes a total, and nothing else recomputes it: the row
  // disappeared but its money stayed in the header (remove a 200.00 line from
  // a 950.00 invoice and it still read 950.00, on a record that would save as
  // 750.00). Cocoon's own links carried an onclick that called these; the
  // replacement links do not, so it is triggered here.
  //
  // Add and remove share this one function deliberately. They had separate
  // copies of the list, and the expense strip was added to neither — removing
  // an expense left its amount in #expense_total. One list cannot drift.
  //
  // Each call is guarded on the function existing and wrapped: they come from
  // billing_totals.js, which only defines the ones a given form needs.
  function recalcTotalsFor(row) {
    if (!row || !row.querySelector) return;

    if (row.querySelector('.quantity-price, .cost-price, .quantity-price-return')) {
      if (typeof window.costUpdateReturn === 'function') {
        try { window.costUpdateReturn(); } catch (err) { /* no totals on this form */ }
      }
      if (typeof window.materialCostUpdate === 'function') {
        try { window.materialCostUpdate(); } catch (err) { /* not a production form */ }
      }
    }
    if (row.querySelector('.expense') && typeof window.expense_total === 'function') {
      try { window.expense_total(); } catch (err) { /* no expense strip here */ }
    }
  }

  // --- File field ----------------------------------------------------------
  // Replaces the Alpine widget the record forms used ($refs/x-text to echo the
  // chosen filename, and a button to clear it). Same two behaviours, no Alpine.
  function initFileField(root) {
    var boxes = (root || document).querySelectorAll('[data-crm-file]');
    Array.prototype.forEach.call(boxes, function (box) {
      if (box.dataset.crmFileInit === 'true') return;
      box.dataset.crmFileInit = 'true';

      var input = box.querySelector('input[type="file"]');
      var name = box.querySelector('[data-crm-file-name]');
      var clear = box.querySelector('[data-crm-file-clear]');
      if (!input) return;

      function sync() {
        // Multiple is supported for the gallery field (expense images), where
        // echoing only the first of five filenames would read as a bug.
        var files = input.files;
        var count = files ? files.length : 0;
        if (name) {
          name.textContent = count === 0 ? '' :
            (count === 1 ? files[0].name : count + ' files selected');
          name.hidden = count === 0;
        }
        if (clear) clear.hidden = count === 0;
      }

      input.addEventListener('change', sync);
      if (clear) {
        clear.addEventListener('click', function () {
          input.value = '';
          sync();
        });
      }
      sync();
    });
  }

  // --- Amount in words -----------------------------------------------------
  // Port of price_in_words() from app/assets/javascripts/common.js, which lives
  // in the Bootstrap bundle and so is undefined here. Same Lakh/Crore wording,
  // same "" for zero, blank and anything over ten digits — the expense and
  // voucher forms print this under the running total, and a number spelled one
  // way on one shell and another way on the other is exactly the kind of
  // mismatch these conversions are meant to remove.
  function priceInWords(value) {
    var price = parseInt(value, 10);
    if (isNaN(price) || price <= 0) return '';
    price = String(price);
    if (price.length > 10) return '';

    var sgl = ['Zero', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine'];
    var dbl = ['Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen',
               'Seventeen', 'Eighteen', 'Nineteen'];
    var tens = ['', 'Ten', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];

    function handleTens(dgt, prevDgt) {
      if (dgt === 0) return '';
      return ' ' + (dgt === 1 ? dbl[prevDgt] : tens[dgt]);
    }
    function handleUtlc(dgt, nxtDgt, denom) {
      return (dgt !== 0 && nxtDgt !== 1 ? ' ' + sgl[dgt] : '') +
             (nxtDgt !== 0 || dgt > 0 ? ' ' + denom : '');
    }

    var words = [];
    for (var i = price.length - 1; i >= 0; i--) {
      var digit = price[i] - 0;
      var nxt = i > 0 ? price[i - 1] - 0 : 0;
      switch (price.length - i - 1) {
        case 0: words.push(handleUtlc(digit, nxt, '')); break;
        case 1: words.push(handleTens(digit, price[i + 1])); break;
        case 2:
          words.push(digit !== 0
            ? ' ' + sgl[digit] + ' Hundred' +
              (price[i + 1] != 0 && price[i + 2] != 0 ? ' and' : '')
            : '');
          break;
        case 3: words.push(handleUtlc(digit, nxt, 'Thousand')); break;
        case 4: words.push(handleTens(digit, price[i + 1])); break;
        case 5: words.push(handleUtlc(digit, nxt, 'Lakh')); break;
        case 6: words.push(handleTens(digit, price[i + 1])); break;
        case 7: words.push(handleUtlc(digit, nxt, 'Crore')); break;
        case 8: words.push(handleTens(digit, price[i + 1])); break;
        case 9:
          words.push(digit !== 0
            ? ' ' + sgl[digit] + ' Hundred' +
              (price[i + 1] != 0 || price[i + 2] != 0 ? ' and' : ' Crore')
            : '');
          break;
      }
    }
    return words.reverse().join('');
  }

  // --- Line-item running total ---------------------------------------------
  // Replaces the per-form jQuery (expenseUpdate / expenseVoucherUpdate) that
  // summed the entry rows into a hidden field, a heading and an in-words line.
  // Declarative instead of three near-identical copies:
  //
  //   [data-crm-total]        the scope to sum within
  //     data-crm-total-input  id of the hidden field that carries the sum
  //     data-crm-total-out    selector for elements showing the formatted sum
  //     data-crm-total-words  selector for the in-words line
  //   [data-crm-amount]       the inputs to add up, inside that scope
  //
  // Rows hidden by the remove button (initNestedFields sets _destroy and hides
  // the row) are skipped — the old code counted them, so deleting a line left
  // its amount in the total until the page reloaded.
  function totalFor(scope) {
    var sum = 0;
    Array.prototype.forEach.call(scope.querySelectorAll('[data-crm-amount]'), function (input) {
      if (input.disabled) return;
      var row = input.closest('.nested-fields');
      if (row && (row.hidden || row.style.display === 'none')) return;
      var n = parseFloat(input.value);
      if (!isNaN(n)) sum += n;
    });
    return sum;
  }

  function paintTotal(scope) {
    var value = totalFor(scope);
    var fixed = value.toFixed(2);

    var target = document.getElementById(scope.getAttribute('data-crm-total-input') || '');
    if (target) target.value = fixed;

    var outSel = scope.getAttribute('data-crm-total-out');
    if (outSel) {
      Array.prototype.forEach.call(scope.querySelectorAll(outSel), function (el) {
        el.textContent = fixed.replace(/\B(?=(\d{3})+(?!\d))/g, ',');
      });
    }

    var wordSel = scope.getAttribute('data-crm-total-words');
    if (wordSel) {
      var words = priceInWords(fixed);
      Array.prototype.forEach.call(scope.querySelectorAll(wordSel), function (el) {
        el.textContent = words;
      });
    }

    // A running period total, where the form shows one: the saved figure in
    // data-crm-overall-base plus what this form adds (the expense form's
    // month total). With data-crm-overall-period ("YYYY-M") and -date (the
    // date_select's name up to "[created_at"), the form only adds itself while
    // its own date falls in that period.
    Array.prototype.forEach.call(scope.querySelectorAll('[data-crm-overall-base]'), function (box) {
      var base = parseFloat(box.getAttribute('data-crm-overall-base')) || 0;
      var included = true;
      var period = box.getAttribute('data-crm-overall-period');
      var dateName = box.getAttribute('data-crm-overall-date');
      if (period && dateName) {
        var form = box.closest('form') || document;
        var y = form.querySelector('[name="' + dateName + '(1i)]"]');
        var m = form.querySelector('[name="' + dateName + '(2i)]"]');
        if (y && m && y.value && m.value) included = (parseInt(y.value, 10) + '-' + parseInt(m.value, 10)) === period;
      }
      var out = box.querySelector('[data-crm-overall-out]');
      if (out) out.textContent = (base + (included ? value : 0)).toFixed(2).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
      var hint = box.querySelector('[data-crm-overall-hint]');
      if (hint) hint.textContent = hint.getAttribute(included ? 'data-in' : 'data-out');
    });

    // Each row's own amount in words, where the row has a [data-crm-row-words]
    // line (the expense entry rows). Painted here so it follows every path the
    // total does: typing, a new row, a removed one, and the first paint.
    Array.prototype.forEach.call(scope.querySelectorAll('[data-crm-amount]'), function (input) {
      var row = input.closest('.nested-fields');
      var out = row && row.querySelector('[data-crm-row-words]');
      if (out) out.textContent = priceInWords(input.value) || '—';
    });
  }

  function initLineTotals(root) {
    var scopes = (root || document).querySelectorAll('[data-crm-total]');
    Array.prototype.forEach.call(scopes, function (scope) {
      paintTotal(scope);
      if (scope.dataset.crmTotalInit === 'true') return;
      scope.dataset.crmTotalInit = 'true';
      ['input', 'change'].forEach(function (evt) {
        scope.addEventListener(evt, function (e) {
          // A date_select part (…(1i)] year, (2i)] month) moves a form in or
          // out of a period total (data-crm-overall-period).
          if (e.target.closest('[data-crm-amount]') || /\([12]i\)\]$/.test(e.target.name || '')) paintTotal(scope);
        });
      });
      // Adding or removing a row changes the sum without any field being
      // typed in, and both go through the delegate in initNestedFields.
      scope.addEventListener('click', function (e) {
        if (e.target.closest('.add_fields, .remove_fields')) {
          window.setTimeout(function () { paintTotal(scope); }, 0);
        }
      });
    });
  }

  // --- Amount in words under a field -----------------------------------------
  // The ledger, staff ledger and payment forms and their transfers spell the
  // amount being typed right under its field (shared/_crm_amount_words), as
  // each expense entry row does with [data-crm-row-words].
  //
  //   [data-crm-words-for]     the line; its value is the amount input's id
  //     [data-crm-words-out]   where the words go
  function paintAmountWords(line) {
    var input = document.getElementById(line.getAttribute('data-crm-words-for'));
    var out = line.querySelector('[data-crm-words-out]');
    if (out) out.textContent = (input && priceInWords(input.value)) || '—';
  }

  function initAmountWords(root) {
    var lines = (root || document).querySelectorAll('[data-crm-words-for]');
    Array.prototype.forEach.call(lines, function (line) {
      paintAmountWords(line);
      if (line.dataset.crmWordsInit === 'true') return;
      line.dataset.crmWordsInit = 'true';
      var input = document.getElementById(line.getAttribute('data-crm-words-for'));
      if (!input) return;
      ['input', 'change'].forEach(function (evt) {
        input.addEventListener(evt, function () { paintAmountWords(line); });
      });
    });
  }

  // --- Expense tree --------------------------------------------------------
  // The Tree view tab draws its branches as native <details>, so opening and
  // closing one needs no JS at all. What does need it is doing every branch at
  // once: the Expand all / Collapse all buttons in the tree's toolbar.
  //
  //   [data-crm-tree]                   the scope
  //     [data-crm-tree-action=expand]   opens every <details> inside it
  //     [data-crm-tree-action=collapse] closes them
  //
  // One delegated listener per tree rather than one per button, so branches
  // that arrive later (a lazily loaded pane) are covered without re-binding.
  function initExpenseTree(root) {
    var trees = (root || document).querySelectorAll('[data-crm-tree]');
    Array.prototype.forEach.call(trees, function (tree) {
      if (tree.dataset.crmTreeInit === 'true') return;
      tree.dataset.crmTreeInit = 'true';

      // Fetch a branch's rows the first time it is opened. The tree arrives
      // collapsed and carries only each branch's own totals, so the page does
      // not have to load and draw every row up front.
      //
      //   [data-crm-tree-url]        the endpoint, on the tree
      //   [data-crm-tree-branch=ID]  a <details> whose children are lazy
      //
      // The response is the same <li> markup the server-rendered tree uses, so
      // a fetched branch behaves exactly like one that came with the page.
      var lazyUrl = tree.dataset.crmTreeUrl;

      function fillBranch(details) {
        if (!lazyUrl) return Promise.resolve();
        if (details.dataset.crmTreeLoaded === 'true') return Promise.resolve();
        if (details.dataset.crmTreeLoading === 'true') return Promise.resolve();

        var list = details.querySelector(':scope > ul.crm-tree-sub');
        if (!list) return Promise.resolve();

        details.dataset.crmTreeLoading = 'true';
        list.innerHTML = '<li class="crm-tree-node"><div class="crm-tree-row crm-tree-row--flat' +
                         ' crm-tree-row--muted"><span class="crm-tree-label"><span class="crm-tree-name">' +
                         'Loading…</span></span></div></li>';

        var url = lazyUrl + (lazyUrl.indexOf('?') === -1 ? '?' : '&') +
                  'expense_type_id=' + encodeURIComponent(details.dataset.crmTreeBranch) +
                  '&peak=' + encodeURIComponent(tree.dataset.crmTreePeak || 0) +
                  (tree.dataset.crmTreeShowEmpty ? '&show_empty=1' : '');

        return fetch(url, { headers: { 'X-Requested-With': 'XMLHttpRequest' }, credentials: 'same-origin' })
          .then(function (r) {
            if (!r.ok) throw new Error(r.status);
            return r.text();
          })
          .then(function (html) {
            list.innerHTML = html;
            details.dataset.crmTreeLoaded = 'true';
          })
          .catch(function () {
            list.innerHTML = '<li class="crm-tree-node"><div class="crm-tree-row crm-tree-row--flat' +
                             ' crm-tree-row--muted"><span class="crm-tree-label"><span class="crm-tree-name">' +
                             'Could not load these rows. Close and open the branch to retry.' +
                             '</span></span></div></li>';
          })
          .then(function () { details.dataset.crmTreeLoading = ''; });
      }

      // `toggle` does not bubble, so it is captured rather than delegated.
      tree.addEventListener('toggle', function (e) {
        var d = e.target;
        if (d.tagName !== 'DETAILS' || !d.open) return;
        if (!d.dataset.crmTreeBranch) return;
        fillBranch(d);
      }, true);

      tree.addEventListener('click', function (e) {
        var btn = e.target.closest('[data-crm-tree-action]');
        if (!btn || !tree.contains(btn)) return;
        e.preventDefault();

        var open = btn.dataset.crmTreeAction === 'expand';
        if (!open) {
          Array.prototype.forEach.call(tree.querySelectorAll('details'), function (d) { d.open = false; });
          return;
        }

        // Expand all has to wait for each level before it can see the branches
        // the previous one brought in, or it stops at the depth that was
        // already on the page.
        (function openLevel(depth) {
          if (depth > 12) return;
          var branches = Array.prototype.slice.call(tree.querySelectorAll('details'));
          var pending = branches.filter(function (d) { return !d.open; });
          if (!pending.length) return;
          pending.forEach(function (d) { d.open = true; });
          Promise.all(pending.map(fillBranch)).then(function () { openLevel(depth + 1); });
        })(0);
      });

      // Filter as you type. A node stays visible when its own name matches OR
      // when anything under it does — otherwise typing a leaf's name would hide
      // the parents it lives in and the match with them. Matching branches are
      // forced open so a hit is never left inside a collapsed parent; clearing
      // the box restores whatever was open before the filtering started.
      var filter = tree.querySelector('[data-crm-tree-filter]');
      if (filter) {
        var restore = null;

        var apply = function () {
          var q = filter.value.trim().toLowerCase();
          var nodes = tree.querySelectorAll('.crm-tree-node');

          if (!q) {
            Array.prototype.forEach.call(nodes, function (li) {
              li.hidden = false;
              li.classList.remove('is-match');
            });
            if (restore) {
              Array.prototype.forEach.call(tree.querySelectorAll('details'), function (d, i) {
                d.open = restore[i];
              });
              restore = null;
            }
            return;
          }

          // Remember the open/closed state once, on the first keystroke.
          if (!restore) {
            restore = Array.prototype.map.call(
              tree.querySelectorAll('details'), function (d) { return d.open; });
          }

          Array.prototype.forEach.call(nodes, function (li) {
            // This node's OWN name is the one in its own row — not any name
            // further down. querySelector('.crm-tree-name') would walk into the
            // descendants, so every child of a matching branch came back
            // "matching" too and got highlighted alongside the real hit.
            var row = li.querySelector(':scope > .crm-tree-row, :scope > details > .crm-tree-row');
            var nameEl = row && row.querySelector('.crm-tree-name');
            var self = !!nameEl && nameEl.textContent.toLowerCase().indexOf(q) !== -1;

            var deep = Array.prototype.some.call(
              li.querySelectorAll('.crm-tree-node'),
              function (kid) {
                var kr = kid.querySelector(':scope > .crm-tree-row, :scope > details > .crm-tree-row');
                var kn = kr && kr.querySelector('.crm-tree-name');
                return !!kn && kn.textContent.toLowerCase().indexOf(q) !== -1;
              });

            li.hidden = !(self || deep);
            li.classList.toggle('is-match', self);
            var d = li.querySelector(':scope > details');
            if (d && !li.hidden) d.open = true;
          });
        };

        filter.addEventListener('input', apply);
        // Escape clears, which is what a search box is expected to do.
        filter.addEventListener('keydown', function (e) {
          if (e.key === 'Escape') { filter.value = ''; apply(); }
        });
      }
    });
  }

  // --- Old / new balance preview -------------------------------------------
  // The payment form shows the selected account's balance and what it becomes
  // once this payment is applied. That was three functions in
  // app/assets/javascripts/common.js — set_account_balance (a jQuery $.ajax to
  // /accounts/account_balance), newBalance and price_in_words — none of which
  // load on this shell, so the panel sat at 0.0 and never moved.
  //
  //   [data-crm-balance]              the scope
  //     data-crm-balance-url          endpoint returning { balance: n }
  //     data-crm-balance-param        query param for the id (default account_id)
  //     data-crm-balance-old / -new   selectors for the two readouts
  //     data-crm-balance-words        selector for the in-words line (optional)
  //     data-crm-balance-cap /        selectors for the credit-limit readouts
  //       -remaining                  (optional; the ledger forms use them)
  //   [data-crm-balance-account]      the account <select>
  //   [data-crm-balance-credit] / [data-crm-balance-debit]  the amount inputs
  //
  // Formula unchanged: new = old + (credit - debit).
  //
  // The ledger books forms pick their party with a sys_user / staff <select>
  // rather than an account, and their endpoint answers with a credit_limit
  // alongside the balance. That is the same shape, so it is the same widget:
  // -param names the query key, and -cap / -remaining stand in for
  // updateLedgerCreditLimitRemaining in common.js, which does not load on this
  // shell. Its arithmetic for a ledger form is remaining = new balance + limit,
  // which is what runs here.
  function initBalancePreview(root) {
    var boxes = (root || document).querySelectorAll('[data-crm-balance]');
    Array.prototype.forEach.call(boxes, function (box) {
      if (box.dataset.crmBalanceInit === 'true') return;
      box.dataset.crmBalanceInit = 'true';

      // The transfer form has TWO of these — the account money leaves and the
      // account it lands in — sharing one amount input that lives in neither
      // card. So a field not found inside the scope is looked up in the
      // enclosing form, and the sign says which way the amount moves.
      var form = box.closest('form') || document;
      // querySelector('') throws SyntaxError, which would abort this card's
      // setup before its input listener is attached -- and, because that
      // escapes the forEach, every card after it too. Half these attributes are
      // optional, so each one is resolved through this rather than
      // querySelector(attr || '').
      function pick(attr) {
        var sel = box.getAttribute('data-crm-balance-' + attr);
        return sel ? box.querySelector(sel) : null;
      }
      var oldEl = pick('old');
      var newEl = pick('new');
      var wordsSel = box.getAttribute('data-crm-balance-words');
      var url = box.getAttribute('data-crm-balance-url');
      var param = box.getAttribute('data-crm-balance-param') || 'account_id';
      var capEl = pick('cap');
      var remEl = pick('remaining');
      var limit = null;
      var sign = parseFloat(box.getAttribute('data-crm-balance-sign') || '1') || 1;
      var account = box.querySelector('[data-crm-balance-account]') ||
                    form.querySelector('[data-crm-balance-account="' + (box.getAttribute('data-crm-balance-for') || '') + '"]');

      function find(sel) {
        return box.querySelector(sel) || form.querySelector(sel);
      }

      function amount(sel) {
        var el = find(sel);
        if (!el) return 0;
        var n = parseFloat(el.value);
        return isNaN(n) ? 0 : n;
      }

      // cap / remaining, when this card carries them. Mirrors
      // updateLedgerCreditLimitRemaining: no limit reads "Not set" with a dash
      // for the headroom, and a negative headroom is flagged.
      function repaintLimit(projected) {
        if (!capEl && !remEl) return;
        var n = limit == null || limit === '' ? NaN : parseFloat(String(limit).replace(/,/g, ''));
        if (isNaN(n) || n <= 0) {
          if (capEl) capEl.textContent = 'Not set';
          if (remEl) {
            remEl.textContent = '—';
            remEl.classList.remove('crm-neg');
          }
          return;
        }
        if (capEl) capEl.textContent = n.toFixed(2);
        if (remEl) {
          var remaining = projected + n;
          remEl.textContent = remaining.toFixed(2);
          remEl.classList.toggle('crm-neg', remaining < 0);
        }
      }

      function repaint(lastTyped) {
        var base = oldEl ? parseFloat(String(oldEl.textContent).replace(/,/g, '')) : 0;
        if (isNaN(base)) base = 0;
        var credit = amount('[data-crm-balance-credit]');
        var debit = amount('[data-crm-balance-debit]');
        var projected = base + sign * (credit - debit);
        if (newEl) {
          newEl.textContent = projected.toFixed(2);
          // Flag a projected balance that has gone negative. On the transfer
          // form this is the "you are moving more than this account holds"
          // signal, and it is worth seeing while the amount is being typed
          // rather than after the transfer is booked.
          newEl.classList.toggle('crm-neg', projected < 0);
        }
        repaintLimit(projected);
        if (wordsSel) {
          var words = priceInWords(lastTyped != null ? lastTyped : (credit || debit));
          Array.prototype.forEach.call(box.querySelectorAll(wordsSel), function (el) {
            el.textContent = words;
          });
        }
      }

      function loadBalance() {
        if (!url || !account || !account.value) return;
        var sep = url.indexOf('?') === -1 ? '?' : '&';
        fetch(url + sep + param + '=' + encodeURIComponent(account.value), {
          headers: { 'Accept': 'application/json' },
          credentials: 'same-origin'
        })
          .then(function (r) { return r.ok ? r.json() : null; })
          .then(function (data) {
            if (oldEl) oldEl.textContent = data && data.balance != null ? data.balance : '0.0';
            limit = data ? data.credit_limit : null;
            repaint();
          })
          .catch(function () {
            if (oldEl) oldEl.textContent = '0.0';
            limit = null;
            repaint();
          });
      }

      if (account) account.addEventListener('change', loadBalance);
      // Listen on the form, not the card: on the transfer form the amount input
      // is outside both cards.
      form.addEventListener('input', function (e) {
        if (e.target.matches && e.target.matches('[data-crm-balance-credit], [data-crm-balance-debit]')) {
          repaint(parseFloat(e.target.value) || 0);
        }
      });

      if (account && account.value) loadBalance(); else repaint();
    });
  }

  // --- Date pickers ----------------------------------------------------------
  // One calendar widget over two different controls.
  //
  //   initDateTimeField  Rails' datetime_select -- five <select>s posted as
  //                      created_at(1i)..(5i). Both ledger controllers read
  //                      (1i/2i/3i) back out of params to build the entry's
  //                      comment suffix, and multiparameter assignment needs
  //                      all five, so the dropdowns cannot be swapped for a
  //                      single field.
  //   initDateInput      every <input type="date"> / "datetime-local" on a
  //                      converted page: the filter bars' ranges, the Logs and
  //                      Analytics filters, contract dates, date of birth. Those
  //                      draw the browser's own control, which matches nothing
  //                      else on the page and looks different on every OS.
  //
  // Both are OVERLAYS, never replacements. The original control stays in the
  // DOM, hidden, and remains the only thing that posts; every edit is written
  // back into it and announced with input + change, so whatever was already
  // listening keeps working. initDateRange is the case that matters -- it
  // mirrors the two visible inputs into the hidden Ransack bounds on change,
  // and it never learns the picker exists.
  //
  // Built by hand rather than with bootstrap-datetimepicker or daterangepicker:
  // both need jQuery and moment, and neither loads on this shell.
  //
  // Progressive enhancement on purpose: nothing is hidden until its replacement
  // exists, so if this never runs the original control is still there and still
  // works.
  var MONTHS = ['January', 'February', 'March', 'April', 'May', 'June',
                'July', 'August', 'September', 'October', 'November', 'December'];
  var DOW = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];

  function dtPad(v, n) {
    v = String(v == null ? '' : v);
    while (v.length < n) v = '0' + v;
    return v;
  }
  function dtEl(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text != null) n.textContent = text;
    return n;
  }
  function daysIn(y, mo) { return new Date(y, mo, 0).getDate(); }

  // The calendar. It holds no value of its own and knows nothing about where
  // the real one lives: `api` supplies read/write/clear over whatever control
  // is backing it.
  //
  //   api.read()      -> {y, mo, d, h, mi} or null when the field is empty
  //   api.write(v)    -> put that value back into the real control
  //   api.clear()     -> empty the real control (only called when api.optional)
  //   api.optional    -> may legitimately be left blank, so offer Clear
  //   api.time        -> false for a date-only field: no hour/minute row
  //   api.years       -> the year options to offer, as strings
  //   api.triggerClass, api.label, api.placeholder
  //
  // Returns the chrome plus a sync(); the caller inserts wrap and calls sync().
  function buildPicker(api) {
    var withTime = api.time !== false;

    var wrap = dtEl('div', 'crm-dtp' + (withTime ? '' : ' crm-dtp--date'));
    var trigger = dtEl('button', (api.triggerClass || 'form-control') + ' crm-dtp-trigger');
    trigger.type = 'button';
    trigger.setAttribute('aria-haspopup', 'dialog');
    trigger.setAttribute('aria-expanded', 'false');
    if (api.label) trigger.setAttribute('aria-label', api.label);
    var caret = dtEl('span', 'crm-dtp-icon');
    caret.setAttribute('aria-hidden', 'true');
    caret.innerHTML = '<i class="fas fa-calendar-days"></i>';
    var text = dtEl('span', 'crm-dtp-text');
    trigger.appendChild(text);
    trigger.appendChild(caret);

    var pop = dtEl('div', 'crm-dtp-pop');
    pop.hidden = true;
    pop.setAttribute('role', 'dialog');
    pop.setAttribute('aria-label', withTime ? 'Choose a date and time' : 'Choose a date');

    var head = dtEl('div', 'crm-dtp-head');
    var prev = dtEl('button', 'crm-dtp-nav', '‹');
    prev.type = 'button'; prev.setAttribute('aria-label', 'Previous month');
    var next = dtEl('button', 'crm-dtp-nav', '›');
    next.type = 'button'; next.setAttribute('aria-label', 'Next month');
    var monthSel = dtEl('select', 'crm-dtp-select');
    monthSel.setAttribute('aria-label', 'Month');
    MONTHS.forEach(function (name, i) {
      var o = dtEl('option', null, name); o.value = String(i + 1); monthSel.appendChild(o);
    });
    var yearSel = dtEl('select', 'crm-dtp-select');
    yearSel.setAttribute('aria-label', 'Year');
    (api.years || []).forEach(function (y) {
      var c = dtEl('option', null, y); c.value = y; yearSel.appendChild(c);
    });
    head.appendChild(prev);
    head.appendChild(monthSel);
    head.appendChild(yearSel);
    head.appendChild(next);

    var grid = dtEl('div', 'crm-dtp-grid');
    var dowRow = dtEl('div', 'crm-dtp-dow');
    DOW.forEach(function (d) { dowRow.appendChild(dtEl('span', null, d)); });

    // The footer carries the hour/minute pair on a datetime field and, either
    // way, the shortcut and (when the field may be blank) Clear.
    var timeRow = dtEl('div', 'crm-dtp-time');
    var hourSel = null;
    var minSel = null;
    if (withTime) {
      hourSel = dtEl('select', 'crm-dtp-select');
      hourSel.setAttribute('aria-label', 'Hour');
      for (var h = 0; h < 24; h++) {
        var oh = dtEl('option', null, dtPad(h, 2)); oh.value = String(h); hourSel.appendChild(oh);
      }
      minSel = dtEl('select', 'crm-dtp-select');
      minSel.setAttribute('aria-label', 'Minute');
      for (var mi = 0; mi < 60; mi++) {
        var om = dtEl('option', null, dtPad(mi, 2)); om.value = String(mi); minSel.appendChild(om);
      }
      timeRow.appendChild(dtEl('span', 'crm-dtp-time-label', 'Time'));
      timeRow.appendChild(hourSel);
      timeRow.appendChild(dtEl('span', 'crm-dtp-colon', ':'));
      timeRow.appendChild(minSel);
    }
    var nowBtn = dtEl('button', 'crm-dtp-now', withTime ? 'Now' : 'Today');
    nowBtn.type = 'button';
    timeRow.appendChild(nowBtn);
    var clearBtn = null;
    if (api.optional) {
      clearBtn = dtEl('button', 'crm-dtp-now crm-dtp-clear', 'Clear');
      clearBtn.type = 'button';
      timeRow.appendChild(clearBtn);
    }

    pop.appendChild(head);
    pop.appendChild(dowRow);
    pop.appendChild(grid);
    pop.appendChild(timeRow);
    wrap.appendChild(trigger);
    wrap.appendChild(pop);

    function caption(v) {
      if (!v) return api.placeholder || (api.optional ? 'No date set' : 'Pick a date');
      var s = dtPad(v.d, 2) + ' ' + MONTHS[v.mo - 1].slice(0, 3) + ' ' + v.y;
      if (!withTime) return s;
      var h12 = v.h % 12 === 0 ? 12 : v.h % 12;
      return s + ', ' + h12 + ':' + dtPad(v.mi, 2) + ' ' + (v.h < 12 ? 'AM' : 'PM');
    }

    // The month currently on screen, which is not necessarily the month of the
    // selected value (you can page away without choosing).
    var view = null;

    function renderGrid() {
      var v = api.read();
      grid.innerHTML = '';
      var first = new Date(view.y, view.mo - 1, 1);
      // Monday-first, matching the DOW row.
      var lead = (first.getDay() + 6) % 7;
      var total = daysIn(view.y, view.mo);
      var today = new Date();
      for (var i = 0; i < lead; i++) grid.appendChild(dtEl('span', 'crm-dtp-day is-blank'));
      for (var d = 1; d <= total; d++) {
        var b = dtEl('button', 'crm-dtp-day', String(d));
        b.type = 'button';
        b.setAttribute('data-day', String(d));
        if (v && v.y === view.y && v.mo === view.mo && v.d === d) {
          b.className += ' is-selected';
          b.setAttribute('aria-current', 'date');
        }
        if (today.getFullYear() === view.y && today.getMonth() + 1 === view.mo &&
            today.getDate() === d) {
          b.className += ' is-today';
        }
        grid.appendChild(b);
      }
    }

    // A value outside the offered range (an old record, a hand-typed year)
    // must still be selectable rather than silently snapping to something
    // else, so widen the list instead of dropping the year.
    function ensureYear(y) {
      var want = String(y);
      var has = Array.prototype.some.call(yearSel.options, function (o) {
        return o.value === want;
      });
      if (has) return;
      var o = dtEl('option', null, want);
      o.value = want;
      var after = Array.prototype.filter.call(yearSel.options, function (c) {
        return parseInt(c.value, 10) > y;
      })[0];
      yearSel.insertBefore(o, after || null);
    }

    function syncChrome() {
      var v = api.read();
      text.textContent = caption(v);
      trigger.classList.toggle('is-empty', !v);
      ensureYear(view.y);
      monthSel.value = String(view.mo);
      yearSel.value = String(view.y);
      if (v && hourSel) { hourSel.value = String(v.h); minSel.value = String(v.mi); }
      renderGrid();
    }

    function commit(nextValue) {
      api.write(nextValue);
      view = { y: nextValue.y, mo: nextValue.mo };
      syncChrome();
    }

    function currentOrToday() {
      var v = api.read();
      if (v) return v;
      var n = new Date();
      return { y: n.getFullYear(), mo: n.getMonth() + 1, d: n.getDate(),
               h: n.getHours(), mi: n.getMinutes() };
    }

    // Same scrolling parents as initSingleSelect's placeFixed: horizontal
    // overflow on .crm-lineitems-scroll clips an absolutely positioned pop.
    function inScroller() {
      var lineScroll = wrap.closest('.crm-lineitems-scroll');
      if (lineScroll) return lineScroll;
      var tableWrap = wrap.closest('.crm-table-wrap');
      if (tableWrap && tableWrap.scrollWidth > tableWrap.clientWidth) return tableWrap;
      return wrap.closest('.crm-dialog-body');
    }
    function placeFixed() {
      if (!inScroller()) return;
      var r = trigger.getBoundingClientRect();
      pop.style.position = 'fixed';
      pop.style.left = 'auto';
      pop.style.right = 'auto';
      pop.style.bottom = 'auto';
      var h = pop.offsetHeight || 280;
      var gap = 6;
      var below = popoverRoomBelow(trigger, r);
      var top = r.bottom + gap;
      if (h + gap > below && r.top - h - gap >= 8) top = r.top - h - gap;
      pop.style.top = top + 'px';
      var w = pop.offsetWidth || 280;
      var left = Math.min(r.left, document.documentElement.clientWidth - w - 8);
      pop.style.left = Math.max(8, left) + 'px';
      wrap.classList.remove('crm-dtp--flip', 'crm-dtp--drop-up');
    }
    function clearFixed() {
      pop.style.position = '';
      pop.style.left = '';
      pop.style.right = '';
      pop.style.top = '';
      pop.style.bottom = '';
    }
    function reanchorDtp() {
      if (pop.hidden) return;
      var r = trigger.getBoundingClientRect();
      if (r.bottom < 0 || r.top > document.documentElement.clientHeight) {
        close();
        return;
      }
      placeFixed();
    }
    function bindReanchor(on) {
      var fn = on ? 'addEventListener' : 'removeEventListener';
      window[fn]('scroll', reanchorDtp, true);
      window[fn]('resize', reanchorDtp);
    }

    function open() {
      pop.hidden = false;
      trigger.setAttribute('aria-expanded', 'true');
      syncChrome();
      var box = trigger.getBoundingClientRect();
      if (inScroller()) {
        placeFixed();
        bindReanchor(true);
      } else {
        // These sit in filter bars that run to the page margin, so a popover
        // anchored left can hang off the viewport. Measure once it is visible
        // and flip it to the trigger's right edge instead.
        var room = (window.innerWidth || document.documentElement.clientWidth || 0) - 8;
        wrap.classList.toggle('crm-dtp--flip', pop.offsetWidth > 0 && box.left + pop.offsetWidth > room);
        // Open above the field when the calendar would cover the next route row
        // or run past the card / viewport bottom (same rule as placeFixed).
        var gap = 6;
        var h = pop.offsetHeight;
        var below = popoverRoomBelow(trigger, box);
        var above = box.top - 8;
        wrap.classList.toggle('crm-dtp--drop-up', h + gap > below && above >= h + gap);
      }
    }
    function close() {
      pop.hidden = true;
      clearFixed();
      bindReanchor(false);
      trigger.setAttribute('aria-expanded', 'false');
    }

    trigger.addEventListener('click', function (e) {
      e.preventDefault();
      if (pop.hidden) open(); else close();
    });

    prev.addEventListener('click', function () {
      view.mo -= 1;
      if (view.mo < 1) { view.mo = 12; view.y -= 1; }
      syncChrome();
    });
    next.addEventListener('click', function () {
      view.mo += 1;
      if (view.mo > 12) { view.mo = 1; view.y += 1; }
      syncChrome();
    });
    monthSel.addEventListener('change', function () {
      view.mo = parseInt(monthSel.value, 10); syncChrome();
    });
    yearSel.addEventListener('change', function () {
      view.y = parseInt(yearSel.value, 10); syncChrome();
    });

    grid.addEventListener('click', function (e) {
      var b = e.target.closest ? e.target.closest('.crm-dtp-day') : null;
      if (!b || !b.hasAttribute('data-day')) return;
      e.preventDefault();
      var v = currentOrToday();
      // Clamp, so paging from the 31st into a short month cannot roll over.
      var day = Math.min(parseInt(b.getAttribute('data-day'), 10), daysIn(view.y, view.mo));
      commit({ y: view.y, mo: view.mo, d: day, h: v.h, mi: v.mi });
      close();
      trigger.focus();
    });

    if (withTime) {
      var setTime = function () {
        var v = currentOrToday();
        commit({ y: v.y, mo: v.mo, d: v.d,
                 h: parseInt(hourSel.value, 10) || 0,
                 mi: parseInt(minSel.value, 10) || 0 });
      };
      hourSel.addEventListener('change', setTime);
      minSel.addEventListener('change', setTime);
    }

    // "Now" fills the time too; on a date-only field it is just "Today".
    nowBtn.addEventListener('click', function () {
      var n = new Date();
      commit({ y: n.getFullYear(), mo: n.getMonth() + 1, d: n.getDate(),
               h: n.getHours(), mi: n.getMinutes() });
      if (!withTime) { close(); trigger.focus(); }
    });

    if (clearBtn) {
      clearBtn.addEventListener('click', function () {
        api.clear();
        syncChrome();
        close();
        trigger.focus();
      });
    }

    document.addEventListener('click', function (e) {
      if (!pop.hidden && !wrap.contains(e.target)) close();
    });
    pop.addEventListener('keydown', function (e) {
      if (e.key === 'Escape') { close(); trigger.focus(); }
    });

    var seed = api.read();
    view = seed ? { y: seed.y, mo: seed.mo }
                : { y: new Date().getFullYear(), mo: new Date().getMonth() + 1 };

    return { wrap: wrap, trigger: trigger, sync: syncChrome };
  }

  // Point a field's <label for> at the control it now describes, keeping the
  // original id on the hidden control so nothing that looks it up breaks.
  function adoptLabel(label, trigger, id) {
    if (!label) return;
    var next = (id || label.getAttribute('for') || '') + '_picker';
    trigger.id = next;
    label.setAttribute('for', next);
  }

  // --- Transfer route -------------------------------------------------------
  // The two account selects on payments#transfer.
  //
  //   [data-crm-transfer-route]  the scope
  //   [data-crm-transfer-swap]   button that exchanges the two selections
  //   [data-crm-transfer-same]   warning shown when both sides are one account
  //
  // Transferring an account to itself writes two rows that cancel out, which
  // looks like a successful transfer and moves nothing — so it is caught before
  // the post rather than found later in the ledger.
  function initTransferRoute(root) {
    var scope = root || document;
    Array.prototype.forEach.call(
      scope.querySelectorAll('[data-crm-transfer-route]'), function (box) {
        if (box.dataset.crmTransferInit === 'true') return;
        box.dataset.crmTransferInit = 'true';

        var from = box.querySelector('[data-crm-balance-account="from"]');
        var to   = box.querySelector('[data-crm-balance-account="to"]');
        if (!from || !to) return;

        var form = box.closest('form');
        var warn = (form || document).querySelector('[data-crm-transfer-same]');
        var swap = box.querySelector('[data-crm-transfer-swap]');

        // Both selects are driven by initSingleSelect, which paints its own
        // trigger from the <select>. Dispatching 'change' is what tells it — and
        // initBalancePreview — to re-read the value we just set.
        function fire(el) {
          el.dispatchEvent(new Event('change', { bubbles: true }));
        }

        function check() {
          var clash = !!from.value && from.value === to.value;
          if (warn) warn.hidden = !clash;
          box.classList.toggle('has-clash', clash);
          // Block the submit itself: the warning alone would let a determined
          // click through, and the server writes both rows without complaint.
          if (form) {
            var submit = form.querySelector('input[type="submit"], button[type="submit"]');
            if (submit) submit.disabled = clash;
          }
        }

        if (swap) {
          swap.addEventListener('click', function () {
            var a = from.value;
            from.value = to.value;
            to.value = a;
            fire(from);
            fire(to);
            check();
          });
        }

        from.addEventListener('change', check);
        to.addEventListener('change', check);
        check();
      });
  }

  // --- datetime_select ------------------------------------------------------
  // Swept, not opted into. data-crm-datetime still works and still marks the
  // field explicitly, but four converted forms (expenses, payments new and
  // transfer, follow_ups) shipped without it and kept the five raw dropdowns,
  // so the attribute is a hint rather than the trigger.
  function initDateTimeField(root) {
    var scope = root || document;
    var boxes = [];
    function add(node) {
      if (node && boxes.indexOf(node) === -1) boxes.push(node);
    }
    Array.prototype.forEach.call(scope.querySelectorAll('[data-crm-datetime]'), add);

    // Same scoping as initSingleSelect: with a fragment as root, .crm-page is
    // an ANCESTOR rather than a descendant.
    var inPage = scope.closest ? scope.closest('.crm-page') : null;
    var yearParts = scope.querySelectorAll(
      inPage ? 'select[name*="(1i)"]' : '.crm-page select[name*="(1i)"]');
    Array.prototype.forEach.call(yearParts, function (sel) {
      if (sel.closest('[data-crm-datetime]')) return;   // queued above
      if (sel.hasAttribute('data-crm-plain')) return;   // explicit opt-out
      // bootstrap_form wraps the five in this div; the parent is the fallback
      // for a field rendered some other way.
      add(sel.closest('.rails-bootstrap-forms-datetime-select') || sel.parentNode);
    });

    boxes.forEach(function (box) {
      if (box.dataset.crmDatetimeInit === 'true') return;

      var parts = {};
      ['1', '2', '3', '4', '5'].forEach(function (n) {
        // *=, not $=: the name is model[created_at(1i)], so it ends with the
        // closing bracket rather than the index.
        parts[n] = box.querySelector('select[name*="(' + n + 'i)"]');
      });
      // Year, month and day are the minimum; the time half is optional.
      if (!parts['1'] || !parts['2'] || !parts['3']) return;

      box.dataset.crmDatetimeInit = 'true';

      // Rails pads hours and minutes but not months or days, so a value read
      // off the picker ("08") has to be matched against "8" as well.
      function setSelect(sel, value) {
        if (!sel) return;
        var raw = String(value);
        var tries = [raw, raw.replace(/^0+(?=\d)/, ''), dtPad(raw, 2)];
        var found = null;
        Array.prototype.some.call(sel.options, function (o) {
          if (tries.indexOf(o.value) !== -1) { found = o.value; return true; }
          return false;
        });
        // A year outside the +/-5 window Rails seeds: add it rather than
        // silently snapping the date to something the user did not pick.
        if (found === null) {
          var opt = document.createElement('option');
          opt.value = raw;
          opt.textContent = raw;
          sel.appendChild(opt);
          found = raw;
        }
        if (sel.value !== found) {
          sel.value = found;
          sel.dispatchEvent(new Event('change', { bubbles: true }));
        }
      }

      // The dropdowns are the single source of truth throughout; the widget
      // never keeps its own copy of the value.
      function read() {
        var y = parseInt(parts['1'].value, 10);
        var mo = parseInt(parts['2'].value, 10);
        var d = parseInt(parts['3'].value, 10);
        if (!y || !mo || !d) return null;
        return {
          y: y, mo: mo, d: d,
          h: parts['4'] ? parseInt(parts['4'].value, 10) || 0 : 0,
          mi: parts['5'] ? parseInt(parts['5'].value, 10) || 0 : 0
        };
      }

      function write(v) {
        setSelect(parts['1'], dtPad(v.y, 4));
        setSelect(parts['2'], dtPad(v.mo, 2));
        setSelect(parts['3'], dtPad(v.d, 2));
        setSelect(parts['4'], dtPad(v.h, 2));
        setSelect(parts['5'], dtPad(v.mi, 2));
      }

      function clear() {
        ['1', '2', '3', '4', '5'].forEach(function (n) {
          var sel = parts[n];
          if (!sel) return;
          var blank = Array.prototype.filter.call(sel.options, function (o) {
            return o.value === '';
          })[0];
          if (!blank || sel.value === '') return;
          sel.value = '';
          sel.dispatchEvent(new Event('change', { bubbles: true }));
        });
      }

      // A field rendered with :prompt / :include_blank may legitimately be
      // left empty -- the follow-up rows' Due date is one. Those get a Clear;
      // a required one must not offer a way to blank itself.
      var optional = Array.prototype.some.call(parts['1'].options, function (o) {
        return o.value === '';
      });

      // Mirror the year range Rails seeded, so the picker starts out offering
      // exactly what the dropdowns hold.
      var years = [];
      Array.prototype.forEach.call(parts['1'].options, function (o) {
        if (o.value) years.push(o.value);
      });

      var picker = buildPicker({
        read: read, write: write, clear: clear,
        optional: optional, time: !!(parts['4'] && parts['5']), years: years
      });

      // Swept fields are found AT the group div; opted-in ones wrap it.
      var atGroup = box.classList.contains('rails-bootstrap-forms-datetime-select');
      var group = atGroup
        ? box
        : (box.querySelector('.rails-bootstrap-forms-datetime-select') || parts['1'].parentNode);

      // bootstrap_form puts the label outside the group, so a swept field has
      // to look one level up. Only accepted when the label really does point
      // at this field -- Rails suffixes the parts, so for="payment_created_at"
      // against payment_created_at_1i.
      var label = box.querySelector('label[for]');
      if (!label && atGroup && box.parentNode && box.parentNode.querySelector) {
        var near = box.parentNode.querySelector('label[for]');
        if (near && parts['1'].id && parts['1'].id.indexOf(near.getAttribute('for')) === 0) {
          label = near;
        }
      }
      adoptLabel(label, picker.trigger, null);

      group.parentNode.insertBefore(picker.wrap, group);
      group.hidden = true;

      picker.sync();
    });
  }

  // --- native date inputs ---------------------------------------------------
  // Same sweep as initSingleSelect: every date field on a converted page, not
  // only the ones that opted in, because "custom everywhere" is the point.
  function initDateInput(root) {
    var scope = root || document;
    // initAll is also called with a fragment as root after a pane swaps in.
    // There .crm-page is an ANCESTOR of root, not a descendant, so the
    // descendant selector would match nothing and that pane would keep the
    // browser's control.
    var inPage = scope.closest ? scope.closest('.crm-page') : null;
    var want = 'input[type="date"], input[type="datetime-local"]';
    if (!inPage) want = '.crm-page input[type="date"], .crm-page input[type="datetime-local"]';

    Array.prototype.forEach.call(scope.querySelectorAll(want), function (input) {
      if (input.dataset.crmDateInit === 'true') return;
      if (input.hasAttribute('data-crm-plain')) return;   // explicit opt-out
      if (input.disabled || input.readOnly) return;       // nothing to pick
      input.dataset.crmDateInit = 'true';

      var withTime = input.type === 'datetime-local';

      function parse(raw) {
        var m = /^(\d{4})-(\d{1,2})-(\d{1,2})(?:[T ](\d{1,2}):(\d{2}))?/.exec(raw || '');
        if (!m) return null;
        return { y: +m[1], mo: +m[2], d: +m[3], h: +(m[4] || 0), mi: +(m[5] || 0) };
      }

      function read() { return parse(input.value); }

      // The input is still the field of record, so every write is announced.
      // change is what initDateRange listens on; input is dispatched too
      // because that is what a real edit fires.
      function put(next) {
        if (input.value === next) return;
        input.value = next;
        input.dispatchEvent(new Event('input', { bubbles: true }));
        input.dispatchEvent(new Event('change', { bubbles: true }));
      }
      function write(v) {
        var next = dtPad(v.y, 4) + '-' + dtPad(v.mo, 2) + '-' + dtPad(v.d, 2);
        if (withTime) next += 'T' + dtPad(v.h, 2) + ':' + dtPad(v.mi, 2);
        put(next);
      }
      function clear() { put(''); }

      // Wide by default: these fields carry dates of birth as readily as this
      // month's filter. min/max narrow it when the markup says so.
      var thisYear = new Date().getFullYear();
      var lo = thisYear - 100;
      var hi = thisYear + 10;
      var min = parse(input.getAttribute('min'));
      var max = parse(input.getAttribute('max'));
      if (min) lo = min.y;
      if (max) hi = max.y;
      var here = read();
      if (here) { lo = Math.min(lo, here.y); hi = Math.max(hi, here.y); }
      var years = [];
      for (var y = lo; y <= hi; y++) years.push(String(y));

      var id = input.getAttribute('id');
      var label = null;
      if (id) {
        try { label = document.querySelector('label[for="' + id + '"]'); } catch (e) { label = null; }
      }

      var picker = buildPicker({
        read: read, write: write, clear: clear,
        // A filter bound is always optional; a form field follows its markup.
        optional: !input.required,
        time: withTime,
        years: years,
        // Keep whatever sized the input -- crm-range-input, form-control,
        // crm-input -- so the trigger drops into the same slot in the layout.
        triggerClass: input.className || 'form-control',
        label: input.getAttribute('aria-label') ||
               (label ? label.textContent.trim() : null),
        placeholder: input.getAttribute('placeholder') || 'Select date'
      });

      adoptLabel(label, picker.trigger, id);

      input.parentNode.insertBefore(picker.wrap, input);
      input.classList.add('crm-dtp-native');
      picker.wrap.insertBefore(input, picker.trigger);

      // initRequiredGuard marks and focuses the real control, which is now
      // invisible; hand the focus on to the thing the user can see.
      input.addEventListener('focus', function () { picker.trigger.focus(); });

      // Anything that sets the value from outside -- initDateRange's presets
      // and its clear button -- repaints the caption through here.
      input.addEventListener('change', picker.sync);
      input.addEventListener('input', picker.sync);

      picker.sync();
    });
  }

  // --- Collapsible filter panel --------------------------------------------
  // The filter grid is tall (the leads index alone is 13 fields over four rows)
  // and pushed the actual results below the fold on every index page. It now
  // starts collapsed behind a Filters button.
  //
  // Collapsed is only the DEFAULT, not the rule: a panel with active filters
  // opens itself, because a user who arrives on a filtered URL (a saved link, a
  // "back" from a record) must be able to see WHY the list is short. The choice
  // is then remembered per page in sessionStorage, so paging through results
  // does not re-collapse a panel the user deliberately opened.
  function initFilterPanel(root) {
    var forms = (root || document).querySelectorAll('form.crm-filters:not([data-crm-filters-ready])');

    Array.prototype.forEach.call(forms, function (form) {
      var grid = form.querySelector('.crm-filter-grid') || form.querySelector('.psd-filter-rows');
      if (!grid) return;
      form.setAttribute('data-crm-filters-ready', '1');

      var key = 'crmFilters:' + window.location.pathname + ':' + (form.id || 'default');

      // A filter counts as active when it would actually narrow the list, so
      // blanks, the include_blank "Any ..." options and an unchecked box do not
      // force the panel open on a page nobody has filtered.
      function activeCount() {
        var n = 0;
        // One date range is one filter. shared/crm_date_range renders two
        // visible date inputs with NO name (they only write into the real
        // fields) plus the hidden q[..._gteq] / q[..._lteq] pair, so counting
        // every filled input reported a single date filter as "4".
        var ranges = {};
        Array.prototype.forEach.call(grid.querySelectorAll('select, input'), function (el) {
          if (el.disabled || el.type === 'submit' || el.type === 'button') return;
          // Unnamed controls are never submitted, so they cannot filter.
          if (!el.name) return;
          // A fixed default the page always sends, not something the user set.
          if (el.hasAttribute('data-crm-filter-ignore')) return;
          // The per-page limit is a display preference, not a filter.
          if (el.name === 'limit') return;
          var bound = el.name.match(/^(.*)_(gteq|lteq|gt|lt)\]?$/);
          if (bound) {
            if (String(el.value || '').trim() === '' || ranges[bound[1]]) return;
            ranges[bound[1]] = true;
            n += 1;
            return;
          }
          if (el.type === 'checkbox' || el.type === 'radio') {
            if (el.checked) n += 1;
            return;
          }
          if (el.multiple) {
            if (el.selectedOptions && el.selectedOptions.length) n += 1;
            return;
          }
          if (String(el.value || '').trim() !== '') n += 1;
        });
        return n;
      }

      var count = activeCount();
      var stored = null;
      try { stored = window.sessionStorage.getItem(key); } catch (e) { stored = null; }

      // Active filters win over a stored "closed": the panel must explain the
      // filtered list. Otherwise honour sessionStorage; optional
      // [data-crm-filters-default-open] opens on first visit (default: collapsed,
      // same as leads).
      var defaultOpen = form.hasAttribute('data-crm-filters-default-open');
      var open;
      if (count > 0) open = true;
      else if (stored === 'open') open = true;
      else if (stored === 'closed') open = false;
      else open = defaultOpen;

      var btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'crm-filters-toggle';
      btn.setAttribute('aria-controls', grid.id || (grid.id = key.replace(/[^\w-]/g, '_') + '_grid'));

      var caption = document.createElement('span');
      caption.className = 'crm-filters-toggle-text';
      btn.appendChild(caption);

      var badge = document.createElement('span');
      badge.className = 'crm-filters-count';
      btn.appendChild(badge);

      function paint() {
        grid.hidden = !open;
        btn.setAttribute('aria-expanded', open ? 'true' : 'false');
        btn.classList.toggle('is-open', open);
        caption.textContent = 'Filters';
        badge.textContent = count ? String(count) : '';
        badge.hidden = !count;
      }

      btn.addEventListener('click', function () {
        open = !open;
        try { window.sessionStorage.setItem(key, open ? 'open' : 'closed'); } catch (e) { /* private mode */ }
        paint();
      });

      // Header row: the toggle on the left, Per page opposite it. Per page is
      // lifted out of the grid so it stays reachable while the panel is closed,
      // and submits on change since the Search button may be hidden with it.
      var bar = document.createElement('div');
      bar.className = 'crm-filters-bar';

      // The toggle, then any one-click presets the page put in the form as
      // [data-crm-filters-bar-item] (the leads list's "My leads"), kept to the
      // left so Per page stays opposite.
      var lead = document.createElement('div');
      lead.className = 'crm-filters-lead';
      lead.appendChild(btn);
      Array.prototype.forEach.call(form.querySelectorAll('[data-crm-filters-bar-item]'), function (item) {
        item.hidden = false;
        lead.appendChild(item);
      });
      bar.appendChild(lead);

      var limit = grid.querySelector('select[name="limit"]');
      var limitField = limit && limit.closest('.crm-field');
      if (limitField) {
        limitField.className = 'crm-filters-limit';
        bar.appendChild(limitField);
        limit.addEventListener('change', function () {
          if (form.requestSubmit) form.requestSubmit(); else form.submit();
        });
      }

      // parentNode, not form: the invoice/return indexes wrap the grid in a
      // .crm-scope div, so the grid is not always a direct child of the form.
      grid.parentNode.insertBefore(bar, grid);
      paint();
    });
  }

  // The layout emits server flashes as a hidden data node instead of a banner
  // (see layouts/application.html.erb). Drain it into the toast stack. The node
  // is removed as it is read, so initAll running again -- a lazily loaded tab
  // re-scanning itself -- cannot replay a message the user already saw.
  function initServerFlash(root) {
    var nodes = (root || document).querySelectorAll('[data-crm-flash]');
    Array.prototype.forEach.call(nodes, function (n) {
      var notice = n.getAttribute('data-notice');
      var alert = n.getAttribute('data-alert');
      if (n.parentNode) n.parentNode.removeChild(n);
      if (notice) toast(notice, 'ok');
      if (alert) toast(alert, 'bad');
    });
  }

  function initAll(root) {
    initServerFlash(root);
    initFilterPanel(root);
    initTabs(root);
    initMultiSelect(root);
    initSingleSelect(root);
    initDateRange(root);
    initTables(root);
    initBulk(root);
    initCompanyBillSelect(root);
    initFileField(root);
    initLineTotals(root);
    initAmountWords(root);
    initExpenseTree(root);
    initBalancePreview(root);
    initTransferRoute(root);
    initDateTimeField(root);
    initDateInput(root);
    initMustVisitPanes(root);
    applyDefaultExpenseEntryComments(root);
  }

  // --- Breakdown hover cards -----------------------------------------------
  // [data-crm-breakdown] holds what a figure is made of, as JSON:
  //   { title, rows: [{ label, value, note?, muted? }], total: { label, value } }
  // (the products list's In / Out cells and its stock-mismatch mark). One card
  // is shared by every trigger and drawn on hover or keyboard focus. It is
  // position:fixed so the table's overflow-x box cannot clip it, and it lives
  // inside .crm-page so the crm styles and theme colours reach it. Delegated on
  // document, so rows rendered later need no extra wiring.
  function initBreakdownCards() {
    var card = null;
    var owner = null;

    function el(tag, cls, text) {
      var n = document.createElement(tag);
      if (cls) n.className = cls;
      if (text != null) n.textContent = String(text);
      return n;
    }

    function line(cls, row) {
      var r = el('div', cls);
      var label = el('span', null, row.label);
      if (row.note) label.appendChild(el('span', 'crm-breakdown-note', row.note));
      r.appendChild(label);
      r.appendChild(el('b', null, row.value));
      return r;
    }

    function hide() {
      if (card) card.hidden = true;
      if (owner) owner.removeAttribute('aria-describedby');
      owner = null;
    }

    function show(trigger) {
      var data;
      try {
        data = JSON.parse(trigger.getAttribute('data-crm-breakdown') || 'null');
      } catch (e) {
        data = null;
      }
      if (!data) return;
      if (owner && owner !== trigger) owner.removeAttribute('aria-describedby');

      var host = trigger.closest('.crm-page') || document.body;
      if (!card) {
        card = el('div', 'crm-breakdown');
        card.id = 'crm-breakdown-card';
        card.setAttribute('role', 'tooltip');
      }
      if (card.parentNode !== host) host.appendChild(card);

      card.textContent = '';
      if (data.title) card.appendChild(el('p', 'crm-breakdown-title', data.title));
      (data.rows || []).forEach(function (row) {
        card.appendChild(line('crm-breakdown-row' + (row.muted ? ' crm-breakdown-row--muted' : ''), row));
      });
      if (data.total) card.appendChild(line('crm-breakdown-total', data.total));

      owner = trigger;
      trigger.setAttribute('aria-describedby', card.id);
      card.hidden = false;

      // Below the figure, right edges aligned (they sit in numeric columns);
      // above it when there is no room underneath, and kept on screen.
      var box = trigger.getBoundingClientRect();
      var w = card.offsetWidth;
      var h = card.offsetHeight;
      var vw = document.documentElement.clientWidth || window.innerWidth;
      var vh = document.documentElement.clientHeight || window.innerHeight;
      var left = Math.min(Math.max(8, box.right - w), vw - w - 8);
      var top = box.bottom + 6;
      if (top + h > vh - 8 && box.top - h - 6 >= 8) top = box.top - h - 6;
      card.style.left = left + 'px';
      card.style.top = top + 'px';
    }

    function triggerOf(node) {
      return node && node.closest ? node.closest('[data-crm-breakdown]') : null;
    }

    document.addEventListener('mouseover', function (e) {
      var t = triggerOf(e.target);
      if (t && t !== owner) show(t);
    });
    document.addEventListener('mouseout', function (e) {
      if (!owner || triggerOf(e.target) !== owner) return;
      if (e.relatedTarget && owner.contains(e.relatedTarget)) return;
      if (document.activeElement === owner) return;
      hide();
    });
    document.addEventListener('focusin', function (e) {
      var t = triggerOf(e.target);
      if (t) show(t); else hide();
    });
    document.addEventListener('focusout', function (e) {
      if (owner && triggerOf(e.target) === owner) hide();
    });
    document.addEventListener('keydown', function (e) {
      if (owner && e.key === 'Escape') hide();
    });
    // A fixed card would stay put while its figure scrolls away.
    window.addEventListener('scroll', function () { if (owner) hide(); }, true);
    window.addEventListener('resize', function () { if (owner) hide(); });
  }

  // --- Copy serials ----------------------------------------------------------
  // [data-crm-copy-serials] (a warranty reconciliation row's copy button)
  // copies the row's serials, one a line. The row lists only the newest
  // hundred; when it holds more, data-url is its Records filter as text,
  // fetched on click so the clipboard gets every one.
  function initCopySerials() {
    // The fallback where navigator.clipboard is missing (plain http).
    function execCopy(text) {
      var area = document.createElement('textarea');
      area.value = text;
      area.setAttribute('readonly', '');
      area.style.position = 'fixed';
      area.style.opacity = '0';
      document.body.appendChild(area);
      area.select();
      var ok = false;
      try { ok = document.execCommand('copy'); } catch (err) { ok = false; }
      document.body.removeChild(area);
      if (!ok) throw new Error('copy refused');
    }

    function writeText(text) {
      if (navigator.clipboard && window.isSecureContext) {
        return navigator.clipboard.writeText(text).catch(function () { execCopy(text); });
      }
      execCopy(text);
      return Promise.resolve();
    }

    // A ClipboardItem given the fetch's promise keeps the click's permission
    // while it loads (Safari refuses a write made after an await).
    function copy(textPromise) {
      if (navigator.clipboard && navigator.clipboard.write && window.isSecureContext && window.ClipboardItem) {
        var blob = textPromise.then(function (text) { return new Blob([text], { type: 'text/plain' }); });
        return navigator.clipboard.write([new ClipboardItem({ 'text/plain': blob })])
          .catch(function () { return textPromise.then(writeText); })
          .then(function () { return textPromise; });
      }
      return textPromise.then(function (text) { return writeText(text).then(function () { return text; }); });
    }

    document.addEventListener('click', function (e) {
      var btn = e.target.closest('[data-crm-copy-serials]');
      if (!btn || btn.disabled) return;
      var url = btn.getAttribute('data-url');
      var text;
      if (url) {
        text = fetch(url, { credentials: 'same-origin', headers: { 'Accept': 'text/plain' } })
          .then(function (r) {
            if (!r.ok) throw new Error(r.statusText);
            return r.text();
          });
      } else {
        var list = btn.parentNode.querySelector('.crm-recon-list');
        var spans = list ? list.querySelectorAll(':scope > span') : [];
        text = Promise.resolve(Array.prototype.map.call(spans, function (s) { return s.textContent.trim(); }).join('\n'));
      }

      btn.disabled = true;
      copy(text)
        .then(function (copied) {
          var count = copied.split('\n').filter(Boolean).length;
          flash('Copied ' + count.toLocaleString() + (count === 1 ? ' serial.' : ' serials.'), true);
          btn.classList.add('is-done');
          setTimeout(function () { btn.classList.remove('is-done'); }, 1500);
        })
        .catch(function () { flash('Could not copy the serials.', false); })
        .then(function () { btn.disabled = false; });
    });
  }

  // --- Inline agent assignment (leads) -------------------------------------
  // The row's agent <select> used onchange="$(this).closest('form').submit()"
  // and data-remote, both of which need jQuery/rails-ujs. Post it directly to
  // the same PATCH endpoint instead and update just that row.
  function initSubmitOnChange() {
    document.addEventListener('change', function (e) {
      var sel = e.target.closest('select[data-crm-submit-on-change]');
      if (!sel) return;
      var form = sel.closest('form');
      if (!form) return;

      sel.disabled = true;
      var body = new URLSearchParams();
      body.append('_method', 'patch');
      body.append('authenticity_token', csrf());
      body.append(sel.name, sel.value);

      // This handler drives every inline row picker -- agent, deal status and
      // client status -- so the message cannot be hardcoded: all three used to
      // report "Agent updated." The view names the thing it edits via
      // data-crm-submit-label; the generic fallback covers anything that has
      // not been given one.
      var what = sel.getAttribute('data-crm-submit-label') || '';

      fetch(form.getAttribute('action'), {
        method: 'POST',
        credentials: 'same-origin',
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
          'Accept': 'application/json, text/javascript, */*',
          'X-Requested-With': 'XMLHttpRequest',
          'X-CSRF-Token': csrf()
        },
        body: body.toString()
      })
        .then(function (r) {
          if (!r.ok) throw new Error(r.statusText);
          flash(what ? what + ' updated.' : 'Updated.', true);
        })
        .catch(function () {
          flash(what ? 'Could not update the ' + what.toLowerCase() + '.' : 'Could not save that change.', false);
        })
        .finally(function () { sel.disabled = false; });
    });
  }

  // --- Export buttons (/crms, taxi sale list PDF menu) ---------------------
  // The PDF/CSV buttons sit outside the search form; the old jQuery copied
  // their name/value onto a hidden submit inside the form and clicked it, so
  // the export carried the current filters. Same trick, no jQuery.
  // Taxi sale list (_index_scripts) used to bind the same class — that doubled
  // proxy.click() and opened two tabs; all export behaviour lives here only.
  function clearCompanyBillIds(form) {
    Array.prototype.forEach.call(
      form.querySelectorAll('input.dynamic-company-bill-id'),
      function (el) { el.remove(); }
    );
  }

  function appendCompanyBillIds(form) {
    clearCompanyBillIds(form);
    var ids = Array.prototype.map.call(
      document.querySelectorAll('.company-bill-select:checked'),
      function (cb) { return cb.value; }
    );
    if (ids.length === 0) {
      window.alert('For Company Bill, please select at least one row from the table first.');
      return false;
    }
    ids.forEach(function (id) {
      var inp = document.createElement('input');
      inp.type = 'hidden';
      inp.name = 'purchase_sale_detail_ids[]';
      inp.value = id;
      inp.className = 'dynamic-company-bill-id';
      form.appendChild(inp);
    });
    return true;
  }

  function syncSarToPkrRateForExport() {
    var hidden = document.getElementById('sar_to_pkr_rate_hidden');
    var input = document.getElementById('sar_to_pkr_rate_input');
    if (hidden && input) hidden.value = input.value || '';
    var prevHidden = document.getElementById('previous_balance_sar_hidden');
    var prevInput = document.getElementById('previous_balance_sar_input');
    if (prevHidden && prevInput) prevHidden.value = prevInput.value || '';
  }

  function submitExportProxy(form, proxy, opts) {
    opts = opts || {};
    if (opts.formtarget) proxy.setAttribute('formtarget', opts.formtarget);
    else proxy.removeAttribute('formtarget');
    proxy.removeAttribute('formmethod');
    if (typeof form.requestSubmit === 'function') {
      form.requestSubmit(proxy);
    } else {
      proxy.click();
    }
  }

  function initPsdCsvDownload() {
    document.addEventListener('click', function (e) {
      var btn = e.target.closest('.csv-date-download-btn');
      if (!btn) return;
      var saleList = document.getElementById('purchase_sale_detail_list');
      if (!saleList || !saleList.contains(btn)) return;
      e.preventDefault();

      var form = saleList.querySelector('form.admin-controls');
      var proxy = form && form.querySelector('.dynamic-submit-btn');
      if (!form || !proxy) return;

      syncSarToPkrRateForExport();
      clearCompanyBillIds(form);

      var stashUrl = saleList.getAttribute('data-psd-export-stash-url');
      if (stashUrl) {
        var fd = new FormData(form);
        fd.set('csv', 'csv');
        var csrfMeta = document.querySelector('meta[name="csrf-token"]');
        var headers = { Accept: 'application/json', 'X-Requested-With': 'XMLHttpRequest' };
        if (csrfMeta && csrfMeta.content) headers['X-CSRF-Token'] = csrfMeta.content;

        fetch(stashUrl, { method: 'POST', body: fd, credentials: 'same-origin', headers: headers })
          .then(function (res) {
            if (!res.ok) {
              window.alert('CSV download shuru nahi ho saki. Page refresh karke dubara sign in karein.');
              return null;
            }
            return res.json();
          })
          .then(function (data) {
            if (data && data.url) window.location.assign(data.url);
          })
          .catch(function () {
            window.alert('CSV download request fail ho gayi. Internet ya sign-in check karein.');
          });
        return;
      }

      proxy.setAttribute('name', 'csv');
      proxy.value = 'csv';
      submitExportProxy(form, proxy);
    });
  }

  function initDownloadButtons() {
    document.addEventListener('click', function (e) {
      var btn = e.target.closest('.files-download-btn');
      if (!btn || !btn.closest('.crm-index-page')) return;
      e.preventDefault();

      var saleList = document.getElementById('purchase_sale_detail_list');
      var form = saleList && saleList.querySelector('form.admin-controls');
      var proxy = form
        ? form.querySelector('.dynamic-submit-btn')
        : document.querySelector('.dynamic-submit-btn');
      if (!proxy) return;

      if (saleList && form) {
        syncSarToPkrRateForExport();
        if (btn.getAttribute('data-require-psd-select') === 'true') {
          if (!appendCompanyBillIds(form)) return;
        } else {
          clearCompanyBillIds(form);
        }

        var stashUrl = saleList.getAttribute('data-psd-export-stash-url');
        if (stashUrl) {
          var fd = new FormData(form);
          var submitName = btn.getAttribute('name') || 'sale_submit';
          fd.set(submitName, btn.value || '');
          var csrfMeta = document.querySelector('meta[name="csrf-token"]');
          var headers = { Accept: 'application/json', 'X-Requested-With': 'XMLHttpRequest' };
          if (csrfMeta && csrfMeta.content) headers['X-CSRF-Token'] = csrfMeta.content;

          fetch(stashUrl, { method: 'POST', body: fd, credentials: 'same-origin', headers: headers })
            .then(function (res) {
              if (!res.ok) {
                window.alert('PDF export shuru nahi ho saki. Page refresh karke dubara sign in karein.');
                return null;
              }
              return res.json();
            })
            .then(function (data) {
              if (data && data.url) window.open(data.url, '_blank', 'noopener,noreferrer');
            })
            .catch(function () {
              window.alert('PDF export request fail ho gayi. Internet ya sign-in check karein.');
            });
          return;
        }
      }

      proxy.setAttribute('name', btn.getAttribute('name') || '');
      proxy.value = btn.value || '';
      if (!form) {
        proxy.click();
        return;
      }
      var formtarget = btn.getAttribute('formtarget') || '_blank';
      submitExportProxy(form, proxy, { formtarget: formtarget });
    });
  }

  // --- Submit buttons (record forms) ---------------------------------------
  // bootstrap_form's f.submit carries data-disable-with, which rails-ujs turns
  // into a one-shot guard against a double POST. rails-ujs is not loaded here,
  // so the new/edit forms would otherwise accept a second click while the first
  // request was still in flight. Same behaviour, no jQuery: swap the label and
  // disable the button once the form has actually passed validation.
  function initDisableWith() {
    document.addEventListener('submit', function (e) {
      var form = e.target;
      if (!form || form.tagName !== 'FORM' || !form.closest('.crm-page')) return;
      // A form's own handler stopped this submit (the lead form's "already a
      // lead" check): nothing is sent, so the button must stay pressable.
      if (e.defaultPrevented) return;

      var btns = form.querySelectorAll('[data-disable-with]');
      Array.prototype.forEach.call(btns, function (btn) {
        if (btn.disabled) return;
        var label = btn.getAttribute('data-disable-with');
        // Both the label swap and the disable wait until the browser has built
        // the form data, which it does after this event. Disabling in the same
        // tick can cancel the submit (a disabled control is not serialised),
        // and swapping the label in the same tick posted the NEW label as the
        // clicked button's value — commit=Saving... instead of "Save with
        // Print", so a form that branches on the button never saw it.
        setTimeout(function () {
          // An <input type="submit"> shows its value, a <button> its text; this
          // is what rails-ujs swaps too, so the label reads "Creating...".
          // The original is kept so a bfcache restore can put it back.
          if (btn.tagName === 'INPUT') {
            btn.setAttribute('data-crm-label', btn.value);
            btn.value = label;
          } else {
            btn.setAttribute('data-crm-label', btn.textContent);
            btn.textContent = label;
          }
          btn.disabled = true;
        }, 0);
      });
    });

    window.addEventListener('pageshow', function (e) {
      if (!e.persisted) return;
      var btns = document.querySelectorAll('.crm-page [data-disable-with][data-crm-label]');
      Array.prototype.forEach.call(btns, function (btn) {
        var label = btn.getAttribute('data-crm-label');
        if (btn.tagName === 'INPUT') btn.value = label;
        else btn.textContent = label;
        btn.removeAttribute('data-crm-label');
        btn.disabled = false;
      });
    });
  }

  // Document-level delegates: bound once, not per re-scan.
  initBulkActions();
  initBulkExport();
  initDownloadButtons();
  initPsdCsvDownload();
  initLeadAssign();
  initBulkStatus();
  initDataLinks();
  initBalanceUpdate();
  initRemoteForms();
  initDataRemoteLinks();
  initSubmitOnChange();
  initBreakdownCards();
  initCopySerials();
  initDisableWith();
  initNestedFields();
  // Registered in the capture phase, so it can stop the submit before
  // initDisableWith's bubble-phase listener disables the button on a form that
  // is not going anywhere.
  initRequiredGuard();
  initUniqueCheck();

  document.addEventListener('DOMContentLoaded', function () { initAll(document); });
  document.addEventListener('turbolinks:load', function () { initAll(document); });
  document.addEventListener('turbo:load', function () { initAll(document); });
  if (document.readyState !== 'loading') initAll(document);

  // Exposed so remotely-loaded tab content can re-scan itself.
  window.crmScaffoldInit = initAll;

  // window.crmToast (crm_toast.js) is what the server-rendered .js.erb
  // responses (the row Delete / Restore / Delete-permanently actions, and the
  // saved-defaults bar) call to raise the SAME toast the layout raises for
  // server flashes. kind: 'ok' | 'bad' | 'info'

  // The same <dialog> confirmation the row actions use, for page scripts that
  // need one (salary_details/_credit_wages' "Credit all"). Resolves true/false.
  window.crmConfirm = crmConfirm;

  // Exposed for the same .js.erb row-action responses: after a delete/restore
  // the destination pane's server-rendered table is out of date, and only a
  // reload can fill it. See markPaneStale / activate.
  window.crmMarkPaneStale = markPaneStale;

  // --- Records strip sparklines --------------------------------------------
  // The Credits / Debits / Balance / All Records cards each carry a small
  // ApexCharts spark. They used to be drawn by an Alpine component
  // (x-data="statistics", x-init="...renderCharts()"), which no longer exists
  // and could not have run here anyway -- Alpine is not loaded on this shell.
  //
  // The configs arrive as JSON on the strip, keyed by the same chart_ref the
  // card puts on its own host element. Anything missing (no ApexCharts, no
  // config for a ref) is skipped: the card still reads correctly without the
  // spark, so a charting failure must not take the figures down with it.
  window.crmRenderRecordCharts = function (scope) {
    var root = scope || document;
    var strip = root.querySelector
      ? (root.matches && root.matches('[data-crm-record-charts]')
          ? root
          : root.querySelector('[data-crm-record-charts]'))
      : null;
    if (!strip || typeof ApexCharts === 'undefined') return;

    var configs;
    try {
      configs = JSON.parse(strip.getAttribute('data-crm-record-charts') || '[]');
    } catch (e) {
      return;
    }
    if (!Array.isArray(configs)) return;

    configs.forEach(function (cfg) {
      if (!cfg || !cfg.ref || !cfg.options) return;
      var host = strip.querySelector('[data-chart-ref="' + cfg.ref + '"]');
      if (!host || host.dataset.crmCharted === 'true') return;
      host.dataset.crmCharted = 'true';
      // ApexCharts APPENDS its SVG rather than replacing the host's content,
      // so a re-render would stack a second chart on the first. Clear first.
      host.innerHTML = '';
      try {
        new ApexCharts(host, cfg.options).render();
      } catch (e) {
        host.dataset.crmCharted = 'false';
      }
    });
  };
})();
