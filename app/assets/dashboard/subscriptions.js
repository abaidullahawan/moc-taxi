// Row action menus for the Tailwind subscription pages.
//
// The menus are native <details class="dash-row-menu"> so they open, close and
// stay keyboard-operable with no JS at all. This file adds the behaviours
// <details> does not give for free: closing when you click away, keeping just
// one menu open at a time, and positioning the panel so it is never clipped.
// Loaded on the Tailwind shell only.
(function () {
  'use strict';

  // Distance kept between the panel and the viewport edge when flipping.
  var GUTTER = 8;

  function menus() {
    return document.querySelectorAll('details.dash-row-menu[open]');
  }

  function panelOf(d) {
    return d.querySelector(':scope > div');
  }

  function closeAll(except) {
    Array.prototype.forEach.call(menus(), function (d) {
      if (d !== except) d.removeAttribute('open');
    });
  }

  // The table wrapper is overflow-x-auto, which makes it a scroll container on
  // BOTH axes — an absolutely positioned panel is clipped at its edges, so the
  // lower rows lost most of their menu. Positioning the open panel with
  // position:fixed takes it out of that container entirely; it is anchored to
  // its own summary button here and flipped above the button when there is not
  // enough room below.
  function place(d) {
    var panel = panelOf(d);
    var summary = d.querySelector(':scope > summary');
    if (!panel || !summary) return;

    // Measure against the un-flipped panel, then anchor it.
    panel.style.maxHeight = '';
    var btn = summary.getBoundingClientRect();
    var h = panel.offsetHeight;
    var w = panel.offsetWidth;
    var below = window.innerHeight - btn.bottom - GUTTER;
    var above = btn.top - GUTTER;
    var flip = h > below && above > below;

    // Never taller than the space it is being placed in.
    var room = Math.max(flip ? above : below, 0);
    panel.style.maxHeight = room + 'px';
    panel.style.overflowY = h > room ? 'auto' : '';

    var top = flip ? Math.max(btn.top - Math.min(h, room) - 4, GUTTER)
                   : btn.bottom + 4;
    // Right-aligned to the button, clamped inside the viewport.
    var left = Math.min(Math.max(btn.right - w, GUTTER),
                        window.innerWidth - w - GUTTER);

    panel.style.position = 'fixed';
    panel.style.top = top + 'px';
    panel.style.left = left + 'px';
    panel.style.right = 'auto';
    panel.style.margin = '0';
  }

  function unplace(d) {
    var panel = panelOf(d);
    if (!panel) return;
    panel.style.position = '';
    panel.style.top = '';
    panel.style.left = '';
    panel.style.right = '';
    panel.style.margin = '';
    panel.style.maxHeight = '';
    panel.style.overflowY = '';
  }

  // Only one open at a time.
  document.addEventListener('toggle', function (e) {
    var d = e.target;
    if (d.tagName !== 'DETAILS' || !d.classList.contains('dash-row-menu')) return;
    if (d.open) {
      closeAll(d);
      place(d);
    } else {
      unplace(d);
    }
  }, true);

  // A fixed panel does not travel with the page, so re-anchor it while it is
  // open (capture phase also catches the table's own horizontal scrolling).
  function reposition() {
    Array.prototype.forEach.call(menus(), place);
  }
  window.addEventListener('resize', reposition);
  document.addEventListener('scroll', reposition, true);

  // Click outside closes.
  document.addEventListener('click', function (e) {
    if (!document.querySelector('details.dash-row-menu[open]')) return;
    if (e.target.closest('details.dash-row-menu')) return;
    closeAll(null);
  });

  document.addEventListener('keydown', function (e) {
    if (e.key === 'Escape') closeAll(null);
  });
})();
