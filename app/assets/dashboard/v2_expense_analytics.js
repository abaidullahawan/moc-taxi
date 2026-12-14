// v2 Expense Summary — analytics rendering.
//
// Paints the redesigned analytics composition from window.expenseDashboardPayload
// (V2::Analytics::ExpenseDashboardPayload). Modelled on v2_sales_analytics.js
// and v2_purchase_analytics.js so the summary screens read as one product.
//
// Two things here are deliberate departures, both forced by the data:
//
//   1. The screen reports on a CREDIT / DEBIT basis, not on totals. The strip
//      and the Credit vs Debit panels read payload.credit_debit, which the
//      payload builds from the Payment ledger scoped to expense entries
//      (558 rows: debit 2,623,627, credit 100,250 — checked 2026-09-08).
//
//      That source matters. ExpenseEntry.credit is 0 on all 691 rows, because
//      ExpenseEntry#create_max_expense moves credit into max_credit and zeroes
//      the column; summing it yields a 100/0 split that looks like a finding
//      but is an artefact of that write path. An earlier pass correctly
//      dropped the paid/unpaid panels for exactly this reason. The Payment
//      ledger is the two-sided record, so the split is real there and the
//      panels are back on that footing. expense_status and the paid/unpaid
//      series are still in the payload but are not rendered.
//
//   2. Direction is coloured INVERTED. On an expense screen a rise is bad
//      news for the reader, so growth renders red and a fall green — the
//      opposite of Sales. doc/design.md §5 requires stating the inversion
//      where it is done; this is that statement.
(function () {
  'use strict';

  var ACCENT = '#2563eb';
  var MUTED = '#94a3b8';

  // Every panel covers the page's one date range (payload.range, echoed by
  // the server). There are no per-panel period tabs: picking a range in the
  // hero reloads the page, and the captions naming it are server-rendered.
  var P = null;
  var charts = {};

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

  // INVERTED against Sales: spending more is the bad direction, so a rise is
  // red and a fall is green. The arrow still points the way the number moved.
  function deltaHTML(g) {
    if (g === null || g === undefined || isNaN(g)) {
      return '<span class="ss-delta ss-delta--flat">—</span>';
    }
    var up = g >= 0;
    var cls = up ? 'ss-delta ss-delta--down' : 'ss-delta ss-delta--up';
    var pts = up ? '5,1 10,9 0,9' : '5,9 10,1 0,1';
    return '<span class="' + cls + '">' +
      '<svg class="ss-caret" width="9" height="9" viewBox="0 0 10 10" fill="currentColor" aria-hidden="true">' +
      '<polygon points="' + pts + '"></polygon></svg>' +
      (up ? '+' : '−') + Math.abs(g).toFixed(1) + '%</span>';
  }

  function sum(a) {
    return (a || []).reduce(function (t, n) { return t + (Number(n) || 0); }, 0);
  }

  // A present-but-tiny share must not render as "0.0%": on the ledger panels
  // that reads as "there is no credit at all" when there is some. Anything
  // below the displayed precision is reported as "<0.1%" instead.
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

  // ---------- 1. Spend performance ----------

  function renderPerformance() {
    // The range against the period before it, bucket for bucket.
    var c = (P.comparison || {}).data;
    destroy('perf');

    // All time sends previous: null — there is no period before it.
    if (c && !c.previous) c = { categories: c.categories, current: c.current, previous: [] };

    if (!c || (!plottable(c.current) && !plottable(c.previous))) {
      show('v2ea-performance-empty', true);
      setText('v2ea-perf-total', '—');
      setHTML('v2ea-perf-change', deltaHTML(null));
      renderMomentum(null);
      return;
    }
    show('v2ea-performance-empty', false);

    var curTotal = sum(c.current);
    var prevTotal = sum(c.previous);
    var hasPrevious = plottable(c.previous);
    setText('v2ea-perf-total', money(curTotal));
    // With no previous period there is no change to state, so show a dash
    // rather than a fabricated +100%.
    setHTML('v2ea-perf-change', hasPrevious ? deltaHTML(growth(prevTotal, curTotal)) : deltaHTML(null));

    var series = [{ name: 'Current period', data: c.current || [] }];
    if (hasPrevious) series.push({ name: 'Previous period', data: c.previous || [] });

    // All time has no previous period, so no overlay and no legend promising one.
    show('v2ea-perf-legend', hasPrevious);

    charts.perf = new ApexCharts(document.getElementById('v2ea-performance-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'line', height: 300 }),
      series: series,
      colors: [ACCENT, MUTED],
      // 'straight', not 'smooth'. A spline through sparse daily points
      // overshoots between them — on a week with spend on Mon/Tue only it drew
      // a bell curve rising through Sunday-into-Monday and sagging below zero
      // after Tuesday, i.e. spend on days that had none. Straight segments
      // interpolate linearly and state only what was recorded.
      stroke: { curve: 'straight', width: [2.5, 1.5], dashArray: [0, 4] },
      // fill:solid is load-bearing — Apex resolves a line's stroke colour
      // through the fill config and the default gradient washes both series
      // toward grey, destroying the current-vs-previous distinction.
      fill: { type: 'solid' },
      markers: { size: 0, hover: { size: 4 } },
      xaxis: {
        categories: c.categories || [],
        axisBorder: { color: '#e2e8f0' },
        axisTicks: { show: false },
        labels: { style: { colors: '#64748b', fontSize: '11px' } }
      },
      yaxis: { labels: { formatter: compact, style: { colors: '#94a3b8', fontSize: '11px' } } },
      tooltip: Object.assign({}, BASE.tooltip, { y: { formatter: function (v) { return money(v); } } })
    }));
    charts.perf.render();

    renderMomentum(c);
  }

  // ---------- 2. Momentum ----------

  function renderMomentum(c) {
    destroy('spark');
    if (!c) {
      ['v2ea-mom-current', 'v2ea-mom-previous', 'v2ea-mom-peak', 'v2ea-mom-low'].forEach(function (id) {
        setText(id, '—');
      });
      setHTML('v2ea-mom-growth', deltaHTML(null));
      return;
    }

    var cur = c.current || [], cats = c.categories || [];
    var curTotal = sum(cur), prevTotal = sum(c.previous || []);

    setText('v2ea-mom-current', money(curTotal));
    setText('v2ea-mom-previous', money(prevTotal));
    setHTML('v2ea-mom-growth', deltaHTML(growth(prevTotal, curTotal)));

    // Only buckets that actually spent are meaningful: reporting "lightest:
    // Thu" when Thu has not happened yet is wrong.
    var spent = cur.map(function (v, i) { return { v: Number(v) || 0, i: i }; })
                   .filter(function (p) { return p.v > 0; });
    if (spent.length) {
      var hi = spent.reduce(function (a, b) { return b.v > a.v ? b : a; });
      var lo = spent.reduce(function (a, b) { return b.v < a.v ? b : a; });
      setText('v2ea-mom-peak', cats[hi.i] || '—');
      setText('v2ea-mom-low', spent.length > 1 ? (cats[lo.i] || '—') : '—');
    } else {
      setText('v2ea-mom-peak', '—');
      setText('v2ea-mom-low', '—');
    }

    if (plottable(cur)) {
      charts.spark = new ApexCharts(document.getElementById('v2ea-momentum-spark'), {
        chart: { type: 'area', height: 56, sparkline: { enabled: true }, animations: { enabled: false } },
        series: [{ name: 'Expense', data: cur }],
        colors: [ACCENT],
        // Straight for the same reason as the chart above it.
        stroke: { curve: 'straight', width: 1.8 },
        fill: { type: 'gradient', gradient: { opacityFrom: 0.16, opacityTo: 0, stops: [0, 100] } },
        tooltip: { enabled: false }
      });
      charts.spark.render();
    }
  }

  // ---------- 3. Expense by type ----------

  function ranked(rows) {
    var list = (rows || [])
      .map(function (r) { return { name: String(r.name), value: Number(r.value) || 0 }; })
      .filter(function (r) { return r.value > 0; })
      .sort(function (a, b) { return b.value - a.value; });
    var total = list.reduce(function (t, r) { return t + r.value; }, 0);
    var max = list.length ? list[0].value : 0;
    return list.map(function (r) {
      return {
        name: r.name,
        value: r.value,
        share: total ? (r.value / total * 100) : 0,
        width: max ? (r.value / max * 100) : 0
      };
    });
  }

  function renderTypes() {
    var host = document.getElementById('v2ea-type-bars');
    if (!host) return;
    var rows = ranked(P.expense_by_type);

    setText('v2ea-type-count', rows.length ? rows.length + (rows.length === 1 ? ' type' : ' types') : '');

    if (!rows.length) {
      host.innerHTML = '';
      show('v2ea-type-empty', true);
      return;
    }
    show('v2ea-type-empty', false);

    // The concentration statement: on a cost screen the single most useful
    // sentence is which category dominates, so it is stated rather than left
    // to be read off the bars.
    //
    // "Unattributed" is excluded from that sentence. It is a real row and
    // keeps its bar -- on the live data it is the largest at ~62%, because the
    // 200 entries carrying no expense_type_id are exactly the 200 with no
    // account, plus the postings whose entry was deleted. But naming it as the
    // "largest category" answers the reader's question with a non-answer, so
    // the lead is the largest actual category and the unattributed share is
    // reported separately below.
    var named = rows.filter(function (r) { return r.name !== 'Unattributed'; });
    var lead = named[0] || rows[0];
    setText('v2ea-type-lead', lead.name);
    setText('v2ea-type-lead-share', lead.share.toFixed(1) + '%');

    var un = rows.filter(function (r) { return r.name === 'Unattributed'; })[0];
    setHTML('v2ea-type-unattributed',
      un ? 'A further <b>' + sharePct(un.value, sum(rows.map(function (r) { return r.value; }))) +
           '</b> is not attributed to any type.'
         : '');

    // One blue family with the leader emphasised, not a hue per row.
    host.innerHTML = rows.map(function (r, i) {
      var op = Math.max(0.35, 1 - i * 0.09);
      // .ss-bar is a two-row grid (1fr auto); .ss-bar-track must stay last so
      // it lands on the second row.
      return '<div class="ss-bar ss-bar--static">' +
        '<span class="ss-bar-name">' + escapeHTML(r.name) + '</span>' +
        '<span class="ss-bar-figs">' +
          '<b class="ss-bar-value ss-nums">' + money(r.value) + '</b>' +
          '<span class="ss-bar-share ss-nums">' + r.share.toFixed(1) + '%</span>' +
        '</span>' +
        '<span class="ss-bar-track"><i class="ss-bar-fill" style="width:' + r.width.toFixed(1) + '%;opacity:' + op + '"></i></span>' +
      '</div>';
    }).join('');
  }

  // ---------- 4. Spend trend (the range, per bucket) ----------

  function trendSeries() {
    // One {x, y} point per bucket of the page's range.
    var a = P.expense_analytics || {};
    var data = (a.series || []).map(function (r) {
      // Tolerates bare numbers as well as {x, y} points.
      if (r && typeof r === 'object') return { x: String(r.x != null ? r.x : ''), y: Number(r.y) || 0 };
      return { x: '', y: Number(r) || 0 };
    });
    return {
      categories: data.map(function (d, i) { return d.x || String(i + 1); }),
      data: data.map(function (d) { return d.y; })
    };
  }

  function renderTrend() {
    var s = trendSeries();
    destroy('trend');

    if (!plottable(s.data)) {
      show('v2ea-trend-empty', true);
      setText('v2ea-trend-total', '—');
      return;
    }
    show('v2ea-trend-empty', false);
    setText('v2ea-trend-total', money(sum(s.data)));

    charts.trend = new ApexCharts(document.getElementById('v2ea-trend-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'area', height: 280 }),
      series: [{ name: 'Expense', data: s.data }],
      colors: [ACCENT],
      // Straight: a spline through sparse days invents spend between them.
      stroke: { curve: 'straight', width: 2.2 },
      fill: { type: 'gradient', gradient: { opacityFrom: 0.18, opacityTo: 0.02, stops: [0, 100] } },
      xaxis: {
        categories: s.categories,
        axisBorder: { color: '#e2e8f0' },
        axisTicks: { show: false },
        labels: { style: { colors: '#64748b', fontSize: '11px' } }
      },
      yaxis: { labels: { formatter: compact, style: { colors: '#94a3b8', fontSize: '11px' } } },
      tooltip: Object.assign({}, BASE.tooltip, { y: { formatter: function (v) { return money(v); } } })
    }));
    charts.trend.render();
  }

  // ---------- 5. Credit vs debit ----------
  //
  // The ledger view, from payload.credit_debit — sourced from Payment rows
  // scoped to expense entries, NOT from ExpenseEntry.credit (see the header
  // note: that column is 0 on every row). Debit and credit are plotted as two
  // series and never summed into a total, which is the whole point of the
  // panel: a blended figure hides which side of the ledger moved.

  function cdRows() {
    var cd = P.credit_debit || {};
    return cd.series || [];
  }

  function renderCreditDebit() {
    var rows = cdRows();
    var debit = rows.map(function (r) { return Number(r.debit) || 0; });
    var credit = rows.map(function (r) { return Number(r.credit) || 0; });
    destroy('cd');

    if (!plottable(debit) && !plottable(credit)) {
      show('v2ea-cd-empty', true);
      setText('v2ea-cd-sum-debit', '—');
      setText('v2ea-cd-sum-credit', '—');
      return;
    }
    show('v2ea-cd-empty', false);
    setText('v2ea-cd-sum-debit', money(sum(debit)));
    setText('v2ea-cd-sum-credit', money(sum(credit)));

    var host = document.getElementById('v2ea-cd-chart');
    if (!host) return;

    charts.cd = new ApexCharts(host, Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'bar', height: 280, stacked: false }),
      series: [
        { name: 'Debit', data: debit },
        { name: 'Credit', data: credit }
      ],
      colors: [ACCENT, MUTED],
      // BASE is shared with the area charts, which set a gradient fill; a bar
      // series inheriting that renders washed out instead of the solid blue
      // the legend shows. State the fill explicitly.
      fill: { type: 'solid', opacity: 1 },
      // Many buckets (a month of days) render a narrow column as a hairline;
      // widen it there and keep the tighter bar for short series.
      plotOptions: { bar: { columnWidth: rows.length > 14 ? '85%' : '55%', borderRadius: 2 } },
      stroke: { show: true, width: 1, colors: ['transparent'] },
      legend: { show: true, position: 'top', horizontalAlign: 'right', fontSize: '12px', markers: { radius: 2 } },
      xaxis: {
        categories: rows.map(function (r) { return r.x; }),
        axisBorder: { color: '#e2e8f0' },
        axisTicks: { show: false },
        labels: { style: { colors: '#64748b', fontSize: '11px' } }
      },
      yaxis: { labels: { formatter: compact, style: { colors: '#94a3b8', fontSize: '11px' } } },
      tooltip: Object.assign({}, BASE.tooltip, { y: { formatter: function (v) { return money(v); } } })
    }));
    charts.cd.render();
  }

  // Per-type split. Each row is one type with both sides shown, and the track
  // is a single bar divided debit|credit rather than two stacked bars, so the
  // mix within a type is readable at a glance.
  function renderCreditDebitTypes() {
    var host = document.getElementById('v2ea-cdtype-bars');
    if (!host) return;
    var rows = ((P.credit_debit || {}).by_type || []).map(function (r) {
      var d = Number(r.debit) || 0;
      var c = Number(r.credit) || 0;
      return { name: r.name, debit: d, credit: c, total: d + c };
    }).filter(function (r) { return r.total > 0; })
      .sort(function (a, b) { return b.total - a.total; });

    setText('v2ea-cdtype-count', rows.length ? rows.length + (rows.length === 1 ? ' type' : ' types') : '');

    if (!rows.length) {
      host.innerHTML = '';
      show('v2ea-cdtype-empty', true);
      setText('v2ea-cdtype-share', '—');
      return;
    }
    show('v2ea-cdtype-empty', false);

    var allDebit = sum(rows.map(function (r) { return r.debit; }));
    var allCredit = sum(rows.map(function (r) { return r.credit; }));
    var allTotal = allDebit + allCredit;
    setText('v2ea-cdtype-share', allTotal ? sharePct(allCredit, allTotal) : '0%');

    var max = rows[0].total || 1;
    host.innerHTML = rows.map(function (r) {
      var width = r.total / max * 100;
      // Widths inside the track are shares of THIS row, so the two segments
      // always fill it; the track itself is scaled against the largest type.
      var dPct = r.total ? r.debit / r.total * 100 : 0;
      var cPct = r.total ? r.credit / r.total * 100 : 0;
      return '<div class="ss-bar ss-bar--static">' +
        '<span class="ss-bar-name">' + escapeHTML(r.name) + '</span>' +
        '<span class="ss-bar-figs">' +
          '<b class="ss-bar-value ss-nums">' + money(r.debit) + '</b>' +
          '<span class="ss-bar-share ss-nums">' + money(r.credit) + ' Cr</span>' +
        '</span>' +
        // --split lays the track out as a row; without it the two fills stack
        // and the credit segment is clipped out of the 6px track.
        '<span class="ss-bar-track ss-bar-track--split">' +
          '<i class="ss-bar-fill" style="width:' + (width * dPct / 100).toFixed(1) + '%"></i>' +
          '<i class="ss-bar-fill ss-bar-fill--credit" style="width:' + (width * cPct / 100).toFixed(1) + '%"></i>' +
        '</span>' +
      '</div>';
    }).join('');
  }

  // ---------- escaping ----------

  function escapeHTML(s) {
    return String(s).replace(/[&<>"']/g, function (ch) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch];
    });
  }

  // ---------- orchestration ----------

  function renderAll() {
    if (!P) return;
    renderPerformance();
    renderCreditDebit();
    renderCreditDebitTypes();
    renderTypes();
    renderTrend();
  }

  document.addEventListener('v2expense:dashboard', function (e) {
    P = (e && e.detail) || window.expenseDashboardPayload || null;
    if (typeof ApexCharts === 'undefined') return;
    renderAll();
  });

  window.V2ExpenseAnalytics = { render: renderAll };
})();
