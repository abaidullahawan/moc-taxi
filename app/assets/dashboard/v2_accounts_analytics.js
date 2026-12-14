// v2 Accounts Summary — analytics rendering.
//
// Paints the redesigned analytics composition from
// window.accountsDashboardPayload (V2::Analytics::AccountsDashboardPayload).
// Modelled on v2_sales_analytics.js / v2_purchase_analytics.js /
// v2_expense_analytics.js so the summary screens read as one product.
//
// Two things here are deliberate departures, all forced by the data
// (checked 2026-09-07 against the live payload):
//
//   1. NO "top accounts" and NO "top by account type" panels. There is exactly
//      one account ("Company Cash") in every period the payload covers, and the
//      account-type rollup returns the placeholder row
//      {name: "No activity today", value: 0.0}. Six of the page's nineteen
//      partials existed only to chart those two dimensions, each able to draw
//      one bar at 100% or the words "No activity" — worse than no panel
//      (doc/design.md §5). renderAccounts() below still reads
//      top_credit_accounts / top_debit_accounts and promotes the
//      Account Balance panel to a ranked bar list the moment a SECOND account
//      appears, so the dimension returns without this file being edited.
//
//   2. Direction is NOT inverted. On an accounts screen money coming in is
//      straightforwardly the good direction, so a rising balance renders green.
//      The Expense screen inverts because a rise in spend is bad news for the
//      reader; that reasoning does not apply here. Stated because doc/design.md
//      requires the choice to be called out where it is made.
(function () {
  'use strict';

  var ACCENT = '#2563eb';   // credit — the accent blue every summary screen uses
  var MUTED = '#94a3b8';    // debit — the muted grey used for the "other" series
  var GOOD = '#059669';
  var BAD = '#dc2626';

  var P = null;
  var charts = {};
  // Every panel covers the page's one date range (payload.range). There are
  // no per-panel period tabs; the strip and captions are server-rendered.

  // ---------- formatting ----------

  function money(v) {
    if (v === null || v === undefined || isNaN(v)) return '—';
    return Math.round(v).toLocaleString('en-US');
  }

  function signedMoney(v) {
    if (v === null || v === undefined || isNaN(v)) return '—';
    var n = Math.round(v);
    return (n > 0 ? '+' : n < 0 ? '−' : '') + Math.abs(n).toLocaleString('en-US');
  }

  function compact(v) {
    var n = Math.abs(Number(v) || 0);
    if (n >= 1e6) return (v / 1e6).toFixed(1).replace(/\.0$/, '') + 'M';
    if (n >= 1e3) return Math.round(v / 1e3) + 'k';
    return String(Math.round(v || 0));
  }

  // A net figure is a value, not a percentage — coloured by its own sign.
  function netHTML(v) {
    if (v === null || v === undefined || isNaN(v)) {
      return '<span class="ss-delta ss-delta--flat">—</span>';
    }
    var cls = v > 0 ? 'ss-delta ss-delta--up' : v < 0 ? 'ss-delta ss-delta--down' : 'ss-delta ss-delta--flat';
    return '<span class="' + cls + '">' + signedMoney(v) + '</span>';
  }

  function sum(a) {
    return (a || []).reduce(function (t, n) { return t + (Number(n) || 0); }, 0);
  }

  function show(id, on) {
    var el = document.getElementById(id);
    if (el) el.classList.toggle('d-none', !on);
  }

  function setText(id, txt) {
    var el = document.getElementById(id);
    if (el) el.textContent = txt;
  }

  function setHTML(id, html) {
    var el = document.getElementById(id);
    if (el) el.innerHTML = html;
  }

  function plottable(arr) {
    return (arr || []).some(function (n) { return (Number(n) || 0) !== 0; });
  }

  function destroy(key) {
    if (charts[key]) { try { charts[key].destroy(); } catch (e) {} delete charts[key]; }
  }

  function rangePhrase() {
    return ((P && P.range) || {}).phrase || 'in this range';
  }

  function escapeHTML(s) {
    return String(s).replace(/[&<>"']/g, function (ch) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch];
    });
  }

  var BASE = {
    chart: { fontFamily: 'Inter, system-ui, sans-serif', toolbar: { show: false }, animations: { enabled: false } },
    grid: { borderColor: '#eef2f7', strokeDashArray: 0, padding: { left: 4, right: 8 } },
    dataLabels: { enabled: false },
    // No legend on any chart here. Both series are named in each panel's
    // footer, and the old Credit/Debit Analytics panels rendered a legend with
    // one swatch PER DAY — a 30-item colour key under a 30-bar single series.
    legend: { show: false },
    tooltip: { theme: 'light', style: { fontSize: '12px' } }
  };

  // ---------- 2. Money movement ----------

  function renderMovement() {
    var s = P.recovery;
    destroy('move');

    if (!s || (!plottable(s.credit) && !plottable(s.debit))) {
      show('v2acc-move-empty', true);
      setText('v2acc-move-net', '—');
      renderMomentum(null);
      return;
    }
    show('v2acc-move-empty', false);

    var credit = s.credit || [];
    var debit = s.debit || [];
    setText('v2acc-move-net', signedMoney(sum(credit) - sum(debit)));

    charts.move = new ApexCharts(document.getElementById('v2acc-move-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'line', height: 300 }),
      series: [
        { name: 'Credit', data: credit },
        { name: 'Debit', data: debit }
      ],
      colors: [ACCENT, MUTED],
      stroke: { curve: 'straight', width: [2.5, 1.5], dashArray: [0, 4] },
      // fill:solid is load-bearing — Apex resolves a line's stroke colour
      // through the fill config and the default gradient washes both series
      // toward grey, destroying the credit-vs-debit distinction.
      fill: { type: 'solid' },
      markers: { size: 0, hover: { size: 4 } },
      xaxis: {
        categories: s.categories || [],
        axisBorder: { color: '#e2e8f0' },
        axisTicks: { show: false },
        labels: { style: { colors: '#64748b', fontSize: '11px' } }
      },
      yaxis: { labels: { formatter: compact, style: { colors: '#94a3b8', fontSize: '11px' } } },
      tooltip: Object.assign({}, BASE.tooltip, { y: { formatter: function (v) { return money(v); } } })
    }));
    charts.move.render();

    renderMomentum(s);
  }

  // ---------- 3. Momentum ----------

  // The range's bucket ("day", "week", …) names the unit in the note.
  function bucketUnit() {
    return ((P && P.range) || {}).bucket || 'period';
  }

  function renderMomentum(s) {
    if (!s) {
      ['v2acc-mom-credit', 'v2acc-mom-debit', 'v2acc-mom-peak', 'v2acc-mom-active'].forEach(function (id) {
        setText(id, '—');
      });
      setHTML('v2acc-mom-net', netHTML(null));
      setText('v2acc-mom-note', 'No activity in this period.');
      return;
    }

    var credit = s.credit || [];
    var debit = s.debit || [];
    var cats = s.categories || [];
    var totalC = sum(credit);
    var totalD = sum(debit);

    setText('v2acc-mom-credit', money(totalC));
    setText('v2acc-mom-debit', money(totalD));
    setHTML('v2acc-mom-net', netHTML(totalC - totalD));

    // Best day = the bucket with the largest net inflow, which is the one worth
    // naming on an accounts screen; the largest gross credit can still be a day
    // that paid more out than it took in.
    var bestIdx = -1;
    var bestNet = null;
    var active = 0;
    for (var i = 0; i < cats.length; i++) {
      var c = Number(credit[i]) || 0;
      var d = Number(debit[i]) || 0;
      if (c !== 0 || d !== 0) active++;
      var net = c - d;
      if (bestNet === null || net > bestNet) { bestNet = net; bestIdx = i; }
    }

    var unit = bucketUnit();
    if (bestIdx >= 0 && bestNet !== null && bestNet !== 0) {
      setText('v2acc-mom-peak', cats[bestIdx] + ' · ' + signedMoney(bestNet));
    } else {
      setText('v2acc-mom-peak', '—');
    }
    setText('v2acc-mom-active', active + ' of ' + cats.length);
    setText('v2acc-mom-note',
      active === 0
        ? 'No ' + unit + ' in this period recorded a movement.'
        : active + ' of ' + cats.length + ' ' + unit + (cats.length === 1 ? '' : 's') + ' recorded a movement.');
  }

  // ---------- 4. Account balance ----------

  function renderAccounts() {
    var host = document.getElementById('v2acc-bal-bars');
    if (!host) return;

    // The payload emits a literal placeholder row rather than an empty array
    // when nothing matched ("No activity this month" / "No activity today"), so
    // a zero value is the signal for "no data", not a real account at zero.
    var creditRows = realRows(P.top_credit_accounts);
    var debitRows = realRows(P.top_debit_accounts);

    var byName = {};
    creditRows.forEach(function (r) {
      byName[r.name] = byName[r.name] || { name: r.name, credit: 0, debit: 0 };
      byName[r.name].credit += r.value;
    });
    debitRows.forEach(function (r) {
      byName[r.name] = byName[r.name] || { name: r.name, credit: 0, debit: 0 };
      byName[r.name].debit += r.value;
    });

    var rows = Object.keys(byName).map(function (k) {
      var r = byName[k];
      r.balance = r.credit - r.debit;
      return r;
    }).sort(function (a, b) { return b.balance - a.balance; });

    setText('v2acc-bal-count', rows.length ? rows.length + (rows.length === 1 ? ' account' : ' accounts') : '');

    if (!rows.length) {
      host.innerHTML = '';
      show('v2acc-bal-empty', true);
      setText('v2acc-bal-note', '—');
      return;
    }
    show('v2acc-bal-empty', false);

    if (rows.length === 1) {
      // One account: there is nothing to rank, so a bar chart would be a single
      // bar at 100% saying only that the one account is the whole of itself.
      // A written readout says the same thing honestly. This branch disappears
      // by itself once a second account posts a payment.
      var r = rows[0];
      host.innerHTML =
        '<dl class="ss-kpi-list">' +
          '<div class="ss-kpi"><dt class="ss-kpi-label">Account</dt>' +
            '<dd class="ss-kpi-value">' + escapeHTML(r.name) + '</dd></div>' +
          '<div class="ss-kpi"><dt class="ss-kpi-label">Credit in</dt>' +
            '<dd class="ss-kpi-value ss-nums">' + money(r.credit) + '</dd></div>' +
          '<div class="ss-kpi"><dt class="ss-kpi-label">Debit out</dt>' +
            '<dd class="ss-kpi-value ss-nums">' + money(r.debit) + '</dd></div>' +
          '<div class="ss-kpi"><dt class="ss-kpi-label">Balance</dt>' +
            '<dd class="ss-kpi-value">' + netHTML(r.balance) + '</dd></div>' +
        '</dl>';
      setText('v2acc-bal-note', 'All activity ' + rangePhrase() + ' is on one account.');
      return;
    }

    // Two or more: rank them by balance, widths relative to the largest
    // absolute balance so a negative bar is as readable as a positive one.
    var max = rows.reduce(function (m, r) { return Math.max(m, Math.abs(r.balance)); }, 0);
    host.innerHTML = rows.map(function (r) {
      var width = max ? (Math.abs(r.balance) / max * 100) : 0;
      var tone = r.balance < 0 ? BAD : GOOD;
      return '<div class="ss-bar ss-bar--static">' +
        '<span class="ss-bar-name">' + escapeHTML(r.name) + '</span>' +
        '<span class="ss-bar-figs">' +
          '<b class="ss-bar-value ss-nums">' + signedMoney(r.balance) + '</b>' +
        '</span>' +
        '<span class="ss-bar-track"><i class="ss-bar-fill" style="width:' + width.toFixed(1) + '%;background:' + tone + '"></i></span>' +
      '</div>';
    }).join('');

    var pos = rows.filter(function (r) { return r.balance > 0; }).length;
    setText('v2acc-bal-note', pos + ' of ' + rows.length + ' accounts are net positive ' + rangePhrase() + '.');
  }

  function realRows(rows) {
    return (rows || [])
      .map(function (r) { return { name: String(r.name), value: Number(r.value) || 0 }; })
      .filter(function (r) { return r.value > 0; });
  }

  // ---------- 5. Cash flow ----------

  function renderFlow() {
    // Running totals across the range (see AccountsDashboardPayload).
    var c = P.credit_analytics;
    var d = P.debit_analytics;
    destroy('flow');

    var cv = (c && c.values) || [];
    var dv = (d && d.values) || [];

    if (!plottable(cv) && !plottable(dv)) {
      show('v2acc-flow-empty', true);
      setText('v2acc-flow-net', '—');
      return;
    }
    show('v2acc-flow-empty', false);

    // Running totals: the net is where the two lines end, not their sum.
    setText('v2acc-flow-net', signedMoney((cv[cv.length - 1] || 0) - (dv[dv.length - 1] || 0)));

    // Lines, stepped straight between buckets: a running total only ever
    // climbs, and the gap between the two lines is the net position so far.
    // fill: solid keeps Apex from washing both strokes to grey.
    charts.flow = new ApexCharts(document.getElementById('v2acc-flow-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'line', height: 300 }),
      series: [
        { name: 'Credit', data: cv },
        { name: 'Debit', data: dv }
      ],
      colors: [ACCENT, MUTED],
      fill: { type: 'solid' },
      stroke: { curve: 'straight', width: [2.5, 2], dashArray: [0, 4] },
      markers: { size: 0, hover: { size: 4 } },
      xaxis: {
        categories: (c && c.labels) || (d && d.labels) || [],
        // rotate: 0 with no tick count printed "Nov '25Jan '26Mar '26" run
        // together on a phone; hideOverlappingLabels is ignored on a category
        // axis. ~64px per "Nov '25" label.
        tickAmount: (function () {
          var n = ((c && c.labels) || (d && d.labels) || []).length;
          var w = document.getElementById('v2acc-flow-chart').clientWidth;
          return Math.max(2, Math.min(n, Math.floor(w / 64)));
        })(),
        axisBorder: { color: '#e2e8f0' },
        axisTicks: { show: false },
        labels: {
          rotate: 0,
          hideOverlappingLabels: true,
          style: { colors: '#64748b', fontSize: '11px' }
        }
      },
      yaxis: { labels: { formatter: compact, style: { colors: '#94a3b8', fontSize: '11px' } } },
      tooltip: Object.assign({}, BASE.tooltip, {
        shared: true,
        intersect: false,
        y: { formatter: function (v) { return money(v); } }
      })
    }));
    charts.flow.render();
  }

  // ---------- orchestration ----------

  function renderAll() {
    if (!P) return;
    renderMovement();
    renderAccounts();
    renderFlow();
  }

  document.addEventListener('v2accounts:dashboard', function (e) {
    P = (e && e.detail) || window.accountsDashboardPayload || null;
    if (typeof ApexCharts === 'undefined') return;
    renderAll();
  });

  window.V2AccountsAnalytics = { render: renderAll };
})();
