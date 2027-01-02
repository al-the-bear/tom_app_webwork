/// The measurements of route 1, run in one pass on whatever platform the
/// probe runs on (webwork 02a_woneb4): load and first render of a small and a
/// large document, scrolling, the round trip of a message and of an edit,
/// every protocol message both ways with large payloads, every text-changing
/// decision answered from Dart, memory with several panels, and on a phone
/// touch, selection and the on-screen keyboard.
///
/// `--dart-define=PROBE_ONLY=memory,touch` runs only the steps named. The
/// result is printed as one line `PROBE_RESULT <json>`; the steps print
/// `PROBE_STEP <name>`; `PROBE_HOLD <json>` marks a few seconds in which
/// tool/run_probe.sh samples the webview's own processes, and `PROBE_TAP` /
/// `PROBE_LONGPRESS` ask it for a touch at a screen position (Android).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'decisions.dart';
import 'fixtures.dart';
import 'host.dart';
import 'page_assets.dart';
import 'panel.dart';
import 'platform/web_support.dart';

/// The page → host messages of protocol version 1 (protocol section 4).
const List<String> pageMessageTypes = [
  'webviewReady',
  'reload',
  'reconnect',
  'setCrlf',
  'openInEditor',
  'openExternal',
  'renderMarkdown',
  'openMarkdownPreview',
  'applyEdit',
  'editState',
  'reviewMark',
  'reviewAllChanges',
  'reviewAuthorChanges',
  'assistQuestion',
  'assistCancel',
  'askAnswer',
  'askKeepFile',
  'navigateLink',
  'goBack',
  'goForward',
  'readingPosition',
  'mdBrowserGetGroups',
  'mdBrowserGetFiles',
  'mdBrowserLoadFile',
  'mdBrowserBrowseFile',
];

/// The host → page messages (protocol section 5).
const List<String> hostMessageTypes = [
  'mdContent',
  'somComments',
  'markdownHtml',
  'reconnected',
  'editResult',
  'actionDone',
  'reviewTeam',
  'assistOverlay',
  'askBar',
  'askBarClear',
  'navState',
  'scrollToAnchor',
  'mdBrowserGroups',
  'mdBrowserFiles',
  'mdBrowserBrowsedFile',
];

/// The payload sizes every message is sent with.
const List<int> payloadChars = [1024, 1 << 20, 4 << 20];

/// Where the runner opens and closes panels: the app.
abstract interface class PanelSurface {
  /// Opens a panel showing [shown] of [documents]; answers it once the
  /// webview exists.
  Future<PanelSlot> open(Map<String, String> documents, String shown);

  /// Closes [slot].
  Future<void> close(PanelSlot slot);

  /// The panel's position on the screen in logical pixels, and the
  /// device's pixel ratio.
  (Offset, double)? screenOrigin(PanelSlot slot);

  /// The panel's size in logical pixels.
  Size panelSize(PanelSlot slot);
}

/// Runs every measurement and answers the result.
class ProbeRunner {
  ProbeRunner(this.surface, this.assets, {this.log = _print});

  final PanelSurface surface;
  final PageAssets assets;
  final void Function(String) log;

  static void _print(String line) {
    debugPrint(line, wrapWidth: 1 << 30);
    postLogLine(line);
  }

  final Map<String, Object?> result = {};
  final List<String> errors = [];

  late final String _large = largeSomDocument();

  bool get _phone =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<Map<String, Object?>> run() async {
    result['platform'] = {
      'os': kIsWeb ? 'web' : defaultTargetPlatform.name,
      'load': platformPageLoad.name,
      'pageChars': assets.compose().length,
      'assetBytes': assets.assetBytes,
      'largeLines': '\n'.allMatches(_large).length,
      'largeChars': _large.length,
      'release': kReleaseMode,
    };
    const only = String.fromEnvironment('PROBE_ONLY');
    final chosen = only.isEmpty ? null : only.split(',').toSet();
    Future<void> step(String name, Future<void> Function() body) async {
      if (chosen != null && !chosen.contains(name)) return;
      log('PROBE_STEP $name');
      try {
        await body();
      } on Object catch (e, s) {
        errors.add('$name: $e');
        log('PROBE_ERROR $name: $e\n$s');
      }
    }

    await step('small', _small);
    await step('large', _large1);
    await step('roundTrip', _roundTrip);
    await step('decisions', _decisions);
    await step('transport', _transport);
    await step('memory', _memory);
    if (_phone) await step('touch', _touch);
    result['errors'] = errors;
    // In parts: Android's log cuts an entry at about 4 KB.
    final json = jsonEncode(result);
    const size = 800;
    final parts = (json.length + size - 1) ~/ size;
    for (var i = 0; i < parts; i++) {
      final end = math.min(json.length, (i + 1) * size);
      log('PROBE_RESULT_PART ${i + 1}/$parts ${json.substring(i * size, end)}');
    }
    return result;
  }

