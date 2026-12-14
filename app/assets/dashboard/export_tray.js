// The navbar's Downloads tray (layouts/shared/_export_tray.html.erb): live
// progress for background PDF exports (PdfExportJob), and the list of every
// export still stored.
//
// The server renders the current list into #dash-exports[data-exports], so a
// page load costs nothing extra. While any export is queued or running this
// polls ExportsController#index; when one turns ready it is downloaded at once
// — on whatever page the user is on by then, not only the one that asked for
// it, which is what the old per-page poller (_export_poller) could not do.
//
// Two token sets live in localStorage, shared by every tab:
//
//   watched  exports this browser has seen queued or running
//   seen     exports already downloaded or reported
//
// An export is fetched automatically only if it was WATCHED and is not yet
// SEEN — so it downloads once even with several tabs open or after the user
// navigated away mid-render, but logging in on another device does not start
// downloading files that were asked for elsewhere. Those, and anything that
// finished more than AUTO_WINDOW_MS ago, wait in the list.
//
// The percentage is wkhtmltopdf's own where it reports one (PdfExportProgress).
// Through the stages where it reports nothing — the HTML render, and printing
// on unpatched builds — the bar eases toward that stage's ceiling so it does
// not sit frozen; it never passes the ceiling, and the real figure always wins.
//
// Loaded on both shells. On the Bootstrap shell Turbolinks swaps <body>
// without re-running this file, so DOM is re-resolved on every render and the
// poll timer is a single global.

