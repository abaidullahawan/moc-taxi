// Behaviour for the Tailwind POS dashboard.
//
// This page loads no Bootstrap and no jQuery, so everything Bootstrap's JS
// used to provide is reimplemented here in plain DOM APIs:
//
//   Bootstrap                     replaced by
//   ---------------------------   ------------------------------------------
//   bootstrapTable()              [data-sort] click-to-sort below
//   sidebar collapse              native <details> (no JS needed)
//
// Bootstrap's collapse/tabs/shown.bs.* events and the jQuery surface that the
// production dashboard partials rely on live in dashboard_compat.js, which the
// layout loads FIRST and un-deferred — those partials run inline scripts during
// parse, so the shim has to already exist by then.
//
// Loaded by layouts/application.html.erb on BOTH shells: the Tailwind branch
// loads it for the dashboard, and the Bootstrap branch loads it for the shared
// navbar and sidebar.
//
// TURBOLINKS
//
// That second case is why everything below is wrapped in init() rather than run
// at parse time. The Bootstrap shell loads application.js, which includes
// turbolinks, so following a link swaps <body> without re-executing this file —
// the freshly inserted #dash-profile-btn had no click listener and the profile
// menu simply did not open until a hard reload. init() re-runs per body:
//
//   * element listeners are re-bound on every turbolinks:load
//   * document-level listeners are bound once (document is never replaced)
//   * initialisedBody keeps the two from double-binding on first load, where
//     DOMContentLoaded and turbolinks:load both fire for the same DOM — two
//     click handlers on one toggle would open then immediately close it

