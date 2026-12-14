// v2 Sales Summary — analytics rendering.
//
// Paints the redesigned analytics composition from window.salesDashboardPayload
// (V2::Analytics::SalesDashboardPayload). Every section decides for itself
// whether it has enough data to draw; where it does not, it reveals a written
// empty state instead of an empty axis.
//
// Conventions this file holds to, because they are what stop the page lying:
//   * A figure that cannot be computed renders "—", never 0. On an accounting
//     screen 0% is a claim about the business; "—" is a claim about the data.
//   * One accent blue plus one muted comparison grey. No per-series palettes.
//   * Charts are only drawn when >= 2 non-zero points exist.
(function () {
  'use strict';

  var ACCENT = '#2563eb';
  var MUTED = '#94a3b8';
  var POSITIVE = '#059669';
  var INK = '#0f1d59';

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

  // Is this series worth drawing on a time axis?
  //
  // A time series is NOT a ranked breakdown: the x-axis is meaningful on its
  // own, so a single trading day inside a week is a real and readable shape
  // ("everything happened Tuesday"), not a degenerate one-bar chart. Requiring
  // two points here suppressed the recovery panel on a live week that had one
  // sales day and two payment days.
  //
  // Non-zero rather than positive, because a refund or reversal is a genuine
  // movement — live payments arrive as [8475240, -3250, 0, ...] and treating
  // the -3250 as "no data" would hide money that actually moved.
  // Ranked breakdowns apply the stricter rule inline instead (rows.length < 2
  // in renderSubcategories): one bar at 100% is a sentence, not a distribution.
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

  // ---------- 1. Sales performance ----------

  function renderPerformance() {
    var c = P.comparison;
    destroy('perf');
    // All time has no previous period: no overlay and no change to state.
    var hasPrevious = !!(c && c.previous);

    if (!c || (!plottable(c.current) && !plottable(c.previous))) {
      show('v2sa-performance-empty', true);
      setText('v2sa-perf-total', '—');
      setHTML('v2sa-perf-change', deltaHTML(null));
      renderMomentum(null);
      return;
    }
    show('v2sa-performance-empty', false);

    var curTotal = sum(c.current);
    var prevTotal = sum(c.previous);
    setText('v2sa-perf-total', money(curTotal));
    setHTML('v2sa-perf-change', hasPrevious ? deltaHTML(growth(prevTotal, curTotal)) : deltaHTML(null));
    var perfSeries = [{ name: 'Current period', data: c.current || [] }];
    if (hasPrevious) perfSeries.push({ name: 'Previous period', data: c.previous });

    charts.perf = new ApexCharts(document.getElementById('v2sa-performance-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'line', height: 300 }),
      series: perfSeries,
      colors: [ACCENT, MUTED],
      // Current is solid and heavier; previous is a thin dash. The comparison
      // must never compete with the series being read. Straight segments: a
      // spline through sparse buckets overshoots and invents sales.
      stroke: { curve: 'straight', width: [2.5, 1.5], dashArray: [0, 4] },
      // Apex resolves a line's stroke colour through the fill config, which
      // makes this line load-bearing in two ways:
      //   * fill.opacity 0 paints the stroke rgba(37,99,235,0) — correct
      //     geometry, entirely invisible.
      //   * omitting fill falls back to a default gradient
      //     (stroke=url(#SvgjsGradient…)) that washes both series toward grey
      //     and destroys the current-vs-previous distinction.
      // Solid is the only setting that yields the intended flat blue and grey.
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
      ['v2sa-mom-current', 'v2sa-mom-previous', 'v2sa-mom-peak', 'v2sa-mom-low'].forEach(function (id) {
        setText(id, '—');
      });
      setHTML('v2sa-mom-growth', deltaHTML(null));
      return;
    }

    var cur = c.current || [], prev = c.previous || [], cats = c.categories || [];
    var curTotal = sum(cur), prevTotal = sum(prev);

    setText('v2sa-mom-current', money(curTotal));
    setText('v2sa-mom-previous', money(prevTotal));
    setHTML('v2sa-mom-growth', deltaHTML(growth(prevTotal, curTotal)));

    // Peak/slowest are only meaningful across buckets that actually traded.
    // Reporting "slowest: Thu" when Thu simply has not happened yet is wrong.
    var traded = cur.map(function (v, i) { return { v: Number(v) || 0, i: i }; })
                    .filter(function (p) { return p.v > 0; });
    if (traded.length) {
      var hi = traded.reduce(function (a, b) { return b.v > a.v ? b : a; });
      var lo = traded.reduce(function (a, b) { return b.v < a.v ? b : a; });
      setText('v2sa-mom-peak', cats[hi.i] || '—');
      setText('v2sa-mom-low', traded.length > 1 ? (cats[lo.i] || '—') : '—');
    } else {
      setText('v2sa-mom-peak', '—');
      setText('v2sa-mom-low', '—');
    }

    if (plottable(cur)) {
      charts.spark = new ApexCharts(document.getElementById('v2sa-momentum-spark'), {
        chart: { type: 'area', height: 56, sparkline: { enabled: true }, animations: { enabled: false } },
        series: [{ name: 'Sales', data: cur }],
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
      return Object.assign(r, {
        // share of total = contribution; width of max = bar length. Using share
        // for the bar squashes every row when one category dominates.
        share: total > 0 ? r.value / total * 100 : 0,
        width: max > 0 ? r.value / max * 100 : 0
      });
    });
  }

  function renderCategories() {
    var rows = ranked(P.sales_by_category);
    var host = document.getElementById('v2sa-category-bars');
    if (!host) return;

    if (!rows.length) {
      host.innerHTML = '';
      show('v2sa-category-empty', true);
      setText('v2sa-cat-count', '');
      return;
    }
    show('v2sa-category-empty', false);
    setText('v2sa-cat-count', rows.length + ' categories');

    host.innerHTML = rows.map(function (r, i) {
      // The leader gets full-strength accent; the rest step back through one
      // blue family so rank is legible without a legend.
      var op = i === 0 ? 1 : Math.max(0.30, 0.80 - i * 0.11);
      // Order matters: .ss-bar is a two-row grid (1fr auto) and .ss-bar-track
      // spans 1/-1, so name and figures must both be emitted BEFORE the track
      // or the figures are pushed onto a third row and the track collapses.
      return '<button type="button" class="ss-bar" data-v2sa-category="' + escapeAttr(r.name) + '">' +
        '<span class="ss-bar-name">' + escapeHTML(r.name) + '</span>' +
        '<span class="ss-bar-figs">' +
          '<b class="ss-bar-value ss-nums">' + money(r.value) + '</b>' +
          '<span class="ss-bar-share ss-nums">' + r.share.toFixed(1) + '%</span>' +
        '</span>' +
        '<span class="ss-bar-track"><i class="ss-bar-fill" style="width:' + r.width.toFixed(1) + '%;opacity:' + op + '"></i></span>' +
      '</button>';
    }).join('');
  }

  function renderSubcategories() {
    var rows = ranked(P.sales_by_subcategory);
    var bars = document.getElementById('v2sa-subcategory-bars');
    if (!bars) return;

    show('v2sa-subcategory-empty', !rows.length);
    show('v2sa-subcategory-bars', false);
    show('v2sa-subcategory-concentrated', false);
    if (!rows.length) { bars.innerHTML = ''; return; }

    // One meaningful row is a sentence, not a chart. Live data returns a single
    // "Other" bucket at 100%; drawing that as a full-height bar chart spends a
    // whole panel to communicate one number and hides the real finding, which
    // is that nothing is subcategorised.
    if (rows.length < 2) {
      var r = rows[0];
      show('v2sa-subcategory-concentrated', true);
      setText('v2sa-sub-lead-name', r.name);
      setText('v2sa-sub-lead-value', money(r.value));
      setText('v2sa-sub-lead-note',
        r.share.toFixed(0) + '% of categorised sales sits in a single bucket — ' +
        'products in this period are not broken down by subcategory.');
      return;
    }

    show('v2sa-subcategory-bars', true);
    bars.innerHTML = rows.map(function (r, i) {
      var op = i === 0 ? 1 : Math.max(0.30, 0.80 - i * 0.11);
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

  // ---------- 4. Customers ----------

  function renderCustomers() {
    var c = P.customers || {};
    var nw = Number(c.new_customers) || 0;
    var ret = Number(c.old_customers) || 0;
    var total = nw + ret;

    setText('v2sa-cust-total', total ? money(total) : '—');
    setText('v2sa-cust-new', total ? money(nw) : '—');
    setText('v2sa-cust-returning', total ? money(ret) : '—');

    var rev = Number((P.report || {}).sales) || 0;
    setText('v2sa-cust-arpu', total ? money(rev / total) : '—');

    // 0 new / 0 returning is not a composition — it means sales are not linked
    // to accounts. Say that rather than drawing an empty bar.
    show('v2sa-cust-empty', !total);
    show('v2sa-cust-composition', !!total);
    if (!total) return;

    var retPct = ret / total * 100, newPct = nw / total * 100;
    setHTML('v2sa-cust-bar',
      '<span class="ss-comp-seg" style="width:' + retPct.toFixed(1) + '%;background:' + ACCENT + '"></span>' +
      '<span class="ss-comp-seg" style="width:' + newPct.toFixed(1) + '%;background:' + MUTED + '"></span>');
    setHTML('v2sa-cust-key',
      '<span class="ss-comp-name"><i class="ss-comp-sw" style="background:' + ACCENT + '"></i>Returning' +
        '<b class="ss-comp-val ss-nums">' + retPct.toFixed(0) + '%</b></span>' +
      '<span class="ss-comp-name"><i class="ss-comp-sw" style="background:' + MUTED + '"></i>New' +
        '<b class="ss-comp-val ss-nums">' + newPct.toFixed(0) + '%</b></span>');
  }

  // ---------- 5. Recovery ----------

  function renderRecovery() {
    var r = P.recovery;
    destroy('rec');

    if (!r || (!plottable(r.sales) && !plottable(r.payments))) {
      show('v2sa-recovery-empty', true);
      show('v2sa-recovery-axisnote', false);
      ['v2sa-rec-sales', 'v2sa-rec-payments', 'v2sa-rec-rate'].forEach(function (id) { setText(id, '—'); });
      return;
    }
    show('v2sa-recovery-empty', false);

    var sTot = sum(r.sales), pTot = sum(r.payments);
    setText('v2sa-rec-sales', money(sTot));
    setText('v2sa-rec-payments', money(pTot));

    // Recovery rate is payments-against-billing, which only means anything
    // while the two are plausibly the same invoices. Live data gives 8.47M
    // collected against 185,840 billed in one week — 4,559%, which is
    // arithmetically true and financially meaningless, because those payments
    // settle invoices raised in earlier periods.
    //
    // Past 150% the figure has stopped measuring recovery and started
    // measuring the age of the receivables book, so it is labelled for what it
    // actually is rather than printed as a percentage nobody can act on.
    var rate = sTot > 0 ? pTot / sTot * 100 : null;
    if (rate === null) {
      setText('v2sa-rec-rate', '—');
    } else if (rate > 150) {
      setText('v2sa-rec-rate', 'prior periods');
    } else {
      setText('v2sa-rec-rate', rate.toFixed(0) + '%');
    }

    // Live data: payments ~8.4M against sales ~316k in the same week, because
    // payments settle invoices raised earlier. On one axis the sales line is
    // pinned to the baseline and the panel becomes decorative. Split the axes
    // past 8x and label it — an unflagged dual axis is worse than none.
    var maxS = Math.max.apply(null, (r.sales || [0]).map(Number));
    var maxP = Math.max.apply(null, (r.payments || [0]).map(Number));
    var dual = maxS > 0 && maxP > 0 && Math.max(maxS / maxP, maxP / maxS) >= 8;
    show('v2sa-recovery-axisnote', dual);

    var yaxis = dual
      ? [
          { seriesName: 'Sales', labels: { formatter: compact, style: { colors: POSITIVE, fontSize: '11px' } },
            title: { text: 'Sales', style: { color: POSITIVE, fontSize: '10px', fontWeight: 600 } } },
          { seriesName: 'Payments', opposite: true, labels: { formatter: compact, style: { colors: ACCENT, fontSize: '11px' } },
            title: { text: 'Payments', style: { color: ACCENT, fontSize: '10px', fontWeight: 600 } } }
        ]
      : { labels: { formatter: compact, style: { colors: '#94a3b8', fontSize: '11px' } } };

    charts.rec = new ApexCharts(document.getElementById('v2sa-recovery-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'line', height: 300 }),
      series: [
        { name: 'Sales', data: (r.sales || []).map(Number) },
        { name: 'Payments', data: (r.payments || []).map(Number) }
      ],
      colors: [POSITIVE, ACCENT],
      stroke: { curve: 'straight', width: 2.2 },
      // Solid, or Apex resolves the stroke through a default gradient
      // (stroke=url(#SvgjsGradient…)) and both series wash out to near-grey,
      // losing the green/blue distinction the legend depends on.
      fill: { type: 'solid' },
      xaxis: {
        categories: r.categories || [],
        axisBorder: { color: '#e2e8f0' },
        axisTicks: { show: false },
        labels: { style: { colors: '#64748b', fontSize: '11px' } }
      },
      yaxis: yaxis,
      legend: { show: true, position: 'top', horizontalAlign: 'left', fontSize: '12px', markers: { width: 8, height: 8, radius: 8 } },
      tooltip: Object.assign({}, BASE.tooltip, { shared: true, y: { formatter: function (v) { return money(v); } } })
    }));
    charts.rec.render();
  }

  // ---------- 6. Top products ----------

  function renderTopProducts() {
    var rows = ((P.top_products || {}).ranked || [])
      .map(function (r) { return { name: String(r.name), value: Number(r.value) || 0, qty: Number(r.quantity) || 0 }; })
      .filter(function (r) { return r.value > 0; })
      .sort(function (a, b) { return b.value - a.value; })
      .slice(0, 10);

    var body = document.getElementById('v2sa-top-products-body');
    if (!body) return;

    show('v2sa-top-products-empty', !rows.length);
    if (!rows.length) { body.innerHTML = ''; return; }

    var total = rows.reduce(function (t, r) { return t + r.value; }, 0);
    var max = rows[0].value;

    body.innerHTML = rows.map(function (r, i) {
      var share = total > 0 ? r.value / total * 100 : 0;
      var width = max > 0 ? r.value / max * 100 : 0;
      var avg = r.qty > 0 ? r.value / r.qty : null;
      return '<tr data-v2sa-product="' + escapeAttr(r.name) + '">' +
        '<td class="ss-t-rank ss-nums">' + String(i + 1).padStart(2, '0') + '</td>' +
        '<td class="ss-t-name">' + escapeHTML(r.name) + '</td>' +
        '<td class="ss-t-num ss-nums">' + money(r.qty) + '</td>' +
        // Inline bar behind the revenue figure: distribution without a chart.
        '<td class="ss-t-num ss-nums"><span class="ss-ibar" style="width:' + width.toFixed(1) + '%"></span>' + money(r.value) + '</td>' +
        '<td class="ss-t-num ss-nums">' + (avg === null ? '—' : money(avg)) + '</td>' +
        '<td class="ss-t-share ss-nums">' + share.toFixed(1) + '%</td>' +
      '</tr>';
    }).join('');
  }

  // ---------- 7. Activity heatmap ----------

  function renderActivity() {
    var host = document.getElementById('v2sa-activity-heat');
    if (!host) return;

    // payload.activity covers the page's date range. Up to two months it is
    // day by day (daily: true) and drawn as a weekday calendar; longer ranges
    // send one cell per bucket (week or month), drawn as labelled rows.
    var act = P.activity || {};
    var cells = (act.cells || []).map(function (c) {
      return { label: String(c.label || ''), date: c.date, value: Number(c.value) || 0 };
    });

    // The empty cells are the finding when some sold; only a range with no
    // sales at all is worth replacing with a sentence.
    var active = cells.filter(function (c) { return c.value > 0; });
    show('v2sa-activity-empty', active.length === 0);
    if (active.length === 0) { host.innerHTML = ''; host.removeAttribute('style'); return; }

    var max = Math.max.apply(null, cells.map(function (c) { return c.value; }));
    function cell(c) {
      var op = max > 0 ? Math.max(0.06, c.value / max) : 0.06;
      var title = c.label + ' — ' + (c.value > 0 ? money(c.value) : 'no sales');
      return '<i class="ss-heat-cell' + (c.value === max && max > 0 ? ' ss-heat-peak' : '') +
             '" style="opacity:' + op.toFixed(2) + '" title="' + escapeAttr(title) + '"></i>';
    }

    var html = '';
    if (act.daily) {
      var names = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
      html = names.map(function (n) { return '<span class="ss-heat-lab">' + n + '</span>'; }).join('');
      // Offset the first day to its weekday column. Parsed as a local date
      // (YYYY-MM-DD with no time reads as UTC and can shift a day).
      var parts = String(cells[0].date || '').split('-').map(Number);
      var first = parts.length === 3 ? new Date(parts[0], parts[1] - 1, parts[2]).getDay() : 0;
      for (var i = 0; i < first; i++) html += '<span></span>';
      html += cells.map(cell).join('');
      host.removeAttribute('style');
    } else {
      // Rows of up to twelve buckets, each row headed by its labels.
      var cols = Math.min(12, cells.length);
      for (var r = 0; r < cells.length; r += cols) {
        var row = cells.slice(r, r + cols);
        html += row.map(function (c) { return '<span class="ss-heat-lab">' + escapeHTML(c.label) + '</span>'; }).join('');
        for (var k = row.length; k < cols; k++) html += '<span></span>';
        html += row.map(cell).join('');
        for (var m = row.length; m < cols; m++) html += '<span></span>';
      }
      host.style.gridTemplateColumns = 'repeat(' + cols + ', 1fr)';
    }

    host.className = 'ss-heat ss-heat--month';
    host.innerHTML = html;
  }

  // ---------- 8. Performance Summary (AI panel) ----------
  //
  // The panel (shared/_ai_summary_panel) starts closed; the reader asks for the
  // summary with the sparkle button. A builder turns the payload into
  //   { headline: html, items: [{ kind, tone, html }] }
  // where every figure restates one already drawn on the page, and a line is
  // only written when the data supports it — a sparse period yields a shorter
  // summary, never filler. Builders return HTML, so every value from tenant
  // data goes through strong() / escapeHTML().

  function strong(v) { return '<strong>' + escapeHTML(v) + '</strong>'; }
  function plural(n, word) { return money(n) + ' ' + word + (Math.round(n) === 1 ? '' : 's'); }
  function pct(v) { return Math.abs(v).toFixed(1) + '%'; }

  // The range phrase as it reads after a verb: "this month", "to date" (not
  // "recorded all time"), "in 1 Mar – 5 Apr 2026" for a custom label.
  function inRange(phrase) {
    if (phrase === 'all time') return 'to date';
    return /^(this|today|yesterday|last)\b/i.test(phrase) ? phrase : 'in ' + phrase;
  }

  // "rose 12.4% to" / "fell 3.0% to" / "came to" — the verb a headline needs.
  function movedTo(g) {
    if (g === null || g === undefined || isNaN(g)) return 'came to ';
    if (Math.abs(g) < 0.05) return 'held level at ';
    return (g > 0 ? 'rose ' : 'fell ') + strong(pct(g)) + ' to ';
  }

  function compareItem(prev, cur, prevLabel) {
    var g = growth(prev, cur);
    if (g === null) return null;
    var diff = cur - prev;
    return {
      kind: g >= 0 ? 'up' : 'down', tone: g >= 0 ? 'up' : 'down',
      html: 'Compared with ' + escapeHTML(prevLabel || 'the previous period') + ' (' + strong(money(prev)) + '), that is ' +
            strong((diff >= 0 ? '+' : '−') + money(Math.abs(diff))) + '.'
    };
  }

  function buildSalesSummary() {
    var range = P.range || {};
    var phrase = range.phrase || 'in this range';
    var r = P.report || {};
    var prevR = r.previous || null;
    var sales = Number(r.sales) || 0, bills = Number(r.bills) || 0, units = Number(r.units) || 0;
    var items = [];

    if (!sales && !bills) {
      return { headline: 'No sales were recorded ' + escapeHTML(inRange(phrase)) + '.', items: [] };
    }

    var headline = 'Sales ' + movedTo(prevR ? growth(prevR.sales, sales) : null) + strong(money(sales)) + ' ' +
                   escapeHTML(inRange(phrase)) + ', across ' + strong(plural(bills, 'bill')) + '.';

    if (prevR) {
      var cmp = compareItem(Number(prevR.sales) || 0, sales, range.previous_label);
      if (cmp) items.push(cmp);
    }

    if (bills > 0) {
      items.push({
        kind: 'cash', tone: null,
        html: 'The average bill was ' + strong(money(sales / bills)) +
              (units > 0 ? ', with ' + strong(plural(units, 'unit')) + ' sold in total.' : '.')
      });
    }

    // Busiest day (or bucket, on ranges longer than a month).
    var act = P.activity || {};
    var cells = (act.cells || []).filter(function (c) { return (Number(c.value) || 0) > 0; });
    if (cells.length >= 2) {
      var best = cells.reduce(function (a, b) { return Number(b.value) > Number(a.value) ? b : a; });
      items.push({
        kind: 'calendar', tone: null,
        html: (act.daily ? 'The busiest day was ' : 'The busiest period was ') + strong(best.label) +
              ', with ' + strong(money(best.value)) + ' in sales.'
      });
    }

    var top = ((P.top_products || {}).ranked || []).filter(function (p) { return Number(p.value) > 0; })[0];
    if (top) {
      var lineTotal = Number(r.product_sale_total) || 0;
      items.push({
        kind: 'product', tone: null,
        html: 'Top product: ' + strong(top.name) + ', at ' + strong(money(top.value)) +
              (Number(top.quantity) > 0 ? ' from ' + plural(top.quantity, 'unit') : '') +
              (lineTotal > 0 ? ' (' + pct(top.value / lineTotal * 100) + ' of product sales).' : '.')
      });
    }

    var cats = ranked(P.sales_by_category);
    if (cats.length) {
      var catHtml = strong(cats[0].name) + ' is the leading category at ' + strong(pct(cats[0].share)) +
                    ' of sales (' + money(cats[0].value) + ')';
      if (cats.length >= 2 && cats[0].share + cats[1].share >= 50 && cats[0].share < 90) {
        catHtml += '; with ' + strong(cats[1].name) + ' the two make up ' + strong(pct(cats[0].share + cats[1].share)) + '.';
      } else {
        catHtml += '.';
      }
      items.push({ kind: 'category', tone: null, html: catHtml });
    }

    var rec = P.recovery;
    if (rec) {
      var sTot = sum(rec.sales), pTot = sum(rec.payments);
      if (sTot > 0) {
        var rate = pTot / sTot * 100;
        items.push({
          kind: 'cash', tone: rate >= 90 ? 'up' : (rate < 50 ? 'warn' : null),
          // Above 150% the ratio says nothing about this period's collection
          // performance, so the line states the two figures and what the gap
          // means rather than quoting a percentage that reads as an error.
          html: rate > 150
            ? 'Payments received (' + strong(money(pTot)) + ') far exceed sales billed (' + strong(money(sTot)) +
              ') — collections are settling invoices from earlier periods.'
            : strong(money(pTot)) + ' was collected against ' + strong(money(sTot)) +
              ' billed, a recovery rate of ' + strong(rate.toFixed(0) + '%') + '.'
        });
      }
    }

    var st = P.stock_status || {};
    var out = Number(st.out_of_stock) || 0, low = Number(st.low_stock) || 0;
    if (out || low) {
      var parts = [];
      if (out) parts.push(strong(plural(out, 'product')) + ' out of stock');
      if (low) parts.push(strong(plural(low, 'product')) + ' running low');
      items.push({ kind: 'stock', tone: 'warn', html: 'Stock to watch: ' + parts.join(' and ') + '.' });
    }

    var cust = P.customers || {};
    var nNew = Number(cust.new_customers) || 0, nOld = Number(cust.old_customers) || 0;
    items.push(nNew + nOld
      ? { kind: 'people', tone: null,
          html: strong(plural(nNew, 'new customer')) + ' and ' + strong(money(nOld) + ' returning') + ' bought ' + escapeHTML(inRange(phrase)) + '.' }
      : { kind: 'info', tone: null, html: 'Sales are not linked to customer accounts, so customer activity cannot be summarised.' });

    return { headline: headline, items: items };
  }

  // -- panel controller, shared by the Sales and Orders summaries --

  var AIS_ICONS = {
    up: '<polyline points="3 17 9 11 13 15 21 7"/><polyline points="14 7 21 7 21 14"/>',
    down: '<polyline points="3 7 9 13 13 9 21 17"/><polyline points="14 17 21 17 21 10"/>',
    cash: '<rect x="2" y="6" width="20" height="12" rx="2"/><circle cx="12" cy="12" r="2.5"/>',
    product: '<path d="M21 8l-9-5-9 5 9 5 9-5z"/><path d="M3 8v8l9 5 9-5V8"/><path d="M12 13v8"/>',
    category: '<path d="M21 12A9 9 0 1 1 12 3v9z"/><path d="M15.5 3.7A9 9 0 0 1 20.3 8.5H15.5z"/>',
    calendar: '<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/>',
    stock: '<path d="M12 3l10 18H2z"/><path d="M12 10v4"/><path d="M12 17.5h.01"/>',
    people: '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20a6.5 6.5 0 0 1 13 0"/><path d="M16 4.6a3.5 3.5 0 0 1 0 6.8"/><path d="M18 14.2a6 6 0 0 1 3.5 5.8"/>',
    status: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
    info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v5"/><path d="M12 8h.01"/>'
  };

  var summaries = {};   // key -> { build, shown, timer }

  function summaryPanel(key) {
    return document.querySelector('[data-ai-summary="' + key + '"]');
  }

  function setSummaryState(panel, state) {
    panel.querySelectorAll('[data-ais-state]').forEach(function (el) {
      el.hidden = el.getAttribute('data-ais-state') !== state;
    });
    panel.setAttribute('data-ais-current', state);
    panel.setAttribute('aria-busy', state === 'loading' ? 'true' : 'false');
    var copy = panel.querySelector('[data-ais-copy]');
    if (copy) copy.hidden = state !== 'result';
    var run = panel.querySelector('.ais-tool[data-ais-run]');
    if (run) {
      var label = state === 'result' ? 'Regenerate AI summary' : 'Generate AI summary';
      run.setAttribute('aria-label', label);
      run.title = label;
    }
  }

  function paintSummary(panel, s) {
    s = s || { headline: '', items: [] };
    var head = panel.querySelector('[data-ais-headline]');
    var list = panel.querySelector('[data-ais-list]');
    var empty = panel.querySelector('[data-ais-empty]');
    var time = panel.querySelector('[data-ais-time]');
    if (head) { head.innerHTML = s.headline || ''; head.hidden = !s.headline; }
    if (list) {
      list.innerHTML = (s.items || []).map(function (it, i) {
        var tone = it.tone ? ' ais-item--' + it.tone : '';
        return '<li class="ais-item' + tone + '" style="--i:' + i + '">' +
          '<span class="ais-ico" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" ' +
          'stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' + (AIS_ICONS[it.kind] || AIS_ICONS.info) +
          '</svg></span><p>' + it.html + '</p></li>';
      }).join('');
    }
    if (empty) empty.hidden = !!(s.headline || (s.items || []).length);
    if (time) {
      time.textContent = ' · ' + new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
    }
  }

  function runSummary(key) {
    var entry = summaries[key];
    var panel = summaryPanel(key);
    if (!entry || !entry.build || !panel) return;
    setSummaryState(panel, 'loading');
    clearTimeout(entry.timer);
    // A short read-through state so the summary arrives rather than snapping
    // in; skipped for readers who ask for reduced motion.
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    entry.timer = setTimeout(function () {
      paintSummary(panel, entry.build());
      setSummaryState(panel, 'result');
      entry.shown = true;
    }, reduce ? 0 : 650);
  }

  function copySummary(panel, btn) {
    var lines = [];
    var head = panel.querySelector('[data-ais-headline]');
    if (head && head.textContent.trim()) lines.push(head.textContent.trim());
    panel.querySelectorAll('.ais-item p').forEach(function (p) { lines.push('• ' + p.textContent.trim()); });
    var text = lines.join('\n');
    if (!text || !navigator.clipboard) return;
    navigator.clipboard.writeText(text).then(function () {
      btn.classList.add('is-done');
      btn.title = 'Copied';
      setTimeout(function () { btn.classList.remove('is-done'); btn.title = 'Copy summary'; }, 1600);
    }).catch(function () {});
  }

  function registerSummary(key, build) {
    var entry = summaries[key] || (summaries[key] = {});
    entry.build = build;
    var panel = summaryPanel(key);
    if (!panel) return;
    if (panel.getAttribute('data-ais-bound') !== '1') {
      panel.setAttribute('data-ais-bound', '1');
      panel.addEventListener('click', function (e) {
        var copy = e.target.closest('[data-ais-copy]');
        if (copy) { copySummary(panel, copy); return; }
        if (e.target.closest('[data-ais-run]')) runSummary(key);
      });
    }
    // New data under a summary that is already open: repaint it in place.
    if (entry.shown) paintSummary(panel, build());
  }

  function renderNotes() {
    registerSummary('sales', buildSalesSummary);
  }

  // ---------- escaping ----------
  // Product and category names come from tenant data and are interpolated into
  // innerHTML, so they are escaped rather than trusted.

  function escapeHTML(s) {
    return String(s).replace(/[&<>"']/g, function (ch) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch];
    });
  }
  function escapeAttr(s) { return escapeHTML(s); }

  // ---------- wiring ----------

  function renderAll() {
    if (!P) return;
    renderPerformance();
    renderCategories();
    renderSubcategories();
    renderCustomers();
    renderRecovery();
    renderTopProducts();
    renderActivity();
    renderNotes();
  }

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

  function init(payload) {
    P = payload || window.salesDashboardPayload;
    if (!P) return;


    // Analytics -> Reports (spec 12). Clicking a category hands the Reports tab
    // a ransack filter rather than navigating away from the summary.
    document.addEventListener('click', function (e) {
      var cat = e.target.closest('[data-v2sa-category]');
      if (cat && typeof window.showSalesReportsPanel === 'function') {
        window.v2SalesReportFilter = { category: cat.getAttribute('data-v2sa-category') };
        window.showSalesReportsPanel();
      }
    });

    renderAll();
  }

  // ---------- Orders tab ----------
  //
  // Same components, different subject. Orders are the commitment
  // (Order/OrderItem); sales are the fulfilment (PurchaseSaleDetail). The tab
  // previously read six payload keys nothing produced, so it fell through to
  // the sales payload and showed sales figures under order labels — this
  // renders V2::Analytics::OrdersDashboardPayload instead.
  //
  // No recovery panel here on purpose: payments settle invoices, not orders,
  // so a recovery rate against ordered value would be meaningless.

  var O = null;

  // The change pill under a strip figure, against the previous period of the
  // page's range — the same markup SummaryRangeHelper#summary_delta renders
  // server-side for the other strips, so the two cannot drift apart.
  function rangeDeltaHTML(cur, prev, range) {
    if (!range || !range.previous_label || prev === null || prev === undefined) return '';
    var vs = ' <span class="ss-range-vs">vs ' + escapeHTML(range.previous_label) + '</span>';
    cur = Number(cur) || 0; prev = Number(prev) || 0;
    if (!prev) {
      return (cur ? '<span class="dz-delta dz-delta--up">New</span>' : '<span class="dz-delta dz-delta--flat">—</span>') + vs;
    }
    var pct = Math.round((cur - prev) / Math.abs(prev) * 1000) / 10;
    if (pct === 0) return '<span class="dz-delta dz-delta--flat">0%</span>' + vs;
    var up = pct > 0;
    var arrow = '<svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" ' +
                'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="' +
                (up ? 'M12 19V5M6 11l6-6 6 6' : 'M12 5v14M6 13l6 6 6-6') + '"/></svg>';
    return '<span class="dz-delta ' + (up ? 'dz-delta--up' : 'dz-delta--down') + '">' + arrow + ' ' +
           (up ? '+' : '') + pct + '%</span>' + vs;
  }

  function oRenderStrip() {
    var r = (O.report || {});
    var prev = r.previous || {};
    var range = O.range || {};
    setText('v2oa-value', money(r.value));
    setText('v2oa-count', money(r.count));
    setText('v2oa-units', money(r.units));
    setText('v2oa-open', r.open_orders_value ? money(r.open_orders_value) : '—');
    setHTML('v2oa-value-delta', rangeDeltaHTML(r.value, r.previous ? prev.value : null, range));
    setHTML('v2oa-count-delta', rangeDeltaHTML(r.count, r.previous ? prev.count : null, range));
    setHTML('v2oa-units-delta', rangeDeltaHTML(r.units, r.previous ? prev.units : null, range));
  }

  function oRenderPerformance() {
    var c = O.comparison;
    destroy('operf');

    if (!c || (!plottable(c.current) && !plottable(c.previous))) {
      show('v2oa-performance-empty', true);
      setText('v2oa-perf-total', '—');
      setHTML('v2oa-perf-change', deltaHTML(null));
      return;
    }
    show('v2oa-performance-empty', false);

    var cur = sum(c.current), prev = sum(c.previous);
    var oHasPrev = !!c.previous;
    setText('v2oa-perf-total', money(cur));
    setHTML('v2oa-perf-change', oHasPrev ? deltaHTML(growth(prev, cur)) : deltaHTML(null));
    var oSeries = [{ name: 'Current period', data: c.current || [] }];
    if (oHasPrev) oSeries.push({ name: 'Previous period', data: c.previous });

    charts.operf = new ApexCharts(document.getElementById('v2oa-performance-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'line', height: 300 }),
      series: oSeries,
      colors: [ACCENT, MUTED],
      stroke: { curve: 'straight', width: [2.5, 1.5], dashArray: [0, 4] },
      // See the sales chart: fill must be solid or Apex resolves the stroke
      // through a gradient and both lines wash out.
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
    charts.operf.render();
  }

  // Shared bar renderer for the orders ranked panels.
  function oBars(hostId, emptyId, rows, clickAttr) {
    var host = document.getElementById(hostId);
    if (!host) return 0;
    var list = ranked(rows);
    show(emptyId, !list.length);
    if (!list.length) { host.innerHTML = ''; return 0; }

    host.innerHTML = list.map(function (r, i) {
      var op = i === 0 ? 1 : Math.max(0.30, 0.80 - i * 0.11);
      var tag = clickAttr ? 'button type="button" class="ss-bar" ' + clickAttr + '="' + escapeAttr(r.name) + '"' : 'div class="ss-bar ss-bar--static"';
      var close = clickAttr ? 'button' : 'div';
      // name + figs BEFORE track: .ss-bar is a two-row grid whose track spans
      // 1/-1, so emitting the track early pushes figures onto a third row.
      return '<' + tag + '>' +
        '<span class="ss-bar-name">' + escapeHTML(r.name) + '</span>' +
        '<span class="ss-bar-figs">' +
          '<b class="ss-bar-value ss-nums">' + money(r.value) + '</b>' +
          '<span class="ss-bar-share ss-nums">' + r.share.toFixed(1) + '%</span>' +
        '</span>' +
        '<span class="ss-bar-track"><i class="ss-bar-fill" style="width:' + r.width.toFixed(1) + '%;opacity:' + op + '"></i></span>' +
      '</' + close + '>';
    }).join('');
    return list.length;
  }

  function oRenderSubcategory() {
    var rows = ranked(O.orders_by_subcategory);
    show('v2oa-subcategory-bars', false);
    show('v2oa-subcategory-concentrated', false);
    show('v2oa-subcategory-empty', !rows.length);
    if (!rows.length) return;

    if (rows.length < 2) {
      show('v2oa-subcategory-concentrated', true);
      setText('v2oa-sub-lead-name', rows[0].name);
      setText('v2oa-sub-lead-value', money(rows[0].value));
      setText('v2oa-sub-lead-note',
        rows[0].share.toFixed(0) + '% of categorised orders sits in a single bucket — ' +
        'ordered products are not broken down by subcategory.');
      return;
    }
    show('v2oa-subcategory-bars', true);
    oBars('v2oa-subcategory-bars', 'v2oa-subcategory-empty', O.orders_by_subcategory, null);
  }

  function oRenderTopProducts() {
    var rows = (O.top_products || [])
      .map(function (r) { return { name: String(r.name), value: Number(r.value) || 0, qty: Number(r.quantity) || 0 }; })
      .filter(function (r) { return r.value > 0; })
      .sort(function (a, b) { return b.value - a.value; })
      .slice(0, 10);

    var body = document.getElementById('v2oa-top-products-body');
    if (!body) return;
    show('v2oa-top-products-empty', !rows.length);
    if (!rows.length) { body.innerHTML = ''; return; }

    var total = rows.reduce(function (t, r) { return t + r.value; }, 0);
    var max = rows[0].value;

    body.innerHTML = rows.map(function (r, i) {
      var share = total > 0 ? r.value / total * 100 : 0;
      var width = max > 0 ? r.value / max * 100 : 0;
      var avg = r.qty > 0 ? r.value / r.qty : null;
      return '<tr>' +
        '<td class="ss-t-rank ss-nums">' + String(i + 1).padStart(2, '0') + '</td>' +
        '<td class="ss-t-name">' + escapeHTML(r.name) + '</td>' +
        '<td class="ss-t-num ss-nums">' + money(r.qty) + '</td>' +
        '<td class="ss-t-num ss-nums"><span class="ss-ibar" style="width:' + width.toFixed(1) + '%"></span>' + money(r.value) + '</td>' +
        '<td class="ss-t-num ss-nums">' + (avg === null ? '—' : money(avg)) + '</td>' +
        '<td class="ss-t-share ss-nums">' + share.toFixed(1) + '%</td>' +
      '</tr>';
    }).join('');
  }

  function buildOrdersSummary() {
    var range = O.range || {};
    var phrase = range.phrase || 'in this range';
    var r = O.report || {};
    var prevR = r.previous || null;
    var value = Number(r.value) || 0, count = Number(r.count) || 0, units = Number(r.units) || 0;
    var items = [];

    var headline = (!value && !count)
      ? 'No orders were placed ' + escapeHTML(inRange(phrase)) + '.'
      : 'Ordered value ' + movedTo(prevR ? growth(prevR.value, value) : null) + strong(money(value)) + ' ' +
        escapeHTML(inRange(phrase)) + ', across ' + strong(plural(count, 'order')) + '.';

    if (prevR && (value || count)) {
      var cmp = compareItem(Number(prevR.value) || 0, value, range.previous_label);
      if (cmp) items.push(cmp);
    }

    if (count > 0) {
      items.push({
        kind: 'cash', tone: null,
        html: 'The average order was ' + strong(money(value / count)) +
              (units > 0 ? ', for ' + strong(plural(units, 'unit')) + ' in total.' : '.')
      });
    }

    var cats = ranked(O.orders_by_category);
    if (cats.length) {
      items.push({
        kind: 'category', tone: null,
        html: strong(cats[0].name) + ' accounts for the largest ordered value at ' + strong(pct(cats[0].share)) +
              ' (' + money(cats[0].value) + ').'
      });
    }

    // Open value and status cover every order on record, not just this range.
    var st = ranked(O.orders_by_status);
    var open = Number(r.open_orders_value) || 0;
    if (open > 0) {
      var all = st.reduce(function (t, row) { return t + row.value; }, 0);
      items.push({
        kind: 'status', tone: 'warn',
        html: strong(money(open)) + ' of ordered value is still open' +
              (all > 0 ? ', ' + strong((open / all * 100).toFixed(0) + '%') + ' of all orders on record.' : '.')
      });
    }
    if (st.length) {
      items.push({
        kind: 'status', tone: null,
        html: strong(st[0].name) + ' holds the largest share of committed value, at ' + strong(money(st[0].value)) + '.'
      });
    }

    return { headline: headline, items: items };
  }

  function oRenderNotes() {
    registerSummary('orders', buildOrdersSummary);
  }

  function oRenderAll() {
    if (!O) return;
    oRenderStrip();
    oRenderPerformance();
    oBars('v2oa-status-bars', 'v2oa-status-empty', O.orders_by_status, null);
    var n = oBars('v2oa-category-bars', 'v2oa-category-empty', O.orders_by_category, 'data-v2oa-category');
    setText('v2oa-cat-count', n ? n + ' categories' : '');
    oRenderSubcategory();
    oRenderTopProducts();
    oRenderNotes();
  }

  // Fetched lazily: the Orders tab starts hidden, and Apex cannot measure a
  // display:none container — charts built there render at zero width.
  var ordersLoaded = false;
  function loadOrders() {
    if (ordersLoaded) return;
    var root = document.getElementById('v2sales-api-root');
    var url = root && root.getAttribute('data-orders-url');
    if (!url) return;
    ordersLoaded = true;

    fetch(url, { credentials: 'same-origin', headers: { Accept: 'application/json' } })
      .then(function (r) { return r.json(); })
      .then(function (json) {
        O = json;
        window.ordersDashboardPayload = json;
        oRenderAll();
        // The Orders REPORTS tab (orders/_order_details) paints from the same
        // payload and is a separate partial, so it is notified rather than
        // reaching into this closure.
        document.dispatchEvent(new CustomEvent('v2orders:dashboard', { detail: json }));
      })
      .catch(function () {
        ordersLoaded = false;
        show('v2oa-performance-empty', true);
      });
  }

  function initOrders() {

    var pane = document.getElementById('orders');
    if (!pane) return;

    // Load when the pane actually becomes visible, not when a particular
    // button is clicked. switchView() is also called directly (from the page
    // script and from other entry points), and binding to #ordersBtn alone
    // meant those paths revealed an empty tab.
    //
    // Observing the class change also gives Apex a laid-out container to
    // measure — building charts while the pane is display:none renders them at
    // zero width.
    var reveal = function () {
      if (!pane.classList.contains('d-none')) loadOrders();
    };

    if (typeof MutationObserver === 'function') {
      new MutationObserver(reveal).observe(pane, { attributes: true, attributeFilter: ['class'] });
    }
    var btn = document.getElementById('ordersBtn');
    if (btn) btn.addEventListener('click', function () { setTimeout(reveal, 0); });

    reveal(); // already on the Orders tab (deep link / restored state)
  }

  window.V2SalesAnalytics = { init: init, render: renderAll, loadOrders: loadOrders };

  if (window.SalesPageV2 && typeof window.SalesPageV2.onReady === 'function') {
    window.SalesPageV2.onReady(function (payload) { init(payload); initOrders(); });
  } else {
    document.addEventListener('v2sales:dashboard', function () {
      init(window.salesDashboardPayload);
      initOrders();
    });
  }
})();