  Map<String, String> get _docs => {
    'small.md': smallDocument,
    'review.md': reviewDocument,
    'large.md': _large,
  };

  /// Opens a panel on [shown] and waits for its first render.
  Future<(PanelSlot, Map<String, Object?>)> _openRendered(String shown) async {
    final slot = await surface.open(_docs, shown);
    final rendered = await slot.next(
      'rendered',
      timeout: const Duration(minutes: 3),
    );
    return (slot, rendered);
  }

  Map<String, Object?> _firstRender(PanelSlot slot, Map<String, Object?> r) => {
    'readyMs': slot.readyAfter?.inMilliseconds,
    'firstRenderMs': slot.sinceCreated.elapsedMilliseconds,
    'renderJsMs': (r['ms'] as num?)?.round(),
    'blocks': r['blocks'],
    'scrollHeight': r['scrollHeight'],
    'consoleErrors': slot.consoleErrors.take(5).toList(),
  };

  Future<Map<String, Object?>> _scroll(PanelSlot slot, int steps) async {
    final done = slot.next('scrolled', timeout: const Duration(minutes: 2));
    await slot.call('scroll', [steps]);
    final r = await done;
    return {
      for (final k in [
        'frames',
        'totalMs',
        'mean',
        'p95',
        'max',
        'over33',
        'distance',
      ])
        k: r[k] is num ? double.parse((r[k] as num).toStringAsFixed(1)) : r[k],
    };
  }

  Future<void> _small() async {
    final (slot, r) = await _openRendered('small.md');
    result['small'] = {
      ..._firstRender(slot, r),
      'scroll': await _scroll(slot, 60),
    };
    await surface.close(slot);
  }

  Future<void> _large1() async {
    final (slot, r) = await _openRendered('large.md');
    final first = _firstRender(slot, r);
    // The same document again in the open panel: navigation to it.
    slot.host.show('small.md');
    await slot.next('rendered');
    final watch = Stopwatch()..start();
    final again = slot.next('rendered', timeout: const Duration(minutes: 3));
    slot.host.show('large.md');
    final r2 = await again;
    result['large'] = {
      ...first,
      'reRenderMs': watch.elapsedMilliseconds,
      'reRenderJsMs': (r2['ms'] as num?)?.round(),
      'scroll': await _scroll(slot, 240),
    };
    await surface.close(slot);
  }

  static Map<String, Object?> _stats(List<int> micros) {
    final sorted = [...micros]..sort();
    double ms(int us) => double.parse((us / 1000).toStringAsFixed(2));
    return {
      'n': sorted.length,
      'medianMs': ms(sorted[sorted.length ~/ 2]),
      'p95Ms': ms(
        sorted[math.min(sorted.length - 1, (sorted.length * 0.95).floor())],
      ),
      'maxMs': ms(sorted.last),
    };
  }

  Future<void> _roundTrip() async {
    final (slot, _) = await _openRendered('review.md');
    // The transport alone: a hook call and its report.
    final ping = <int>[];
    for (var i = 0; i < 40; i++) {
      final watch = Stopwatch()..start();
      final pong = slot.next('pong', where: (m) => m['id'] == i);
      await slot.call('ping', [i]);
      await pong;
      ping.add(watch.elapsedMicroseconds);
    }
    // A protocol round trip: renderMarkdown → markdownHtml.
    final protocol = <int>[];
    for (var i = 0; i < 30; i++) {
      final watch = Stopwatch()..start();
      final ack = slot.next('ack', where: (m) => m['ack'] == 'rt$i');
      await slot.call('postReal', [
        {
          'type': 'renderMarkdown',
          'title': 'T',
          'markdown': '**x** $i',
          '__probeAck': 'rt$i',
        },
      ]);
      await ack;
      protocol.add(watch.elapsedMicroseconds);
    }
    // An edit: applyEdit → editResult, then the new text rendered.
    final edit = <int>[];
    final editRendered = <int>[];
    for (var i = 0; i < 15; i++) {
      final lines = slot.host.documents['review.md']!.split('\n');
      final watch = Stopwatch()..start();
      final result = slot.next(
        'ack',
        where: (m) => m['ack'] == 'ed$i' && m['type'] == 'editResult',
      );
      final rendered = slot.next('rendered');
      await slot.call('postReal', [
        {
          'type': 'applyEdit',
          'editId': 'probe-$i',
          'filePath': 'review.md',
          'startLine': 2,
          'endLine': 3,
          'expected': lines[2],
          'replacement': 'Line one, edited $i times.',
          '__probeAck': 'ed$i',
        },
      ]);
      await result;
      edit.add(watch.elapsedMicroseconds);
      await rendered;
      editRendered.add(watch.elapsedMicroseconds);
    }
    result['roundTrip'] = {
      'ping': _stats(ping),
      'renderMarkdown': _stats(protocol),
      'editResult': _stats(edit),
      'editRendered': _stats(editRendered),
    };
    await surface.close(slot);
  }

