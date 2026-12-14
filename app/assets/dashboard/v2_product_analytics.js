// v2 Products Summary — analytics rendering.
//
// Paints the redesigned analytics composition from window.salesDashboardPayload
// (V2::Analytics::SalesDashboardPayload — this screen has no payload of its
// own; it reads the product/stock dimensions of the sales one). Modelled on
// v2_sales_analytics.js so the summary screens read as one product.
//
// Position vs flow (doc/design.md §5). Stock is a POSITION — "stock in
// September" is not a quantity the way "September sales" is — while units sold
// is a FLOW between two dates. This screen carries both, so the panels say
// which is which in their subtitles and the stock panels carry no period
// deltas: a delta there would imply a comparison the numbers do not make.
//
// Conventions:
//   * A figure that cannot be computed renders "—", never 0.
//   * One accent blue plus one muted comparison grey. No per-series palettes.
//   * Charts are only drawn when there is a real shape to draw.
(function () {
  'use strict';

  var ACCENT = '#2563eb';
  var MUTED = '#94a3b8';
  var WARN = '#d97706';
  var DANGER = '#dc2626';
  var POSITIVE = '#059669';

  var P = null;
  var charts = {};
  // Dated panels cover the page's one date range (payload.range); picking a
  // range in the hero reloads the page. Stock panels are snapshots of now.
  var stockDim = 'category';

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

  function growth(prev, cur) {
    prev = Number(prev) || 0;
    if (!prev) return null;
    return ((Number(cur) || 0) - prev) / prev * 100;
  }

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

  // ---------- 1. Stock health ----------
  //
  // The one panel on this screen that is genuinely about the CURRENT position
  // rather than a period. Out-of-stock and low-stock are the two numbers a
  // stock controller acts on, so they lead; "in stock" is the remainder and is
  // stated rather than charted.

  function renderStockHealth() {
    var s = P.stock_status || {};
    var inStock = Number(s.in_stock) || 0;
    var low = Number(s.low_stock) || 0;
    var out = Number(s.out_of_stock) || 0;
    var total = inStock + low + out;

    destroy('stockbar');

    if (!total) {
      show('v2ps-stock-empty', true);
      show('v2ps-stock-body', false);
      ['v2ps-stock-in', 'v2ps-stock-low', 'v2ps-stock-out', 'v2ps-stock-total'].forEach(function (id) {
        setText(id, '—');
      });
      return;
    }
    show('v2ps-stock-empty', false);
    show('v2ps-stock-body', true);

    setText('v2ps-stock-total', units(total));
    setText('v2ps-stock-in', units(inStock));
    setText('v2ps-stock-low', units(low));
    setText('v2ps-stock-out', units(out));

    // Share of the catalogue needing attention — the actionable figure, stated
    // as a sentence rather than left for the reader to divide.
    var attention = total ? ((low + out) / total * 100) : 0;
    setText('v2ps-stock-attention', attention.toFixed(1) + '%');

    // A single stacked bar: three parts of one whole, which is what a pie
    // would have said less precisely and in more space.
    var host = document.getElementById('v2ps-stock-comp');
    if (host) {
      var seg = [
        { name: 'In stock', value: inStock, color: POSITIVE },
        { name: 'Low stock', value: low, color: WARN },
        { name: 'Out of stock', value: out, color: DANGER }
      ].filter(function (r) { return r.value > 0; });

      host.innerHTML =
        '<div class="ss-comp">' +
          seg.map(function (r) {
            return '<span class="ss-comp-seg" style="width:' + (r.value / total * 100).toFixed(2) + '%;background:' + r.color + '" title="' + escapeAttr(r.name) + '"></span>';
          }).join('') +
        '</div>' +
        '<div class="ss-comp-key">' +
          seg.map(function (r) {
            return '<div class="ss-comp-row">' +
              '<span class="ss-comp-sw" style="background:' + r.color + '"></span>' +
              '<span class="ss-comp-name">' + escapeHTML(r.name) + '</span>' +
              '<span class="ss-comp-val ss-nums">' + units(r.value) + '</span>' +
              '<span class="ss-comp-share ss-nums">' + (r.value / total * 100).toFixed(1) + '%</span>' +
            '</div>';
          }).join('') +
        '</div>';
    }
  }

  // ---------- 2. Stock distribution (category / subcategory) ----------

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

  function barsHTML(rows, fmt) {
    return rows.map(function (r, i) {
      var op = Math.max(0.35, 1 - i * 0.11);
      // .ss-bar is a two-row grid (1fr auto); .ss-bar-track must stay last so
      // it lands on the second row.
      return '<div class="ss-bar ss-bar--static">' +
        '<span class="ss-bar-name">' + escapeHTML(r.name) + '</span>' +
        '<span class="ss-bar-figs">' +
          '<b class="ss-bar-value ss-nums">' + fmt(r.value) + '</b>' +
          '<span class="ss-bar-share ss-nums">' + r.share.toFixed(1) + '%</span>' +
        '</span>' +
        '<span class="ss-bar-track"><i class="ss-bar-fill" style="width:' + r.width.toFixed(1) + '%;opacity:' + op + '"></i></span>' +
      '</div>';
    }).join('');
  }

  function renderStockDistribution() {
    var host = document.getElementById('v2ps-stockdist-bars');
    if (!host) return;

    var isCategory = stockDim === 'category';
    var rows = ranked(isCategory ? P.stock_by_category : P.stock_by_subcategory);

    setText('v2ps-stockdist-note', isCategory
      ? 'Units currently held, by product category.'
      : 'Units currently held, by subcategory.');

    if (!rows.length) {
      host.innerHTML = '';
      show('v2ps-stockdist-bars', false);
      show('v2ps-stockdist-concentrated', false);
      show('v2ps-stockdist-empty', true);
      return;
    }
    show('v2ps-stockdist-empty', false);

    // One row at 100% is a sentence, not a distribution — state it, and say
    // why the chart is absent, which is a data-entry fact the reader can act
    // on rather than a rendering accident.
    if (rows.length < 2) {
      show('v2ps-stockdist-bars', false);
      show('v2ps-stockdist-concentrated', true);
      setText('v2ps-stockdist-lead-name', rows[0].name);
      setText('v2ps-stockdist-lead-value', units(rows[0].value));
      setText('v2ps-stockdist-lead-note',
        isCategory
          ? 'All stock sits in a single category. Assign categories to products to see a breakdown here.'
          : 'All stock sits in a single subcategory. Assign subcategories to products to see a breakdown here.');
      return;
    }

    show('v2ps-stockdist-concentrated', false);
    show('v2ps-stockdist-bars', true);
    host.innerHTML = barsHTML(rows, units);
  }

  // ---------- 3. Sales performance (flow) ----------

  function renderPerformance() {
    var c = P.comparison;
    destroy('perf');
    var hasPrevious = !!(c && c.previous);

    if (!c || (!plottable(c.current) && !plottable(c.previous))) {
      show('v2ps-performance-empty', true);
      setText('v2ps-perf-total', '—');
      setHTML('v2ps-perf-change', deltaHTML(null));
      return;
    }
    show('v2ps-performance-empty', false);

    var curTotal = sum(c.current);
    var prevTotal = sum(c.previous);
    setText('v2ps-perf-total', money(curTotal));
    setHTML('v2ps-perf-change', hasPrevious ? deltaHTML(growth(prevTotal, curTotal)) : deltaHTML(null));
    var perfSeries = [{ name: 'Current period', data: c.current || [] }];
    if (hasPrevious) perfSeries.push({ name: 'Previous period', data: c.previous });

    charts.perf = new ApexCharts(document.getElementById('v2ps-performance-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'line', height: 280 }),
      series: perfSeries,
      colors: [ACCENT, MUTED],
      // Straight: a spline through sparse buckets overshoots and invents sales.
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
  }

  // ---------- 4. Movement ----------
  //
  // Units and value leaving the shelves across the page's range, one bucket
  // per point (hours for Today, days for a month, …). The same event measured
  // two ways, so they share a time axis but not a scale.

  function renderToday() {
    var m = P.movement || {};
    destroy('today');

    var cats = (m.categories || []).map(String);
    var unitData = (m.units || []).map(function (n) { return Number(n) || 0; });
    var valueData = (m.value || []).map(function (n) { return Number(n) || 0; });

    if (!plottable(unitData) && !plottable(valueData)) {
      show('v2ps-today-empty', true);
      setText('v2ps-today-units', '—');
      setText('v2ps-today-value', '—');
      return;
    }
    show('v2ps-today-empty', false);
    setText('v2ps-today-units', units(sum(unitData)));
    setText('v2ps-today-value', money(sum(valueData)));

    // Units as columns (a count per hour), value as a line on its own axis:
    // they share a time base but not a unit, so they must not share a scale.
    charts.today = new ApexCharts(document.getElementById('v2ps-today-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'line', height: 260 }),
      series: [
        { name: 'Units', type: 'column', data: unitData },
        { name: 'Value', type: 'line', data: valueData }
      ],
      colors: [ACCENT, MUTED],
      plotOptions: { bar: { columnWidth: '45%', borderRadius: 3 } },
      stroke: { width: [0, 2], curve: 'straight' },
      fill: { type: 'solid', opacity: [0.85, 1] },
      markers: { size: 0, hover: { size: 4 } },
      xaxis: {
        categories: cats,
        axisBorder: { color: '#e2e8f0' },
        axisTicks: { show: false },
        labels: { style: { colors: '#64748b', fontSize: '11px' } }
      },
      yaxis: [
        { labels: { formatter: compact, style: { colors: '#94a3b8', fontSize: '11px' } } },
        { opposite: true, labels: { formatter: compact, style: { colors: '#94a3b8', fontSize: '11px' } } }
      ],
      legend: { show: true, position: 'top', horizontalAlign: 'right', fontSize: '11px', markers: { width: 8, height: 8 } },
      tooltip: Object.assign({}, BASE.tooltip, { shared: true })
    }));
    charts.today.render();
  }

  // ---------- 5. Top products ----------

  function renderTopProducts() {
    var rows = ((P.top_products || {}).ranked || [])
      .map(function (r) { return { name: String(r.name), value: Number(r.value) || 0, qty: Number(r.quantity) || 0 }; })
      .filter(function (r) { return r.value > 0; })
      .sort(function (a, b) { return b.value - a.value; })
      .slice(0, 8);

    var body = document.getElementById('v2ps-topproducts-body');
    if (!body) return;

    if (!rows.length) {
      body.innerHTML = '';
      show('v2ps-topproducts-empty', true);
      show('v2ps-topproducts-table', false);
      return;
    }
    show('v2ps-topproducts-empty', false);
    show('v2ps-topproducts-table', true);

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

  // ---------- 6. Customers ----------

  function renderCustomers() {
    var c = P.customers || {};
    var oldC = Number(c.old_customers) || 0;
    var newC = Number(c.new_customers) || 0;
    var total = oldC + newC;

    if (!total) {
      show('v2ps-customers-empty', true);
      show('v2ps-customers-body', false);
      return;
    }
    show('v2ps-customers-empty', false);
    show('v2ps-customers-body', true);

    setText('v2ps-cust-new', units(newC));
    setText('v2ps-cust-returning', units(oldC));
    setText('v2ps-cust-total', units(total));
    setText('v2ps-cust-returning-share', (oldC / total * 100).toFixed(1) + '%');
  }

  // ---------- escaping ----------

  function escapeHTML(s) {
    return String(s).replace(/[&<>"']/g, function (ch) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch];
    });
  }

  function escapeAttr(s) { return escapeHTML(s); }

  // ---------- orchestration ----------

  function renderAll() {
    if (!P) return;
    renderStockHealth();
    renderStockDistribution();
    renderPerformance();
    renderToday();
    renderTopProducts();
    renderCustomers();
  }

  // Selection lives in the .active class on .ss-viewtab — the same class the
  // CSS keys off on every other summary screen, and the same clearing-then-
  // setting order as v2_sales_analytics.js.
  function bindTabs(attr, onPick) {
    document.querySelectorAll('[' + attr + ']').forEach(function (btn) {
      btn.addEventListener('click', function () {
        var group = btn.closest('.ss-viewtabs');
        if (group) {
          group.querySelectorAll('.ss-viewtab').forEach(function (b) {
            b.classList.remove('active');
            b.setAttribute('aria-selected', 'false');
          });
        }
        btn.classList.add('active');
        btn.setAttribute('aria-selected', 'true');
        onPick(btn.getAttribute(attr));
      });
    });
  }

  function boot() {
    bindTabs('data-v2ps-stockdim', function (v) { stockDim = v; renderStockDistribution(); });
  }

  document.addEventListener('v2sales:dashboard', function (e) {
    P = (e && e.detail) || window.salesDashboardPayload || null;
    if (typeof ApexCharts === 'undefined') return;
    renderAll();
  });

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot);
  } else {
    boot();
  }

  window.V2ProductAnalytics = { render: renderAll };
})();
