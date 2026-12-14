// v2 Purchase Summary — analytics rendering.
//
// Paints the redesigned analytics composition from window.purchaseDashboardPayload
// (V2::Analytics::PurchaseDashboardPayload). Modelled directly on
// v2_sales_analytics.js so the two summary screens read as one product; the
// differences below are the ones the purchase data actually forces.
//
// Conventions this file holds to, because they are what stop the page lying:
//   * A figure that cannot be computed renders "—", never 0. On an accounting
//     screen 0% is a claim about the business; "—" is a claim about the data.
//   * One accent blue plus one muted comparison grey. No per-series palettes.
//   * Charts are only drawn when there is a real shape to draw.
//
// Direction of good differs from Sales and that is deliberate: on a purchase
// screen a rising spend is not automatically good news, so the momentum and
// performance deltas are rendered NEUTRALLY (no green/red) rather than
// inheriting the sales convention that up is success. See deltaHTML below.
(function () {
  'use strict';

  var ACCENT = '#2563eb';
  var MUTED = '#94a3b8';

  var P = null;          // payload
  var charts = {};       // live ApexCharts instances, keyed so we destroy before redraw
  // Every panel covers the page's one date range (payload.range). There are
  // no per-panel period tabs; picking a range in the hero reloads the page,
  // and the captions naming it are server-rendered.

  // ---------- formatting ----------

  function money(v) {
    if (v === null || v === undefined || isNaN(v)) return '—';
    return Math.round(v).toLocaleString('en-US');
  }

  function units(v) {
    if (v === null || v === undefined || isNaN(v)) return '—';
    var n = Number(v);
    // Quantities are frequently fractional (weight-based stock), so only show
    // decimals when there actually are any.
    return (Math.round(n * 100) / 100).toLocaleString('en-US');
  }

  function compact(v) {
    var n = Math.abs(Number(v) || 0);
    if (n >= 1e6) return (v / 1e6).toFixed(1).replace(/\.0$/, '') + 'M';
    if (n >= 1e3) return Math.round(v / 1e3) + 'k';
    return String(Math.round(v || 0));
  }

  // null (not 0) when there is no baseline to compare against.
  function growth(prev, cur) {
    prev = Number(prev) || 0;
    if (!prev) return null;
    return ((Number(cur) || 0) - prev) / prev * 100;
  }

  // Purchase movement is reported as direction only — an arrow and a
  // percentage, in the neutral ink colour. Spending more than last week is not
  // a win or a loss without knowing why, and colouring it green would assert
  // one. Sales uses --up/--down here; this screen deliberately does not.
  function deltaHTML(g) {
    if (g === null || g === undefined || isNaN(g)) {
      return '<span class="ss-delta ss-delta--flat">—</span>';
    }
    var up = g >= 0;
    var pts = up ? '5,1 10,9 0,9' : '5,9 10,1 0,1';
    return '<span class="ss-delta ss-delta--flat">' +
      '<svg class="ss-caret" width="9" height="9" viewBox="0 0 10 10" fill="currentColor" aria-hidden="true">' +
      '<polygon points="' + pts + '"></polygon></svg>' +
      (up ? '+' : '−') + Math.abs(g).toFixed(1) + '%</span>';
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

  // Is this series worth drawing on a time axis? Same rule as Sales: the
  // x-axis is meaningful on its own, so one trading day inside a week is a
  // real shape, and a non-zero (rather than positive) test keeps returns and
  // reversals visible instead of reading them as "no data".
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

  // ---------- 1. Purchase performance ----------

  function renderPerformance() {
    var c = P.comparison;
    destroy('perf');
    // All time has no previous period: no overlay and no change to state.
    var hasPrevious = !!(c && c.previous);

    if (!c || (!plottable(c.current) && !plottable(c.previous))) {
      show('v2pa-performance-empty', true);
      setText('v2pa-perf-total', '—');
      setHTML('v2pa-perf-change', deltaHTML(null));
      renderMomentum(null);
      return;
    }
    show('v2pa-performance-empty', false);

    var curTotal = sum(c.current);
    var prevTotal = sum(c.previous);
    setText('v2pa-perf-total', money(curTotal));
    setHTML('v2pa-perf-change', hasPrevious ? deltaHTML(growth(prevTotal, curTotal)) : deltaHTML(null));
    var perfSeries = [{ name: 'Current period', data: c.current || [] }];
    if (hasPrevious) perfSeries.push({ name: 'Previous period', data: c.previous });

    charts.perf = new ApexCharts(document.getElementById('v2pa-performance-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'line', height: 300 }),
      series: perfSeries,
      colors: [ACCENT, MUTED],
      // Current is solid and heavier; previous is a thin dash. The comparison
      // must never compete with the series being read. Straight segments: a
      // spline through sparse buckets overshoots and invents values.
      stroke: { curve: 'straight', width: [2.5, 1.5], dashArray: [0, 4] },
      // fill:solid is load-bearing — Apex resolves a line's stroke colour
      // through the fill config, and the default gradient washes both series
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
      ['v2pa-mom-current', 'v2pa-mom-previous', 'v2pa-mom-peak', 'v2pa-mom-low'].forEach(function (id) {
        setText(id, '—');
      });
      setHTML('v2pa-mom-growth', deltaHTML(null));
      return;
    }

    var cur = c.current || [], prev = c.previous || [], cats = c.categories || [];
    var curTotal = sum(cur), prevTotal = sum(prev);

    setText('v2pa-mom-current', money(curTotal));
    setText('v2pa-mom-previous', money(prevTotal));
    setHTML('v2pa-mom-growth', deltaHTML(growth(prevTotal, curTotal)));

    // Heaviest/lightest are only meaningful across buckets that actually
    // traded. Reporting "lightest: Thu" when Thu has not happened yet is wrong.
    var traded = cur.map(function (v, i) { return { v: Number(v) || 0, i: i }; })
                    .filter(function (p) { return p.v > 0; });
    if (traded.length) {
      var hi = traded.reduce(function (a, b) { return b.v > a.v ? b : a; });
      var lo = traded.reduce(function (a, b) { return b.v < a.v ? b : a; });
      setText('v2pa-mom-peak', cats[hi.i] || '—');
      setText('v2pa-mom-low', traded.length > 1 ? (cats[lo.i] || '—') : '—');
    } else {
      setText('v2pa-mom-peak', '—');
      setText('v2pa-mom-low', '—');
    }

    if (plottable(cur)) {
      charts.spark = new ApexCharts(document.getElementById('v2pa-momentum-spark'), {
        chart: { type: 'area', height: 56, sparkline: { enabled: true }, animations: { enabled: false } },
        series: [{ name: 'Purchases', data: cur }],
        colors: [ACCENT],
        stroke: { curve: 'smooth', width: 1.8 },
        fill: { type: 'gradient', gradient: { opacityFrom: 0.16, opacityTo: 0, stops: [0, 100] } },
        tooltip: { enabled: false }
      });
      charts.spark.render();
    }
  }

  // ---------- 3. Category / subcategory ----------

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

  function renderCategories() {
    var host = document.getElementById('v2pa-category-bars');
    if (!host) return;
    var rows = ranked(P.purchases_by_category);

    setText('v2pa-cat-count', rows.length ? rows.length + (rows.length === 1 ? ' category' : ' categories') : '');

    if (!rows.length) {
      host.innerHTML = '';
      show('v2pa-category-empty', true);
      return;
    }
    show('v2pa-category-empty', false);

    // One blue family with the leader emphasised, not a hue per row: six
    // unrelated colours for six categories force the eye to a legend to read a
    // ranking the order already states.
    host.innerHTML = rows.map(function (r, i) {
      var op = Math.max(0.35, 1 - i * 0.11);
      // Order matters: .ss-bar is a two-row grid (1fr auto) and .ss-bar-track
      // must be the last child so it lands on the second row.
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

  function renderSubcategories() {
    var bars = document.getElementById('v2pa-subcategory-bars');
    if (!bars) return;
    var rows = ranked(P.purchases_by_subcategory);

    if (!rows.length) {
      bars.innerHTML = '';
      show('v2pa-subcategory-bars', false);
      show('v2pa-subcategory-concentrated', false);
      show('v2pa-subcategory-empty', true);
      return;
    }
    show('v2pa-subcategory-empty', false);

    // A single row holding 100% is a sentence, not a distribution. Stretching
    // it into a full-height bar chart draws a large empty axis to communicate
    // one number — so state the number, and say WHY the chart is absent: the
    // products are not subcategorised, which is a data-entry fact the reader
    // can act on.
    if (rows.length < 2) {
      show('v2pa-subcategory-bars', false);
      show('v2pa-subcategory-concentrated', true);
      setText('v2pa-sub-lead-name', rows[0].name);
      setText('v2pa-sub-lead-value', money(rows[0].value));
      setText('v2pa-sub-lead-note',
        'All purchases ' + (((P && P.range) || {}).phrase || 'in this range') + ' fall under a single subcategory. Assign subcategories to products to see a breakdown here.');
      return;
    }

    show('v2pa-subcategory-concentrated', false);
    show('v2pa-subcategory-bars', true);
    bars.innerHTML = rows.map(function (r, i) {
      var op = Math.max(0.35, 1 - i * 0.11);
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

  // ---------- 4. Intake (today / week / year) ----------
  //
  // Three views of volume rather than value, on one switchable axis. The old
  // page gave each of these its own card and its own ApexCharts CDN <script>;
  // they answer the same question at three zooms, so they share one panel.

  function renderIntake() {
    // Units received per bucket of the range.
    var spec = { label: 'Units received', fmt: units };
    var s = P.intake || { categories: [], data: [] };
    destroy('intake');

    if (!plottable(s.data)) {
      show('v2pa-intake-empty', true);
      setText('v2pa-intake-total', '—');
      return;
    }
    show('v2pa-intake-empty', false);
    setText('v2pa-intake-total', spec.fmt(sum(s.data)));

    charts.intake = new ApexCharts(document.getElementById('v2pa-intake-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'bar', height: 260 }),
      series: [{ name: spec.label, data: s.data }],
      colors: [ACCENT],
      plotOptions: { bar: { columnWidth: '55%', borderRadius: 3 } },
      fill: { type: 'solid', opacity: 0.9 },
      xaxis: {
        categories: s.categories,
        axisBorder: { color: '#e2e8f0' },
        axisTicks: { show: false },
        labels: { style: { colors: '#64748b', fontSize: '11px' } }
      },
      yaxis: { labels: { formatter: compact, style: { colors: '#94a3b8', fontSize: '11px' } } },
      tooltip: Object.assign({}, BASE.tooltip, { y: { formatter: function (v) { return spec.fmt(v); } } })
    }));
    charts.intake.render();
  }

  // ---------- 5. Top products ----------

  function renderTopProducts() {
    var rows = (P.top_products || [])
      .map(function (r) { return { name: String(r.name), value: Number(r.value) || 0, qty: Number(r.quantity) || 0 }; })
      .filter(function (r) { return r.value > 0; })
      .sort(function (a, b) { return b.value - a.value; })
      .slice(0, 8);

    var body = document.getElementById('v2pa-topproducts-body');
    if (!body) return;

    if (!rows.length) {
      body.innerHTML = '';
      show('v2pa-topproducts-empty', true);
      show('v2pa-topproducts-table', false);
      return;
    }
    show('v2pa-topproducts-empty', false);
    show('v2pa-topproducts-table', true);

    var total = rows.reduce(function (t, r) { return t + r.value; }, 0);
    var max = rows[0].value;

    body.innerHTML = rows.map(function (r, i) {
      var share = total ? (r.value / total * 100) : 0;
      var width = max ? (r.value / max * 100) : 0;
      return '<tr>' +
        '<td class="ss-t-rank">' + (i + 1) + '</td>' +
        '<td class="ss-t-name">' + escapeHTML(r.name) + '</td>' +
        '<td class="ss-t-num ss-t-muted">' + units(r.qty) + '</td>' +
        '<td class="ss-t-num ss-t-strong">' + money(r.value) + '</td>' +
        '<td class="ss-t-share">' +
          '<span class="ss-ibar"><i style="width:' + width.toFixed(1) + '%"></i></span>' +
          '<span class="ss-t-lab ss-nums">' + share.toFixed(1) + '%</span>' +
        '</td>' +
      '</tr>';
    }).join('');
  }

  // ---------- 6. Purchase overview (month / year / multi-year) ----------

  // Running purchase value across the range (see PurchaseDashboardPayload).
  function overviewSeries() {
    var o = P.purchase_overview || {};
    return {
      categories: o.categories || [],
      data: (o.data || []).map(function (n) { return Number(n) || 0; })
    };
  }

  function renderOverview() {
    var s = overviewSeries();
    destroy('overview');

    if (!plottable(s.data)) {
      show('v2pa-overview-empty', true);
      setText('v2pa-overview-total', '—');
      return;
    }
    show('v2pa-overview-empty', false);
    // A running total: the figure is where it ends, not the sum of the steps.
    setText('v2pa-overview-total', money(s.data[s.data.length - 1] || 0));

    charts.overview = new ApexCharts(document.getElementById('v2pa-overview-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'area', height: 280 }),
      series: [{ name: 'Purchases', data: s.data }],
      colors: [ACCENT],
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
    charts.overview.render();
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
    renderCategories();
    renderSubcategories();
    renderIntake();
    renderTopProducts();
    renderOverview();
  }

  document.addEventListener('v2purchase:dashboard', function (e) {
    P = (e && e.detail) || window.purchaseDashboardPayload || null;
    if (typeof ApexCharts === 'undefined') return;
    renderAll();
  });

  window.V2PurchaseAnalytics = { render: renderAll };
})();