  Future<void> _decisions() async {
    final (slot, _) = await _openRendered('review.md');
    final host = slot.host;
    final lines = reviewDocument.split('\n');
    final cases =
        <(String, Map<String, Object?>, String, String? Function(String))>[
          for (final (decision, line, markup) in [
            ('accept', 2, '{++added++}'),
            ('reject', 4, '{--removed--}'),
            ('accept', 6, '{~~old~>new~~}'),
            ('remove', 8, '{>>a note<<}'),
            ('remove', 10, '{==text==}{>>why<<}'),
            ('comment', 6, '{~~old~>new~~}'),
            ('edit', 8, '{>>a note<<}'),
          ])
            (
              'reviewMark $decision $markup',
              {
                'type': 'reviewMark',
                'filePath': 'review.md',
                'startLine': line,
                'endLine': line + 1,
                'expected': lines[line],
                'markup': markup,
                'occurrence': 0,
                'decision': decision,
                if (decision == 'comment' || decision == 'edit')
                  'text': 'probe note',
              },
              'actionDone',
              (text) => reviewMarkEdit(
                text,
                startLine: line,
                endLine: line + 1,
                expected: lines[line],
                markup: markup,
                occurrence: 0,
                decision: decision,
                text: decision == 'comment' || decision == 'edit'
                    ? 'probe note'
                    : null,
              ).text,
            ),
          for (final accept in [true, false])
            (
              'reviewAllChanges ${accept ? 'accept' : 'reject'}',
              {
                'type': 'reviewAllChanges',
                'filePath': 'review.md',
                'decision': accept ? 'accept' : 'reject',
              },
              'actionDone',
              (text) => decideAllChanges(text, accept: accept).$1,
            ),
          (
            'reviewAuthorChanges bob accept',
            {
              'type': 'reviewAuthorChanges',
              'filePath': 'review.md',
              'author': 'bob',
              'name': 'Bob',
              'decision': 'accept',
            },
            'actionDone',
            (text) => decideAuthorChanges(text, author: 'bob', accept: true).$1,
          ),
          (
            'applyEdit answer written',
            {
              'type': 'applyEdit',
              'editId': 'd1',
              'filePath': 'review.md',
              'startLine': 20,
              'endLine': 21,
              'expected': lines[20],
              'replacement': '> **Answer:** (a) yes',
            },
            'editResult',
            (text) => applyMdLineEdit(
              text,
              startLine: 20,
              endLine: 21,
              expected: lines[20],
              replacement: '> **Answer:** (a) yes',
            ).text,
          ),
          (
            'applyEdit refused, stale',
            {
              'type': 'applyEdit',
              'editId': 'd2',
              'filePath': 'review.md',
              'startLine': 2,
              'endLine': 3,
              'expected': 'not there',
              'replacement': 'x',
            },
            'editResult',
            (text) => null,
          ),
        ];
    final out = <Map<String, Object?>>[];
    var n = 0;
    for (final (name, message, answer, expected) in cases) {
      host.show('review.md', text: reviewDocument);
      await slot.next('rendered');
      final ack = 'dc${n++}';
      final want = expected(reviewDocument) ?? reviewDocument;
      final watch = Stopwatch()..start();
      final reply = slot.next(
        'ack',
        where: (m) => m['ack'] == ack && m['type'] == answer,
      );
      await slot.call('postReal', [
        {...message, '__probeAck': ack},
      ]);
      await reply;
      final got = host.documents['review.md']!;
      String timeless(String t) => t.replaceAll(RegExp(r'\{@[^}]*\}'), '{@T}');
      out.add({
        'name': name,
        'ok': timeless(got) == timeless(want),
        'changed': got != reviewDocument,
        'ms': watch.elapsedMilliseconds,
      });
    }
    result['decisions'] = out;
    await surface.close(slot);
  }

