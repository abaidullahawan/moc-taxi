// v2 Staff Summary — analytics rendering.
//
// Paints the analytics composition from window.staffDashboardPayload
// (V2::Analytics::StaffDashboardPayload). Modelled on v2_expense_analytics.js
// and v2_sales_analytics.js so the summary screens read as one product.
//
// The screen reports on a CREDIT / DEBIT basis. Credit is money the staff
// ledger takes IN, debit money paid OUT, and balance is credit − debit. Colour
// is direction, not sentiment: credit green, debit red, per doc/design.md §2.
// Direction is NOT inverted here — unlike the expense screen, a rise in staff
// credit is not bad news, so growth renders green in the ordinary way.
//
// Every panel guards on plottable() and reveals a written empty state rather
// than drawing a flat axis. That is load-bearing on this screen rather than
// defensive: staff_ledger_books has zero rows in the one_stop dev tenant
// (checked 2026-09-09), so the empty states are the *only* thing that renders
// locally. A chart drawn over an all-zero column reads as a real finding —
// "we took in nothing today" — when the truth is that nothing was ever
// recorded. doc/design.md §5 ("Don't render a dimension the data doesn't
// have") is the rule being followed.
(function () {
  'use strict';

  var ACCENT = '#2563eb';
  var CREDIT = '#059669';   // --color-success: money in
  var DEBIT = '#dc2626';    // --color-danger: money out
  var MUTED = '#94a3b8';

  var P = null;
  var charts = {};
  // Which grain the Balance and Receivable-vs-Payable panels are showing.
  // Both default to week, matching the segmented control rendered active.
  var balanceGrain = 'week';
  var flowGrain = 'week';

  // ---------- formatting ----------

  function money(v) {
    if (v === null || v === undefined || isNaN(v)) return '—';
    return Math.round(v).toLocaleString('en-US');
  }

  function compact(v) {
    var n = Math.abs(Number(v) || 0);
    if (n >= 1e6) return (v / 1e6).toFixed(1).replace(/\.0$/, '') + 'M';
    if (n >= 1e3) return Math.round(v / 1e3) + 'k';
    return String(Math.round(v || 0));
  }

  function growth(prev, cur) {
    prev = Number(prev) || 0;
    if (!prev) return null;
    return ((Number(cur) || 0) - prev) / prev * 100;
  }

  // Not inverted (see the header): up is green, down is red.
  function deltaHTML(g) {
    if (g === null || g === undefined || isNaN(g)) {
      return '<span class="ss-delta ss-delta--flat">—</span>';
    }
    var up = g >= 0;
    var cls = up ? 'ss-delta ss-delta--up' : 'ss-delta ss-delta--down';
    var pts = up ? '5,1 10,9 0,9' : '5,9 10,1 0,1';
    return '<span class="' + cls + '">' +
      '<svg class="ss-caret" width="9" height="9" viewBox="0 0 10 10" fill="currentColor" aria-hidden="true">' +
      '<polygon points="' + pts + '"></polygon></svg>' +
      (up ? '+' : '−') + Math.abs(g).toFixed(1) + '%</span>';
  }

  function sum(a) {
    return (a || []).reduce(function (t, n) { return t + (Number(n) || 0); }, 0);
  }

  function sharePct(part, total) {
    if (!total) return '0%';
    var pct = part / total * 100;
    if (pct > 0 && pct < 0.05) return '<0.1%';
    return pct.toFixed(1) + '%';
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

  // A series is worth plotting only if something in it is non-zero. An axis of
  // zeroes is indistinguishable from a broken chart.
  function plottable(arr) {
    return (arr || []).some(function (n) { return (Number(n) || 0) !== 0; });
  }

  function destroy(key) {
    if (charts[key]) { try { charts[key].destroy(); } catch (e) {} delete charts[key]; }
  }

  var BASE = {
    chart: { fontFamily: 'Inter, system-ui, sans-serif', toolbar: { show: false }, animations: { enabled: false } },
    grid: { borderColor: '#eef2f7', strokeDashArray: 0, padding: { left: 4, right: 8 } },
    dataLabels: { enabled: false },
    legend: { show: false },
    tooltip: { theme: 'light', style: { fontSize: '12px' } }
  };

  function axisX(categories) {
    return {
      categories: categories || [],
      axisBorder: { color: '#e2e8f0' },
      axisTicks: { show: false },
      labels: { style: { colors: '#64748b', fontSize: '11px' } }
    };
  }

  function axisY() {
    return { labels: { formatter: compact, style: { colors: '#94a3b8', fontSize: '11px' } } };
  }

  // ---------- 1. Today's ledger strip ----------

  function renderStrip() {
    var r = (P && P.report) || {};

    setText('v2sa-today-credit', money(r.today_credit));
    setHTML('v2sa-today-credit-delta', deltaHTML(
      r.today_credit_vs_yesterday_pct === null || r.today_credit_vs_yesterday_pct === undefined
        ? null : Number(r.today_credit_vs_yesterday_pct)
    ));

    setText('v2sa-today-debit', money(r.today_debit));
    setHTML('v2sa-today-debit-delta', deltaHTML(
      r.today_debit_vs_yesterday_pct === null || r.today_debit_vs_yesterday_pct === undefined
        ? null : Number(r.today_debit_vs_yesterday_pct)
    ));

    // Balance can legitimately be negative (more paid out than taken in), so
    // it is coloured by sign rather than always reading as a neutral total.
    var bal = Number(r.today_balance) || 0;
    setText('v2sa-today-balance', money(r.today_balance));
    var balEl = document.getElementById('v2sa-today-balance');
    if (balEl) {
      balEl.classList.toggle('ss-f-value--credit', bal > 0);
      balEl.classList.toggle('ss-f-value--debit', bal < 0);
    }

    setText('v2sa-week-prev', money(r.week_previous_balance));
    setText('v2sa-week-cur', money(r.week_current_balance));
    setHTML('v2sa-week-delta', deltaHTML(
      growth(r.week_previous_balance, r.week_current_balance)
    ));
  }

  // ---------- 2. Today's hourly flow ----------

  // The hourly series arrive as [{x: "09:00", y: n}]. Credit and debit share
  // one x axis so the two sides can be read against each other at a glance.
  function renderHourly() {
    destroy('hourly');

    var credit = (P && P.today_credit_hourly) || [];
    var debit = (P && P.today_debit_hourly) || [];
    var cats = credit.map(function (p) { return p.x; });
    if (!cats.length) cats = debit.map(function (p) { return p.x; });

    var cVals = credit.map(function (p) { return Number(p.y) || 0; });
    var dVals = debit.map(function (p) { return Number(p.y) || 0; });

    setText('v2sa-hourly-credit-total', money(sum(cVals)));
    setText('v2sa-hourly-debit-total', money(sum(dVals)));

    if (!plottable(cVals) && !plottable(dVals)) {
      show('v2sa-hourly-empty', true);
      show('v2sa-hourly-chart', false);
      return;
    }
    show('v2sa-hourly-empty', false);
    show('v2sa-hourly-chart', true);

    charts.hourly = new ApexCharts(document.getElementById('v2sa-hourly-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'area', height: 260 }),
      series: [
        { name: 'Credit', data: cVals },
        { name: 'Debit', data: dVals }
      ],
      colors: [CREDIT, DEBIT],
      // 'straight', not 'smooth': a spline through hourly points with gaps
      // overshoots and implies movement in hours that recorded none.
      stroke: { curve: 'straight', width: 2 },
      fill: {
        type: 'gradient',
        gradient: { shadeIntensity: 0.3, opacityFrom: 0.28, opacityTo: 0.02, stops: [0, 95, 100] }
      },
      markers: { size: 0, hover: { size: 4 } },
      xaxis: axisX(cats),
      yaxis: axisY(),
      legend: { show: true, position: 'top', horizontalAlign: 'right', fontSize: '12px', markers: { radius: 3 } },
      tooltip: Object.assign({}, BASE.tooltip, {
        shared: true, intersect: false,
        y: { formatter: function (v) { return money(v); } }
      })
    }));
    charts.hourly.render();
  }

  // ---------- 3. Balance over time (week / month / year) ----------

  function renderBalance() {
    destroy('balance');
    var g = ((P && P.recovery) || {})[balanceGrain];

    var cats = (g && g.categories) || [];
    var credit = (g && g.credit) || [];
    var debit = (g && g.debit) || [];
    var balance = credit.map(function (v, i) { return (Number(v) || 0) - (Number(debit[i]) || 0); });

    var cTotal = sum(credit), dTotal = sum(debit);
    setText('v2sa-bal-credit', money(cTotal));
    setText('v2sa-bal-debit', money(dTotal));
    setText('v2sa-bal-net', money(cTotal - dTotal));

    var netEl = document.getElementById('v2sa-bal-net');
    if (netEl) {
      netEl.classList.toggle('ss-f-value--credit', cTotal - dTotal > 0);
      netEl.classList.toggle('ss-f-value--debit', cTotal - dTotal < 0);
    }

    if (!plottable(credit) && !plottable(debit)) {
      show('v2sa-balance-empty', true);
      show('v2sa-balance-chart', false);
      return;
    }
    show('v2sa-balance-empty', false);
    show('v2sa-balance-chart', true);

    charts.balance = new ApexCharts(document.getElementById('v2sa-balance-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'bar', height: 300, stacked: false }),
      series: [
        { name: 'Credit', type: 'column', data: credit },
        { name: 'Debit', type: 'column', data: debit },
        { name: 'Balance', type: 'line', data: balance }
      ],
      colors: [CREDIT, DEBIT, ACCENT],
      plotOptions: { bar: { columnWidth: cats.length > 20 ? '80%' : '55%', borderRadius: 2 } },
      stroke: { width: [0, 0, 2], curve: 'straight' },
      // fill:solid is load-bearing, the same way it is in v2_expense_analytics.js:
      // Apex resolves each series' colour through the fill config, and on a
      // mixed bar/line chart the default gradient washes the columns to a pale
      // grey — the credit/debit distinction, which is the whole point of this
      // panel, disappeared entirely.
      fill: { type: 'solid' },
      markers: { size: 0, hover: { size: 4 } },
      xaxis: axisX(cats),
      yaxis: axisY(),
      legend: { show: true, position: 'top', horizontalAlign: 'right', fontSize: '12px', markers: { radius: 3 } },
      tooltip: Object.assign({}, BASE.tooltip, {
        shared: true, intersect: false,
        y: { formatter: function (v) { return money(v); } }
      })
    }));
    charts.balance.render();
  }

  // ---------- 4. Receivable vs payable ----------

  // These two are a POSITION, not a flow: the payload walks every staff
  // balance forward day by day and reports the standing totals, so the last
  // point is "what is owed right now", not "what was owed during the period".
  // Summing them across the period would be meaningless, so the figures shown
  // are the closing values.
  function renderFlow() {
    destroy('flow');
    var g = ((P && P.recovery) || {})[flowGrain];

    var cats = (g && g.categories) || [];
    var receivable = (g && g.receivable) || [];
    var payable = (g && g.payable) || [];

    var rClose = receivable.length ? Number(receivable[receivable.length - 1]) || 0 : 0;
    var pClose = payable.length ? Number(payable[payable.length - 1]) || 0 : 0;

    setText('v2sa-flow-receivable', money(rClose));
    setText('v2sa-flow-payable', money(pClose));
    setText('v2sa-flow-receivable-share', sharePct(rClose, rClose + pClose));

    if (!plottable(receivable) && !plottable(payable)) {
      show('v2sa-flow-empty', true);
      show('v2sa-flow-chart', false);
      return;
    }
    show('v2sa-flow-empty', false);
    show('v2sa-flow-chart', true);

    charts.flow = new ApexCharts(document.getElementById('v2sa-flow-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'area', height: 300 }),
      series: [
        { name: 'Receivable', data: receivable },
        { name: 'Payable', data: payable }
      ],
      colors: [ACCENT, '#d97706'],
      stroke: { curve: 'straight', width: 2 },
      fill: {
        type: 'gradient',
        gradient: { shadeIntensity: 0.3, opacityFrom: 0.25, opacityTo: 0.02, stops: [0, 95, 100] }
      },
      markers: { size: 0, hover: { size: 4 } },
      xaxis: axisX(cats),
      yaxis: axisY(),
      legend: { show: true, position: 'top', horizontalAlign: 'right', fontSize: '12px', markers: { radius: 3 } },
      tooltip: Object.assign({}, BASE.tooltip, {
        shared: true, intersect: false,
        y: { formatter: function (v) { return money(v); } }
      })
    }));
    charts.flow.render();
  }

  // ---------- 5. Department split ----------

  // Rendered as ranked bars rather than a pie: departments are an ordered
  // comparison ("who took the most"), which a bar answers directly and a pie
  // does not. The payload already orders them descending.
  //
  // The month series is used, not today's — a single day is too sparse to rank
  // meaningfully, and the panel says which period it covers.
  function renderDepartments() {
    var credit = (P && P.credit_by_group_month) || { labels: [], series: [] };
    var debit = (P && P.debit_by_group_month) || { labels: [], series: [] };

    renderDeptList('v2sa-dept-credit-list', 'v2sa-dept-credit-empty', credit, CREDIT);
    renderDeptList('v2sa-dept-debit-list', 'v2sa-dept-debit-empty', debit, DEBIT);
  }

  function renderDeptList(listId, emptyId, group, colour) {
    var list = document.getElementById(listId);
    if (!list) return;

    var labels = group.labels || [];
    var series = (group.series || []).map(function (n) { return Number(n) || 0; });

    var rows = labels.map(function (label, i) {
      return { name: label, value: series[i] || 0 };
    }).filter(function (row) { return row.value > 0; });

    if (!rows.length) {
      list.innerHTML = '';
      show(emptyId, true);
      return;
    }
    show(emptyId, false);

    var total = rows.reduce(function (t, r) { return t + r.value; }, 0);
    var max = rows[0].value;

    list.innerHTML = rows.map(function (row) {
      // Width is scaled against the largest bar, not the total, so the
      // ranking stays legible when one department dominates.
      var width = max ? (row.value / max * 100) : 0;
      // Order matters: .ss-bar is a two-column grid whose first row is
      // name | figs, with .ss-bar-track spanning both columns beneath. Putting
      // the track between them would push the figures onto a third row.
      return '' +
        '<div class="ss-bar ss-bar--static">' +
          '<div class="ss-bar-name" title="' + escapeHtml(row.name) + '">' + escapeHtml(row.name) + '</div>' +
          '<div class="ss-bar-figs">' +
            '<span class="ss-bar-value ss-nums">' + money(row.value) + '</span>' +
            '<span class="ss-bar-share ss-nums">' + sharePct(row.value, total) + '</span>' +
          '</div>' +
          '<div class="ss-bar-track">' +
            '<div class="ss-bar-fill" style="width:' + width.toFixed(1) + '%;background:' + colour + '"></div>' +
          '</div>' +
        '</div>';
    }).join('');
  }

  function escapeHtml(s) {
    return String(s === null || s === undefined ? '' : s)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  // ---------- 6. Headcount ----------

  // Staff status is a COUNT of people, not money — it is deliberately kept out
  // of the ledger panels above and rendered as plain figures rather than a
  // donut. In this tenant only one of the three states is ever non-zero
  // (6 active, 4 unset, 0 deleted — checked 2026-09-09), and a donut that is
  // one solid ring states nothing while looking like it does. See
  // doc/design.md §5.
  function renderHeadcount() {
    var s = (P && P.staff_status) || { labels: [], series: [] };
    var labels = s.labels || [];
    var series = (s.series || []).map(function (n) { return Number(n) || 0; });
    var total = series.reduce(function (t, n) { return t + n; }, 0);

    setText('v2sa-headcount-total', total ? total.toLocaleString('en-US') : '—');

    var list = document.getElementById('v2sa-headcount-list');
    if (!list) return;

    if (!total) {
      list.innerHTML = '';
      show('v2sa-headcount-empty', true);
      return;
    }
    show('v2sa-headcount-empty', false);

    list.innerHTML = labels.map(function (label, i) {
      var n = series[i] || 0;
      return '' +
        '<div class="ss-cal-fig">' +
          '<span class="ss-cal-fig-name">' + escapeHtml(label) + '</span>' +
          '<span class="ss-cal-fig-val ss-nums">' + n.toLocaleString('en-US') + '</span>' +
        '</div>';
    }).join('');
  }

  // ---------- segmented controls ----------

  function bindGrainTabs(groupId, onPick) {
    var group = document.getElementById(groupId);
    if (!group || group.dataset.bound === '1') return;
    group.dataset.bound = '1';

    group.addEventListener('click', function (e) {
      var btn = e.target.closest('[data-grain]');
      if (!btn || !group.contains(btn)) return;

      group.querySelectorAll('[data-grain]').forEach(function (b) {
        var on = b === btn;
        b.classList.toggle('active', on);
        b.setAttribute('aria-selected', String(on));
      });
      onPick(btn.getAttribute('data-grain'));
    });
  }

  // ---------- entry ----------

  function renderAll() {
    if (typeof ApexCharts === 'undefined') return;
    renderStrip();
    renderHourly();
    renderBalance();
    renderFlow();
    renderDepartments();
    renderHeadcount();
  }

  function boot(payload) {
    // Only run on the staff summary page — the ids below exist nowhere else.
    if (!document.getElementById('v2-staff-summary-wrap')) return;
    P = payload || null;

    bindGrainTabs('v2sa-balance-grain', function (g) { balanceGrain = g; renderBalance(); });
    bindGrainTabs('v2sa-flow-grain', function (g) { flowGrain = g; renderFlow(); });

    renderAll();
  }

  if (typeof window.StaffPageV2 !== 'undefined' && window.StaffPageV2.onReady) {
    window.StaffPageV2.onReady(boot);
  } else {
    document.addEventListener('v2staff:dashboard', function () {
      boot(window.staffDashboardPayload || null);
    });
  }
})();
