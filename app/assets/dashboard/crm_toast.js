// The app's toast: window.crmToast(message, kind, opts), kind 'ok' | 'bad' | 'info'.
//
// Lifted out of crm_scaffold.js, which loads only on the Tailwind shell, so the
// Bootstrap-shell pages (the order forms among them) fell back to
// window.alert() for the same messages the invoice screens raised as toasts.
// The layout loads this on both shells, before crm_scaffold.js; its styles
// (.crm-toast, shared/crm_components.css) are in both shells' Tailwind builds.
//
// CRUD feedback was an in-flow #crm-flash <p>: it pushed the page down when a
// message arrived, stayed until the next navigation, scrolled away with the
// content, and fell back to window.alert() on the ~50 pages that never
// declared the element. One fixed stack instead, created on demand so no page
// has to opt in.
(function () {
  'use strict';
  if (typeof window.crmToast === 'function') return;

  var TOAST_MS = 4200;

  function toastHost() {
    var host = document.getElementById('crm-toasts');
    if (!host) {
      host = document.createElement('div');
      host.id = 'crm-toasts';
      host.className = 'crm-toasts';
      // Announce politely: a toast reports the result of something the user
      // just did, so it should not interrupt what a screen reader is saying.
      host.setAttribute('aria-live', 'polite');
      host.setAttribute('aria-atomic', 'false');
      document.body.appendChild(host);
    }
    return host;
  }

  function dismissToast(el) {
    if (!el || el.dataset.leaving === '1') return;
    el.dataset.leaving = '1';
    el.classList.add('is-leaving');
    // Fall back to a timer if the animation never fires (reduced motion, or a
    // background tab where animationend can be withheld).
    var done = function () { if (el.parentNode) el.parentNode.removeChild(el); };
    var t = setTimeout(done, 400);
    el.addEventListener('animationend', function () { clearTimeout(t); done(); });
  }

  function toast(message, kind, opts) {
    if (!message) return null;
    opts = opts || {};
    var host = toastHost();

    var el = document.createElement('div');
    el.className = 'crm-toast crm-toast--' + (kind || 'info');
    el.setAttribute('role', kind === 'bad' ? 'alert' : 'status');

    // The Font Awesome 5 names: the Bootstrap shell loads FA 5, which has no
    // fa-circle-*, and FA 6 (the Tailwind shell) still answers to these.
    var icon = document.createElement('i');
    icon.className = 'crm-toast-icon fas ' + (
      kind === 'ok' ? 'fa-check-circle' :
      kind === 'bad' ? 'fa-exclamation-circle' : 'fa-info-circle'
    );
    icon.setAttribute('aria-hidden', 'true');

    var text = document.createElement('span');
    text.className = 'crm-toast-text';
    text.textContent = message;

    var x = document.createElement('button');
    x.type = 'button';
    x.className = 'crm-toast-x';
    x.setAttribute('aria-label', 'Dismiss');
    x.innerHTML = '&times;';
    x.addEventListener('click', function () { dismissToast(el); });

    el.appendChild(icon);
    el.appendChild(text);
    el.appendChild(x);
    host.appendChild(el);

    // An error stays until dismissed: it usually names something the user has
    // to read and act on, and it is the one case where a timer loses content.
    var life = opts.duration != null ? opts.duration : (kind === 'bad' ? 0 : TOAST_MS);
    if (life > 0) {
      var timer = setTimeout(function () { dismissToast(el); }, life);
      // Hovering or focusing means they are still reading it.
      el.addEventListener('mouseenter', function () { clearTimeout(timer); });
      el.addEventListener('focusin', function () { clearTimeout(timer); });
      el.addEventListener('mouseleave', function () {
        timer = setTimeout(function () { dismissToast(el); }, 1500);
      });
    }
    return el;
  }

  window.crmToast = toast;
})();
