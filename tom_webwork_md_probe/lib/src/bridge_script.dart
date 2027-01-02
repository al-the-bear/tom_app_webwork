/// The script that runs in the page before any of its own: the host object
/// the page talks to (`window.__tomVscodeApi`, protocol section 1), the
/// transport to the Dart host, and the probe's measuring hooks.
///
/// Page → host: `window.flutter_inappwebview.callHandler('tomPage', json)`;
/// on the web, where the page is an iframe of the Flutter page, the message is
/// posted to the parent window (`{__tomMdProbe: panel, channel, json}`).
/// Messages posted before the transport is ready wait in a queue. Host → page
/// arrives as `message` events on the window (the host evaluates
/// `window.postMessage(...)`).
///
/// The hooks (`window.__tomProbe`) report on a second channel, `tomProbe`:
/// when a document has finished rendering, the frames of a scroll, a ping's
/// answer, what arrived from the host, memory, touches, the selection and the
/// on-screen keyboard.
library;

/// The bridge for the panel [panelId]; [toParent] (the web build) posts to
/// the parent window instead of the webview's JavaScript handler.
String bridgeScript(String panelId, {bool toParent = false}) =>
    '''
window.addEventListener('error', function (e) {
  window.__tomProbeError = (window.__tomProbeError || '') + ' | ' + e.message + ' @' + (e.filename || '') + ':' + e.lineno;
});
(function () {
  var PANEL = ${_js(panelId)};
  var TO_PARENT = ${toParent ? 'true' : 'false'};
  var queue = [];
  var state = {};
  function transport() {
    var w = window.flutter_inappwebview;
    if (!TO_PARENT && w && typeof w.callHandler === 'function') {
      return function (channel, json) { w.callHandler(channel, json); };
    }
    if (TO_PARENT && window.parent && window.parent !== window) {
      return function (channel, json) {
        window.parent.postMessage({ __tomMdProbe: PANEL, channel: channel, json: json }, '*');
      };
    }
    return null;
  }
  function send(channel, payload) {
    var json = JSON.stringify(payload);
    var t = transport();
    if (!t) { queue.push([channel, json]); return; }
    while (queue.length) { var q = queue.shift(); t(q[0], q[1]); }
    t(channel, json);
  }
  function flush() {
    var t = transport();
    if (!t) { return; }
    while (queue.length) { var q = queue.shift(); t(q[0], q[1]); }
  }
  window.addEventListener('flutterInAppWebViewPlatformReady', flush);
  setTimeout(flush, 0);

  window.__tomVscodeApi = {
    postMessage: function (msg) { send('tomPage', msg); },
    getState: function () { return state; },
    setState: function (next) { state = next || {}; return state; },
  };

  function report(kind, data) {
    var payload = data || {};
    payload.kind = kind;
    payload.t = performance.now();
    send('tomProbe', payload);
  }

  // ---- what the host sent, and when a document has rendered ----
  var renderSeq = 0;
  window.addEventListener('message', function (e) {
    var msg = e.data;
    if (msg && msg.__tomProbeCall) {
      e.stopImmediatePropagation();
      var fn = window.__tomProbe[msg.__tomProbeCall];
      if (fn) { fn.apply(null, msg.args || []); }
      return;
    }
    if (!msg || typeof msg !== 'object' || !msg.type) { return; }
    if (msg.__probeTransport) {
      // Counted here; the page's own handler does not see it.
      e.stopImmediatePropagation();
      var bytes = JSON.stringify(msg).length;
      var pad = typeof msg.pad === 'string' ? msg.pad.length : -1;
      report('received', { type: msg.type, bytes: bytes, pad: pad, seq: msg.__probeSeq });
      return;
    }
    if (msg.type === 'mdContent' && !msg.error) {
      var seq = ++renderSeq;
      var started = performance.now();
      var last = -1; var stable = 0;
      setTimeout(function check() {
        var area = document.querySelector('.content-area');
        var path = document.getElementById('filePath');
        var blocks = area ? area.querySelectorAll('.mdb-block').length : 0;
        var busy = path && path.hasAttribute('data-progress');
        if (!busy && blocks > 0 && blocks === last) { stable++; } else { stable = 0; }
        last = blocks;
        if (stable >= 2) {
          report('rendered', {
            seq: seq, tag: msg.__probeTag || null, blocks: blocks,
            ms: performance.now() - started,
            scrollHeight: area ? area.scrollHeight : 0,
            lines: (msg.content || '').split('\\n').length,
          });
          return;
        }
        requestAnimationFrame(function () { setTimeout(check, 0); });
      }, 0);
    }
    if (msg.__probeAck) {
      report('ack', { type: msg.type, ack: msg.__probeAck });
    }
  }, true);

  // ---- hooks the Dart host calls ----
  window.__tomProbe = {
    ping: function (id) { report('pong', { id: id }); },
    // Scroll the document from top to bottom in [steps] frames.
    scroll: function (steps) {
      var area = document.querySelector('.content-area');
      if (!area) { report('scrolled', { error: 'no content area' }); return; }
      area.scrollTop = 0;
      var max = area.scrollHeight - area.clientHeight;
      var frames = []; var i = 0; var prev = performance.now(); var t0 = prev;
      function step(now) {
        frames.push(now - prev); prev = now;
        if (i++ >= steps) {
          frames.shift();
          var sorted = frames.slice().sort(function (a, b) { return a - b; });
          report('scrolled', {
            frames: frames.length, totalMs: now - t0,
            mean: frames.reduce(function (s, f) { return s + f; }, 0) / frames.length,
            p95: sorted[Math.floor(sorted.length * 0.95)],
            max: sorted[sorted.length - 1],
            over33: frames.filter(function (f) { return f > 33.4; }).length,
            distance: max,
          });
          return;
        }
        area.scrollTop = Math.round(max * i / steps);
        requestAnimationFrame(step);
      }
      requestAnimationFrame(step);
    },
    // A page → host message as the page would post it, with a pad of [padChars].
    post: function (msg, padChars, seq) {
      var m = msg;
      if (padChars > 0) { m.pad = new Array(padChars + 1).join('x'); }
      m.__probeTransport = true; m.__probeSeq = seq;
      window.__tomVscodeApi.postMessage(m);
    },
    // A real page → host message (no probe marks): what the page itself posts.
    postReal: function (msg) { window.__tomVscodeApi.postMessage(msg); },
    // The lines [start, end) of the document shown, as the page sees them.
    lines: function (seq) {
      report('lines', { seq: seq, ok: true });
    },
    // A click the page makes itself, on the first element matching [selector].
    clickEl: function (selector, tag) {
      var el = document.querySelector(selector);
      if (el) { el.click(); }
      report('clicked', { tag: tag, found: !!el });
    },
    memory: function (tag) {
      var m = performance.memory;
      report('memory', {
        tag: tag,
        jsHeap: m ? m.usedJSHeapSize : null,
        jsHeapTotal: m ? m.totalJSHeapSize : null,
        nodes: document.getElementsByTagName('*').length,
      });
    },
    // The screen rectangle of the first element matching [selector], in CSS
    // pixels of the page, and the page's scale.
    rect: function (selector, tag, noScroll) {
      var el = document.querySelector(selector);
      if (!noScroll && el && el.scrollIntoView) { el.scrollIntoView({ block: 'center' }); }
      // Wait until the element stops moving (a smooth scroll, a late layout).
      var last = null; var still = 0; var tries = 0;
      function check() {
        var r = el ? el.getBoundingClientRect() : null;
        var at = r ? Math.round(r.left) + ',' + Math.round(r.top) : '';
        if (at === last) { still++; } else { still = 0; }
        last = at;
        if (still < 3 && tries++ < 40) { setTimeout(check, 150); return; }
        report('rect', {
          tag: tag, found: !!el,
          x: r ? r.left + r.width / 2 : 0, y: r ? r.top + r.height / 2 : 0,
          w: r ? r.width : 0, h: r ? r.height : 0,
          innerWidth: window.innerWidth, innerHeight: window.innerHeight,
          dpr: window.devicePixelRatio || 1,
        });
      }
      setTimeout(check, 150);
    },
  };

  // ---- touch, selection, the on-screen keyboard ----
  var vv = window.visualViewport;
  var baseHeight = vv ? vv.height : window.innerHeight;
  document.addEventListener('touchstart', function (e) {
    var t = e.touches[0];
    report('touch', { x: t ? t.clientX : 0, y: t ? t.clientY : 0, target: e.target && e.target.className ? String(e.target.className) : '', tagName: e.target && e.target.tagName });
  }, { passive: true, capture: true });
  document.addEventListener('click', function (e) {
    report('click', { target: e.target && e.target.className ? String(e.target.className) : String(e.target && e.target.tagName) });
  }, true);
  document.addEventListener('selectionchange', function () {
    var s = window.getSelection ? String(window.getSelection()) : '';
    if (s) { report('selection', { chars: s.length }); }
  });
  document.addEventListener('focusin', function (e) {
    report('focus', { tag: e.target && e.target.tagName, editable: !!(e.target && (e.target.isContentEditable || /TEXTAREA|INPUT/.test(e.target.tagName))) });
  });
  if (vv) {
    vv.addEventListener('resize', function () {
      report('viewport', { height: vv.height, base: baseHeight, keyboard: baseHeight - vv.height > 100 });
    });
  }
})();
''';

String _js(String text) =>
    "'${text.replaceAll(r'\', r'\\').replaceAll("'", r"\'")}'";