  Future<void> _transport() async {
    final (slot, _) = await _openRendered('small.md');
    final pageToHost = <String, Object?>{};
    final hostToPage = <String, Object?>{};
    var seq = 0;
    for (final chars in payloadChars) {
      var ok = 0;
      final times = <int>[];
      final failed = <String>[];
      for (final type in pageMessageTypes) {
        final s = seq++;
        final watch = Stopwatch()..start();
        final arrived = slot.host.events
            .firstWhere((m) => m['__probeSeq'] == s)
            .timeout(const Duration(seconds: 60));
        await slot.call('post', [
          {'type': type},
          chars,
          s,
        ]);
        try {
          final m = await arrived;
          if ((m['pad'] as String?)?.length == chars) {
            ok++;
            times.add(watch.elapsedMicroseconds);
          } else {
            failed.add('$type: pad ${(m['pad'] as String?)?.length}');
          }
        } on TimeoutException {
          failed.add('$type: timeout');
        }
      }
      pageToHost['$chars'] = {
        'types': pageMessageTypes.length,
        'ok': ok,
        if (times.isNotEmpty) ...{'time': _stats(times)},
        'failed': failed,
      };
    }
    for (final chars in payloadChars) {
      var ok = 0;
      final times = <int>[];
      final failed = <String>[];
      final pad = 'x' * chars;
      for (final type in hostMessageTypes) {
        final s = seq++;
        final watch = Stopwatch()..start();
        final arrived = slot.next(
          'received',
          where: (m) => m['seq'] == s,
          timeout: const Duration(seconds: 60),
        );
        await slot.post({
          'type': type,
          '__probeTransport': true,
          '__probeSeq': s,
          'pad': pad,
        });
        try {
          final m = await arrived;
          if (m['pad'] == chars) {
            ok++;
            times.add(watch.elapsedMicroseconds);
          } else {
            failed.add('$type: pad ${m['pad']}');
          }
        } on TimeoutException {
          failed.add('$type: timeout');
        }
      }
      hostToPage['$chars'] = {
        'types': hostMessageTypes.length,
        'ok': ok,
        if (times.isNotEmpty) ...{'time': _stats(times)},
        'failed': failed,
      };
    }
    result['transport'] = {'pageToHost': pageToHost, 'hostToPage': hostToPage};
    await surface.close(slot);
  }

  Future<void> _memory() async {
    final out = <Map<String, Object?>>[];
    Future<void> sample(int panels, List<PanelSlot> slots) async {
      final heaps = <Object?>[];
      for (final slot in slots) {
        final m = slot.next('memory');
        await slot.call('memory', ['p$panels']);
        final r = await m;
        heaps.add(r['jsHeap']);
      }
      final rss = processRss();
      out.add({
        'panels': panels,
        'appRssMb': rss == null ? null : (rss / (1 << 20)).round(),
        'jsHeapMb': [
          for (final h in heaps) h is num ? (h / (1 << 20)).round() : null,
        ],
      });
      log('PROBE_HOLD ${jsonEncode({'panels': panels})}');
      await Future<void>.delayed(const Duration(seconds: 8));
    }

    await sample(0, const []);
    final slots = <PanelSlot>[];
    for (var k = 1; k <= 5; k++) {
      final (slot, _) = await _openRendered('large.md');
      slots.add(slot);
      if (k == 1 || k == 3 || k == 5) await sample(k, slots);
    }
    for (final slot in slots) {
      await surface.close(slot);
    }
    result['memory'] = out;
  }

