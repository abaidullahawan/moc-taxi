// Bootstrap / jQuery compatibility layer for the Tailwind POS dashboard.
//
// MUST load before anything else on the page — it is included as a blocking
// <script> in the <head> of layouts/application.html.erb, ahead of the
// dashboard partials. Those partials carry inline jQuery that executes as the
// HTML is parsed, so a deferred shim would arrive too late and every one of
// them would throw "$ is not defined".
//
// The Tailwind dashboard renders the PRODUCTION dashboard partials verbatim so
// it cannot drift from /dashboard. This file supplies the three Bootstrap
// behaviours those partials assume — collapse, pills/tabs, and the shown.bs.*
// events their ApexCharts code hooks — plus a minimal jQuery surface, so the
// partials themselves need no edits.
//
// See dashboard_ui.js for the page's own behaviour (sidebar, search, sorting).

(function () {
  'use strict';

  function fire(el, type) {
    el.dispatchEvent(new CustomEvent(type, { bubbles: true }));
  }

  // innerHTML parses <script> tags but never runs them; real jQuery's .html()
  // extracts and evaluates them, and the lazily-loaded panes depend on that -
  // their chart setup, pane toggles and remote-link handlers all live in inline
  // <script> blocks inside the markup those responses inject. Without this the
  // pane renders as static HTML and nothing on it responds. Re-creating the
  // node is what makes the browser execute it.
  function runScripts(root) {
    if (!root || !root.querySelectorAll) return;
    Array.prototype.forEach.call(root.querySelectorAll('script'), function (old) {
      var fresh = document.createElement('script');
      Array.prototype.forEach.call(old.attributes, function (a) {
        fresh.setAttribute(a.name, a.value);
      });
      fresh.textContent = old.textContent;
      old.parentNode.replaceChild(fresh, old);
    });
  }

  // --- chart repair --------------------------------------------------------
  //
  // ApexCharts measures its container at construction time. Every chart on this
  // page is built during initial parse, but most sit inside a closed collapse
  // or an inactive tab pane, so they come back 0px wide and stay that way — a
  // window resize alone will not fix a chart that never had a size.
  //
  // Each chart partial exposes a global renderXChart()/initXChart(), which is
  // what Bootstrap's shown.bs.* handlers called. Re-invoking those is the
  // supported way to rebuild them, so after any tab or panel opens we re-run
  // the ones whose container is now visible but still unsized.
  var CHART_FN = /^(render|init).*Chart(s)?$/;

  function repairCharts() {
    // Let layout settle first, or the freshly shown container still measures 0.
    requestAnimationFrame(function () {
      setTimeout(function () {
        var broken = Array.prototype.filter.call(
          document.querySelectorAll('[id^="chart"], .apexcharts-canvas'),
          function (el) {
            var host = el.classList.contains('apexcharts-canvas') ? el.parentElement : el;
            if (!host || !host.offsetParent) return false;      // still hidden
            return host.getBoundingClientRect().width > 0 &&
                   el.getBoundingClientRect().width < 50;        // visible but unsized
          }
        );
        if (!broken.length) {
          window.dispatchEvent(new Event('resize'));
          return;
        }

        Object.keys(window).forEach(function (k) {
          if (CHART_FN.test(k) && typeof window[k] === 'function') {
            try { window[k](); } catch (e) { /* a partial's own guard */ }
          }
        });
        window.dispatchEvent(new Event('resize'));
      }, 60);
    });
  }

  // --- collapse ------------------------------------------------------------
  function collapseTargets(trigger) {
    var sel = trigger.getAttribute('data-bs-target') || trigger.getAttribute('href');
    if (!sel || sel === '#') return [];
    try {
      return Array.prototype.slice.call(document.querySelectorAll(sel));
    } catch (e) {
      return [];
    }
  }

  function setCollapsed(panel, open) {
    panel.classList.toggle('show', open);
    // Chart partials listen for this to re-render into a now-visible box.
    if (open) {
      fire(panel, 'shown.bs.collapse');
      repairCharts();
    } else {
      fire(panel, 'hidden.bs.collapse');
    }
  }

  document.addEventListener('click', function (e) {
    var trigger = e.target.closest('[data-bs-toggle="collapse"]');
    if (!trigger) return;
    e.preventDefault();

    collapseTargets(trigger).forEach(function (panel) {
      var open = !panel.classList.contains('show');
      setCollapsed(panel, open);
      trigger.setAttribute('aria-expanded', String(open));
      trigger.classList.toggle('collapsed', !open);
    });
  });

  // --- tabs / pills --------------------------------------------------------
  document.addEventListener('click', function (e) {
    var trigger = e.target.closest('[data-bs-toggle="tab"], [data-bs-toggle="pill"]');
    if (!trigger) return;
    e.preventDefault();

    var sel = trigger.getAttribute('data-bs-target') || trigger.getAttribute('href');
    var panel = sel && sel !== '#' ? document.querySelector(sel) : null;
    if (!panel) return;

    // Scope to this tab group so the several pill sets on the page (sale,
    // purchase, expense, salary, combine) never deactivate each other.
    var list = trigger.closest('.nav, [role="tablist"]');
    var pane = panel.parentElement;

    if (list) {
      list.querySelectorAll('[data-bs-toggle="tab"], [data-bs-toggle="pill"]').forEach(function (t) {
        // `is-active` as well as `active`: the converted CRM tabbars mark their
        // initially-open tab with .crm-tab.is-active (the Tailwind class), and
        // crm_components.css paints .crm-tab.is-active and .crm-tab.active
        // identically. Removing only `active` left that first tab lit while the
        // clicked one lit up too, so both read as selected at once.
        t.classList.remove('active', 'is-active');
        t.setAttribute('aria-selected', 'false');
      });
    }
    if (pane) {
      Array.prototype.forEach.call(pane.children, function (p) {
        if (p !== panel) p.classList.remove('active', 'show');
      });
    }

    trigger.classList.add('active');
    trigger.setAttribute('aria-selected', 'true');
    panel.classList.add('active', 'show');

    // Apex charts built inside a hidden pane come back zero-width; both of
    // these are what the partials' own scripts wait for.
    fire(trigger, 'shown.bs.tab');
    repairCharts();
  });

  // --- minimal jQuery shim -------------------------------------------------
  //
  // The chart partials ship inline jQuery. Rather than rewrite ~9 files that
  // /dashboard also uses, this provides the handful of jQuery surface they
  // actually touch: $(sel), .on() (incl. delegated form), .attr(), .trigger(),
  // .length, .closest(), .outerHeight(), .css(), $(document).ready() and
  // $(window).resize(). Anything beyond that is a harmless no-op returning the
  // same chainable object, so an unsupported call cannot throw and take the
  // page's other scripts down with it.
  if (!window.jQuery) {
    var Q = function (sel, ctx) {
      var nodes;
      if (typeof sel === 'function') {
        // $(fn) === $(document).ready(fn)
        if (document.readyState !== 'loading') sel(Q);
        else document.addEventListener('DOMContentLoaded', function () { sel(Q); });
        nodes = [];
      } else if (!sel) {
        nodes = [];
      } else if (sel === document || sel === window || sel.nodeType) {
        nodes = [sel];
      } else if (typeof sel === 'string') {
        try { nodes = Array.prototype.slice.call((ctx || document).querySelectorAll(sel)); }
        catch (e) { nodes = []; }
      } else if (sel.length !== undefined) {
        nodes = Array.prototype.slice.call(sel);
      } else {
        nodes = [sel];
      }
      return makeSet(nodes);
    };

    function makeSet(nodes) {
      var set = {
        length: nodes.length,
        get: function (i) { return nodes[i]; },
        each: function (fn) { nodes.forEach(function (n, i) { fn.call(n, i, n); }); return set; },

        // .on(type, handler) and delegated .on(type, selector, handler)
        on: function (type, a, b) {
          var selector = typeof a === 'string' ? a : null;
          var handler = selector ? b : a;
          if (typeof handler !== 'function') return set;

          type.split(/\s+/).forEach(function (t) {
            nodes.forEach(function (n) {
              n.addEventListener(t, function (ev) {
                var target = n;
                if (selector) {
                  target = ev.target.closest ? ev.target.closest(selector) : null;
                  if (!target || !n.contains(target)) return;
                }
                // jQuery calls handlers with `this` = matched element and
                // passes the event; e.target is what the partials read.
                handler.call(target, ev);
              });
            });
          });
          return set;
        },

        trigger: function (type) {
          nodes.forEach(function (n) {
            if (type === 'resize' && (n === window || n === document)) {
              window.dispatchEvent(new Event('resize'));
            } else {
              fire(n, type);
            }
          });
          return set;
        },

        // .click() in BOTH jQuery senses: with a function it binds, with no
        // argument it dispatches.
        //
        // The no-argument form is the one that matters. The lazily-loaded panes
        // on pos/purchase_sale_details#index are driven by a hidden
        // `remote: true` link that the tab handler clicks —
        // $('#purchase-sale-logs').click() for Logs, $('#analytics-path').click()
        // for Analytics. Without this method those two lines threw
        // "$(...).click is not a function", no XHR was ever issued, and both
        // panes rendered permanently empty even though the tab strip itself
        // switched correctly.
        //
        // It must be a real native click, not fire()'s synthetic event: Rails
        // UJS listens for genuine clicks to intercept data-remote links, so
        // dispatching a bare Event would switch the pane and still fetch
        // nothing.
        click: function (fn) {
          if (typeof fn === 'function') return set.on('click', fn);
          nodes.forEach(function (n) {
            if (typeof n.click === 'function') n.click();
            else fire(n, 'click');
          });
          return set;
        },

        val: function (value) {
          if (value === undefined) {
            var n = nodes[0];
            return n ? n.value : undefined;
          }
          nodes.forEach(function (n) { if ('value' in n) n.value = value; });
          return set;
        },

        text: function (value) {
          if (value === undefined) {
            return nodes.map(function (n) { return n.textContent; }).join('');
          }
          nodes.forEach(function (n) { n.textContent = value; });
          return set;
        },

        // The lazily-loaded .js.erb responses (logs, analytics, view_history)
        // inject their markup with $(sel).html(...) and tidy up with .remove(),
        // so both are needed here or the fetched content silently goes nowhere.
        html: function (value) {
          if (value === undefined) {
            var n = nodes[0];
            return n ? n.innerHTML : undefined;
          }
          nodes.forEach(function (n) { n.innerHTML = value; runScripts(n); });
          return set;
        },

        // products' stats strip refreshes itself with
        // $("#product-stats-section").replaceWith(<the whole strip>), so the
        // shim needs the swap as well as .html().
        replaceWith: function (value) {
          nodes.forEach(function (n) {
            var tmp = document.createElement('div');
            tmp.innerHTML = value;
            var fresh = Array.prototype.slice.call(tmp.childNodes);
            var parent = n.parentNode;
            if (!parent) return;
            fresh.forEach(function (f) { parent.insertBefore(f, n); });
            parent.removeChild(n);
          });
          return this;
        },
        remove: function () {
          nodes.forEach(function (n) { if (n.parentNode) n.parentNode.removeChild(n); });
          return set;
        },

        append: function (value) {
          nodes.forEach(function (n) { n.insertAdjacentHTML('beforeend', value); runScripts(n); });
          return set;
        },

        attr: function (name, value) {
          if (value === undefined) {
            var n = nodes[0];
            if (!n || !n.getAttribute) return undefined;
            return n.getAttribute(name);
          }
          nodes.forEach(function (n) { n.setAttribute && n.setAttribute(name, value); });
          return set;
        },

        closest: function (sel) {
          var out = [];
          nodes.forEach(function (n) {
            var m = n.closest && n.closest(sel);
            if (m && out.indexOf(m) === -1) out.push(m);
          });
          return makeSet(out);
        },

        find: function (sel) {
          var out = [];
          nodes.forEach(function (n) {
            if (!n.querySelectorAll) return;
            Array.prototype.forEach.call(n.querySelectorAll(sel), function (m) {
              if (out.indexOf(m) === -1) out.push(m);
            });
          });
          return makeSet(out);
        },

        outerHeight: function () {
          var n = nodes[0];
          return n && n.offsetHeight ? n.offsetHeight : 0;
        },

        css: function (prop, value) {
          if (typeof prop === 'object') {
            nodes.forEach(function (n) {
              if (n.style) Object.keys(prop).forEach(function (k) { n.style[k] = prop[k]; });
            });
            return set;
          }
          if (value === undefined) {
            var n = nodes[0];
            return n ? getComputedStyle(n)[prop] : undefined;
          }
          nodes.forEach(function (n) {
            if (!n.style) return;
            // jQuery accepts bare numbers for pixel properties.
            n.style[prop] = typeof value === 'number' ? value + 'px' : value;
          });
          return set;
        },

        addClass: function (c) {
          nodes.forEach(function (n) { n.classList && n.classList.add.apply(n.classList, c.split(/\s+/)); });
          return set;
        },
        removeClass: function (c) {
          nodes.forEach(function (n) { n.classList && n.classList.remove.apply(n.classList, c.split(/\s+/)); });
          return set;
        },
        hasClass: function (c) {
          return nodes.some(function (n) { return n.classList && n.classList.contains(c); });
        },
        // Added for pos/orders#index, whose accordion handler rotates the row
        // chevron with $(this).find('.fa-chevron-circle-down').toggleClass(...).
        // Without it that line threw and the chevron never turned. jQuery's
        // optional second argument forces the direction rather than flipping.
        toggleClass: function (c, force) {
          nodes.forEach(function (n) {
            if (!n.classList) return;
            c.split(/\s+/).forEach(function (one) {
              if (!one) return;
              if (force === undefined) n.classList.toggle(one);
              else n.classList.toggle(one, !!force);
            });
          });
          return set;
        },

        // The lazy-loaded panes (records, payables, receivables, logs) all end
        // with $(".my-loader").fadeOut(n). Without these the last statement of
        // every one of those responses throws, which is survivable only because
        // the caller wraps the eval in try/catch. Real animation is not needed —
        // the loader just has to go.
        fadeOut: function (_ms, done) {
          nodes.forEach(function (n) { n.style.display = 'none'; });
          if (typeof done === 'function') done.call(nodes[0]);
          return set;
        },
        fadeIn: function (_ms, done) {
          nodes.forEach(function (n) { n.style.display = ''; });
          if (typeof done === 'function') done.call(nodes[0]);
          return set;
        },
        hide: function () {
          nodes.forEach(function (n) { n.style.display = 'none'; });
          return set;
        },
        show: function () {
          nodes.forEach(function (n) { n.style.display = ''; });
          return set;
        },

        ready: function (fn) {
          if (document.readyState !== 'loading') fn(Q);
          else document.addEventListener('DOMContentLoaded', function () { fn(Q); });
          return set;
        },

        resize: function (fn) {
          if (typeof fn === 'function') window.addEventListener('resize', fn);
          else window.dispatchEvent(new Event('resize'));
          return set;
        },

        // Swallowed no-ops: bootstrapTable/chosen are not loaded here (the
        // tables and selects are plain HTML), and .collapse()/.tab() are
        // handled by the delegated controllers above.
        bootstrapTable: function () { return set; },
        chosen: function () { return set; },
        collapse: function (arg) {
          nodes.forEach(function (n) {
            var open = arg === 'show' ? true
                     : arg === 'hide' ? false
                     : !n.classList.contains('show');
            setCollapsed(n, open);
          });
          return set;
        },
        tab: function () { return set; }
      };

      // The header above promises that "anything beyond that is a harmless
      // no-op". It was not: makeSet returned a plain object, so any method the
      // shim had not been taught threw TypeError and took the rest of that
      // script block down with it. That is precisely how the Logs and Analytics
      // panes died — one missing .click() aborted the handler that fetched them.
      //
      // A Proxy makes the promise real: unknown methods return the chainable
      // set instead of undefined, so a call the shim does not implement degrades
      // to doing nothing rather than breaking the page. Anything that needs real
      // behaviour is still added explicitly above — this is the floor, not a
      // substitute for implementing a method.
      if (typeof Proxy === 'function') {
        var proxied = new Proxy(set, {
          get: function (target, prop) {
            if (prop in target) return target[prop];
            // Let feature-detection (`if ($.fn.something)`) and promise-unwrap
            // see a genuine miss rather than a function that resolves nothing.
            if (typeof prop === 'symbol' || prop === 'then' || prop === 'nodeType') {
              return undefined;
            }
            // Chain back to the proxy, so a run of unknown calls stays valid.
            return function () { return proxied; };
          }
        });
        return proxied;
      }
      return set;
    }

    Q.fn = {};
    window.jQuery = window.$ = Q;
  }

  // FontAwesome is not loaded here; the partials call this after render.
  if (!window.FontAwesome) {
    window.FontAwesome = { dom: { i2svg: function () {} } };
  }

  // The chart widgets' pill markup calls this inline (onclick="updatetabs(...)")
  // to remember the open tab across a form submit. It normally comes from
  // common.js, which this page does not load — so it is reproduced here rather
  // than pulling in a 2,000-line jQuery file for three lines of behaviour.
  if (typeof window.updatetabs !== 'function') {
    window.updatetabs = function (val) {
      var field = document.getElementById('from_tabe');
      if (field) field.value = val;
    };
  }
})();
