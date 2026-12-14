// Sales Summary charts.
//
// One chart on the page, and it reads its series from data-* attributes written
// by the server — no figures live in this file. The previous-period line is
// deliberately recessive (thin, dashed, grey): the current period is the
// subject, the comparison is context.
(function () {
  'use strict';

  function money(value) {
    return Number(value).toLocaleString('en-US');
  }

  function compact(value) {
    var n = Math.abs(Number(value));
    if (n >= 1000000) return (value / 1000000).toFixed(1).replace(/\.0$/, '') + 'M';
    if (n >= 1000) return Math.round(value / 1000) + 'k';
    return String(Math.round(value));
  }

  function readSeries(el, key) {
    try {
      return JSON.parse(el.dataset[key] || '[]');
    } catch (e) {
      return [];
    }
  }

  function build() {
    var el = document.getElementById('ssPerformanceChart');
    if (!el || el.dataset.initialized === 'true') return;
    if (typeof ApexCharts === 'undefined') return;
    el.dataset.initialized = 'true';

    var current = readSeries(el, 'current');
    var previous = readSeries(el, 'previous');
    var labels = readSeries(el, 'labels');
    var average = Number(el.dataset.average || 0);

    // The previous period rarely has the same number of days as the current one
    // (a 30-day month against a 31-day one). Padding keeps the two lines on the
    // same x-scale instead of stretching the shorter one across the full width.
    while (previous.length < current.length) previous.push(null);
    previous = previous.slice(0, current.length);

    var chart = new ApexCharts(el, {
      chart: {
        type: 'line',
        height: 300,
        fontFamily: 'Inter, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif',
        toolbar: { show: false },
        zoom: { enabled: false },
        animations: { enabled: !window.matchMedia('(prefers-reduced-motion: reduce)').matches }
      },
      series: [
        { name: 'This period', type: 'area', data: current },
        { name: 'Previous period', type: 'line', data: previous }
      ],
      colors: ['#2563eb', '#94a3b8'],
      stroke: { width: [2, 1.25], curve: 'smooth', dashArray: [0, 4] },
      fill: {
        type: ['gradient', 'solid'],
        gradient: {
          shadeIntensity: 0,
          opacityFrom: 0.16,
          opacityTo: 0,
          stops: [0, 92]
        }
      },
      markers: { size: 0, hover: { size: 4 } },
      dataLabels: { enabled: false },
      grid: {
        borderColor: '#e6eaf2',
        strokeDashArray: 0,
        xaxis: { lines: { show: false } },
        padding: { left: 4, right: 8, top: 0 }
      },
      xaxis: {
        categories: labels,
        // Fit the count to the width: hideOverlappingLabels is ignored on a
        // category axis, so 8 fixed ticks overprinted on a phone.
        tickAmount: Math.max(2, Math.min(labels.length, 8, Math.floor(el.clientWidth / 60))),
        axisBorder: { show: false },
        axisTicks: { show: false },
        labels: {
          rotate: 0,
          hideOverlappingLabels: true,
          style: { colors: '#94a3b8', fontSize: '10px', fontWeight: 600 }
        }
      },
      yaxis: {
        labels: {
          formatter: compact,
          style: { colors: '#94a3b8', fontSize: '10px', fontWeight: 600 }
        }
      },
      legend: { show: false },
      // A reference line for the daily average: it turns "is this day good?"
      // from a guess into a read.
      annotations: average > 0 ? {
        yaxis: [{
          y: average,
          borderColor: '#d97706',
          strokeDashArray: 5,
          opacity: 0.85,
          label: {
            text: 'Avg ' + compact(average),
            position: 'left',
            offsetX: 52,
            style: {
              background: '#fffbeb',
              color: '#d97706',
              fontSize: '10px',
              fontWeight: 700
            }
          }
        }]
      } : {},
      tooltip: {
        shared: true,
        intersect: false,
        y: { formatter: function (v) { return v === null ? '—' : money(v); } }
      }
    });

    chart.render();

    var toggle = document.getElementById('ssCompareToggle');
    if (toggle) {
      toggle.addEventListener('click', function () {
        var on = toggle.getAttribute('aria-pressed') === 'true';
        toggle.setAttribute('aria-pressed', String(!on));
        toggle.classList.toggle('is-on', !on);
        // hideSeries/showSeries keeps the y-scale stable, which stops the
        // current-period line from jumping when the comparison is toggled.
        if (on) {
          chart.hideSeries('Previous period');
        } else {
          chart.showSeries('Previous period');
        }
      });
    }
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', build);
  } else {
    build();
  }
})();
