// Sign in with QR: the browser side of three pages.
//
//   #auth-panel-qr          sign-in page. Asks for a scan ticket, shows its QR,
//                           polls its state, and claims it once a phone
//                           approves -- the claim is what creates this
//                           device's session.
//   [data-qr-link-panel]    Link a device. Same QR and polling, but the ticket
//                           is born approved; success is a phone using it.
//   [data-qr-session-check] approval page rendered signed out. Asks the
//                           server once more from the page itself before
//                           telling the user to sign in (see
//                           QrLogin::TicketsController#session_check).
//
// Plain ES5 and fetch, no jQuery: the devise layout loads none.
(function () {
  'use strict';

  var POLL_MS = 2000;
  var HIDDEN_POLL_MS = 5000;
  // A forgotten tab would otherwise make a new ticket every two minutes for
  // ever. After this many automatic renewals it waits for a click.
  var MAX_AUTO_RENEWS = 5;

  function csrfToken() {
    var meta = document.querySelector('meta[name="csrf-token"]');
    return meta ? meta.getAttribute('content') : '';
  }

  // Resolves to { ok, status, data, retryAfter } whatever the outcome;
  // rejects only when the network itself fails.
  function request(url, method, body) {
    var headers = { 'Accept': 'application/json' };
    if (method !== 'GET') {
      headers['Content-Type'] = 'application/json';
      headers['X-CSRF-Token'] = csrfToken();
    }
    return fetch(url, {
      method: method,
      headers: headers,
      credentials: 'same-origin',
      cache: 'no-store',
      body: body ? JSON.stringify(body) : undefined
    }).then(function (res) {
      return res.json().catch(function () { return {}; }).then(function (data) {
        return {
          ok: res.ok,
          status: res.status,
          data: data || {},
          retryAfter: parseInt(res.headers.get('Retry-After'), 10) || 0
        };
      });
    });
  }

  function formatSeconds(total) {
    var s = Math.max(0, Math.ceil(total));
    var m = Math.floor(s / 60);
    var r = s % 60;
    return m + ':' + (r < 10 ? '0' : '') + r;
  }

  // ---------------------------------------------------------------------------
  // One QR on screen: fetch a ticket, render it, count down, poll its state.
  //
  //   options.createUrl   POST here for a new ticket
  //   options.ticketsUrl  status lives at <ticketsUrl>/<token>
  //   options.mode        'signin' or 'link'
  //   options.messages    status text per state
  // ---------------------------------------------------------------------------
  function QrTicket(panel, options) {
    this.panel = panel;
    this.options = options;
    this.slot = panel.querySelector('[data-qr-slot]');
    this.statusEl = panel.querySelector('[data-qr-status]');
    this.countdownEl = panel.querySelector('[data-qr-countdown]');
    this.meter = panel.querySelector('[data-qr-meter]');
    this.codeEl = panel.querySelector('[data-qr-code]');
    this.errorEl = panel.querySelector('[data-qr-error]');
    this.ticket = null;
    this.timer = null;
    this.ticker = null;
    this.active = false;
    this.autoRenews = 0;
    this.generation = 0;

    var self = this;
    Array.prototype.forEach.call(panel.querySelectorAll('[data-qr-renew]'), function (btn) {
      btn.addEventListener('click', function () {
        self.autoRenews = 0;
        self.renew();
      });
    });

    document.addEventListener('visibilitychange', function () {
      if (!document.hidden && self.active && self.state === 'expired' && self.autoRenews < MAX_AUTO_RENEWS) {
        self.renew();
      }
    });
  }

  QrTicket.prototype.setState = function (state, message) {
    this.state = state;
    this.panel.setAttribute('data-state', state);
    var text = message || this.options.messages[state] || '';
    if (this.statusEl && this.statusEl.textContent !== text) this.statusEl.textContent = text;
    if (state !== 'waiting' && this.countdownEl) this.countdownEl.textContent = '';
    // Keep focus somewhere useful when the overlay's button appears.
    if (state === 'expired' || state === 'denied' || state === 'error') {
      var btn = this.panel.querySelector('.qr-overlay[data-for="' + state + '"] [data-qr-renew]');
      if (btn && this.panel.contains(document.activeElement)) btn.focus();
    }
  };

  QrTicket.prototype.start = function () {
    this.active = true;
    this.autoRenews = 0;
    // Still a usable code on screen from before? Carry on with it.
    if (this.ticket && this.secondsLeft() > 10 && this.state === 'waiting') {
      this.schedulePoll(0);
      this.startTicker();
      return;
    }
    this.renew();
  };

  QrTicket.prototype.stop = function () {
    this.active = false;
    clearTimeout(this.timer);
    clearInterval(this.ticker);
  };

  QrTicket.prototype.secondsLeft = function () {
    return this.ticket ? (this.ticket.expiresAt - Date.now()) / 1000 : 0;
  };

  QrTicket.prototype.renew = function () {
    var self = this;
    var generation = ++this.generation;
    clearTimeout(this.timer);
    clearInterval(this.ticker);
    this.ticket = null;
    this.setState('loading');
    if (this.codeEl) this.codeEl.textContent = '—';

    request(this.options.createUrl, 'POST').then(function (res) {
      if (generation !== self.generation || !self.active) return;

      if (res.status === 429) {
        self.fail('Too many new codes from this network. Try again in a minute.');
        return;
      }
      if (!res.ok || !res.data.token) {
        self.fail(res.status === 422
          ? 'This page has been open too long. Reload it and try again.'
          : 'Check your connection and try again.');
        return;
      }

      var data = res.data;
      self.ticket = {
        token: data.token,
        secret: data.secret || null,
        lifetime: data.expires_in,
        expiresAt: Date.now() + data.expires_in * 1000
      };
      self.slot.innerHTML = data.qr_svg;
      if (self.codeEl && data.short_code) self.codeEl.textContent = data.short_code;
      self.setState('waiting');
      self.startTicker();
      self.schedulePoll(POLL_MS);
    }).catch(function () {
      if (generation === self.generation) self.fail('Check your connection and try again.');
    });
  };

  QrTicket.prototype.fail = function (message) {
    clearTimeout(this.timer);
    clearInterval(this.ticker);
    if (this.errorEl) this.errorEl.textContent = message;
    this.setState('error', message);
  };

  QrTicket.prototype.startTicker = function () {
    var self = this;
    clearInterval(this.ticker);
    var tick = function () {
      if (!self.ticket) return;
      var left = self.secondsLeft();
      if (self.meter) {
        self.meter.style.width = Math.max(0, Math.min(100, (left / self.ticket.lifetime) * 100)) + '%';
        self.meter.parentNode.setAttribute('data-low', left <= 20 ? 'true' : 'false');
      }
      if (self.countdownEl && self.state === 'waiting') {
        self.countdownEl.textContent = left > 0 ? formatSeconds(left) : '';
      }
      // The server decides expiry; this only stops counting below zero.
      if (left <= 0) clearInterval(self.ticker);
    };
    tick();
    this.ticker = setInterval(tick, 1000);
  };

  QrTicket.prototype.schedulePoll = function (delay) {
    var self = this;
    clearTimeout(this.timer);
    if (!this.active) return;
    this.timer = setTimeout(function () { self.poll(); }, delay);
  };

  QrTicket.prototype.nextPollDelay = function () {
    return document.hidden ? HIDDEN_POLL_MS : POLL_MS;
  };

  QrTicket.prototype.poll = function () {
    var self = this;
    var ticket = this.ticket;
    if (!ticket || !this.active) return;

    request(this.options.ticketsUrl + '/' + encodeURIComponent(ticket.token), 'GET').then(function (res) {
      if (ticket !== self.ticket || !self.active) return;

      if (res.status === 429) return self.schedulePoll((res.retryAfter || 5) * 1000);
      // Unknown token: the ticket was pruned or never stored. Either way it
      // can no longer be used.
      if (res.status === 404) return self.expire();
      if (!res.ok) return self.schedulePoll(self.nextPollDelay() * 2);

      self.handleStatus(res.data.status);
    }).catch(function () {
      // Offline for a moment: keep trying, a little slower.
      if (ticket === self.ticket) self.schedulePoll(self.nextPollDelay() * 2);
    });
  };

  QrTicket.prototype.handleStatus = function (status) {
    var signin = this.options.mode === 'signin';

    if (status === 'expired') return this.expire();
    if (status === 'denied') {
      clearTimeout(this.timer);
      clearInterval(this.ticker);
      return this.setState('denied');
    }

    if (signin && status === 'approved') return this.claim();
    if (!signin && status === 'used') return this.linked();
    if (signin && status === 'used') return this.expire(); // claimed elsewhere

    // pending (sign-in) or approved (link): still waiting for the phone.
    this.schedulePoll(this.nextPollDelay());
  };

  QrTicket.prototype.expire = function () {
    clearTimeout(this.timer);
    clearInterval(this.ticker);
    this.setState('expired');
    if (this.active && !document.hidden && this.autoRenews < MAX_AUTO_RENEWS) {
      this.autoRenews += 1;
      var self = this;
      // A beat on the expired state, so the swap is visible and announced.
      this.timer = setTimeout(function () { self.renew(); }, 1200);
    }
  };

  QrTicket.prototype.claim = function () {
    var self = this;
    var ticket = this.ticket;
    clearInterval(this.ticker);
    this.setState('approved');

    var url = this.options.ticketsUrl + '/' + encodeURIComponent(ticket.token) + '/claim';
    request(url, 'POST', { secret: ticket.secret }).then(function (res) {
      if (ticket !== self.ticket) return;

      if (res.ok && res.data.redirect) {
        clearTimeout(self.timer);
        // Let the tick finish drawing before the page changes.
        setTimeout(function () { window.location.assign(res.data.redirect); }, 750);
        return;
      }

      switch (res.data.error) {
        case 'not_ready':
          self.setState('waiting');
          return self.schedulePoll(POLL_MS);
        case 'denied':
          return self.setState('denied');
        case 'expired':
        case 'conflict':
        case 'not_found':
          return self.expire();
        case 'account_unavailable':
          return self.fail('This account can’t sign in right now. Contact your administrator.');
        case 'rate_limited':
          self.setState('approved');
          return setTimeout(function () { self.claim(); }, (res.retryAfter || 5) * 1000);
        default:
          return self.fail(res.status === 422
            ? 'This page has been open too long. Reload it and try again.'
            : 'Something went wrong signing you in. Try again.');
      }
    }).catch(function () {
      if (ticket === self.ticket) self.fail('Check your connection and try again.');
    });
  };

  QrTicket.prototype.linked = function () {
    this.stop();
    this.setState('linked');
  };

  // ---------------------------------------------------------------------------
  // Sign-in page: Password | QR code tabs.
  // ---------------------------------------------------------------------------
  function initSignIn() {
    var panel = document.getElementById('auth-panel-qr');
    if (!panel) return;

    var tabs = [document.getElementById('auth-tab-password'), document.getElementById('auth-tab-qr')];
    var panels = [document.getElementById('auth-panel-password'), panel];
    var qr = new QrTicket(panel, {
      mode: 'signin',
      createUrl: panel.getAttribute('data-tickets-url'),
      ticketsUrl: panel.getAttribute('data-tickets-url'),
      messages: {
        loading: 'Preparing your code…',
        waiting: 'Waiting for your phone',
        approved: 'Approved on your phone. Signing you in…',
        expired: 'Code expired. Getting a new one…',
        denied: 'Sign-in was denied on your phone.',
        error: 'Couldn’t load a code.'
      }
    });

    function select(index, focus) {
      tabs.forEach(function (tab, i) {
        var on = i === index;
        tab.setAttribute('aria-selected', on ? 'true' : 'false');
        tab.setAttribute('tabindex', on ? '0' : '-1');
        panels[i].hidden = !on;
      });
      if (focus) tabs[index].focus();

      if (index === 1) {
        qr.start();
        if (history.replaceState) history.replaceState(null, '', '#qr');
      } else {
        qr.stop();
        if (history.replaceState) history.replaceState(null, '', window.location.pathname + window.location.search);
      }
    }

    tabs.forEach(function (tab, i) {
      tab.addEventListener('click', function () { select(i, false); });
      tab.addEventListener('keydown', function (e) {
        var next = null;
        if (e.key === 'ArrowRight' || e.key === 'ArrowLeft') next = 1 - i;
        if (e.key === 'Home') next = 0;
        if (e.key === 'End') next = 1;
        if (next === null) return;
        e.preventDefault();
        select(next, true);
      });
    });

    var back = panel.querySelector('[data-qr-back]');
    if (back) {
      back.addEventListener('click', function () {
        select(0, true);
        var email = document.querySelector('#auth-panel-password input[type="email"], #auth-panel-password input[name$="[email]"]');
        if (email) email.focus();
      });
    }

    if (window.location.hash === '#qr') select(1, false);
  }

  // ---------------------------------------------------------------------------
  // Link a device: an already-approved code for the signed-in user.
  // ---------------------------------------------------------------------------
  function initLink() {
    var panel = document.querySelector('[data-qr-link-panel]');
    if (!panel) return;

    var qr = new QrTicket(panel, {
      mode: 'link',
      createUrl: panel.getAttribute('data-create-url'),
      ticketsUrl: panel.getAttribute('data-tickets-url'),
      messages: {
        loading: 'Preparing your code…',
        waiting: 'Scan with your phone’s camera',
        linked: 'Your phone is signed in.',
        expired: 'Code expired. Getting a new one…',
        error: 'Couldn’t load a code.'
      }
    });
    qr.start();

    var again = panel.querySelector('[data-qr-link-again]');
    if (again) again.addEventListener('click', function () { qr.start(); });
  }

  // ---------------------------------------------------------------------------
  // Approval page opened without a session: ask once more from the page.
  // ---------------------------------------------------------------------------
  function initSessionCheck() {
    var box = document.querySelector('[data-qr-session-check]');
    if (!box) return;

    var checking = box.querySelector('[data-qr-checking]');
    var prompt = box.querySelector('[data-qr-signin-prompt]');
    var url = new URL(window.location.href);

    function showPrompt() {
      if (checking) checking.hidden = true;
      if (prompt) prompt.hidden = false;
      var link = prompt && prompt.querySelector('a');
      if (link) link.focus();
    }

    // Already reloaded once after a positive check and the server still saw
    // no session: the cookie really is not reaching it. Stop and ask.
    if (url.searchParams.get('checked') === '1') return showPrompt();

    request(box.getAttribute('data-session-url'), 'GET').then(function (res) {
      if (res.ok && res.data.signed_in) {
        url.searchParams.set('checked', '1');
        window.location.replace(url.toString());
      } else {
        showPrompt();
      }
    }).catch(showPrompt);
  }

  function init() {
    initSignIn();
    initLink();
    initSessionCheck();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
