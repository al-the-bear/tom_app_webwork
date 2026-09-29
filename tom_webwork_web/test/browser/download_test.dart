/// woneprpd7 — does the browser's download actually hand over the file?
///
/// `download_web.dart` is a blob, an object URL, an anchor, a synthetic click
/// and a revoke. On the VM the conditional import selects the stub, so every
/// widget test exercised `null` and the real path was only ever compiled. A
/// compile shows the interop type-checks. It does not show that the URL was
/// alive when the click needed it, that the blob held what was exported, or
/// that the name reached the `download` attribute — and each of those fails
/// as a silent no-op in a browser.
///
/// **What is observed.** The anchor's `click` is replaced, for the duration of
/// a test, by one that records what the anchor carried and *fetches its URL at
/// that moment*. The fetch is the point: it is the same read the browser's
/// download makes, started at the same instant, so it succeeds exactly when
/// the download could have.
///
/// **What cannot be observed from a page**, and is therefore not claimed: that
/// a file arrived on disk. A page cannot read the download shelf or the
/// filesystem, and replacing `click` means the engine's own activation never
/// runs here. Whether an engine starts a download from a *detached* anchor is
/// a property of the engine, outside what these tests can see.
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_web/src/download.dart';
import 'package:web/web.dart' as web;

/// Replaces `HTMLAnchorElement.prototype.click` with a recorder.
///
/// Installed as page script rather than through interop so that `this` is the
/// anchor the code under test created, which a Dart closure does not receive.
const _recorder = '''
(function () {
  window.__webworkClicks = [];
  window.__webworkOriginalClick = HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click = function () {
    var seen = {
      href: this.href,
      download: this.download,
      connected: this.isConnected,
      text: null,
      type: null,
      error: null
    };
    window.__webworkClicks.push(seen);
    seen.done = fetch(this.href)
      .then(function (r) { return r.blob(); })
      .then(function (b) { seen.type = b.type; return b.text(); })
      .then(function (t) { seen.text = t; })
      .catch(function (e) { seen.error = String(e); });
  };
  window.__webworkFetchText = function (url) {
    return fetch(url).then(
      function (r) { return r.text(); },
      function (e) { return 'REFUSED: ' + e; });
  };
})();
''';

const _restore = '''
HTMLAnchorElement.prototype.click = window.__webworkOriginalClick;
''';

void _run(String source) {
  final script = web.document.createElement('script') as web.HTMLScriptElement
    ..text = source;
  web.document.head!.appendChild(script);
  script.remove();
}

JSObject get _window => globalContext;

List<JSObject> get _clicks =>
    (_window['__webworkClicks'] as JSArray<JSObject>).toDart;

String? _string(JSObject of, String name) =>
    (of[name] as JSString?)?.toDart;

Future<void> _settled(JSObject click) =>
    (click['done'] as JSPromise<JSAny?>).toDart;

Future<String> _fetchText(String url) async =>
    ((await _window
            .callMethod<JSPromise<JSString>>('__webworkFetchText'.toJS, url.toJS)
            .toDart))
        .toDart;

const _ics = 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\n'
    'BEGIN:VEVENT\r\nUID:standup@example.com\r\n'
    'SUMMARY:Stand-up — tägliche Runde\r\nEND:VEVENT\r\n'
    'END:VCALENDAR\r\n';

void main() {
  setUp(() => _run(_recorder));
  tearDown(() => _run(_restore));

  test('WONEPRPD7-1: this run selected the browser half, not the stub', () {
    // Anti-vacuity for the whole file: the stub answers null, and every
    // assertion below would then be about a download nobody attempted.
    expect(
        downloadTextFile(
            fileName: 'a.ics', content: _ics, mimeType: 'text/calendar'),
        'a.ics');
    expect(_clicks, hasLength(1));
  });

  test('WONEPRPD7-2: the anchor carries the file name and a blob URL', () {
    downloadTextFile(
        fileName: 'Team-calendar.ics',
        content: _ics,
        mimeType: 'text/calendar');

    final click = _clicks.single;
    expect(_string(click, 'download'), 'Team-calendar.ics');
    expect(_string(click, 'href'), startsWith('blob:'));
  });

  test('WONEPRPD7-3: at the moment of the click the URL yields the exported '
      'text, byte for byte, under the stated type', () async {
    downloadTextFile(
        fileName: 'a.ics', content: _ics, mimeType: 'text/calendar');

    final click = _clicks.single;
    await _settled(click);

    expect(_string(click, 'error'), isNull,
        reason: 'a read started at the click was refused, so a download '
            'started there would have been too');
    expect(_string(click, 'text'), _ics,
        reason: 'CRLF line endings and the non-ASCII summary included');
    expect(_string(click, 'type'), 'text/calendar');
  });

  test('WONEPRPD7-4: afterwards the URL is revoked, so nothing is pinned',
      () async {
    downloadTextFile(
        fileName: 'a.ics', content: _ics, mimeType: 'text/calendar');
    final click = _clicks.single;
    await _settled(click);

    final later = await _fetchText(_string(click, 'href')!);

    expect(later, startsWith('REFUSED'),
        reason: 'a URL still readable after the call keeps the whole export '
            'in memory for the life of the page');
  });

  test('WONEPRPD7-5: the anchor is never attached to the document', () {
    final before = web.document.querySelectorAll('a').length;

    downloadTextFile(
        fileName: 'a.ics', content: _ics, mimeType: 'text/calendar');

    expect((_clicks.single['connected'] as JSBoolean).toDart, isFalse);
    expect(web.document.querySelectorAll('a').length, before);
  });

  test('WONEPRPD7-6: two exports in a row are two downloads of two files',
      () async {
    downloadTextFile(
        fileName: 'one.ics', content: _ics, mimeType: 'text/calendar');
    downloadTextFile(
        fileName: 'two.html',
        content: '<!doctype html><p>two</p>',
        mimeType: 'text/html');

    expect(_clicks, hasLength(2));
    await _settled(_clicks[0]);
    await _settled(_clicks[1]);
    expect(_string(_clicks[0], 'text'), _ics);
    expect(_string(_clicks[1], 'text'), '<!doctype html><p>two</p>');
    expect(_string(_clicks[1], 'type'), 'text/html');
    expect(_string(_clicks[0], 'href'),
        isNot(_string(_clicks[1], 'href')));
  });
}