(function () {
  'use strict';

  var POLL_MS = 1000;
  var AUTO_WINDOW_MS = 10 * 60 * 1000;
  var VISIBLE_FOR_MS = 24 * 60 * 60 * 1000;
  var COLLAPSED_ROWS = 5;
  var SEEN_KEY = 'dz-exports-seen';
  var WATCH_KEY = 'dz-exports-watched';
  // Stage ceilings for the eased bar, matching PdfExportProgress.
  var EASE_CAP = { rendering: 14, printing: 95, saving: 99 };

  var exportsList = [];
  var shown = {};          // token -> percent currently drawn
  var expanded = false;
  var timer = null;
  var initialisedBody = null;
  var announced = {};      // token -> true once this page has reacted to it

  function root() { return document.getElementById('dash-exports'); }

  // --- token sets -----------------------------------------------------------

  function readSet(key) {
    try { return JSON.parse(localStorage.getItem(key) || '[]'); } catch (e) { return []; }
  }

  function addTo(key, token) {
    try {
      var list = readSet(key);
      if (list.indexOf(token) !== -1) return;
      list.push(token);
      localStorage.setItem(key, JSON.stringify(list.slice(-200)));
    } catch (e) { /* private mode: auto-download may repeat per tab, nothing worse */ }
  }

  function markSeen(token) { addTo(SEEN_KEY, token); }
  function isSeen(token) { return readSet(SEEN_KEY).indexOf(token) !== -1; }
  function isWatched(token) { return readSet(WATCH_KEY).indexOf(token) !== -1; }

  // --- helpers --------------------------------------------------------------

  function active(e) { return e.state === 'queued' || e.state === 'running'; }

  function ago(iso) {
    var t = Date.parse(iso || '');
    if (!t) return '';
    var s = Math.max(0, Math.round((Date.now() - t) / 1000));
    if (s < 45) return 'just now';
    var m = Math.round(s / 60);
    if (m < 60) return m + ' min ago';
    var h = Math.round(m / 60);
    if (h < 24) return h + ' h ago';
    var d = Math.round(h / 24);
    return d + (d === 1 ? ' day ago' : ' days ago');
  }

  function toast(message, ok) {
    if (typeof window.crmToast === 'function') { window.crmToast(message, ok ? 'ok' : 'bad'); return; }
    var legacy = document.getElementById('custom-alert');
    var text = document.querySelector('.custom-alert-text');
    if (legacy && text) { text.textContent = message; legacy.classList.remove('d-none'); }
  }

  // An attachment download that leaves the page where it is. A hidden iframe
  // rather than a clicked <a>: Turbolinks intercepts document clicks.
  function download(url) {
    var frame = document.createElement('iframe');
    frame.hidden = true;
    frame.src = url;
    document.body.appendChild(frame);
    setTimeout(function () { frame.remove(); }, 60000);
  }

  function percentFor(e) {
    if (e.state === 'ready') return 100;
    var server = e.percent || 0;
    var now = Math.max(shown[e.token] || 0, server);
    var cap = EASE_CAP[e.phase];
    if (e.state === 'running' && cap && now < cap) now += (cap - now) * 0.12;
    shown[e.token] = now;
    return now;
  }

  // --- reacting to state changes --------------------------------------------

  function react(e) {
    if (active(e)) { addTo(WATCH_KEY, e.token); return; }
    if (announced[e.token] || isSeen(e.token) || !isWatched(e.token)) return;
    if (e.state !== 'ready' && e.state !== 'failed') return;

    var finished = Date.parse(e.finished_at || '') || 0;
    if (Date.now() - finished > AUTO_WINDOW_MS) return;

    announced[e.token] = true;
    markSeen(e.token);
    if (e.state === 'ready' && e.download_url) {
      download(e.download_url);
      toast('Your ' + kind(e) + ' is ready and downloading. It is also under Downloads in the top bar for 7 days.', true);
    } else if (e.state === 'failed') {
      toast('The ' + kind(e) + ' could not be generated' + (e.error ? ': ' + e.error : '.'), false);
    }
  }

  // "PDF" or "CSV" (CsvExportJob); exports queued before the field existed
  // are PDFs.
  function kind(e) { return (e.format || 'pdf').toUpperCase(); }

  // --- drawing --------------------------------------------------------------

  function draw() {
    var el = root();
    if (!el) return;

    var pending = exportsList.filter(active);
    // The figure covers exports actually rendering; a queued one has no
    // progress yet and would only drag the average to 0.
    var running = exportsList.filter(function (e) { return e.state === 'running'; });
    var recent = exportsList.some(function (e) {
      return active(e) || (Date.now() - (Date.parse(e.finished_at || e.queued_at || '') || 0)) < VISIBLE_FOR_MS;
    });
    el.hidden = !recent;

    // Button: a ring and a figure while anything runs (averaged over them).
    var ring = el.querySelector('[data-exports-ring]');
    var arc = el.querySelector('[data-exports-arc]');
    var badge = el.querySelector('[data-exports-badge]');
    var btn = document.getElementById('dash-exports-btn');
    if (pending.length) {
      var avg = running.length
        ? running.reduce(function (sum, e) { return sum + percentFor(e); }, 0) / running.length
        : 0;
      var pct = Math.floor(avg);
      ring.hidden = false;
      arc.setAttribute('stroke-dashoffset', String(100 - pct));
      badge.hidden = false;
      badge.textContent = pct + '%';
      btn.title = !running.length ? 'Export waiting to start'
        : running.length === 1 ? 'Preparing ' + kind(running[0]) + ' — ' + pct + '%'
        : running.length + ' exports preparing — ' + pct + '%';
    } else {
      ring.hidden = true;
      badge.hidden = true;
      btn.title = 'Downloads';
    }
    btn.setAttribute('aria-label', btn.title);

    // Panel.
    var list = el.querySelector('[data-exports-list]');
    var empty = el.querySelector('[data-exports-empty]');
    var toggle = el.querySelector('[data-exports-toggle]');
    var summary = el.querySelector('[data-exports-summary]');
    var tpl = document.getElementById('dash-export-row');

    summary.textContent = pending.length ? pending.length + ' in progress' : (exportsList.length ? exportsList.length + ' stored' : '');
    empty.hidden = exportsList.length > 0;

    var rows = expanded ? exportsList : exportsList.slice(0, COLLAPSED_ROWS);
    list.textContent = '';
    rows.forEach(function (e) {
      var row = tpl.content.firstElementChild.cloneNode(true);
      var f = function (name) { return row.querySelector('[data-f="' + name + '"]'); };
      var pctNow = Math.floor(e.state === 'ready' ? 100 : (shown[e.token] || e.percent || 0));

      f('title').textContent = e.title || kind(e) + ' export';
      var count = e.count != null ? e.count + (e.count === 1 ? ' record' : ' records') : '';
      var status = {
        queued: 'Waiting to start…',
        running: 'Preparing…',
        ready: 'Ready · ' + ago(e.finished_at),
        failed: 'Failed · ' + ago(e.finished_at),
        stalled: 'Did not finish — the background worker may be down',
        expired: 'No longer available'
      }[e.state] || '';
      f('meta').textContent = [count, status].filter(Boolean).join(' · ');

      if (active(e)) {
        f('bar').hidden = false;
        f('fill').style.width = pctNow + '%';
        f('pct').hidden = false;
        f('pct').textContent = pctNow + '%';
      }
      if (e.state === 'ready' && e.download_url) {
        var a = f('download');
        a.hidden = false;
        a.href = e.download_url;
        a.addEventListener('click', function () { markSeen(e.token); });
        // A CSV has nothing to preview in a tab; it would only download.
        var p = f('preview');
        p.hidden = e.format === 'csv';
        p.href = e.download_url + (e.download_url.indexOf('?') === -1 ? '?' : '&') + 'inline=1';
        p.addEventListener('click', function () { markSeen(e.token); });
      }
      if (e.state === 'failed' && e.error) {
        f('error').hidden = false;
        f('error').textContent = e.error;
      }
      list.appendChild(row);
    });

    toggle.hidden = exportsList.length <= COLLAPSED_ROWS;
    toggle.textContent = expanded ? 'Show fewer' : 'Show all (' + exportsList.length + ')';
  }

  // --- polling --------------------------------------------------------------

  function schedule() {
    clearTimeout(timer);
    timer = null;
    if (exportsList.some(active)) timer = setTimeout(refresh, POLL_MS);
  }

  function refresh() {
    var el = root();
    if (!el) return;
    fetch(el.getAttribute('data-exports-url'), {
      headers: { 'Accept': 'application/json' }, credentials: 'same-origin'
    })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (data) {
        if (data && Array.isArray(data.exports)) {
          exportsList = data.exports;
          exportsList.forEach(react);
        }
        draw();
        schedule();
      })
      .catch(function () { timer = setTimeout(refresh, POLL_MS * 2); });
  }

  // --- wiring ---------------------------------------------------------------

  function init() {
    if (document.body === initialisedBody) return;
    initialisedBody = document.body;

    var el = root();
    if (!el) return;

    try { exportsList = JSON.parse(el.getAttribute('data-exports') || '[]'); } catch (e) { exportsList = []; }
    exportsList.forEach(react);
    draw();

    el.querySelector('[data-exports-toggle]').addEventListener('click', function (ev) {
      ev.stopPropagation();
      expanded = !expanded;
      draw();
    });
    // Opening the panel refreshes it, so "Ready · 3 min ago" is current.
    document.getElementById('dash-exports-btn').addEventListener('click', function () {
      if (!timer) refresh();
    });

    schedule();
  }

  // For an export queued without leaving the page (crm_scaffold.js,
  // exportInPlace): watched like one that redirected back here, so it
  // downloads when ready. ready() is false where there is no tray to do it.
  window.dzExports = {
    ready: function () { return !!root(); },
    watch: function (token) {
      addTo(WATCH_KEY, token);
      refresh();
    }
  };

  document.addEventListener('DOMContentLoaded', init);
  document.addEventListener('turbolinks:load', init);
  if (document.readyState !== 'loading') init();
})();