(function () {
  'use strict';

  // Re-resolved on every init(): after a Turbolinks visit the old nodes are
  // detached, so any handler still holding them would act on a dead DOM.
  var burger, sidebar, scrim;
  var pops = [];

  var globalsBound = false;
  var initialisedBody = null;

  // -------------------------------------------------------------------------
  // Tabs
  //
  // A tablist is any [data-tabs]; its buttons carry data-tab="<id>" and the
  // panels data-tab-panel="<id>". Panels are hidden with the hidden attribute
  // rather than a class, so a panel is inert to assistive tech when inactive.
  // -------------------------------------------------------------------------
  function initTabs() {
    document.querySelectorAll('[data-tabs]').forEach(function (group) {
      var tabs = Array.prototype.slice.call(group.querySelectorAll('[data-tab]'));
      var scope = document.querySelector(group.dataset.tabs) || document;
      if (!tabs.length) return;

      function activate(id) {
        tabs.forEach(function (t) {
          var on = t.dataset.tab === id;
          t.setAttribute('aria-selected', String(on));
          t.tabIndex = on ? 0 : -1;
        });
        scope.querySelectorAll('[data-tab-panel]').forEach(function (p) {
          p.hidden = p.dataset.tabPanel !== id;
        });

        // ApexCharts sizes itself on layout; a chart rendered inside a hidden
        // panel comes back with zero width, so nudge every chart once the panel
        // is visible. This is what shown.bs.tab used to trigger.
        window.dispatchEvent(new Event('resize'));
      }

      tabs.forEach(function (tab) {
        tab.addEventListener('click', function () { activate(tab.dataset.tab); });

        // Left/right arrows move between tabs, per the WAI-ARIA tabs pattern.
        tab.addEventListener('keydown', function (e) {
          if (e.key !== 'ArrowRight' && e.key !== 'ArrowLeft') return;
          e.preventDefault();
          var i = tabs.indexOf(tab);
          var next = tabs[(i + (e.key === 'ArrowRight' ? 1 : tabs.length - 1)) % tabs.length];
          next.focus();
          activate(next.dataset.tab);
        });
      });
    });
  }

  // -------------------------------------------------------------------------
  // Sortable tables
  //
  // Replaces bootstrapTable() for the read-only tables this page shows. Sorts
  // by data-sort-value when present so "Rs 1,240" and dates compare correctly
  // rather than as strings.
  // -------------------------------------------------------------------------
  function initSortableTables() {
    document.querySelectorAll('table[data-sortable]').forEach(function (table) {
      var body = table.tBodies[0];
      if (!body) return;

      table.querySelectorAll('th[data-sort]').forEach(function (th, index) {
        th.classList.add('dash-sort');
        th.setAttribute('aria-sort', 'none');

        th.addEventListener('click', function () {
          var asc = th.getAttribute('aria-sort') !== 'ascending';

          table.querySelectorAll('th[data-sort]').forEach(function (o) {
            o.setAttribute('aria-sort', 'none');
          });
          th.setAttribute('aria-sort', asc ? 'ascending' : 'descending');

          var rows = Array.prototype.slice.call(body.rows);
          var numeric = th.dataset.sort === 'number';

          rows.sort(function (a, b) {
            var ca = a.cells[index], cb = b.cells[index];
            if (!ca || !cb) return 0;
            var va = ca.dataset.sortValue != null ? ca.dataset.sortValue : ca.textContent.trim();
            var vb = cb.dataset.sortValue != null ? cb.dataset.sortValue : cb.textContent.trim();

            if (numeric) {
              // Strip anything that is not part of a number (Rs, commas, %).
              var na = parseFloat(String(va).replace(/[^0-9.-]/g, '')) || 0;
              var nb = parseFloat(String(vb).replace(/[^0-9.-]/g, '')) || 0;
              return asc ? na - nb : nb - na;
            }
            return asc ? String(va).localeCompare(String(vb))
                       : String(vb).localeCompare(String(va));
          });

          rows.forEach(function (r) { body.appendChild(r); });
        });
      });
    });
  }

  // -------------------------------------------------------------------------
  // Sidebar (mobile drawer)
  // -------------------------------------------------------------------------
  function setSidebar(open) {
    if (!sidebar) return;
    sidebar.classList.toggle('-translate-x-full', !open);
    if (scrim) scrim.classList.toggle('hidden', !open);
    if (burger) burger.setAttribute('aria-expanded', String(open));
    // Stop the page scrolling behind an open drawer on touch devices.
    document.body.style.overflow = open ? 'hidden' : '';
  }

  function initSidebar() {
    burger  = document.getElementById('dash-burger');
    sidebar = document.getElementById('dash-sidebar');
    scrim   = document.getElementById('dash-scrim');

    if (burger) {
      burger.addEventListener('click', function () {
        setSidebar(sidebar.classList.contains('-translate-x-full'));
      });
    }
    if (scrim) scrim.addEventListener('click', function () { setSidebar(false); });
  }

  // -------------------------------------------------------------------------
  // Sidebar collapse / expand (desktop).
  //
  // The state is <html data-sidebar>, already set before first paint by the
  // head script in layouts/application.html.erb; the layout itself is all CSS
  // (app/assets/tailwind/shared/sidebar_modes.css). COLLAPSED is the default
  // and is the ABSENCE of the attribute and of the stored key, so a user who
  // never presses the navbar button gets the icon rail.
  //
  // While collapsed, #dash-sidebar.is-peek widens the rail back to the full
  // menu as an overlay — while the pointer is on it, after tapping a section
  // icon, and while keyboard focus is inside it.
  // -------------------------------------------------------------------------
  var SIDEBAR_KEY = 'dz-sidebar';
  var peekTimer = null;
  var desktopQuery = window.matchMedia ? window.matchMedia('(min-width: 1024px)') : null;
  // Older browsers cannot un-hide a closed <details> from CSS; for them the
  // categories are opened instead, so every icon is on the rail.
  var detailsContentSupported = !!(window.CSS && CSS.supports &&
                                   CSS.supports('selector(::details-content)'));

  function sidebarExpanded() {
    return document.documentElement.getAttribute('data-sidebar') === 'expanded';
  }

  function isRail() {
    return !sidebarExpanded() && (!desktopQuery || desktopQuery.matches);
  }

  function setPeek(on) {
    clearTimeout(peekTimer);
    if (sidebar) sidebar.classList.toggle('is-peek', on);
  }

  function openCategoriesForRail() {
    if (detailsContentSupported || !isRail()) return;
    document.querySelectorAll('#dash-menu details.dash-cat').forEach(function (c) { c.open = true; });
  }

  function syncSidebarButton() {
    var btn = document.getElementById('dash-sbmode-btn');
    if (!btn) return;
    var expanded = sidebarExpanded();
    var label = expanded ? 'Collapse sidebar' : 'Expand sidebar';
    btn.setAttribute('aria-expanded', expanded ? 'true' : 'false');
    btn.setAttribute('title', label);
    btn.setAttribute('aria-label', label);
  }

  function setSidebarExpanded(expanded) {
    if (expanded) {
      document.documentElement.setAttribute('data-sidebar', 'expanded');
      try { localStorage.setItem(SIDEBAR_KEY, 'expanded'); } catch (e) {}
    } else {
      document.documentElement.removeAttribute('data-sidebar');
      try { localStorage.removeItem(SIDEBAR_KEY); } catch (e) {}
    }
    setPeek(false);
    openCategoriesForRail();
    syncSidebarButton();
    // <main> just changed width. Charts size themselves on window resize, so
    // nudge them once the width transition has finished.
    setTimeout(function () { window.dispatchEvent(new Event('resize')); }, 240);
  }

  function initSidebarMode() {
    syncSidebarButton();
    openCategoriesForRail();

    // Per-body listeners: the navbar and the aside are both replaced on every
    // Turbolinks visit.
    var btn = document.getElementById('dash-sbmode-btn');
    if (btn) {
      btn.addEventListener('click', function () { setSidebarExpanded(!sidebarExpanded()); });
    }

    if (!sidebar) return;

    // The short delays stop a pointer merely crossing the rail from flashing
    // the full menu open.
    sidebar.addEventListener('mouseenter', function () {
      if (!isRail()) return;
      clearTimeout(peekTimer);
      peekTimer = setTimeout(function () { setPeek(true); }, 120);
    });
    sidebar.addEventListener('mouseleave', function () {
      // Mid-search, the menu stays open until focus leaves it.
      if (!isRail() || document.activeElement === document.getElementById('dash-menu-search')) return;
      clearTimeout(peekTimer);
      peekTimer = setTimeout(function () { setPeek(false); }, 180);
    });

    sidebar.addEventListener('focusin', function (e) {
      if (isRail() && e.target.matches && e.target.matches(':focus-visible')) setPeek(true);
    });
    sidebar.addEventListener('focusout', function (e) {
      if (!isRail() || sidebar.contains(e.relatedTarget) || sidebar.matches(':hover')) return;
      setPeek(false);
    });

    // On the rail a section's children are hidden, so clicking its icon opens
    // the section and peeks the menu rather than toggling something invisible.
    sidebar.addEventListener('click', function (e) {
      if (!isRail() || sidebar.classList.contains('is-peek')) return;
      var summary = e.target.closest &&
                    e.target.closest('#dash-menu .dash-cat > div > .dash-sec > summary');
      if (!summary) return;
      e.preventDefault();
      summary.parentElement.open = true;
      setPeek(true);
    });
  }

  // -------------------------------------------------------------------------
  // Menu search
  //
  // Replaces V2's jQuery search. Filters the rendered menu in place: matching
  // links stay, empty sections are hidden, and any section containing a match
  // is forced open so the hit is actually visible.
  // -------------------------------------------------------------------------
  function initMenuSearch() {
    var search = document.getElementById('dash-menu-search');
    var menu   = document.getElementById('dash-menu');
    var empty  = document.getElementById('dash-menu-empty');
    if (!search || !menu) return;

    // The menu is two levels of <details>: categories (.dash-cat) wrapping
    // sections (.dash-sec). Both have to be filtered and re-opened, or a match
    // buried in a closed category is "found" but invisible.
    var sections   = Array.prototype.slice.call(menu.querySelectorAll('details.dash-sec'));
    var categories = Array.prototype.slice.call(menu.querySelectorAll('details.dash-cat'));

    // Remember what was open, so clearing the box restores the original view
    // rather than leaving everything expanded.
    var openSections   = sections.map(function (s) { return s.open; });
    var openCategories = categories.map(function (c) { return c.open; });

    search.addEventListener('input', function () {
      var q = search.value.trim().toLowerCase();

      if (!q) {
        menu.querySelectorAll('a, li, details.dash-sec, details.dash-cat').forEach(function (el) {
          el.hidden = false;
        });
        sections.forEach(function (s, i) { s.open = openSections[i]; });
        categories.forEach(function (c, i) { c.open = openCategories[i]; });
        if (empty) empty.hidden = true;
        return;
      }

      var hits = 0;

      menu.querySelectorAll('a').forEach(function (a) {
        var on = a.textContent.trim().toLowerCase().indexOf(q) !== -1;
        a.hidden = !on;
        if (on) hits++;
      });

      sections.forEach(function (s) {
        var found = Array.prototype.some.call(s.querySelectorAll('a'), function (a) {
          return !a.hidden;
        });
        // A section header can itself match the query.
        var label = s.querySelector('summary');
        var selfHit = label && label.textContent.trim().toLowerCase().indexOf(q) !== -1;
        s.hidden = !(found || selfHit);
        s.open = found || selfHit;
        if (selfHit) hits++;
      });

      // A category survives if anything inside it did — checked against the
      // hidden flags just set, so an all-hidden category disappears entirely.
      categories.forEach(function (c) {
        var live = Array.prototype.some.call(
          c.querySelectorAll('a, details.dash-sec'),
          function (el) { return !el.hidden; }
        );
        c.hidden = !live;
        c.open = live;
      });

      if (empty) empty.hidden = hits > 0;
    });
  }

  // -------------------------------------------------------------------------
  // Navbar popovers — profile menu, account balances, notifications.
  //
  // A trigger declares its panel with data-dash-pop="<panel id>"; the profile
  // button keeps its original id pair for backwards compatibility. Only one
  // panel is open at a time, and any outside click or Escape closes it.
  // -------------------------------------------------------------------------
  function registerPop(btn, panel) {
    if (!btn || !panel) return;
    pops.push({ btn: btn, panel: panel });

    btn.addEventListener('click', function (e) {
      e.stopPropagation();
      var willOpen = panel.hasAttribute('hidden');
      closeAllPops();
      if (willOpen) {
        panel.removeAttribute('hidden');
        btn.setAttribute('aria-expanded', 'true');
      }
    });
  }

  function closeAllPops(except) {
    pops.forEach(function (p) {
      if (p.panel === except) return;
      p.panel.setAttribute('hidden', '');
      p.btn.setAttribute('aria-expanded', 'false');
    });
  }

  function initPops() {
    // Cleared, not appended to: after a Turbolinks visit the previous entries
    // point at detached nodes, and closeAllPops would work on the old DOM.
    pops = [];

    registerPop(document.getElementById('dash-profile-btn'),
                document.getElementById('dash-profile-menu'));

    Array.prototype.forEach.call(document.querySelectorAll('[data-dash-pop]'), function (btn) {
      registerPop(btn, document.getElementById(btn.getAttribute('data-dash-pop')));
    });
  }

  // -------------------------------------------------------------------------
  // Document-level listeners. Bound once — document survives Turbolinks, so
  // re-binding these per visit would stack a duplicate handler on every click.
  // -------------------------------------------------------------------------
  // -------------------------------------------------------------------------
  // Theme
  //
  // The attribute is already on <html> before this file runs — the inline
  // script in layouts/application.html.erb sets it during head parsing so the
  // first paint is the right colour. This module only handles the TOGGLE:
  // reading the current state, cycling it, and keeping the icon in sync.
  //
  // Three states, chosen explicitly from the navbar dropdown:
  //
  //   'light'   data-theme="light"   explicit, wins over a dark OS
  //   'dark'    data-theme="dark"    explicit, wins over a light OS
  //   'system'  no attribute         follow prefers-color-scheme
  //
  // Picked from a list rather than cycled through on click: with three states
  // "give me dark" took one or two clicks depending on where you already were,
  // and 'system' was invisible until you happened to land on it.
  //
  // 'system' is the ABSENCE of the attribute rather than a value, so the CSS
  // needs no JS to resolve it and a user who never touches this button keeps
  // tracking their OS forever. That is also why localStorage is CLEARED rather
  // than set to "system" — a stored value would pin the choice at the moment
  // they pressed it.
  // -------------------------------------------------------------------------
  var THEME_KEY = 'dz-theme';
  var themeMediaBound = false;
  var themeChoiceBound = false;

  function currentTheme() {
    var t = document.documentElement.getAttribute('data-theme');
    return (t === 'dark' || t === 'light') ? t : 'system';
  }

  // What the user is actually LOOKING at — 'system' resolved through the OS.
  // Used for the icon, so the button shows a moon on a dark-OS machine in
  // system mode rather than a meaningless half-circle.
  function resolvedTheme() {
    var t = currentTheme();
    if (t !== 'system') return t;
    return window.matchMedia &&
           window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
  }

  function applyTheme(theme) {
    if (theme === 'system') {
      document.documentElement.removeAttribute('data-theme');
      try { localStorage.removeItem(THEME_KEY); } catch (e) {}
    } else {
      document.documentElement.setAttribute('data-theme', theme);
      try { localStorage.setItem(THEME_KEY, theme); } catch (e) {}
    }
    syncThemeButton();
  }

  // Shows the icon for what is on screen, EXCEPT in system mode where the
  // half-circle is shown instead — otherwise there is no way to tell "dark"
  // from "system, and the OS is dark", and the button looks stuck.
  function syncThemeButton() {
    var btn = document.getElementById('dash-theme-btn');
    if (!btn) return;

    var state = currentTheme();
    var shown = state === 'system' ? 'system' : resolvedTheme();

    var icons = btn.querySelectorAll('[data-theme-icon]');
    for (var i = 0; i < icons.length; i++) {
      var name = icons[i].getAttribute('data-theme-icon');
      if (name === shown) icons[i].removeAttribute('hidden');
      else icons[i].setAttribute('hidden', '');
    }

    var label = state === 'system'
      ? 'Theme: system (following your device)'
      : 'Theme: ' + state;
    btn.setAttribute('title', label);
    btn.setAttribute('aria-label', label + ' — click to change');

    // Tick the row for the state actually STORED, not the resolved one: in
    // system mode the tick belongs on "System", never on the dark/light row
    // the OS happens to be resolving to.
    var choices = document.querySelectorAll('[data-theme-choice]');
    for (var j = 0; j < choices.length; j++) {
      var on = choices[j].getAttribute('data-theme-choice') === state;
      var tick = choices[j].querySelector('[data-theme-tick]');
      if (tick) {
        if (on) tick.removeAttribute('hidden');
        else tick.setAttribute('hidden', '');
      }
      choices[j].setAttribute('aria-checked', on ? 'true' : 'false');
    }
  }

  function initTheme() {
    syncThemeButton();

    // The trigger itself only opens the panel — registerPop (data-dash-pop)
    // owns that. These are the rows inside it.
    //
    // Delegated from document rather than bound per row: this runs on every
    // Turbolinks visit, and the navbar is re-rendered each time, so per-node
    // listeners would stack. The guard below makes it idempotent.
    if (!themeChoiceBound) {
      themeChoiceBound = true;
      document.addEventListener('click', function (e) {
        var row = e.target && e.target.closest && e.target.closest('[data-theme-choice]');
        if (!row) return;
        e.preventDefault();
        e.stopPropagation();
        applyTheme(row.getAttribute('data-theme-choice'));
        closeAllPops();
      });
    }

    // In system mode the OS can change under us (sunset, or the user flipping
    // their system setting) — the CSS follows on its own, but the icon would
    // go stale. Bound once: matchMedia lives on window, which Turbolinks never
    // replaces, so re-binding per body would stack duplicate listeners.
    if (!themeMediaBound && window.matchMedia) {
      themeMediaBound = true;
      var mq = window.matchMedia('(prefers-color-scheme: dark)');
      var onChange = function () { syncThemeButton(); };
      if (mq.addEventListener) mq.addEventListener('change', onChange);
      else if (mq.addListener) mq.addListener(onChange); // Safari < 14
    }
  }

  function bindGlobalsOnce() {
    if (globalsBound) return;
    globalsBound = true;

    document.addEventListener('click', function (e) {
      pops.forEach(function (p) {
        if (p.panel.hasAttribute('hidden')) return;
        if (p.panel.contains(e.target) || p.btn.contains(e.target)) return;
        p.panel.setAttribute('hidden', '');
        p.btn.setAttribute('aria-expanded', 'false');
      });
      if (sidebar && sidebar.classList.contains('is-peek') && !sidebar.contains(e.target)) {
        setPeek(false);
      }
    });

    document.addEventListener('keydown', function (e) {
      if (e.key !== 'Escape') return;
      setSidebar(false);
      setPeek(false);
      closeAllPops();
    });
  }

  function init() {
    // One init per <body>. Turbolinks replaces the body on every visit, so this
    // is both the "new DOM, re-bind" signal and the guard against DOMContentLoaded
    // and turbolinks:load double-binding the same one on first load.
    if (document.body === initialisedBody) return;
    initialisedBody = document.body;

    initTabs();
    initSortableTables();
    initSidebar();
    initMenuSearch();
    initPops();
    initTheme();
    initSidebarMode();
    bindGlobalsOnce();
  }

  document.addEventListener('DOMContentLoaded', init);
  document.addEventListener('turbolinks:load', init);
  // Deferred scripts run before DOMContentLoaded, but this file is also loaded
  // from the end of <body> on the Tailwind shell — where that event may already
  // have fired by the time it executes.
  if (document.readyState !== 'loading') init();
})();
