/*
  Sale deal form behaviour for the Tailwind shell.
  ===============================================

  The two sale deal forms (sale_deals#new / #edit, _form_fresh_sale and
  _form_resale) carried two pieces of jQuery that only ever reached the
  BOOTSTRAP shell:

    1. app/assets/javascripts/sale_deals.js — a `keyup` handler on
       #total-field / #received-field / #rebate-own-field that wrote the
       running balance into #balance-field. That file reaches a page only
       through application.js's `require_tree .`, which this shell does not
       load.

    2. An inline <script> in each partial: a $.ajax POST to
       /sale_deals/check_ms_no (and, on the fresh-sale form,
       /sale_deals/check_form_no) fired on submit, warning the user before
       saving a deal whose MS # or Form # already exists.

  Neither survives the move: jQuery is absent here, and dashboard_compat.js
  cannot stand in — the originals use $(...).submit(), .unbind('submit') and
  $.ajax, and the duplicate check depends on being able to re-submit the form
  after unbinding its own handler.

  This is that behaviour ported to vanilla DOM. It is a PORT: the arithmetic,
  the endpoints, the payloads and the confirm() wording are the same, so a
  deal saved from either shell behaves identically.

  Two bugs in the original are fixed rather than reproduced, because on this
  shell they are visible where they were not before:

    * the balance used parseInt() on three fields and did no NaN guard, so an
      empty Rebate/Own box — the default state — made the whole expression NaN
      and the Remaining Balance field read "NaN" as soon as you typed a price.
      Amounts here are decimal, so this uses parseFloat with a 0 fallback.
    * the handler was bound to `keyup` only, so picking a value with the number
      input's spinner, pasting, or autofill left the balance stale. It listens
      for `input` and `change` now.

  Guarded so it is inert unless a sale deal form is on the page.
*/
(function () {
  'use strict';

  var form = document.querySelector('[data-sale-deal-form]');
  if (!form) return;

  // --- running balance -----------------------------------------------------
  // Booking Price + Rebate/Own - Received Amount, the formula from
  // sale_deals.js, unchanged.
  var total    = document.getElementById('total-field');
  var rebate   = document.getElementById('rebate-own-field');
  var received = document.getElementById('received-field');
  var balance  = document.getElementById('balance-field');

  function num(el) {
    if (!el) return 0;
    var n = parseFloat(el.value);
    return isNaN(n) ? 0 : n;
  }

  function recalc() {
    if (!balance) return;
    var value = (num(total) + num(rebate)) - num(received);
    // Keep whole amounts whole: 250000 rather than 250000.00, matching what
    // the field showed before, while still tracking decimal input.
    balance.value = Number.isInteger(value) ? String(value) : value.toFixed(2);
  }

  [total, rebate, received].forEach(function (el) {
    if (!el) return;
    el.addEventListener('input', recalc);
    el.addEventListener('change', recalc);
  });

  // Reflect whatever the form was rendered with (an edit form, or a failed
  // create re-rendering submitted values) rather than waiting for a keystroke.
  recalc();

  // --- duplicate MS # / Form # check --------------------------------------
  // The original bound a submit handler, preventDefault()ed, asked the server,
  // and on a confirm() re-submitted after .unbind('submit'). The vanilla
  // equivalent of "unbind then submit" is a flag plus form.submit(), which
  // does not re-fire the submit event.
  var recordId = form.getAttribute('data-sale-deal-id') || '';
  var msField   = form.querySelector('.ms_no');
  var formField = form.querySelector('.form_no');
  var submitted = false;

  function submitButtons() {
    return Array.prototype.slice.call(
      form.querySelectorAll('input[type="submit"], button[type="submit"]')
    );
  }

  function releaseButtons() {
    submitButtons().forEach(function (b) { b.disabled = false; });
  }

  function reallySubmit() {
    submitted = true;
    // HTMLFormElement.submit() bypasses submit handlers, which is precisely
    // what .unbind('submit').submit() did.
    form.submit();
  }

  var token = document.querySelector('meta[name="csrf-token"]');

  // Resolves to true when the caller should carry on with the submission.
  function checkDuplicate(url, payload) {
    return fetch(url, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'X-CSRF-Token': token ? token.getAttribute('content') : '',
        'X-Requested-With': 'XMLHttpRequest'
      },
      credentials: 'same-origin',
      body: JSON.stringify(payload)
    })
      .then(function (r) { return r.ok ? r.json() : {}; })
      .then(function (data) {
        if (data && data.status === 'exists') {
          return window.confirm(
            payload.ms_no !== undefined
              ? 'MS number already exists. Do you want to continue with the submission?'
              : 'Form number already exists. Do you want to continue with the submission?'
          );
        }
        return true;
      })
      .catch(function () {
        // The check is an advisory warning, not a validation. If it cannot be
        // reached, let the save proceed — the server still owns correctness,
        // and blocking here would make a network blip look like a rejected
        // deal.
        return true;
      });
  }

  form.addEventListener('submit', function (event) {
    if (submitted) return;
    event.preventDefault();

    var chain = Promise.resolve(true);

    if (msField) {
      chain = chain.then(function (ok) {
        if (!ok) return false;
        return checkDuplicate('/sale_deals/check_ms_no', {
          ms_no: msField.value, id: recordId
        });
      });
    }

    // Only the fresh-sale form carries a Form # — the resale one never did,
    // and its inline script only checked the MS number.
    if (formField) {
      chain = chain.then(function (ok) {
        if (!ok) return false;
        return checkDuplicate('/sale_deals/check_form_no', {
          form_no: formField.value, id: recordId
        });
      });
    }

    chain.then(function (ok) {
      if (ok) reallySubmit();
      else releaseButtons();
    });
  });
})();
