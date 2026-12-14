/* =========================================================================
   SETTINGS WORKSPACE  —  pos_settings#edit
   =========================================================================

   Behaviour for the System Settings screen. Everything here is additive: the
   form posts exactly the fields it always did, to the same action, and the
   page still works with this file absent (the panes are plain sections, the
   toggles plain checkboxes, the file inputs plain file inputs).

   What it does NOT do is as important as what it does:
     * it never rewrites a field name or value before submit,
     * it never blocks submit — the JSON check is advisory, because the
       server's own parse is the authority, and
     * the section rail is driven by crm_scaffold.js's tab machinery, not a
       second implementation of it.

   Loaded only on this page (see layouts/application.html.erb).
   ========================================================================= */
(function () {
  'use strict';

  var ROOT_SEL = '.settings-ws';

  function $(sel, root) { return (root || document).querySelector(sel); }
  function $$(sel, root) {
    return Array.prototype.slice.call((root || document).querySelectorAll(sel));
  }

  /* --- Unsaved-changes tracking -------------------------------------------
     The bar starts clean and turns dirty on the first real edit. "Real" is
     compared against the value the field was SERVED with, so typing a
     character and deleting it again returns the page to clean rather than
     leaving a permanent warning. */
  function initDirty(form) {
    var bar = $('.settings-bar');
    if (!bar || !form) return;

    var submit = $('.settings-save', bar);
    var reset = $('.settings-reset', bar);
    var label = $('.settings-bar-label', bar);
    var cleanLabel = label ? label.textContent : '';

    // The baseline. Files are excluded: an <input type=file> cannot be given a
    // value programmatically, so it is tracked as a simple "has files" flag.
    var fields = $$('input, select, textarea', form).filter(function (el) {
      return el.name && el.type !== 'hidden' && el.type !== 'submit';
    });
    var baseline = fields.map(readValue);

    function readValue(el) {
      if (el.type === 'file') return el.files && el.files.length ? 'files' : '';
      if (el.type === 'checkbox' || el.type === 'radio') return el.checked ? '1' : '0';
      return el.value;
    }

    function dirtyCount() {
      var n = 0;
      for (var i = 0; i < fields.length; i++) {
        if (readValue(fields[i]) !== baseline[i]) n++;
      }
      return n;
    }

    function paint() {
      var n = dirtyCount();
      bar.classList.toggle('is-dirty', n > 0);
      if (submit) submit.disabled = n === 0;
      if (reset) reset.hidden = n === 0;
      if (label) {
        label.textContent = n === 0
          ? cleanLabel
          : (n === 1 ? '1 unsaved change' : n + ' unsaved changes');
      }
    }

    form.addEventListener('input', paint);
    form.addEventListener('change', paint);

    // Reset returns every field to what the server sent, without a round trip.
    if (reset) {
      reset.addEventListener('click', function () {
        fields.forEach(function (el, i) {
          if (el.type === 'file') { el.value = ''; return; }
          if (el.type === 'checkbox' || el.type === 'radio') {
            el.checked = baseline[i] === '1';
          } else if (el.value !== baseline[i]) {
            el.value = baseline[i];
          }
          el.dispatchEvent(new Event('change', { bubbles: true }));
        });
        paint();
      });
    }

    // Submitting is not "leaving with unsaved changes".
    var submitting = false;
    form.addEventListener('submit', function () { submitting = true; });
    window.addEventListener('beforeunload', function (e) {
      if (submitting || !dirtyCount()) return;
      e.preventDefault();
      // Required by Chrome; the string itself is not shown any more.
      e.returnValue = '';
    });

    paint();
  }

  /* --- Section search -----------------------------------------------------
     Filters the rail to sections that contain a match and rings the matching
     fields. Matching is over each field's label text plus its own name, so
     "invoice" finds Invoice note, and "margin" finds all four PDF margins. */
  function initSearch(root) {
    var input = $('.settings-search input', root);
    if (!input) return;

    var empty = $('.settings-search-empty', root);
    var tabs = $$('.settings-nav .crm-tab', root);

    // One index entry per searchable field group.
    var entries = $$('[data-settings-field]', root).map(function (el) {
      var label = el.querySelector('label');
      var control = el.querySelector('input, select, textarea');
      var pane = el.closest('[data-crm-pane]');
      return {
        el: el,
        pane: pane ? pane.getAttribute('data-crm-pane') : null,
        text: [
          el.getAttribute('data-settings-field') || '',
          label ? label.textContent : '',
          control ? (control.getAttribute('name') || '') : ''
        ].join(' ').toLowerCase().replace(/[_\[\]]+/g, ' ')
      };
    });

    function clear() {
      entries.forEach(function (e) { e.el.classList.remove('settings-hit'); });
      tabs.forEach(function (t) { t.hidden = false; });
      if (empty) empty.hidden = true;
    }

    input.addEventListener('input', function () {
      var q = input.value.trim().toLowerCase();
      clear();
      if (q.length < 2) return;

      var panes = {};
      entries.forEach(function (e) {
        if (e.text.indexOf(q) === -1) return;
        e.el.classList.add('settings-hit');
        if (e.pane) panes[e.pane] = true;
      });

      var any = false;
      tabs.forEach(function (t) {
        var name = t.getAttribute('data-crm-tab');
        var on = !!panes[name];
        t.hidden = !on;
        if (on) any = true;
      });
      if (empty) empty.hidden = any;

      // Jump to the first section that matched, so a search is one action.
      if (any) {
        var first = tabs.filter(function (t) { return !t.hidden; })[0];
        var box = first && first.closest('[data-crm-tabs]');
        if (first && box && box.crmActivateTab) {
          box.crmActivateTab(first.getAttribute('data-crm-tab'), true);
        }
      }
    });

    // Escape clears the filter and restores every section.
    input.addEventListener('keydown', function (e) {
      if (e.key !== 'Escape') return;
      input.value = '';
      clear();
    });
  }

  /* --- Progressive disclosure --------------------------------------------
     [data-settings-reveal="<id>"] is shown only while the checkbox with that
     id is checked. The fields inside stay in the DOM and keep posting, so a
     configured-then-disabled SMS account is not silently wiped. */
  function initReveal(root) {
    $$('[data-settings-reveal]', root).forEach(function (box) {
      var src = document.getElementById(box.getAttribute('data-settings-reveal'));
      if (!src) return;
      function sync() { box.hidden = !src.checked; }
      src.addEventListener('change', sync);
      sync();
    });
  }

  /* --- Filenames for the hidden file inputs -------------------------------
     The native input is visually hidden behind a styled label, which means the
     browser's own "2 files selected" text is hidden with it. Put it back. */
  function initFileNames(root) {
    $$('input[type="file"].settings-file-native', root).forEach(function (input) {
      var list = document.getElementById(input.id + '-names');

      // The frame this input feeds, if it has one (the company logo). Showing
      // the picked file straight away matters here: the upload only happens on
      // Save, so without this the frame keeps saying "No logo" while the row
      // underneath names a file the user just chose.
      var field = input.closest('.settings-logo-field');
      var frame = field && field.querySelector('.settings-logo-frame');

      input.addEventListener('change', function () {
        var files = Array.prototype.slice.call(input.files || []);

        if (list) {
          list.innerHTML = '';
          files.forEach(function (file) {
            var row = document.createElement('div');
            row.className = 'settings-file-row';
            var icon = document.createElement('i');
            icon.className = 'fas fa-paperclip';
            var name = document.createElement('span');
            name.textContent = file.name;
            row.appendChild(icon);
            row.appendChild(name);
            list.appendChild(row);
          });
        }

        if (!frame) return;

        // Remember what the frame held so clearing the picker can restore it.
        if (frame.dataset.original === undefined) {
          frame.dataset.original = frame.innerHTML;
        }
        if (!files.length) {
          frame.innerHTML = frame.dataset.original;
          paintPreviewLogo(root, null);
          return;
        }

        var file = files[0];
        if (!/^image\//.test(file.type)) return;
        var url = URL.createObjectURL(file);
        frame.innerHTML = '';
        var img = document.createElement('img');
        img.alt = file.name;
        // Only revoke once the browser has decoded it, or the src goes dead.
        img.onload = function () { URL.revokeObjectURL(url); };
        img.src = url;
        frame.appendChild(img);

        // The document preview draws the same logo, so keep the two in step.
        paintPreviewLogo(root, file);
      });
    });
  }

  /* Mirror the chosen logo into the miniature document preview. Passing null
     restores whatever the server rendered there. */
  function paintPreviewLogo(root, file) {
    var box = $('.settings-sheet-logo', root);
    if (!box) return;
    if (box.dataset.original === undefined) box.dataset.original = box.innerHTML;

    if (!file) { box.innerHTML = box.dataset.original; return; }

    var url = URL.createObjectURL(file);
    box.innerHTML = '';
    var img = document.createElement('img');
    img.alt = '';
    img.onload = function () { URL.revokeObjectURL(url); };
    img.src = url;
    box.appendChild(img);
  }

  /* --- Advisory JSON validation -------------------------------------------
     extra_settings, qr_links, sms_templates and custom_pagination are stored
     as JSON columns. The controller parses them with eval, which accepts Ruby
     hash-rocket syntax ({"a"=>["b"]}) that JSON.parse rejects — so a plain
     JSON.parse would call the app's own stored values invalid.

     This normalises => to : before parsing, and only ever reports. It cannot
     block submit: the server is the authority on what it accepts. */
  function initJsonValidate(root) {
    $$('textarea[data-settings-json]', root).forEach(function (area) {
      var status = document.getElementById(area.id + '-status');
      if (!status) return;

      function check() {
        var raw = area.value.trim();
        if (!raw) {
          status.setAttribute('data-state', 'idle');
          area.classList.remove('is-bad');
          return;
        }
        // Ruby hash rockets and single quotes are both valid in what the
        // server evals; convert them for the parse only.
        var probe = raw.replace(/=>/g, ':').replace(/'/g, '"');
        var ok = true;
        try { JSON.parse(probe); } catch (e) { ok = false; }

        area.classList.toggle('is-bad', !ok);
        status.setAttribute('data-state', ok ? 'ok' : 'bad');
        status.textContent = ok
          ? 'Valid structure'
          : 'Check the syntax — brackets, quotes and commas must balance.';
      }

      area.addEventListener('blur', check);
      area.addEventListener('input', function () {
        // Clear a stale error while the user is mid-edit; re-check on blur.
        if (area.classList.contains('is-bad')) {
          area.classList.remove('is-bad');
          status.setAttribute('data-state', 'idle');
        }
      });
      check();
    });
  }

  /* --- NTN / GST format hints ---------------------------------------------
     Advisory only, and only once the field has something in it. Pakistani NTN
     is 7 digits (older) or 13 for a CNIC-based one; GST/STRN is 13. Neither
     is enforced server-side, so this never blocks — it only warns. */
  function initFormatHints(root) {
    $$('[data-settings-format]', root).forEach(function (field) {
      var control = field.querySelector('input, textarea');
      var note = field.querySelector('.settings-note');
      if (!control || !note) return;

      var kind = field.getAttribute('data-settings-format');

      function check() {
        var raw = control.value.trim();
        if (!raw) { note.setAttribute('data-state', 'idle'); return; }
        var digits = raw.replace(/[^0-9]/g, '');
        var ok = kind === 'ntn'
          ? (digits.length === 7 || digits.length === 13)
          : digits.length === 13;
        note.setAttribute('data-state', ok ? 'ok' : 'bad');
        note.textContent = ok
          ? 'Format looks correct'
          : (kind === 'ntn'
              ? 'Expected 7 digits, or 13 for a CNIC-based NTN'
              : 'Expected 13 digits');
      }

      control.addEventListener('blur', check);
      control.addEventListener('input', function () {
        if (note.getAttribute('data-state') === 'bad') {
          note.setAttribute('data-state', 'idle');
        }
      });
      check();
    });
  }

  /* --- Live document preview ----------------------------------------------
     Redraws the miniature page from the same numbers the PDF generator reads.
     The sheet is drawn at a fixed pixel width and every value is scaled to it,
     so the proportions on screen match the proportions on paper.

     The stored margins/heights are unitless in the schema (strings and ints)
     and are treated by the PDF layer as points, which is what the reference
     page below assumes. Nothing here writes to a field; it only reads. */
  function initPreview(root) {
    var stage = $('.settings-preview', root);
    if (!stage) return;

    var sheet = $('.settings-sheet', stage);
    var inner = $('.settings-sheet-inner', stage);
    var header = $('.settings-sheet-header', stage);
    var logo = $('.settings-sheet-logo', stage);
    var title = $('.settings-sheet-title', stage);
    var body = $('.settings-sheet-body', stage);
    var foot = $('.settings-sheet-foot', stage);
    var meta = $('.settings-preview-meta', stage);
    var legend = $('.settings-preview-legend', stage);
    if (!sheet || !inner) return;

    // Rails emits a hidden "0" companion BEFORE each checkbox, under the same
    // name, so a plain querySelector for [name$="[header]"] returns the hidden
    // input — whose .checked is always false. Prefer a real checkbox when one
    // exists under the name, and fall back to whatever else matches.
    function field(name) {
      var sel = '[name$="[' + name + ']"]';
      return root.querySelector('input[type="checkbox"]' + sel) ||
             root.querySelector(sel);
    }
    function num(name, fallback) {
      var el = field(name);
      if (!el) return fallback;
      var v = parseFloat(el.value);
      return isNaN(v) ? fallback : v;
    }
    function str(name, fallback) {
      var el = field(name);
      if (!el || !el.value) return fallback;
      return el.value;
    }

    // Page sizes in points, the unit the margins are stored in.
    var PAGES = {
      A4:     { w: 595, h: 842 },
      A5:     { w: 420, h: 595 },
      A3:     { w: 842, h: 1191 },
      LETTER: { w: 612, h: 792 },
      LEGAL:  { w: 612, h: 1008 }
    };

    function pageFor(value) {
      var key = String(value || 'A4').trim().toUpperCase();
      // The column is a free-text string; anything unrecognised (including a
      // custom line count) falls back to A4 rather than breaking the drawing.
      return PAGES[key] ? { key: key, dims: PAGES[key] } : { key: 'A4', dims: PAGES.A4 };
    }

    function draw() {
      var page = pageFor(str('purchase_sale_detail_show_page_size', 'A4'));
      var pw = page.dims.w, ph = page.dims.h;

      // The sheet's on-screen width drives everything else.
      var sheetW = sheet.clientWidth || 224;
      var scale = sheetW / pw;
      sheet.style.height = Math.round(ph * scale) + 'px';

      var mt = Math.max(0, num('pdf_margin_top', 0));
      var mr = Math.max(0, num('pdf_margin_right', 0));
      var mb = Math.max(0, num('pdf_margin_bottom', 0));
      var ml = Math.max(0, num('pdf_margin_left', 0));

      inner.style.top = (mt * scale) + 'px';
      inner.style.right = (mr * scale) + 'px';
      inner.style.bottom = (mb * scale) + 'px';
      inner.style.left = (ml * scale) + 'px';

      // Header band.
      var showHeader = !!(field('header') && field('header').checked);
      var hh = Math.max(0, num('header_hieght', 50));
      header.hidden = !showHeader;
      header.style.height = (hh * scale) + 'px';
      header.style.paddingBottom = (Math.max(0, num('title_padding', 0)) * scale) + 'px';

      // Logo box, and where it sits relative to the title.
      var placement = str('header_logo_placement', 'logo_disable_text_center');
      var lw = Math.max(0, num('logo_width', 200));
      var lh = Math.max(0, num('logo_hieght', 200));

      var logoOn = placement === 'img-left-text-center' ||
                   placement === 'img-right-text-center' ||
                   placement === 'logo_center_text_disable';
      var textOn = placement !== 'logo_center_text_disable';

      logo.hidden = !logoOn;
      title.hidden = !textOn;
      // The logo is clamped to the header band, the way the PDF clips it.
      logo.style.width = Math.max(2, Math.min(lw * scale, sheetW)) + 'px';
      logo.style.height = Math.max(2, Math.min(lh * scale, hh * scale)) + 'px';

      header.setAttribute('data-align',
        placement === 'img-right-text-center' ? 'right'
          : placement === 'img-left-text-center' ? 'left'
            : 'center');

      // Footer band.
      var showFooter = !!(field('footer') && field('footer').checked);
      foot.hidden = !showFooter;
      foot.setAttribute('data-align', str('footer_address_placement', 'center'));

      // Body rules: as many as the remaining height allows, so a taller header
      // or bigger margins visibly cost content space.
      if (body) {
        var innerH = (ph - mt - mb) * scale;
        var used = (showHeader ? hh * scale : 0) + (showFooter ? 10 : 0);
        var rows = Math.max(0, Math.floor((innerH - used - 6) / 5));
        rows = Math.min(rows, 40);
        if (body.childElementCount !== rows) {
          body.innerHTML = '';
          for (var i = 0; i < rows; i++) body.appendChild(document.createElement('span'));
        }
      }

      if (meta) meta.textContent = page.key + ' · ' + pw + ' × ' + ph + ' pt';
      if (legend) {
        legend.innerHTML = '';
        [
          ['Margins', mt + ' / ' + mr + ' / ' + mb + ' / ' + ml],
          ['Header', showHeader ? hh + ' pt' : 'Hidden'],
          ['Logo', logoOn ? Math.round(lw) + ' × ' + Math.round(lh) : 'Hidden']
        ].forEach(function (pair) {
          var span = document.createElement('span');
          span.appendChild(document.createTextNode(pair[0] + ' '));
          var b = document.createElement('b');
          b.textContent = pair[1];
          span.appendChild(b);
          legend.appendChild(span);
        });
      }
    }

    // Any change inside the form can affect the drawing; redrawing is cheap.
    var form = root.closest('form') || root;
    form.addEventListener('input', draw);
    form.addEventListener('change', draw);
    window.addEventListener('resize', draw);

    // The pane starts hidden, so clientWidth is 0 until it is first shown.
    var tabsBox = $('[data-crm-tabs]', root) || root.querySelector('[data-crm-tabs]');
    if (tabsBox) {
      $$('button[data-crm-tab]', tabsBox).forEach(function (btn) {
        btn.addEventListener('click', function () { window.setTimeout(draw, 0); });
      });
    }

    draw();
  }

  /* --- Cross-pane links ----------------------------------------------------
     [data-settings-goto="<pane>"] opens another pane in place. A ?section=
     link would reload the page and throw away unsaved edits. */
  function initGoto(root) {
    var box = root.matches('[data-crm-tabs]') ? root : $('[data-crm-tabs]', root);
    root.addEventListener('click', function (e) {
      var btn = e.target.closest('[data-settings-goto]');
      if (!btn || !box || !box.crmActivateTab) return;
      e.preventDefault();
      box.crmActivateTab(btn.getAttribute('data-settings-goto'), true);
      window.scrollTo({ top: 0, behavior: 'smooth' });
    });
  }

  /* --- Brand identity -------------------------------------------------------
     The Branding pane's colour controls and its live preview. Reads fields
     from several panes (they are all one form) and never writes to any field
     except the brand colour hex box, which the swatches and picker fill. */
  var HEX = /^#[0-9a-f]{6}$/i;

  // Same rule as PosSetting#brand_on_color: whichever of white / ink has the
  // higher WCAG contrast against the colour.
  function onColor(hex) {
    var c = [1, 3, 5].map(function (i) {
      var v = parseInt(hex.substr(i, 2), 16) / 255;
      return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
    });
    var lum = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
    return (1.05 / (lum + 0.05)) >= ((lum + 0.05) / 0.05) ? '#ffffff' : '#0f172a';
  }

  // Same rule as PosSetting#brand_initials.
  function initials(name) {
    var words = String(name || '').match(/[\p{L}\p{N}]+/gu) || [];
    var s = words.length > 1 ? words[0][0] + words[1][0] : (words[0] || '').slice(0, 2);
    return (s || '?').toUpperCase();
  }

  // Mirrors the monogram favicon in layouts/application.html.erb.
  function monogramSvg(text, bg, fg) {
    var ns = 'http://www.w3.org/2000/svg';
    var svg = document.createElementNS(ns, 'svg');
    svg.setAttribute('viewBox', '0 0 32 32');
    var rect = document.createElementNS(ns, 'rect');
    rect.setAttribute('width', '32'); rect.setAttribute('height', '32');
    rect.setAttribute('rx', '7'); rect.setAttribute('fill', bg);
    var t = document.createElementNS(ns, 'text');
    t.setAttribute('x', '16'); t.setAttribute('y', '21.5');
    t.setAttribute('text-anchor', 'middle');
    t.setAttribute('font-family', 'Inter, Arial, sans-serif');
    t.setAttribute('font-size', text.length > 1 ? '14' : '18');
    t.setAttribute('font-weight', '800'); t.setAttribute('fill', fg);
    t.textContent = text;
    svg.appendChild(rect); svg.appendChild(t);
    return svg;
  }

  /* Live colour scheme. The same palette PosSetting#brand_theme derives —
     keep the two in step — written as the --brand-* variables, plus the token
     mapping from <template id="brand-theme-map">, into a <style> of its own.
     The saved theme (<style id="brand-theme">, rendered by the layout) is
     switched off while a different colour is being previewed and restored
     when the pick returns to it, so Discard puts the page back exactly. */
  var DARK_CARD = [20, 29, 51]; // #141d33, PosSetting::DARK_CARD

  function hexRgb(hex) {
    return [1, 3, 5].map(function (i) { return parseInt(hex.substr(i, 2), 16); });
  }
  function rgbHex(rgb) {
    return '#' + rgb.map(function (v) {
      var s = Math.max(0, Math.min(255, Math.round(v))).toString(16);
      return s.length === 1 ? '0' + s : s;
    }).join('');
  }
  function mixRgb(a, b, t) {
    return a.map(function (v, i) { return v + (b[i] - v) * t; });
  }
  function lum(rgb) {
    var c = rgb.map(function (v) {
      v = v / 255;
      return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
    });
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
  }
  function contrastRgb(a, b) {
    var la = lum(a), lb = lum(b);
    return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
  }

  function brandValuesCss(hex) {
    var WHITE = [255, 255, 255], BLACK = [0, 0, 0];
    var light = hexRgb(hex), dark = hexRgb(hex);
    while (contrastRgb(light, WHITE) < 4.5) light = mixRgb(light, BLACK, 0.06);
    while (contrastRgb(dark, DARK_CARD) < 4.5) dark = mixRgb(dark, WHITE, 0.06);

    function block(accent, a400, soft, gradFrom, gradAccentFrom) {
      return '--brand-accent:' + accent + ';--brand-accent-400:' + a400 +
        ';--brand-accent-soft:' + soft +
        ';--brand-grad:linear-gradient(135deg,' + gradFrom + ' 0%,' + accent + ' 100%)' +
        ';--brand-grad-accent:linear-gradient(135deg,' + gradAccentFrom + ' 0%,' + a400 + ' 100%);';
    }
    var l = rgbHex(light);
    var lb = block(l, rgbHex(mixRgb(light, WHITE, 0.2)), rgbHex(mixRgb(light, WHITE, 0.93)),
                   rgbHex(mixRgb(light, BLACK, 0.45)), l);
    var d = rgbHex(dark);
    var dGrad = rgbHex(mixRgb(dark, BLACK, 0.3));
    var db = block(d, rgbHex(mixRgb(dark, WHITE, 0.25)),
                   'rgba(' + dark.map(Math.round).join(', ') + ', 0.14)', dGrad, dGrad);
    return ':root{' + lb + '}:root[data-theme="dark"]{' + db + '}' +
      '@media (prefers-color-scheme: dark){:root:not([data-theme="light"]){' + db + '}}';
  }

  function makeBrandThemer(servedHex) {
    var applied = servedHex;
    return function apply(hex) {
      if (hex === applied) return;
      applied = hex;
      var saved = document.getElementById('brand-theme');
      var live = document.getElementById('brand-theme-live');
      var tpl = document.getElementById('brand-theme-map');

      // Back to what the server rendered: drop the preview, re-enable saved.
      if (hex === servedHex) {
        if (live) live.remove();
        if (saved) saved.media = 'all';
        return;
      }
      if (saved) saved.media = 'not all';
      if (!hex) { if (live) live.remove(); return; }   // preview the app default
      if (!tpl) return;
      if (!live) {
        live = document.createElement('style');
        live.id = 'brand-theme-live';
        document.head.appendChild(live);
      }
      live.textContent = brandValuesCss(hex) + tpl.content.textContent;
    };
  }

  function initBrand(root) {
    var box = $('[data-settings-brand]', root);
    if (!box) return;

    function field(name) {
      var sel = '[name$="[' + name + ']"]';
      return root.querySelector('input[type="checkbox"]' + sel) || root.querySelector(sel);
    }
    function val(name) {
      var el = field(name);
      return el ? String(el.value || '').trim() : '';
    }

    var hexInput  = $('#settings-brand-color', box);
    var picker    = $('[data-brand-picker]', box);
    var swatches  = $$('[data-brand-swatch]', box);
    var tagInput  = $('#settings-brand-tagline', box);
    var count     = $('[data-brand-count]', box);
    var logoInput = $('#pos_setting_logo_images', box);

    var mark      = $('[data-bp-mark]', box);
    var markLogo  = $('[data-bp-logo]', box);
    var markInit  = $('[data-bp-initials]', box);
    var nameOut   = $('[data-bp-name]', box);
    var tagOut    = $('[data-bp-tagline]', box);
    var favicon   = $('[data-bp-favicon]', box);
    var titleOut  = $('[data-bp-title]', box);
    var docHead   = $('[data-bp-doc-head]', box);
    var docLogo   = $('[data-bp-doc-logo]', box);
    var docName   = $('[data-bp-doc-name]', box);
    var contact   = $('[data-bp-contact]', box);
    var placeWarn = $('[data-brand-placement-warn]', box);
    var headWarn  = $('[data-brand-header-warn]', box);

    // The logo the server rendered, and the one picked but not yet saved.
    var savedImg = markLogo && markLogo.querySelector('img');
    var savedSrc = savedImg ? savedImg.currentSrc || savedImg.src : null;
    var pickedSrc = null;

    if (logoInput) {
      logoInput.addEventListener('change', function () {
        var file = logoInput.files && logoInput.files[0];
        // Not revoked: the same URL is drawn in three places, and redrawn.
        pickedSrc = file && /^image\//.test(file.type) ? URL.createObjectURL(file) : null;
        draw();
      });
    }

    function img(src) {
      var el = document.createElement('img');
      el.alt = ''; el.src = src;
      return el;
    }
    function put(target, node) {
      if (!target) return;
      target.innerHTML = '';
      if (node) target.appendChild(node);
    }

    /* Colour controls: the hex box is the only one that posts. */
    function color() {
      var v = hexInput ? hexInput.value.trim().toLowerCase() : '';
      return HEX.test(v) ? v : null;
    }
    function setColor(v) {
      if (!hexInput) return;
      hexInput.value = v;
      // Both events: 'input' redraws, 'change' is what initDirty listens to.
      hexInput.dispatchEvent(new Event('input', { bubbles: true }));
      hexInput.dispatchEvent(new Event('change', { bubbles: true }));
    }
    var applyTheme = makeBrandThemer(color());

    swatches.forEach(function (sw) {
      var hex = sw.getAttribute('data-brand-swatch');
      if (hex) sw.style.setProperty('--swatch-on', onColor(hex));
      sw.addEventListener('click', function () { setColor(hex); });
    });
    if (picker) {
      picker.addEventListener('input', function () { setColor(picker.value); });
    }
    if (hexInput) {
      // Accept "2563eb" as well as "#2563eb" on the way out of the box.
      hexInput.addEventListener('blur', function () {
        var v = hexInput.value.trim();
        if (/^[0-9a-f]{6}$/i.test(v)) setColor('#' + v.toLowerCase());
      });
    }

    function draw() {
      var c = color();
      var logoSrc = pickedSrc || savedSrc;
      var brandName = val('display_name') || val('name') || 'Your company';
      var tagline = tagInput ? tagInput.value.trim() : '';

      // Colour controls reflect the box, whichever control changed it.
      var typed = hexInput ? hexInput.value.trim() : '';
      swatches.forEach(function (sw) {
        var hex = sw.getAttribute('data-brand-swatch');
        // "App default" means an empty box, not merely an invalid one.
        var on = hex ? hex === c : !typed;
        sw.classList.toggle('is-on', on);
        sw.setAttribute('aria-pressed', on ? 'true' : 'false');
      });
      if (picker && c) picker.value = c;
      if (hexInput) hexInput.classList.toggle('is-invalid', !!typed && !c);
      // A half-typed hex leaves the scheme on the last valid colour.
      if (c || !typed) applyTheme(c);
      // The topbar monogram is inline-styled by the server; follow the pick.
      var navMark = document.querySelector('[data-brand-monogram]');
      if (navMark && c) {
        navMark.style.background = c;
        navMark.style.color = onColor(c);
      }

      if (count && tagInput) {
        count.textContent = tagline ? '(' + tagline.length + '/' + tagInput.maxLength + ')' : '';
      }

      // App header mark: logo, else monogram in the brand colour, else cube.
      var mode = logoSrc ? 'logo' : (c ? 'color' : 'cube');
      if (mark) {
        mark.setAttribute('data-mode', mode);
        if (c) {
          mark.style.setProperty('--bp-color', c);
          mark.style.setProperty('--bp-on', onColor(c));
        }
      }
      if (markLogo && logoSrc && (!markLogo.firstChild || markLogo.firstChild.src !== logoSrc)) {
        put(markLogo, img(logoSrc));
      }
      if (markInit) markInit.textContent = initials(brandName);
      if (nameOut) nameOut.textContent = brandName;
      if (tagOut) tagOut.textContent = tagline;

      // Browser tab.
      if (favicon) {
        if (logoSrc) put(favicon, img(logoSrc));
        else if (c) put(favicon, monogramSvg(initials(brandName), c, onColor(c)));
        else put(favicon, img(box.getAttribute('data-app-icon')));
      }
      if (titleOut) titleOut.textContent = brandName;

      // Invoice header: the two switches every PDF layout checks.
      var headerOn = !!(field('header') && field('header').checked);
      var placement = val('header_logo_placement') || 'logo_disable_text_center';
      var logoPrints = placement !== 'logo_disable_text_center';
      var textPrints = placement !== 'logo_center_text_disable';

      if (docHead) {
        docHead.hidden = !headerOn;
        docHead.setAttribute('data-align',
          placement === 'img-left-text-center' ? 'left'
            : placement === 'img-right-text-center' ? 'right' : 'center');
      }
      if (docLogo) {
        docLogo.hidden = !logoPrints;
        docLogo.classList.toggle('is-empty', !logoSrc);
        if (logoSrc) {
          if (!docLogo.firstChild || docLogo.firstChild.src !== logoSrc) put(docLogo, img(logoSrc));
        } else {
          put(docLogo, null);
        }
      }
      if (docName) {
        docName.hidden = !textPrints;
        docName.textContent = brandName;
      }
      if (contact) {
        contact.textContent = headerOn
          ? [val('address'), val('phone'), val('website')].filter(Boolean).join('  ·  ')
          : '';
      }

      if (placeWarn) placeWarn.hidden = !(headerOn && logoSrc && !logoPrints);
      if (headWarn) headWarn.hidden = headerOn;
    }

    var form = root.closest('form') || root;
    form.addEventListener('input', draw);
    form.addEventListener('change', draw);
    draw();
  }

  function init() {
    var root = $(ROOT_SEL);
    if (!root) return;
    var form = root.closest('form');

    initGoto(root);
    initBrand(root);
    initDirty(form);
    initSearch(root);
    initReveal(root);
    initFileNames(root);
    initJsonValidate(root);
    initFormatHints(root);
    initPreview(root);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
