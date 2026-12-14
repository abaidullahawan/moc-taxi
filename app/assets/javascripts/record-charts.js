
window.ApexCharts = window.ApexCharts; // provided by CDN
window.Alpine = window.Alpine; // provided by CDN

document.addEventListener("alpine:init", () => {
  Alpine.data("statistics", () => ({
    charts: [],
    renderedCharts: {},

    init() {
      this.renderCharts();
    },

    renderCharts() {
      if (!Array.isArray(this.charts)) return;

      this.charts.forEach(chart => {
        const refName = chart.ref || chart.chart_ref || chart.id;
        const target = refName ? this.$refs[refName] : null;

        if (!target) return;

        if (target.dataset.chartRendered === "true" || this.renderedCharts[refName]) {
          return;
        }
        
        const chartInstance = new ApexCharts(target, chart.options);
        chartInstance.render();

        target.dataset.chartRendered = "true";
        this.renderedCharts[refName] = chartInstance;
      });
    }
  }));
});

// -------------------------------------------------------------------
// Global hooks for Turbolinks / back-forward cache
// Make sure charts render whenever we arrive on a page with charts,
// even when coming from another page without a full refresh.
// -------------------------------------------------------------------
(function() {
  function safeCall(fnName) {
    if (typeof window[fnName] === "function") {
      try { window[fnName](); } catch (e) { /* ignore */ }
    }
  }

  function triggerAllCharts() {
    // Expense
    safeCall("renderDailyCharts");

    // Sale
    safeCall("renderDailySaleChart");
    safeCall("renderMonthlySaleChart");

    // Purchase
    safeCall("renderDailyPurchaseChart");
    safeCall("initMonthlyPurchaseChart");
    safeCall("renderMonthlyPurchaseChart");
    safeCall("renderYearlyPurchaseChart");

    // Salary
    safeCall("renderDailySalaryChart");
  }

  // For normal Turbolinks navigation
  document.addEventListener("turbolinks:load", triggerAllCharts);

  // For plain reloads / non-Turbolinks pages
  document.addEventListener("DOMContentLoaded", triggerAllCharts);

  // For browser back/forward cache
  window.addEventListener("pageshow", function(event) {
    if (event.persisted || (performance.getEntriesByType("navigation")[0] || {}).type === "back_forward") {
      triggerAllCharts();
    }
  });
})();
