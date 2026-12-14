/*
 * Lead board (/leads/board): drag cards between status columns, and (admins)
 * drag columns by their header to reorder them.
 *
 * Why not the HTML5 drag-and-drop API: its drag image is a static snapshot
 * the browser moves on its own, it cannot tilt or animate, it does nothing on
 * touch screens, and siblings cannot be animated out of the way. So the drag
 * is pointer events:
 *
 *   - pick up: the card is lifted into <body> as a position:fixed ghost (CSS
 *     .is-dragging), a same-sized placeholder takes its slot, and from then on
 *     it is moved ONLY by transform, once per animation frame;
 *   - neighbours: every time the placeholder changes slot, the cards around it
 *     slide to their new places with a FLIP animation (measure, move, animate
 *     the difference) — interrupt-safe, so fast moves never jump;
 *   - near an edge the board scrolls sideways and the column scrolls up/down;
 *   - drop: the ghost glides into the placeholder's rect, then takes its slot.
 *
 * The move is saved straight away (PATCH move_card) and the board does not
 * wait for it; if the server refuses, the card slides back and a toast says
 * why. Saves are queued, so two quick moves land in the order they were made.
 *
 * Touch: hold a card ~0.2s to pick it up, so an ordinary swipe still scrolls.
 * Keyboard: focus a card, Shift+Up/Down moves it within the column,
 * Shift+Left/Right to the next column; Enter opens the lead.
 *
 * Columns load 30 cards at a time; the rest are fetched as the column scrolls
 * (board_cards). Everything is inert unless [data-lead-board] is on the page.
 */
