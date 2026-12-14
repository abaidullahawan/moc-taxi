// v2 User Summary — analytics rendering.
//
// Paints the analytics composition from window.usersDashboardPayload
// (V2::Analytics::UsersDashboardPayload). Modelled on v2_staff_analytics.js
// and v2_expense_analytics.js so the summary screens read as one product.
//
// The screen reports on a CREDIT / DEBIT basis. Credit is money taken IN from
// a customer or supplier, debit money paid OUT, and balance is credit − debit.
// Colour is direction, not sentiment: credit green, debit red, per
// doc/design.md §2. Direction is NOT inverted here — unlike the expense
// screen, a rise in user credit is not bad news, so growth renders green in
// the ordinary way.
//
// Every panel guards on plottable() and reveals a written empty state rather
// than drawing a flat axis. That matters on this screen specifically: the
// today-scoped series (hourly, and both by-group splits) are all-zero whenever
// nothing has been posted today, which is most of the time in the dev tenant.
// A chart drawn over an all-zero column reads as a real finding — "we took in
// nothing today" — when the truth is often that nothing was recorded at all.
// doc/design.md §5 ("Don't render a dimension the data doesn't have").
//
// One panel does the opposite and says so: receivable/payable is a POSITION,
// carried forward every bucket, so a genuinely flat line is the correct
// answer rather than missing data. renderRecovery() detects that case and
// prints the explanation instead of hiding the chart.
(function () {
  'use strict';

  var ACCENT = '#2563eb';
  var CREDIT = '#059669';   // --color-success: money in
  var DEBIT = '#dc2626';    // --color-danger: money out
  var MUTED = '#94a3b8';

  var P = null;
  var charts = {};
  // Which grain each period panel is showing. These default to the button
  // rendered `active` in the markup — overview starts on the current month,
  // recovery on the week.
  var overviewGrain = 'day';
  var recoveryGrain = 'week';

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

  // True when every value in the series is the same. Used only by the
  // receivable/payable panel, where that is a meaningful state (the position
  // did not move) rather than an empty one.
  function flat(arr) {
    var a = (arr || []).map(function (n) { return Number(n) || 0; });
    if (a.length < 2) return false;
    return a.every(function (n) { return n === a[0]; });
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

    setText('v2us-today-credit', money(r.today_credit));
    setHTML('v2us-today-credit-delta', deltaHTML(r.today_credit_vs_yesterday_pct));
    setText('v2us-today-debit', money(r.today_debit));
    setHTML('v2us-today-debit-delta', deltaHTML(r.today_debit_vs_yesterday_pct));

    var bal = Number(r.today_balance) || 0;
    setText('v2us-today-balance', money(bal));
    var balEl = document.getElementById('v2us-today-balance');
    if (balEl) {
      // Balance carries no fixed semantic — it is coloured by sign.
      balEl.classList.toggle('ss-f-value--credit', bal > 0);
      balEl.classList.toggle('ss-f-value--debit', bal < 0);
    }

    setText('v2us-week-prev', money(r.week_previous_balance));
    setText('v2us-week-cur', money(r.week_current_balance));
    setHTML('v2us-week-delta', deltaHTML(r.week_change_pct));

    var status = (P && P.user_status) || {};
    setText('v2us-headcount-total',
      status.total === undefined || status.total === null ? '—' : money(status.total));
  }

  // ---------- 2. Today by hour ----------

  function renderHourly() {
    var credit = (P && P.today_credit_hourly) || [];
    var debit = (P && P.today_debit_hourly) || [];

    var cats = credit.map(function (p) { return p.x; });
    if (!cats.length) cats = debit.map(function (p) { return p.x; });

    var cVals = credit.map(function (p) { return Number(p.y) || 0; });
    var dVals = debit.map(function (p) { return Number(p.y) || 0; });

    setText('v2us-hourly-credit-total', money(sum(cVals)));
    setText('v2us-hourly-debit-total', money(sum(dVals)));

    var has = plottable(cVals) || plottable(dVals);
    show('v2us-hourly-chart', has);
    show('v2us-hourly-empty', !has);
    destroy('hourly');
    if (!has) return;

    charts.hourly = new ApexCharts(document.querySelector('#v2us-hourly-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'area', height: 260 }),
      series: [
        { name: 'Credit', data: cVals },
        { name: 'Debit', data: dVals }
      ],
      colors: [CREDIT, DEBIT],
      stroke: { curve: 'smooth', width: 2 },
      fill: {
        type: 'gradient',
        gradient: { shadeIntensity: 0.2, opacityFrom: 0.28, opacityTo: 0.02, stops: [0, 90, 100] }
      },
      xaxis: axisX(cats),
      yaxis: axisY(),
      tooltip: Object.assign({}, BASE.tooltip, {
        shared: true,
        y: { formatter: function (v) { return money(v); } }
      })
    }));
    charts.hourly.render();
  }

  // ---------- 3. Balance over time ----------

  // The rows for whichever grain the SERVER was asked for. The payload sends
  // one period under `rows`, not all three — the segmented control re-fetches
  // (see fetchGrain) rather than switching between arrays already in memory,
  // so the filter is applied against the database and the future-day trimming
  // happens there too.
  function overviewRows() {
    var o = (P && P.users_overview) || {};
    return o.rows || [];
  }

  function renderOverview() {
    var rows = overviewRows();
    var cats = rows.map(function (r) { return r.label; });
    var credit = rows.map(function (r) { return Number(r.credit) || 0; });
    var debit = rows.map(function (r) { return Number(r.debit) || 0; });
    var net = rows.map(function (r, i) {
      return r.balance !== undefined ? (Number(r.balance) || 0) : credit[i] - debit[i];
    });

    var cTotal = sum(credit);
    var dTotal = sum(debit);
    setText('v2us-ov-credit', money(cTotal));
    setText('v2us-ov-debit', money(dTotal));
    setText('v2us-ov-net', money(cTotal - dTotal));
    var netEl = document.getElementById('v2us-ov-net');
    if (netEl) {
      netEl.classList.toggle('ss-f-value--credit', cTotal - dTotal > 0);
      netEl.classList.toggle('ss-f-value--debit', cTotal - dTotal < 0);
    }

    var has = plottable(credit) || plottable(debit);
    show('v2us-overview-chart', has);
    show('v2us-overview-empty', !has);
    destroy('overview');
    if (!has) return;

    charts.overview = new ApexCharts(document.querySelector('#v2us-overview-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'line', height: 300, stacked: false }),
      series: [
        { name: 'Credit', type: 'column', data: credit },
        { name: 'Debit', type: 'column', data: debit },
        { name: 'Net', type: 'line', data: net }
      ],
      colors: [CREDIT, DEBIT, ACCENT],
      // fill:solid is load-bearing, the same way it is in
      // v2_expense_analytics.js: Apex applies a gradient to mixed bar/line
      // charts by default, which washes the columns out to near-grey.
      fill: { type: 'solid' },
      // `straight`, not `smooth`. These are discrete daily readings, and a
      // spline through them invents values between the points: with activity
      // on the 1st and 2nd only, the smoothed net line dipped to roughly
      // −310,000 on a day whose actual net was −297,428, and curved back up
      // through days that had no reading at all. A straight segment states
      // only what was measured.
      stroke: { width: [0, 0, 2], curve: 'straight' },
      plotOptions: { bar: { columnWidth: '55%', borderRadius: 2 } },
      // Markers make the actual readings visible on a line that is mostly
      // flat, so a single day's net cannot be mistaken for a trend.
      markers: { size: 0, hover: { size: 4 } },
      xaxis: axisX(cats),
      yaxis: axisY(),
      tooltip: Object.assign({}, BASE.tooltip, {
        shared: true,
        y: { formatter: function (v) { return money(v); } }
      })
    }));
    charts.overview.render();
  }

  // ---------- 4. Receivable vs payable ----------

  function renderRecovery() {
    var g = ((P && P.recovery) || {})[recoveryGrain] || {};
    var cats = g.categories || [];
    var receivable = (g.receivable || []).map(function (n) { return Number(n) || 0; });
    var payable = (g.payable || []).map(function (n) { return Number(n) || 0; });

    // CLOSING values, not sums — these are positions carried forward. See the
    // partial's header comment.
    var rClose = receivable.length ? receivable[receivable.length - 1] : null;
    var pClose = payable.length ? payable[payable.length - 1] : null;
    setText('v2us-rec-receivable', money(rClose));
    setText('v2us-rec-payable', money(pClose));
    setText('v2us-rec-net',
      (rClose === null && pClose === null) ? '—' : money((rClose || 0) - (pClose || 0)));

    var has = plottable(receivable) || plottable(payable);
    show('v2us-recovery-chart', has);
    show('v2us-recovery-empty', !has);

    // A flat line here is a real answer, not an absence — say so rather than
    // letting it read as a broken chart.
    var flatNote = document.getElementById('v2us-recovery-flat');
    if (flatNote) flatNote.hidden = !(has && flat(receivable) && flat(payable));

    destroy('recovery');
    if (!has) return;

    charts.recovery = new ApexCharts(document.querySelector('#v2us-recovery-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'line', height: 300 }),
      series: [
        { name: 'Receivable', data: receivable },
        { name: 'Payable', data: payable }
      ],
      colors: [CREDIT, DEBIT],
      stroke: { curve: 'smooth', width: 2 },
      markers: { size: 0 },
      xaxis: axisX(cats),
      yaxis: axisY(),
      tooltip: Object.assign({}, BASE.tooltip, {
        shared: true,
        y: { formatter: function (v) { return money(v); } }
      })
    }));
    charts.recovery.render();
  }

  // ---------- 5. Today by user group ----------

  function renderGroups() {
    var c = (P && P.credit_by_group) || {};
    var d = (P && P.debit_by_group) || {};
    var labels = c.labels || d.labels || [];
    var credit = (c.series || []).map(function (n) { return Number(n) || 0; });
    var debit = (d.series || []).map(function (n) { return Number(n) || 0; });

    // Only groups that actually moved money today are worth a bar; the payload
    // pads every label to a fixed list of seven, most of them zero.
    var keep = labels.map(function (_, i) {
      return (credit[i] || 0) !== 0 || (debit[i] || 0) !== 0;
    });
    var kLabels = labels.filter(function (_, i) { return keep[i]; });
    var kCredit = credit.filter(function (_, i) { return keep[i]; });
    var kDebit = debit.filter(function (_, i) { return keep[i]; });

    var has = kLabels.length > 0;
    show('v2us-groups-chart', has);
    show('v2us-groups-empty', !has);
    destroy('groups');
    if (!has) return;

    charts.groups = new ApexCharts(document.querySelector('#v2us-groups-chart'), Object.assign({}, BASE, {
      chart: Object.assign({}, BASE.chart, { type: 'bar', height: Math.max(220, kLabels.length * 46) }),
      series: [
        { name: 'Credit', data: kCredit },
        { name: 'Debit', data: kDebit }
      ],
      colors: [CREDIT, DEBIT],
      // Horizontal so the group names read as labels rather than rotated
      // ticks, and so the ranking is a straight top-to-bottom read.
      plotOptions: { bar: { horizontal: true, barHeight: '62%', borderRadius: 2 } },
      fill: { type: 'solid' },
      xaxis: axisX(kLabels),
      tooltip: Object.assign({}, BASE.tooltip, {
        shared: true,
        y: { formatter: function (v) { return money(v); } }
      })
    }));
    charts.groups.render();
  }

  // ---------- 6. Users on record ----------

  function renderStatus() {
    var s = (P && P.user_status) || {};
    var labels = s.labels || [];
    var series = s.series || [];
    var idx = function (name) { return labels.indexOf(name); };
    var at = function (name) {
      var i = idx(name);
      return i < 0 ? null : (Number(series[i]) || 0);
    };

    var active = at('Active');
    var passive = at('Passive');
    var deleted = at('Deleted');
    setText('v2us-status-active', active === null ? '—' : money(active));
    setText('v2us-status-passive', passive === null ? '—' : money(passive));
    setText('v2us-status-deleted', deleted === null ? '—' : money(deleted));

    // Most users have no status set. Naming the remainder is the whole reason
    // this panel is figures rather than the donut it replaced — three counts
    // on their own imply they add up to the user base, and they do not.
    var note = document.getElementById('v2us-status-note');
    if (!note) return;
    var total = Number(s.total);
    var counted = (active || 0) + (passive || 0) + (deleted || 0);
    if (!isFinite(total) || total <= counted) {
      note.hidden = true;
      return;
    }
    var rest = total - counted;
    note.hidden = false;
    note.textContent = rest.toLocaleString('en-US') + ' of ' + total.toLocaleString('en-US') +
      ' users have no status recorded, and are not counted above.';
  }

  // ---------- wiring ----------

  // Both period panels share one handler shape: light the pressed button,
  // store the grain, redraw only that panel.
  function bindGrain(containerId, onPick) {
    var box = document.getElementById(containerId);
    if (!box) return;
    box.addEventListener('click', function (ev) {
      var btn = ev.target.closest('.ss-seg-btn');
      if (!btn || !box.contains(btn)) return;
      Array.prototype.forEach.call(box.querySelectorAll('.ss-seg-btn'), function (b) {
        var on = b === btn;
        b.classList.toggle('active', on);
        b.setAttribute('aria-selected', String(on));
      });
      onPick(btn.dataset.grain);
    });
  }

  // Re-ask the SERVER for a period. The overview filter is a backend filter:
  // the payload carries one grain's rows, so switching period is a request,
  // not a local array swap.
  //
  // The panel is marked busy while in flight and the previous chart is left on
  // screen — blanking it would flash the empty state on every switch, which
  // reads as "no data" rather than "loading".
  var overviewSeq = 0;
  function fetchOverview(grain) {
    var root = document.getElementById('v2users-api-root');
    var base = root && root.dataset ? root.dataset.dashboardUrl : null;
    if (!base) { renderOverview(); return; }

    var panel = document.getElementById('v2us-overview-chart');
    if (panel) panel.setAttribute('aria-busy', 'true');

    var url = base + (base.indexOf('?') === -1 ? '?' : '&') +
      'overview_grain=' + encodeURIComponent(grain);
    var token = document.querySelector('meta[name="csrf-token"]');
    var headers = { Accept: 'application/json', 'X-Requested-With': 'XMLHttpRequest' };
    if (token) headers['X-CSRF-Token'] = token.getAttribute('content');

    // Only the newest request may paint: switching quickly between periods
    // must not let a slow earlier response overwrite a later one.
    var seq = ++overviewSeq;
    fetch(url, { credentials: 'same-origin', headers: headers, cache: 'no-store' })
      .then(function (r) { if (!r.ok) throw new Error('HTTP ' + r.status); return r.json(); })
      .then(function (data) {
        if (seq !== overviewSeq) return;
        // Keep the rest of the payload; only the overview changed.
        if (P && data && data.users_overview) P.users_overview = data.users_overview;
        else P = data;
        renderOverview();
      })
      .catch(function () {
        if (seq !== overviewSeq) return;
        // Leave the previous period on screen rather than emptying the panel;
        // the control still shows which period was asked for.
        var err = document.getElementById('v2users-dashboard-error');
        if (err) {
          err.textContent = 'Could not load that period. The chart still shows the previous one.';
          err.classList.remove('d-none');
        }
      })
      .then(function () {
        if (seq === overviewSeq && panel) panel.removeAttribute('aria-busy');
      });
  }

  function renderAll() {
    if (typeof ApexCharts === 'undefined') return;
    renderStrip();
    renderHourly();
    renderOverview();
    renderRecovery();
    renderGroups();
    renderStatus();
  }

  function boot(payload) {
    P = payload;
    // Trust the server about which period it actually returned.
    var served = P && P.users_overview && P.users_overview.grain;
    if (served) overviewGrain = served;

    bindGrain('v2us-overview-grain', function (g) {
      overviewGrain = g || 'day';
      fetchOverview(overviewGrain);
    });
    // Recovery still switches locally: payload.recovery carries all three
    // grains as one small precomputed object, so there is nothing to re-ask
    // for.
    bindGrain('v2us-recovery-grain', function (g) { recoveryGrain = g || 'week'; renderRecovery(); });
    renderAll();
  }

  if (window.UsersPageV2 && typeof window.UsersPageV2.onReady === 'function') {
    window.UsersPageV2.onReady(boot);
  } else {
    document.addEventListener('v2users:dashboard', function (ev) {
      boot(ev && ev.detail ? ev.detail : window.usersDashboardPayload || null);
    });
  }
})();