  Future<void> _touch() async {
    final (slot, _) = await _openRendered('review.md');
    final origin = surface.screenOrigin(slot);
    final out = <String, Object?>{};
    Future<Map<String, Object?>?> wait(String kind, Duration d) async {
      try {
        return await slot.next(kind, timeout: d);
      } on TimeoutException {
        return null;
      }
    }

    // Calibration: two taps at known screen points, and where the page saw
    // them. The page may be laid out at another scale than the screen (the
    // webview reports its viewport in `innerWidth` / `innerHeight`), so the
    // map from page to screen is measured, not assumed.
    (double, double, double, double)? map;
    if (origin != null) {
      final (offset, dpr) = origin;
      final box = surface.panelSize(slot);
      final points = [
        (offset.dx + box.width * 0.3, offset.dy + box.height * 0.35),
        (offset.dx + box.width * 0.7, offset.dy + box.height * 0.75),
      ];
      final seen = <Map<String, Object?>>[];
      for (final (x, y) in points) {
        final touch = wait('touch', const Duration(seconds: 30));
        log(
          'PROBE_TAP ${jsonEncode({'x': (x * dpr).round(), 'y': (y * dpr).round(), 'what': 'calibrate'})}',
        );
        final t = await touch;
        if (t != null) seen.add(t);
      }
      out['calibration'] = seen;
      if (seen.length == 2) {
        final cx0 = (seen[0]['x'] as num).toDouble();
        final cy0 = (seen[0]['y'] as num).toDouble();
        final cx1 = (seen[1]['x'] as num).toDouble();
        final cy1 = (seen[1]['y'] as num).toDouble();
        final sx = (points[1].$1 - points[0].$1) * dpr / (cx1 - cx0);
        final sy = (points[1].$2 - points[0].$2) * dpr / (cy1 - cy0);
        map = (
          points[0].$1 * dpr - cx0 * sx,
          sx,
          points[0].$2 * dpr - cy0 * sy,
          sy,
        );
        out['screenPerCssPx'] = [sx, sy];
      }
    }
    Future<Map<String, Object?>> rect(
      String selector,
      String tag, {
      bool scroll = true,
    }) async {
      final r = slot.next('rect', where: (m) => m['tag'] == tag);
      await slot.call('rect', [selector, tag, !scroll]);
      return r;
    }

    /// Taps (or long-presses) the element [selector] until the page sees the
    /// touch on it: each try measures it again right before, and a miss
    /// corrects the map by where the page saw the touch.
    Future<Map<String, Object?>?> hit(
      String selector,
      String tag,
      String kind,
      String expect,
    ) async {
      if (map == null) return null;
      var (ox, sx, oy, sy) = map;
      final first = await rect(selector, tag);
      out['rect_$tag'] = first;
      if (first['found'] != true) return null;
      Map<String, Object?>? seen;
      for (var attempt = 0; attempt < 3; attempt++) {
        final now = await rect(selector, '$tag$attempt', scroll: false);
        final x = ox + (now['x'] as num) * sx;
        final y = oy + (now['y'] as num) * sy;
        final touch = wait('touch', const Duration(seconds: 30));
        log(
          '$kind ${jsonEncode({'x': x.round(), 'y': y.round(), 'what': tag})}',
        );
        seen = await touch;
        out['${tag}Attempts'] = attempt + 1;
        if (seen == null) return null;
        if ('${seen['target']} ${seen['tagName']}'.contains(expect)) {
          return seen;
        }
        ox += ((now['x'] as num) - (seen['x'] as num)) * sx;
        oy += ((now['y'] as num) - (seen['y'] as num)) * sy;
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      return seen;
    }

    // A tap on the answer button: the page sees a touch and a click, the
    // answer editor opens and takes the focus, the keyboard rises.
    final click = wait('click', const Duration(seconds: 150));
    final focus = wait('focus', const Duration(seconds: 150));
    final keyboard = wait('viewport', const Duration(seconds: 150));
    out['touch'] = await hit(
      '.mdb-answer-btn',
      'answer',
      'PROBE_TAP',
      'mdb-answer-btn',
    );
    out['click'] = await click;
    out['focus'] = await focus;
    out['keyboard'] = await keyboard;
    // The answer field: the editor opened by the page, then a tap into its
    // text area — the user's tap that raises the on-screen keyboard.
    final opened = slot.next('clicked');
    await slot.call('clickEl', ['.mdb-answer-btn', 'answer']);
    await opened;
    await Future<void>.delayed(const Duration(seconds: 1));
    final fieldFocus = wait('focus', const Duration(seconds: 150));
    final fieldKeyboard = wait('viewport', const Duration(seconds: 150));
    out['fieldTouch'] = await hit(
      '.mdb-editor textarea',
      'field',
      'PROBE_TAP',
      'TEXTAREA',
    );
    out['fieldFocus'] = await fieldFocus;
    out['fieldKeyboard'] = await fieldKeyboard;
    // A long press on a paragraph: the page sees a selection.
    final selection = wait('selection', const Duration(seconds: 150));
    out['longPress'] = await hit('.mdb-block p', 'para', 'PROBE_LONGPRESS', '');
    out['selection'] = await selection;
    result['touch'] = out;
    await surface.close(slot);
  }
}

/// The page composed for a panel of this platform.
String composeFor(PageAssets assets, String panelId) =>
    assets.compose(panelId: panelId, toParent: kIsWeb);

/// A host for [documents] whose replies go to the panel [slot] holds.
ProbeHost hostFor(
  Map<String, String> documents,
  String shown,
  PanelSlot Function() slot,
) => ProbeHost(
  send: (m) => unawaited(slot().post(m)),
  documents: documents,
  shown: shown,
);