(function () {
  'use strict';

  var REDUCE = !!(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);
  var EASE = 'cubic-bezier(.2,.8,.2,1)';
  var FLIP_MS = REDUCE ? 0 : 190;
  var SETTLE_MS = REDUCE ? 0 : 210;
  var LIFT_MS = 140;
  var TILT_DEG = REDUCE ? 0 : 2.5;
  var LIFT_SCALE = REDUCE ? 1 : 1.025;
  var MOUSE_SLOP = 4;
  var TOUCH_HOLD_MS = 190;
  var TOUCH_SLOP = 8;
  var EDGE = 72;
  var MAX_SPEED = 20;

  function csrf() {
    var m = document.querySelector('meta[name="csrf-token"]');
    return m ? m.getAttribute('content') : '';
  }
  function toast(msg, kind) {
    if (window.crmToast) window.crmToast(msg, kind);
  }
  function cardsIn(list) {
    return Array.prototype.filter.call(list.children, function (el) { return el.hasAttribute('data-lb-card'); });
  }
  function now() { return window.performance ? performance.now() : Date.now(); }

  // Record where `els` are on screen (in-flight animations included), run
  // mutate(), then animate each from where it was to where it now is.
  function flip(els, mutate, axis) {
    if (!FLIP_MS || !els.length) { mutate(); return; }
    var first = els.map(function (el) { return el.getBoundingClientRect(); });
    mutate();
    els.forEach(function (el) {
      if (el._lbAnim) { el._lbAnim.cancel(); el._lbAnim = null; }
    });
    els.forEach(function (el, i) {
      if (!el.isConnected || el.classList.contains('is-dragging')) return;
      var a = first[i];
      var b = el.getBoundingClientRect();
      var dx = axis === 'y' ? 0 : a.left - b.left;
      var dy = axis === 'x' ? 0 : a.top - b.top;
      if (Math.abs(dx) < 0.5 && Math.abs(dy) < 0.5) return;
      // Off-screen in both places: nothing to see, skip the work.
      var vh = window.innerHeight;
      if ((a.bottom < 0 && b.bottom < 0) || (a.top > vh && b.top > vh)) return;
      var anim = el.animate(
        [{ transform: 'translate(' + dx + 'px,' + dy + 'px)' }, { transform: 'translate(0,0)' }],
        { duration: FLIP_MS, easing: EASE }
      );
      el._lbAnim = anim;
      anim.onfinish = function () { if (el._lbAnim === anim) el._lbAnim = null; };
    });
  }

  // How far to auto-scroll this frame when `pos` is within EDGE px of
  // [lo, hi]: 0 in the middle, up to MAX_SPEED right at the edge.
  function edgeSpeed(pos, lo, hi) {
    if (pos < lo + EDGE) return -MAX_SPEED * Math.pow(Math.min(1, (lo + EDGE - pos) / EDGE), 2);
    if (pos > hi - EDGE) return MAX_SPEED * Math.pow(Math.min(1, (pos - (hi - EDGE)) / EDGE), 2);
    return 0;
  }

  function initBoard(root) {
    if (root.dataset.lbInit === 'true') return;
    root.dataset.lbInit = 'true';

    var board = root.querySelector('[data-lb-board]');
    var live = root.querySelector('[data-lb-live]');
    var cardsUrl = root.getAttribute('data-cards-url');
    var reorderUrl = root.getAttribute('data-reorder-url');
    var query = root.getAttribute('data-query') || '';
    if (!board) return;

    var pending = null;   // pointer down, not yet a drag
    var session = null;   // an active drag
    var busy = false;     // a drop is settling
    var suppressClick = false;
    var saveQueue = Promise.resolve();

    function columns() { return Array.prototype.slice.call(board.querySelectorAll('[data-lb-col]')); }
    function accepting(col) { return col.getAttribute('data-accepts') === 'true'; }
    function listOf(col) { return col.querySelector('[data-lb-list]'); }
    function colOf(el) { return el.closest('[data-lb-col]'); }
    function colTitle(col) {
      var t = col.querySelector('.lb-col-title');
      return t ? t.textContent.trim() : '';
    }
    function announce(msg) { if (live) live.textContent = msg; }

    function updateEmpty(list) {
      var empty = list.parentNode.querySelector('[data-lb-empty]');
      if (!empty) return;
      empty.hidden = !!list.querySelector('[data-lb-card], .lb-placeholder');
    }

    function toneOf(el) { return getComputedStyle(el).getPropertyValue('--lb-tone').trim(); }

    // A column's total changed.
    function adjustCount(col, delta) {
      var key = col.getAttribute('data-key');
      Array.prototype.forEach.call(root.querySelectorAll('[data-lb-count="' + key + '"]'), function (el) {
        var total = Math.max(0, (parseInt(el.getAttribute('data-total'), 10) || 0) + delta);
        el.setAttribute('data-total', total);
        el.textContent = total.toLocaleString();
        if (REDUCE) return;
        el.classList.remove('is-bumped');
        void el.offsetWidth; // restart the bump
        el.classList.add('is-bumped');
        setTimeout(function () { el.classList.remove('is-bumped'); }, 200);
      });
    }

    // ---- Saving ------------------------------------------------------------

    function request(url, method, body) {
      return fetch(url, {
        method: method,
        credentials: 'same-origin',
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'X-CSRF-Token': csrf(),
          'X-Requested-With': 'XMLHttpRequest'
        },
        body: JSON.stringify(body)
      }).then(function (res) {
        return res.json().catch(function () { return {}; }).then(function (data) {
          if (!res.ok || data.ok === false) {
            throw new Error(data.error || 'The change could not be saved (' + res.status + ').');
          }
          return data;
        });
      });
    }

    function siblingCardId(card, dir) {
      var el = dir < 0 ? card.previousElementSibling : card.nextElementSibling;
      while (el && !el.hasAttribute('data-lb-card')) el = dir < 0 ? el.previousElementSibling : el.nextElementSibling;
      return el ? el.getAttribute('data-id') : null;
    }

    // Persist a card that now sits in a new place. `from` is where it came
    // from, to put it back if the server says no.
    function saveCardMove(card, from) {
      var toList = card.parentNode;
      var toCol = colOf(card);
      var fromCol = colOf(from.list);
      if (toList === from.list && card.nextElementSibling === from.next) return;

      if (fromCol !== toCol) { adjustCount(fromCol, -1); adjustCount(toCol, 1); }
      updateEmpty(from.list); updateEmpty(toList);

      var position = cardsIn(toList).indexOf(card) + 1;
      var name = card.getAttribute('aria-label') || 'Lead';
      announce(name + ' moved to ' + colTitle(toCol) + ', position ' + position + '.');

      var body = {
        lead_status_id: toCol.getAttribute('data-key'),
        before_id: siblingCardId(card, -1),
        after_id: siblingCardId(card, 1)
      };
      var url = card.getAttribute('data-move-url');

      saveQueue = saveQueue.then(function () {
        return request(url, 'PATCH', body).catch(function (err) {
          var lists = [toList, from.list];
          var els = [];
          lists.forEach(function (l) { els = els.concat(cardsIn(l)); });
          flip(els, function () {
            var next = from.next && from.next.parentNode === from.list ? from.next : null;
            from.list.insertBefore(card, next);
          }, 'y');
          if (fromCol !== toCol) { adjustCount(toCol, -1); adjustCount(fromCol, 1); }
          updateEmpty(from.list); updateEmpty(toList);
          toast(err.message, 'bad');
          announce(name + ' could not be moved.');
        });
      });
    }

    function saveColumnOrder(col, from) {
      if (col.parentNode === from.parent && col.nextElementSibling === from.next) return;
      var ids = columns().filter(accepting).map(function (c) { return c.getAttribute('data-key'); });
      announce(colTitle(col) + ' column moved.');
      saveQueue = saveQueue.then(function () {
        return request(reorderUrl, 'PATCH', { status_ids: ids }).catch(function (err) {
          flip(columns(), function () {
            var next = from.next && from.next.parentNode === board ? from.next : null;
            board.insertBefore(col, next);
          }, 'x');
          toast(err.message, 'bad');
        });
      });
    }

    // ---- The drag session -------------------------------------------------

    function lift(kind, el, x, y) {
      var rect = el.getBoundingClientRect();
      var ph = document.createElement(kind === 'card' ? 'li' : 'div');
      ph.className = kind === 'card' ? 'lb-placeholder' : 'lb-col-placeholder';
      ph.setAttribute('aria-hidden', 'true');
      ph.style.height = rect.height + 'px';
      if (kind === 'col') ph.style.width = rect.width + 'px';

      var scroller = kind === 'col' ? el.querySelector('[data-lb-scroll]') : null;
      var s = {
        kind: kind,
        el: el,
        ph: ph,
        offX: x - rect.left,
        offY: y - rect.top,
        x: x,
        y: y,
        t0: now(),
        raf: 0,
        overCol: null,
        scrollTop: scroller ? scroller.scrollTop : 0,
        from: kind === 'card'
          ? { list: el.parentNode, next: el.nextElementSibling }
          : { parent: el.parentNode, next: el.nextElementSibling }
      };

      if (el._lbAnim) { el._lbAnim.cancel(); el._lbAnim = null; }
      el.parentNode.insertBefore(ph, el);
      el.style.width = rect.width + 'px';
      el.style.height = rect.height + 'px';
      // Tilt and lift about the point that was grabbed.
      el.style.transformOrigin = s.offX + 'px ' + s.offY + 'px';
      el.classList.remove('is-pressed');
      // Outside its column the card would lose the status colour on its edge.
      if (kind === 'card') el.style.setProperty('--lb-tone', toneOf(el));
      el.classList.add('is-dragging');
      el.setAttribute('aria-grabbed', 'true');
      document.body.appendChild(el);
      if (scroller) scroller.scrollTop = s.scrollTop; // reparenting resets it
      document.documentElement.classList.add('lb-dragging');

      session = s;
      paint(s);
      return s;
    }

    // Returns true while the lift-in is still easing, so the frame loop keeps
    // running without pointer moves.
    function paint(s) {
      var p = REDUCE ? 1 : Math.min(1, (now() - s.t0) / LIFT_MS);
      var tilt = s.kind === 'card' ? TILT_DEG * p : 0;
      var scale = 1 + (LIFT_SCALE - 1) * p;
      s.el.style.transform = 'translate3d(' + (s.x - s.offX) + 'px,' + (s.y - s.offY) + 'px,0) rotate(' + tilt + 'deg) scale(' + scale + ')';
      return p < 1;
    }

    function schedule() {
      if (session && !session.raf) session.raf = requestAnimationFrame(frame);
    }

    function frame() {
      var s = session;
      if (!s) return;
      s.raf = 0;
      var animating = paint(s);
      var scrolled = autoScroll(s);
      if (s.kind === 'card') placeCard(s); else placeColumn(s);
      if (animating || scrolled) schedule();
    }

    function autoScroll(s) {
      var moved = false;
      var br = board.getBoundingClientRect();
      var dx = edgeSpeed(s.x, br.left, br.right);
      if (dx) {
        var before = board.scrollLeft;
        board.scrollLeft += dx;
        moved = board.scrollLeft !== before;
      }
      if (s.kind === 'card' && s.overCol) {
        var sc = s.overCol.querySelector('[data-lb-scroll]');
        var r = sc.getBoundingClientRect();
        if (s.x >= r.left && s.x <= r.right) {
          var dy = edgeSpeed(s.y, r.top, r.bottom);
          if (dy) {
            var top = sc.scrollTop;
            sc.scrollTop += dy;
            moved = moved || sc.scrollTop !== top;
          }
        }
      }
      return moved;
    }

    // The column under the pointer, going by x only (like Trello: you can be
    // above or below a short column and still drop into it).
    function columnAt(x) {
      var cols = columns();
      var best = null;
      var bestDist = Infinity;
      for (var i = 0; i < cols.length; i++) {
        var r = cols[i].getBoundingClientRect();
        if (x >= r.left && x <= r.right) return cols[i];
        var d = x < r.left ? r.left - x : x - r.right;
        if (d < bestDist) { bestDist = d; best = cols[i]; }
      }
      return best;
    }

    function setOver(s, col) {
      if (s.overCol === col) return;
      if (s.overCol) s.overCol.classList.remove('is-over');
      s.overCol = col;
      if (col) col.classList.add('is-over');
      if (col && s.kind === 'card') s.el.style.setProperty('--lb-tone', toneOf(col));
    }

    function placeCard(s) {
      var col = columnAt(s.x);
      if (!col || !accepting(col)) {
        // "No status" takes nothing; the placeholder stays where it was.
        setOver(s, s.ph.parentNode ? colOf(s.ph) : null);
        return;
      }
      setOver(s, col);
      var list = listOf(col);
      var top = list.getBoundingClientRect().top;
      var cards = cardsIn(list);
      var before = null;
      // offsetTop is layout, not paint: unaffected by the FLIP transforms of
      // cards still sliding, so the slot does not flicker mid-animation.
      for (var i = 0; i < cards.length; i++) {
        var c = cards[i];
        if (s.y < top + c.offsetTop + c.offsetHeight / 2) { before = c; break; }
      }
      if (s.ph.parentNode === list && s.ph.nextElementSibling === before) return;
      if (!before && s.ph.parentNode === list && !s.ph.nextElementSibling) return;

      var oldList = s.ph.parentNode;
      var els = cardsIn(list);
      if (oldList && oldList !== list) els = els.concat(cardsIn(oldList));
      flip(els, function () { list.insertBefore(s.ph, before); }, 'y');
      if (oldList && oldList !== list) updateEmpty(oldList);
      updateEmpty(list);
    }

    function placeColumn(s) {
      var br = board.getBoundingClientRect();
      var cols = columns().filter(function (c) { return accepting(c); });
      var before = null;
      for (var i = 0; i < cols.length; i++) {
        var c = cols[i];
        var mid = br.left - board.scrollLeft + c.offsetLeft + c.offsetWidth / 2;
        if (s.x < mid) { before = c; break; }
      }
      if (s.ph.nextElementSibling === before) return;
      if (!before && !s.ph.nextElementSibling) return;
      flip(columns(), function () { board.insertBefore(s.ph, before); }, 'x');
    }

    function finishDrop(s, cancelled) {
      cancelAnimationFrame(s.raf);
      session = null;
      busy = true;
      suppressClick = true;
      setTimeout(function () { suppressClick = false; }, 60);
      document.documentElement.classList.remove('lb-dragging');
      setOver(s, null);

      if (cancelled) {
        if (s.kind === 'card') {
          var els = cardsIn(s.from.list);
          if (s.ph.parentNode && s.ph.parentNode !== s.from.list) els = els.concat(cardsIn(s.ph.parentNode));
          var oldList = s.ph.parentNode;
          flip(els, function () {
            var next = s.from.next && s.from.next.parentNode === s.from.list ? s.from.next : null;
            s.from.list.insertBefore(s.ph, next);
          }, 'y');
          if (oldList) updateEmpty(oldList);
        } else {
          flip(columns(), function () {
            var next = s.from.next && s.from.next.parentNode === board ? s.from.next : null;
            board.insertBefore(s.ph, next);
          }, 'x');
        }
      }

      var target = s.ph.getBoundingClientRect();
      var el = s.el;
      var done = false;

      function settle() {
        if (done) return;
        done = true;
        var scroller = s.kind === 'col' ? el.querySelector('[data-lb-scroll]') : null;
        var keep = scroller ? scroller.scrollTop : 0;
        s.ph.parentNode.replaceChild(el, s.ph);
        if (scroller) scroller.scrollTop = keep;
        el.classList.remove('is-dragging', 'is-settling');
        el.removeAttribute('aria-grabbed');
        el.style.transform = '';
        el.style.transformOrigin = '';
        el.style.removeProperty('--lb-tone');
        el.style.width = '';
        el.style.height = '';
        busy = false;
        if (s.kind === 'card') {
          updateEmpty(el.parentNode);
          if (!cancelled) saveCardMove(el, s.from);
        } else if (!cancelled) {
          saveColumnOrder(el, s.from);
        }
      }

      if (!SETTLE_MS) { settle(); return; }
      el.classList.add('is-settling');
      void el.offsetWidth; // commit the transition start
      el.style.transform = 'translate3d(' + target.left + 'px,' + target.top + 'px,0) rotate(0deg) scale(1)';
      el.addEventListener('transitionend', function onEnd(e) {
        if (e.propertyName !== 'transform') return;
        el.removeEventListener('transitionend', onEnd);
        settle();
      });
      setTimeout(settle, SETTLE_MS + 80);
    }

    // ---- Pointer input ----------------------------------------------------

    function clearPending() {
      if (!pending) return;
      clearTimeout(pending.timer);
      pending.el.classList.remove('is-pressed');
      pending = null;
    }

    function begin(p, x, y) {
      clearPending();
      lift(p.kind, p.el, x, y);
    }

    board.addEventListener('pointerdown', function (e) {
      if (e.button !== 0 || session || busy || pending) return;
      if (e.target.closest('input, select, textarea, button')) return;

      var handle = e.target.closest('[data-lb-col-handle]');
      var card = e.target.closest('[data-lb-card]');
      var p = null;
      if (handle && reorderUrl && !e.target.closest('a')) {
        p = { kind: 'col', el: colOf(handle) };
      } else if (card && card.hasAttribute('data-move-url')) {
        p = { kind: 'card', el: card };
      }
      if (!p) return;

      p.x0 = e.clientX; p.y0 = e.clientY;
      p.x = e.clientX; p.y = e.clientY;
      p.touch = e.pointerType === 'touch';
      pending = p;
      if (p.touch) {
        p.timer = setTimeout(function () {
          if (pending !== p) return;
          if (navigator.vibrate) navigator.vibrate(8);
          begin(p, p.x, p.y);
        }, TOUCH_HOLD_MS);
        if (p.kind === 'card') p.el.classList.add('is-pressed');
      }
    });

    document.addEventListener('pointermove', function (e) {
      if (session) {
        session.x = e.clientX;
        session.y = e.clientY;
        schedule();
        return;
      }
      if (!pending) return;
      pending.x = e.clientX; pending.y = e.clientY;
      var dist = Math.hypot(e.clientX - pending.x0, e.clientY - pending.y0);
      if (pending.touch) {
        if (dist > TOUCH_SLOP) clearPending(); // a swipe: let it scroll
      } else if (dist > MOUSE_SLOP) {
        begin(pending, e.clientX, e.clientY);
      }
    }, { passive: true });

    function onUp() {
      if (session) finishDrop(session, false);
      else clearPending();
    }
    document.addEventListener('pointerup', onUp);
    document.addEventListener('pointercancel', function () {
      if (session) finishDrop(session, true);
      else clearPending();
    });

    // Once a touch drag has started, the page must not scroll under it.
    document.addEventListener('touchmove', function (e) {
      if (session) e.preventDefault();
    }, { passive: false });
    board.addEventListener('contextmenu', function (e) {
      if (session || (pending && pending.touch)) e.preventDefault();
    });
    // A dragged link must not also be followed.
    document.addEventListener('click', function (e) {
      if (suppressClick) { e.preventDefault(); e.stopPropagation(); }
    }, true);
    window.addEventListener('blur', function () { if (session) finishDrop(session, true); });

    // A plain click anywhere on a card opens the lead.
    board.addEventListener('click', function (e) {
      var card = e.target.closest('[data-lb-card]');
      if (!card || e.target.closest('a, button')) return;
      var href = card.getAttribute('data-href');
      if (href) window.location.href = href;
    });

    // ---- Keyboard ---------------------------------------------------------

    document.addEventListener('keydown', function (e) {
      if (e.key === 'Escape' && session) { e.preventDefault(); finishDrop(session, true); }
    });

    board.addEventListener('keydown', function (e) {
      var card = e.target.closest && e.target.closest('[data-lb-card]');
      if (!card || e.target !== card || session || busy) return;
      if (e.key === 'Enter') {
        var href = card.getAttribute('data-href');
        if (href) window.location.href = href;
        return;
      }
      if (!e.shiftKey || !card.hasAttribute('data-move-url')) return;
      var list = card.parentNode;
      var from = { list: list, next: card.nextElementSibling };
      var col = colOf(card);
      var target = null;
      var before;

      if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {
        var cards = cardsIn(list);
        var i = cards.indexOf(card);
        var j = e.key === 'ArrowUp' ? i - 1 : i + 1;
        if (j < 0 || j >= cards.length) return;
        target = list;
        before = e.key === 'ArrowUp' ? cards[j] : cards[j].nextElementSibling;
      } else if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
        var cols = columns().filter(accepting);
        var k = cols.indexOf(col) + (e.key === 'ArrowLeft' ? -1 : 1);
        if (k < 0 || k >= cols.length) return;
        target = listOf(cols[k]);
        before = target.firstElementChild;
      } else {
        return;
      }
      e.preventDefault();
      var els = cardsIn(list);
      if (target !== list) els = els.concat(cardsIn(target));
      flip(els, function () { target.insertBefore(card, before); }, target === list ? 'y' : null);
      card.focus({ preventScroll: true });
      card.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: REDUCE ? 'auto' : 'smooth' });
      saveCardMove(card, from);
    });

    // ---- Sizing --------------------------------------------------------------

    // The board fills to the bottom of the window (lbBoardFit is inline in
    // board.html.erb so it runs before the first paint).
    window.addEventListener('resize', function () {
      if (!session && window.lbBoardFit) window.lbBoardFit(root);
      syncNav();
    });

    // ---- Left / right buttons --------------------------------------------

    // Each click brings the next / previous column's left edge to the board's
    // left edge, so a column is never left half cut; a button is disabled
    // once the board is at that end.
    var navBtns = Array.prototype.slice.call(root.querySelectorAll('[data-lb-nav]'));
    function syncNav() {
      var max = board.scrollWidth - board.clientWidth - 1;
      navBtns.forEach(function (btn) {
        btn.disabled = btn.getAttribute('data-lb-nav') === '-1' ? board.scrollLeft <= 0 : board.scrollLeft >= max;
      });
    }
    navBtns.forEach(function (btn) {
      btn.addEventListener('click', function () {
        var dir = Number(btn.getAttribute('data-lb-nav'));
        var x = board.scrollLeft;
        var lefts = columns().map(function (c) { return c.offsetLeft; });
        var target = dir > 0
          ? lefts.filter(function (l) { return l > x + 1; })[0]
          : lefts.filter(function (l) { return l < x - 1; }).pop();
        if (target === undefined) target = dir > 0 ? board.scrollWidth : 0;
        board.scrollTo({ left: target, behavior: REDUCE ? 'auto' : 'smooth' });
      });
    });
    board.addEventListener('scroll', syncNav, { passive: true });
    syncNav();

    // ---- Loading more cards -----------------------------------------------

    function loadMore(col, sentinel, observer) {
      if (sentinel.dataset.loading === 'true') return;
      sentinel.dataset.loading = 'true';
      var list = listOf(col);
      var url = cardsUrl + '?' + (query ? query + '&' : '') +
        'status=' + encodeURIComponent(col.getAttribute('data-key')) +
        '&offset=' + cardsIn(list).length;

      fetch(url, { credentials: 'same-origin', headers: { 'Accept': 'text/html', 'X-Requested-With': 'XMLHttpRequest' } })
        .then(function (res) {
          if (!res.ok) throw new Error('Could not load more leads (' + res.status + ').');
          var more = res.headers.get('X-Board-More') === '1';
          return res.text().then(function (html) { return { html: html, more: more }; });
        })
        .then(function (r) {
          var tpl = document.createElement('template');
          tpl.innerHTML = r.html;
          var seen = {};
          cardsIn(list).forEach(function (c) { seen[c.getAttribute('data-id')] = true; });
          if (session && session.kind === 'card') seen[session.el.getAttribute('data-id')] = true;
          Array.prototype.slice.call(tpl.content.children).forEach(function (li) {
            if (!li.hasAttribute('data-lb-card') || seen[li.getAttribute('data-id')]) return;
            if (!REDUCE) {
              li.classList.add('is-entering');
              li.addEventListener('animationend', function () { li.classList.remove('is-entering'); }, { once: true });
            }
            list.appendChild(li);
          });
          updateEmpty(list);
          if (r.more) {
            sentinel.dataset.loading = 'false';
          } else {
            observer.unobserve(sentinel);
            sentinel.remove();
          }
        })
        .catch(function (err) {
          sentinel.dataset.loading = 'false';
          toast(err.message, 'bad');
        });
    }

    if ('IntersectionObserver' in window) {
      columns().forEach(function (col) {
        var sentinel = col.querySelector('[data-lb-more]');
        if (!sentinel) return;
        var observer = new IntersectionObserver(function (entries) {
          entries.forEach(function (en) { if (en.isIntersecting) loadMore(col, sentinel, observer); });
        }, { root: col.querySelector('[data-lb-scroll]'), rootMargin: '0px 0px 320px 0px' });
        observer.observe(sentinel);
      });
    }
  }

  function initAll() {
    Array.prototype.forEach.call(document.querySelectorAll('[data-lead-board]'), initBoard);
  }

  document.addEventListener('DOMContentLoaded', initAll);
  document.addEventListener('turbo:load', initAll);
  if (document.readyState !== 'loading') initAll();
})();
