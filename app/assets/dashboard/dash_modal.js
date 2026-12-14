// Native <dialog> modals for the Tailwind shell.
//
// Bootstrap's modal plugin is not loaded on these pages, so the markup uses
// <dialog> instead: showModal() gives the backdrop, focus trap, Escape-to-close
// and inertness of the rest of the page for free.
//
// Contract:
//   <button data-dz-modal="some-id">   opens <dialog id="some-id">
//   <button data-dz-close>             closes the dialog it sits inside
(function () {
  'use strict';

  document.addEventListener('click', function (e) {
    var opener = e.target.closest('[data-dz-modal]');
    if (opener) {
      var dlg = document.getElementById(opener.getAttribute('data-dz-modal'));
      if (dlg && typeof dlg.showModal === 'function' && !dlg.open) {
        e.preventDefault();
        dlg.showModal();
      }
      return;
    }

    if (e.target.closest('[data-dz-close]')) {
      var open = e.target.closest('dialog');
      if (open) { e.preventDefault(); open.close(); }
      return;
    }

    // Clicking the backdrop (the dialog element itself, outside its content)
    // closes it — matching what people expect from the old Bootstrap modals.
    if (e.target.tagName === 'DIALOG' && e.target.open) {
      var box = e.target.getBoundingClientRect();
      var outside = e.clientX < box.left || e.clientX > box.right ||
                    e.clientY < box.top  || e.clientY > box.bottom;
      if (outside) e.target.close();
    }
  });
})();
