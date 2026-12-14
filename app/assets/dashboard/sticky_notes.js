/* Sticky Notes board — /sticky_notes.
   Vanilla drag / resize / CRUD for the Tailwind shell (no jQuery UI). */
(function () {
  'use strict';

  function ready(fn) {
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', fn);
    else fn();
  }

  function csrf() {
    var m = document.querySelector('meta[name="csrf-token"]');
    return m ? m.content : '';
  }

  function headers(extra) {
    var h = { 'X-CSRF-Token': csrf(), Accept: 'application/json', 'X-Requested-With': 'XMLHttpRequest' };
    if (extra) Object.keys(extra).forEach(function (k) { h[k] = extra[k]; });
    return h;
  }

  function toForm(data) {
    var body = new URLSearchParams();
    Object.keys(data).forEach(function (k) {
      if (data[k] != null) body.append(k, data[k]);
    });
    return body;
  }

  ready(function () {
    var page = document.querySelector('[data-sn-board]');
    if (!page) return;

    var board = page.querySelector('[data-sn-canvas]');
    var zoomLabel = page.querySelector('[data-sn-zoom-label]');
    var createUrl = page.getAttribute('data-create-url');
    var userName = page.getAttribute('data-user-name') || '';
    var colors = (page.getAttribute('data-colors') || '#ff8080,#80ff80,#7afcff,#feff9c,#fff980,#8080ff').split(',');
    var zoom = 1;
    var session = null;
    var createBtn = page.querySelector('[data-sn-create]');
    var zoomInBtn = page.querySelector('[data-sn-zoom-in]');
    var zoomOutBtn = page.querySelector('[data-sn-zoom-out]');
    var zoomResetBtn = page.querySelector('[data-sn-zoom-reset]');

    function syncEmpty() {
      page.classList.toggle('has-notes', !!board.querySelector('.sn-note'));
    }

    // Grow the canvas just enough to hold every note. Empty board stays at
    // 100% of the wrap (no fake 1400px height → no page scrollbar).
    function fitBoard() {
      var wrap = page.querySelector('[data-sn-wrap]');
      var minW = wrap ? wrap.clientWidth : 0;
      var minH = wrap ? wrap.clientHeight : 0;
      var maxR = minW;
      var maxB = minH;
      board.querySelectorAll('.sn-note').forEach(function (note) {
        var left = parseFloat(note.style.left) || 0;
        var top = parseFloat(note.style.top) || 0;
        maxR = Math.max(maxR, left + note.offsetWidth + 48);
        maxB = Math.max(maxB, top + note.offsetHeight + 48);
      });
      board.style.width = Math.round(maxR) + 'px';
      board.style.height = Math.round(maxB) + 'px';
    }

    function setZoom(next) {
      zoom = Math.round(Math.min(1.5, Math.max(0.4, next)) * 10) / 10;
      board.style.transform = 'scale(' + zoom + ')';
      if (zoomLabel) zoomLabel.textContent = Math.round(zoom * 100) + '%';
      fitBoard();
    }

    function updateNote(id, data) {
      return fetch('/sticky_notes/' + id, {
        method: 'PATCH',
        headers: headers({ 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8' }),
        body: toForm(data),
        credentials: 'same-origin'
      });
    }

    function destroyNote(id) {
      return fetch('/sticky_notes/' + id, {
        method: 'DELETE',
        headers: headers(),
        credentials: 'same-origin'
      });
    }

    function paletteHtml() {
      return colors.map(function (c) {
        return '<button type="button" class="sn-swatch" value="' + c + '" style="background:' + c + '" aria-label="Color ' + c + '"></button>';
      }).join('');
    }

    function noteHtml(note) {
      var h = note.height || 180;
      var w = note.width || 260;
      return (
        '<article class="sn-note" data-id="' + note.id + '" ' +
          'style="left:' + (note.x_pos || 0) + 'px;top:' + (note.y_pos || 0) + 'px;' +
          'width:' + w + 'px;height:' + h + 'px;background-color:' + (note.color_code || '#feff9c') + '">' +
          '<div class="sn-note-main">' +
            '<input type="text" class="sn-title" value="' + escapeAttr(note.title || 'Title') + '" placeholder="Title" aria-label="Note title">' +
            '<textarea class="sn-body" aria-label="Note content" placeholder="Write something…">' + escapeText(note.content || '') + '</textarea>' +
          '</div>' +
          '<div class="sn-meta">' +
            '<span class="sn-author">By <strong>' + escapeText(note.user_name || userName) + '</strong></span>' +
            '<div class="sn-actions">' +
              '<button type="button" class="sn-icon-btn sn-icon-btn--danger" data-sn-delete title="Delete" aria-label="Delete note">' +
                '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><path d="M4 7h16M9 7V5h6v2M6 7l1 13h10l1-13"/></svg>' +
              '</button>' +
              '<div class="sn-color">' +
                '<button type="button" class="sn-icon-btn" data-sn-color title="Color" aria-label="Change color" aria-expanded="false">' +
                  '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" aria-hidden="true">' +
                    '<circle cx="7" cy="9" r="3.2" fill="#ff8080"/>' +
                    '<circle cx="14" cy="7" r="3.2" fill="#7afcff"/>' +
                    '<circle cx="12" cy="14" r="3.2" fill="#80ff80"/>' +
                    '<circle cx="17.5" cy="13.5" r="2.6" fill="#feff9c" stroke="currentColor" stroke-width="0.8"/>' +
                  '</svg>' +
                '</button>' +
                '<div class="sn-palette" role="listbox" aria-label="Note colors">' + paletteHtml() + '</div>' +
              '</div>' +
            '</div>' +
          '</div>' +
          '<span class="sn-resize" data-sn-resize aria-hidden="true"></span>' +
        '</article>'
      );
    }

    function escapeAttr(s) {
      return String(s).replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;');
    }

    function escapeText(s) {
      return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    }

    function closePalettes(except) {
      board.querySelectorAll('.sn-color.is-open').forEach(function (el) {
        if (el !== except) {
          el.classList.remove('is-open');
          var btn = el.querySelector('[data-sn-color]');
          if (btn) btn.setAttribute('aria-expanded', 'false');
        }
      });
    }

    if (createBtn) {
      createBtn.addEventListener('click', function () {
        fetch(createUrl, {
          method: 'POST',
          headers: headers(),
          credentials: 'same-origin'
        }).then(function (r) { return r.json(); }).then(function (payload) {
          var note = payload && payload.data;
          if (!note) return;
          note.user_name = userName;
          board.insertAdjacentHTML('beforeend', noteHtml(note));
          syncEmpty();
          fitBoard();
        }).catch(function () { /* keep board usable */ });
      });
    }

    if (zoomInBtn) zoomInBtn.addEventListener('click', function () { setZoom(zoom + 0.1); });
    if (zoomOutBtn) zoomOutBtn.addEventListener('click', function () { setZoom(zoom - 0.1); });
    if (zoomResetBtn) zoomResetBtn.addEventListener('click', function () { setZoom(1); });

    board.addEventListener('focusout', function (e) {
      var note = e.target.closest('.sn-note');
      if (!note) return;
      if (e.target.classList.contains('sn-title')) {
        updateNote(note.dataset.id, { title: e.target.value });
      } else if (e.target.classList.contains('sn-body')) {
        updateNote(note.dataset.id, { content: e.target.value });
      }
    });

    board.addEventListener('click', function (e) {
      var del = e.target.closest('[data-sn-delete]');
      if (del) {
        var note = del.closest('.sn-note');
        if (!note) return;
        destroyNote(note.dataset.id);
        note.remove();
        syncEmpty();
        fitBoard();
        return;
      }

      var colorBtn = e.target.closest('[data-sn-color]');
      if (colorBtn) {
        var wrapColor = colorBtn.closest('.sn-color');
        var open = !wrapColor.classList.contains('is-open');
        closePalettes(wrapColor);
        wrapColor.classList.toggle('is-open', open);
        colorBtn.setAttribute('aria-expanded', open ? 'true' : 'false');
        return;
      }

      var swatch = e.target.closest('.sn-swatch');
      if (swatch) {
        var n = swatch.closest('.sn-note');
        var color = swatch.value;
        n.style.backgroundColor = color;
        updateNote(n.dataset.id, { color_code: color });
        closePalettes();
      }
    });

    document.addEventListener('click', function (e) {
      if (!e.target.closest('.sn-color')) closePalettes();
    });

    board.addEventListener('pointerdown', function (e) {
      if (e.button !== 0) return;
      if (e.target.closest('input, textarea, button, .sn-palette, .sn-swatch')) return;

      var note = e.target.closest('.sn-note');
      if (!note) return;

      var resizing = !!e.target.closest('[data-sn-resize]');
      var rect = note.getBoundingClientRect();
      var boardRect = board.getBoundingClientRect();

      session = {
        note: note,
        resizing: resizing,
        pointerId: e.pointerId,
        startX: e.clientX,
        startY: e.clientY,
        origLeft: (rect.left - boardRect.left) / zoom,
        origTop: (rect.top - boardRect.top) / zoom,
        origW: note.offsetWidth,
        origH: note.offsetHeight
      };

      note.classList.add(resizing ? 'is-resizing' : 'is-dragging');
      note.setPointerCapture(e.pointerId);
      e.preventDefault();
    });

    board.addEventListener('pointermove', function (e) {
      if (!session || e.pointerId !== session.pointerId) return;
      var dx = (e.clientX - session.startX) / zoom;
      var dy = (e.clientY - session.startY) / zoom;
      var note = session.note;

      if (session.resizing) {
        var w = Math.max(180, session.origW + dx);
        var h = Math.max(120, session.origH + dy);
        note.style.width = w + 'px';
        note.style.height = h + 'px';
        var body = note.querySelector('.sn-body');
        if (body) body.rows = Math.max(2, Math.round(h / 20));
      } else {
        var left = Math.max(0, session.origLeft + dx);
        var top = Math.max(0, session.origTop + dy);
        note.style.left = left + 'px';
        note.style.top = top + 'px';
      }
      fitBoard();
    });

    function endDrag(e) {
      if (!session || (e && e.pointerId !== session.pointerId)) return;
      var note = session.note;
      var resizing = session.resizing;
      note.classList.remove('is-dragging', 'is-resizing');

      if (resizing) {
        updateNote(note.dataset.id, {
          height: Math.round(note.offsetHeight),
          width: Math.round(note.offsetWidth)
        });
      } else {
        updateNote(note.dataset.id, {
          x_pos: Math.round(parseFloat(note.style.left) || 0),
          y_pos: Math.round(parseFloat(note.style.top) || 0),
          title: (note.querySelector('.sn-title') || {}).value,
          content: (note.querySelector('.sn-body') || {}).value
        });
      }
      fitBoard();
      session = null;
    }

    board.addEventListener('pointerup', endDrag);
    board.addEventListener('pointercancel', endDrag);

    setZoom(1);
    syncEmpty();
    fitBoard();
    window.addEventListener('resize', fitBoard);
  });
})();
