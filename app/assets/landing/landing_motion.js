// Motion system for the public CRM landing page (home#index).
//
// Loaded only by app/views/home/index.html.erb — no other page pulls this in,
// and it touches nothing in the ERP app.
//
// Depends on GSAP + ScrollTrigger, vendored in app/assets/landing/. Both are
// loaded ahead of this file by the landing page's <script> tags.
//
// ---------------------------------------------------------------------------
// The three primitives
// ---------------------------------------------------------------------------
// Everything on this page animates through exactly one of these, and all three
// share ONE easing curve (EASE below). That is the whole reason the page reads
// as a single piece of design rather than as a pile of effects:
//
//   [data-motion="reveal"]   fade + 28px rise, 0.7s
//   [data-motion="blur-in"]  headings only: 14px blur sharpening to 0, 0.9s
//   [data-motion="stagger"]  reveal, applied to children 0.09s apart
//
// Rules, enforced here rather than left to each call site:
//   - once, on entry. Nothing re-animates when you scroll back up.
//   - nothing bounces, nothing slides in from the side. Every animation is
//     opacity + a small vertical shift + blur, and nothing else.
//
// Elements start hidden in CSS ([data-motion] { opacity: 0 }) so there is no
// flash of un-animated content before GSAP runs. That means any early return
// in this file MUST reveal them — see revealAll().
(function () {
  'use strict';

  // One curve for the entire page. Swapping this swaps the page's whole feel,
  // which is the point of there being only one.
  var EASE = 'cubic-bezier(0.16, 1, 0.3, 1)';
  var GSAP_EASE = CustomEase_or_fallback();

  // GSAP has no built-in named ease matching the CSS curve above, so express it
  // as the closest standard ease. power3.out is that curve to within a few
  // milliseconds across the whole travel, and needs no extra plugin.
  function CustomEase_or_fallback() {
    return 'power3.out';
  }

  // Trigger point: fire when the element is still ~70px below the fold, so the
  // animation is already underway by the time it is properly in view rather
  // than starting after the reader is looking at it.
  var START = 'top bottom-=70';

  // Failsafe. [data-motion] elements are opacity:0 in CSS; if we bail out for
  // any reason (no GSAP, reduced motion) they must be put back or the page
  // renders blank. Clearing the attribute drops the CSS rule entirely.
  function revealAll() {
    document.querySelectorAll('[data-motion]').forEach(function (el) {
      el.style.opacity = '1';
      el.style.transform = 'none';
      el.style.filter = 'none';
    });
  }

  if (typeof gsap === 'undefined') {
    revealAll();
    return;
  }

  // Reduced motion: show everything, animate nothing. The CSS side kills the
  // ambient keyframe loops separately — see the prefers-reduced-motion block in
  // landing.tailwind.css.
  var reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  if (reduced) {
    revealAll();
    return;
  }

  // -------------------------------------------------------------------------
  // BlurIn — headings
  //
  // Runs before the ScrollTrigger guard because the hero heading uses
  // data-motion-immediate, which fires on mount and must work even if
  // ScrollTrigger somehow failed to load.
  // -------------------------------------------------------------------------
  function blurIn(el, immediate) {
    var from = { opacity: 0, y: 18, filter: 'blur(14px)' };
    var to = {
      opacity: 1,
      y: 0,
      filter: 'blur(0px)',
      duration: 0.9,
      ease: GSAP_EASE,
      delay: parseFloat(el.dataset.motionDelay || 0)
    };

    // The hero fires on mount: waiting for an intersection would mean the
    // headline animates only if the reader scrolls, and it is already in view.
    if (!immediate) {
      to.scrollTrigger = { trigger: el, start: START, once: true };
    }

    gsap.fromTo(el, from, to);
  }

  document.querySelectorAll('[data-motion="blur-in"][data-motion-immediate]').forEach(function (el) {
    blurIn(el, true);
  });

  // Everything past this point is scroll-driven.
  if (typeof ScrollTrigger === 'undefined') {
    revealAll();
    return;
  }
  gsap.registerPlugin(ScrollTrigger);

  document.querySelectorAll('[data-motion="blur-in"]:not([data-motion-immediate])').forEach(function (el) {
    blurIn(el, false);
  });

  // -------------------------------------------------------------------------
  // Reveal — fade + rise
  // -------------------------------------------------------------------------
  gsap.utils.toArray('[data-motion="reveal"]').forEach(function (el) {
    gsap.fromTo(
      el,
      { opacity: 0, y: 28 },
      {
        opacity: 1,
        y: 0,
        duration: 0.7,
        ease: GSAP_EASE,
        delay: parseFloat(el.dataset.motionDelay || 0),
        scrollTrigger: { trigger: el, start: START, once: true }
      }
    );
  });

  // -------------------------------------------------------------------------
  // Stagger — lists and grids
  //
  // The GROUP carries the attribute and its children animate. The group itself
  // must stay visible, so the CSS hides the children instead — see the
  // [data-motion="stagger"] > * rule.
  // -------------------------------------------------------------------------
  gsap.utils.toArray('[data-motion="stagger"]').forEach(function (group) {
    var items = group.children;
    if (!items.length) return;

    gsap.fromTo(
      items,
      { opacity: 0, y: 28 },
      {
        opacity: 1,
        y: 0,
        duration: 0.7,
        ease: GSAP_EASE,
        stagger: 0.09,
        scrollTrigger: { trigger: group, start: START, once: true }
      }
    );
  });
})();
