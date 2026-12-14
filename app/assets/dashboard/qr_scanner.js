// Profile -> Approve a device: read a sign-in QR with the camera.
//
// Runs inside the signed-in app, so opening the code's approval page here
// keeps the session -- the reason this exists alongside the phone's own
// camera app. Uses the browser's BarcodeDetector where it reads QR codes
// (Chrome on Android) and falls back to jsQR, loaded only when needed (iOS
// Safari, Firefox).
//
// Only this app's own sign-in paths are followed, and always on this origin:
// a QR pointing anywhere else is reported and ignored, so a planted code
// cannot send the user off-site from inside their session.
(function () {
  'use strict';

  var PATH = /^\/qr-login\/(a|l)\/[A-Za-z0-9_-]{43}$/;
  var SCAN_EVERY_MS = 150;

  function init() {
    var root = document.querySelector('[data-qr-scanner]');
    if (!root) return;

    var video = root.querySelector('[data-qr-video]');
    var idle = root.querySelector('[data-qr-scanner-idle]');
    var startBtn = root.querySelector('[data-qr-start]');
    var status = root.querySelector('[data-qr-scanner-status]');
    var jsqrSrc = root.getAttribute('data-jsqr-src');

    var stream = null;
    var running = false;
    var detector = null;
    var canvas = null;
    var lastRejected = '';
    var lastRejectedAt = 0;

    function say(text) {
      if (status.textContent !== text) status.textContent = text;
    }

    if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
      // getUserMedia only exists on https (and localhost).
      startBtn.hidden = true;
      say(window.isSecureContext
        ? 'This browser can’t use the camera. Enter the code below instead.'
        : 'The camera needs a secure (https) connection. Enter the code below instead.');
      return;
    }

    function loadJsQR() {
      if (window.jsQR) return Promise.resolve();
      return new Promise(function (resolve, reject) {
        var s = document.createElement('script');
        s.src = jsqrSrc;
        s.onload = resolve;
        s.onerror = reject;
        document.head.appendChild(s);
      });
    }

    function pickDetector() {
      if ('BarcodeDetector' in window && window.BarcodeDetector.getSupportedFormats) {
        return window.BarcodeDetector.getSupportedFormats().then(function (formats) {
          if (formats.indexOf('qr_code') !== -1) {
            detector = new window.BarcodeDetector({ formats: ['qr_code'] });
            return;
          }
          return loadJsQR();
        }).catch(loadJsQR);
      }
      return loadJsQR();
    }

    function decodeFrame() {
      if (detector) {
        return detector.detect(video).then(function (codes) {
          return codes.length ? codes[0].rawValue : null;
        });
      }
      if (!window.jsQR || !video.videoWidth) return Promise.resolve(null);

      // Downscaled: jsQR's cost grows with pixels, and a code filling the
      // viewfinder reads fine at 640px.
      var scale = Math.min(1, 640 / Math.max(video.videoWidth, video.videoHeight));
      var w = Math.round(video.videoWidth * scale);
      var h = Math.round(video.videoHeight * scale);
      canvas = canvas || document.createElement('canvas');
      canvas.width = w;
      canvas.height = h;
      var ctx = canvas.getContext('2d', { willReadFrequently: true });
      ctx.drawImage(video, 0, 0, w, h);
      var found = window.jsQR(ctx.getImageData(0, 0, w, h).data, w, h, { inversionAttempts: 'attemptBoth' });
      return Promise.resolve(found ? found.data : null);
    }

    function handle(text) {
      var url;
      try { url = new URL(text, window.location.href); } catch (e) { url = null; }

      if (url && PATH.test(url.pathname)) {
        stop();
        say('Code found. Opening…');
        if (navigator.vibrate) navigator.vibrate(40);
        window.location.assign(url.pathname);
        return true;
      }

      var now = Date.now();
      if (text !== lastRejected || now - lastRejectedAt > 3000) {
        say('That isn’t a sign-in code for this app. Keep pointing at the code on your other device.');
        lastRejected = text;
        lastRejectedAt = now;
      }
      return false;
    }

    function loop() {
      if (!running) return;
      decodeFrame().then(function (text) {
        if (text && handle(text)) return;
        if (running) setTimeout(loop, SCAN_EVERY_MS);
      }).catch(function () {
        if (running) setTimeout(loop, SCAN_EVERY_MS * 3);
      });
    }

    function start() {
      startBtn.disabled = true;
      say('Starting camera…');

      Promise.all([
        navigator.mediaDevices.getUserMedia({ video: { facingMode: { ideal: 'environment' } }, audio: false }),
        pickDetector()
      ]).then(function (results) {
        stream = results[0];
        video.srcObject = stream;
        return video.play();
      }).then(function () {
        running = true;
        idle.hidden = true;
        say('Looking for a code…');
        loop();
      }).catch(function (err) {
        stop();
        startBtn.disabled = false;
        var denied = err && (err.name === 'NotAllowedError' || err.name === 'SecurityError');
        var missing = err && (err.name === 'NotFoundError' || err.name === 'OverconstrainedError');
        say(denied
          ? 'Camera access was blocked. Allow it in your browser settings, or enter the code below.'
          : missing
            ? 'No camera found. Enter the code below instead.'
            : 'Couldn’t start the camera. Try again, or enter the code below.');
      });
    }

    function stop() {
      running = false;
      if (stream) {
        stream.getTracks().forEach(function (t) { t.stop(); });
        stream = null;
      }
      video.srcObject = null;
      idle.hidden = false;
    }

    startBtn.addEventListener('click', start);

    // Don't hold the camera while the page is out of sight.
    document.addEventListener('visibilitychange', function () {
      if (document.hidden && running) {
        stop();
        startBtn.disabled = false;
        say('Camera paused.');
      }
    });
    window.addEventListener('pagehide', stop);

    // Start straight away if the camera was allowed before; otherwise wait for
    // the button, so the permission prompt follows a deliberate tap.
    if (navigator.permissions && navigator.permissions.query) {
      navigator.permissions.query({ name: 'camera' }).then(function (p) {
        if (p.state === 'granted') start();
      }).catch(function () {});
    }
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
