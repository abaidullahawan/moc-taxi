// Comment history ("Last added").
//
// Under a comment field, the comments last written on that kind of record, as
// chips; clicking one fills the field. The lists come from CommentHistoryHelper.
//
//   [data-crm-history]           JSON { '': [[text, date], …], '<key>': […] }
//                                — '' is the latest overall, a key narrows it
//     [data-crm-history-key]       optional: a select whose value picks the
//                                  list (expense type, task type); blank, or a
//                                  value nothing was written against, = overall
//     [data-crm-history-target]    the field a chip fills
//     [data-crm-history-list]      where the chips are drawn
//
// The three sit either right inside the [data-crm-history] element (one field:
// crm_comment_history) or in .nested-fields rows inside it, each row working
// on its own (a section of expense entries carrying their history once).
//
// Lifted out of crm_scaffold.js so that it loads on both shells: the order
// forms and the older Bootstrap ones have comment fields too. Delegated on
// document, and drawn for lists added later as well (rows from an Add button,
// a form opened into a dialog), so nothing needs wiring.
(function () {
  'use strict';

  if (window.crmCommentHistory) return;
  window.crmCommentHistory = true;

  var LIST = '[data-crm-history-list]';

  // What one list works within: its .nested-fields row when the history sits
  // on an element around the rows, else the [data-crm-history] element itself.
  function unitOf(el) {
    var group = el.closest('[data-crm-history]');
    if (!group) return null;
    var row = el.closest('.nested-fields');
    return row && group.contains(row) ? row : group;
  }

  // The first match for selector that belongs to unit itself, not to a row or
  // field of its own further in.
  function own(unit, selector) {
    var found = unit.querySelectorAll(selector);
    for (var i = 0; i < found.length; i++) {
      if (unitOf(found[i]) === unit) return found[i];
    }
    return null;
  }

  function historyFor(group) {
    if (!group._crmHistory) {
      try { group._crmHistory = JSON.parse(group.getAttribute('data-crm-history') || '{}'); }
      catch (err) { group._crmHistory = {}; }
    }
    return group._crmHistory;
  }

  function paint(list) {
    var unit = unitOf(list);
    if (!unit) return;
    var history = historyFor(list.closest('[data-crm-history]'));
    var keySel = own(unit, '[data-crm-history-key]');
    var key = keySel && keySel.value ? String(keySel.value) : '';
    // A type with nothing written against it yet falls back to the latest
    // overall, so the field still shows something to start from.
    var keyed = !!(key && history[key] && history[key].length);
    var items = keyed ? history[key] : (history[''] || []);

    list.textContent = '';
    list.hidden = !items.length;
    if (!items.length) return;

    var label = document.createElement('span');
    label.className = 'crm-comment-history-label';
    label.textContent = keyed ? 'Last added for this type' : 'Last added';
    list.appendChild(label);

    items.forEach(function (item) {
      var chip = document.createElement('button');
      chip.type = 'button';
      chip.className = 'crm-comment-history-chip';
      chip.setAttribute('data-crm-history-text', item[0]);
      chip.title = item[0] + (item[1] ? ' — added ' + item[1] : '');
      chip.textContent = item[0];
      list.appendChild(chip);
    });
  }

  function paintWithin(root) {
    if (root.matches && root.matches(LIST)) { paint(root); return; }
    if (root.querySelectorAll) Array.prototype.forEach.call(root.querySelectorAll(LIST), paint);
  }

  document.addEventListener('change', function (e) {
    var sel = e.target.closest && e.target.closest('[data-crm-history-key]');
    var unit = sel && unitOf(sel);
    var list = unit && own(unit, LIST);
    if (list) paint(list);
  });

  document.addEventListener('click', function (e) {
    var chip = e.target.closest && e.target.closest('.crm-comment-history-chip');
    var unit = chip && unitOf(chip);
    var target = unit && own(unit, '[data-crm-history-target]');
    if (!target) return;
    target.value = chip.getAttribute('data-crm-history-text');
    target.dispatchEvent(new Event('input', { bubbles: true }));
    target.focus();
  });

  // Painting adds only the chips themselves, which hold no list, so this
  // never feeds itself.
  new MutationObserver(function (records) {
    records.forEach(function (record) {
      Array.prototype.forEach.call(record.addedNodes, function (node) {
        if (node.nodeType === 1) paintWithin(node);
      });
    });
  }).observe(document.documentElement, { childList: true, subtree: true });

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', function () { paintWithin(document); });
  } else {
    paintWithin(document);
  }
})();
