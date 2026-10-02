/// woneprpd23 — the rich clipboard on Linux and Windows.
///
/// No clipboard is written by this suite: a suite that destroys the clipboard
/// of whoever runs it pays a real cost for a weak claim. What is tested is
/// what can be *wrong* and is a pure function of two strings — the CF_HTML
/// payload and its byte offsets, the Windows line endings — and what the
/// flow does with each answer a runner can give, over a channel the test
/// answers itself.
///
/// The runners' own halves are native code. The Linux one was driven against
/// a real X server; see the package README for what was observed.
///
/// **Deadline.** This file spawns a child — it names the clipboard placement, which runs a platform program — so it states its own
/// harness bound (seam TEST-DEADLINE).
@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// A CF_HTML payload taken apart the way a reader takes it apart: by the
/// numbers in its descriptor, applied to its bytes.
class _CfHtml {
  _CfHtml(this.bytes) {
    final head = latin1.decode(bytes.sublist(0, 200.clamp(0, bytes.length)));
    for (final name in ['StartHTML', 'EndHTML', 'StartFragment', 'EndFragment']) {
      offsets[name] =
          int.parse(RegExp('$name:(\\d+)\r\n').firstMatch(head)!.group(1)!);
    }
    version = RegExp('^Version:([0-9.]+)\r\n').firstMatch(head)!.group(1)!;
  }

  final Uint8List bytes;
  final offsets = <String, int>{};
  late final String version;

  String get html => utf8
      .decode(bytes.sublist(offsets['StartHTML']!, offsets['EndHTML']!));
  String get fragment => utf8.decode(
      bytes.sublist(offsets['StartFragment']!, offsets['EndFragment']!));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WONEPRPD23 — the CF_HTML payload', () {
    test('WONEPRPD23-1: the four offsets are byte offsets, and they select '
        'what they name', () {
      const html = '<html><head><meta charset="utf-8"></head>'
          '<body><h1>Grüße — π</h1><p>He said "hi".</p></body></html>';
      final cf = _CfHtml(webworkCfHtml(html));

      expect(cf.version, '0.9');
      expect(cf.fragment, '<h1>Grüße — π</h1><p>He said "hi".</p>',
          reason: 'characters above ASCII take more than one byte each; an '
              'offset counted in characters lands inside one');
      expect(cf.html, startsWith('<html>'));
      expect(cf.html, endsWith('</html>'));
      expect(cf.offsets['EndHTML'], cf.bytes.length);
    });

    test('WONEPRPD23-2: the fragment sits between its two markers', () {
      final cf = _CfHtml(webworkCfHtml('<html><body><p>x</p></body></html>'));
      final bytes = cf.bytes;
      String before(int at, int n) => utf8.decode(bytes.sublist(at - n, at));
      String after(int at, int n) => utf8.decode(bytes.sublist(at, at + n));

      expect(before(cf.offsets['StartFragment']!, 20), '<!--StartFragment-->');
      expect(after(cf.offsets['EndFragment']!, 18), '<!--EndFragment-->');
      expect('<!--StartFragment-->'.allMatches(cf.html), hasLength(1));
      expect('<!--EndFragment-->'.allMatches(cf.html), hasLength(1));
    });

    test('WONEPRPD23-3: the descriptor is the same length whatever it states',
        () {
      int head(String html) => _CfHtml(webworkCfHtml(html)).offsets['StartHTML']!;
      final small = head('<body>x</body>');
      final large = head('<body>${'é' * 200000}</body>');
      expect(large, small);
      expect(
          _CfHtml(webworkCfHtml('<body>${'é' * 200000}</body>')).fragment,
          'é' * 200000);
    });

    test('WONEPRPD23-4: a body tag with attributes, in any case, is found',
        () {
      final cf = _CfHtml(
          webworkCfHtml('<HTML><BODY class="a" lang="de">ä</BODY></HTML>'));
      expect(cf.fragment, 'ä');
      expect(cf.html, contains('<BODY class="a" lang="de"><!--StartFragment-->'));
    });

    test('WONEPRPD23-5: a document with no body is given one', () {
      final cf = _CfHtml(webworkCfHtml('<p>bare</p>'));
      expect(cf.fragment, '<p>bare</p>');
      expect(cf.html,
          '<html><body><!--StartFragment--><p>bare</p>'
          '<!--EndFragment--></body></html>');
    });

    test('WONEPRPD23-6: an empty body is an empty fragment, not a crash', () {
      final cf = _CfHtml(webworkCfHtml('<html><body></body></html>'));
      expect(cf.fragment, isEmpty);
      expect(cf.offsets['StartFragment'], cf.offsets['EndFragment']);
    });

    test('WONEPRPD23-7: the word "body" in the text is not the body tag', () {
      final cf = _CfHtml(webworkCfHtml(
          '<html><body><p>a </body> in prose: &lt;/body&gt;</p>'
          '<p>end</p></body></html>'));
      // The LAST closing tag ends the body.
      expect(cf.fragment, endsWith('<p>end</p>'));
    });

    test('WONEPRPD23-8: the payload is the rendering §8 produces, whole', () {
      const html = '<!DOCTYPE html>\n<html>\n<head>\n<meta charset="utf-8">\n'
          '<title>T</title>\n</head>\n<body>\n<h1>T</h1>\n</body>\n</html>\n';
      final cf = _CfHtml(webworkCfHtml(html));
      expect(cf.html.replaceAll('<!--StartFragment-->', '')
          .replaceAll('<!--EndFragment-->', ''), html);
      expect(cf.fragment, '\n<h1>T</h1>\n');
    });
  });

  group('WONEPRPD23 — Windows text', () {
    test('WONEPRPD23-9: every line break becomes CRLF, once', () {
      expect(webworkWindowsText('a\nb\r\nc\rd'), 'a\r\nb\r\nc\r\nd');
      expect(webworkWindowsText('a\r\n\r\nb'), 'a\r\n\r\nb');
      expect(webworkWindowsText('no break'), 'no break');
    });
  });

  group('WONEPRPD23 — what the flow does with a runner\'s answer', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<MethodCall> runner;
    late List<MethodCall> platform;

    void answer(Object? Function(MethodCall call)? handler) {
      messenger.setMockMethodCallHandler(
        webworkClipboardChannel,
        handler == null
            ? null
            : (call) async {
                runner.add(call);
                return handler(call);
              },
      );
    }

    setUp(() {
      runner = [];
      platform = [];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        platform.add(call);
        return null;
      });
    });

    tearDown(() {
      answer(null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    Iterable<MethodCall> plainPlacements() =>
        platform.where((c) => c.method == 'Clipboard.setData');

    test('WONEPRPD23-10: Linux — both, in one act, as the bytes they are',
        () async {
      answer((_) => true);
      final placed = await placeWebworkClipboard(
          html: '<p>Grüße</p>', text: 'Grüße\nzwei', platform: 'linux');

      expect(placed, WebworkClipboardPlacement.both);
      final args = runner.single.arguments as Map;
      expect(runner.single.method, 'place');
      expect(utf8.decode(args['html'] as Uint8List), '<p>Grüße</p>');
      expect(args['text'], 'Grüße\nzwei',
          reason: 'GTK writes the line endings each target asks for');
      expect(plainPlacements(), isEmpty,
          reason: 'a plain flavor placed beside it would be a second act, and '
              'a clipboard keeps only the last');
    });

    test('WONEPRPD23-11: Windows — both, the HTML as a CF_HTML payload and '
        'the text with CRLF', () async {
      answer((_) => true);
      final placed = await placeWebworkClipboard(
          html: '<html><body><p>Grüße</p></body></html>',
          text: 'Grüße\nzwei',
          platform: 'windows');

      expect(placed, WebworkClipboardPlacement.both);
      final args = runner.single.arguments as Map;
      expect(_CfHtml(args['html'] as Uint8List).fragment, '<p>Grüße</p>');
      expect(args['text'], 'Grüße\r\nzwei');
      expect(plainPlacements(), isEmpty);
    });

    for (final os in ['linux', 'windows']) {
      test('WONEPRPD23-12 $os: a runner that refuses leaves the plain flavor '
          'and says one', () async {
        answer((_) => false);
        final placed = await placeWebworkClipboard(
            html: '<p>x</p>', text: 'x', platform: os);

        expect(placed, WebworkClipboardPlacement.plainTextOnly);
        expect(
            (plainPlacements().single.arguments as Map)['text'], 'x');
      });

      test('WONEPRPD23-13 $os: a runner that raises is a refusal, not a '
          'failed copy', () async {
        answer((_) => throw PlatformException(code: 'bad-arguments'));
        final placed = await placeWebworkClipboard(
            html: '<p>x</p>', text: 'x', platform: os);
        expect(placed, WebworkClipboardPlacement.plainTextOnly);
        expect(plainPlacements(), hasLength(1));
      });

      test('WONEPRPD23-14 $os: a runner with no clipboard code is one '
          'flavor', () async {
        // No handler: the channel answers MissingPluginException.
        final placed = await placeWebworkClipboard(
            html: '<p>x</p>', text: 'x', platform: os);
        expect(placed, WebworkClipboardPlacement.plainTextOnly);
        expect(plainPlacements(), hasLength(1));
      });
    }

    test('WONEPRPD23-15: a platform with no rich clipboard never asks the '
        'runner', () async {
      answer((_) => true);
      final placed = await placeWebworkClipboard(
          html: '<p>x</p>', text: 'x', platform: 'fuchsia');
      expect(placed, WebworkClipboardPlacement.plainTextOnly);
      expect(runner, isEmpty);
    });
  });

  group('WONEPRPD23 — the runners carry the code the flow calls', () {
    // The channel name and the method are written three times — in Dart, in
    // the GTK runner, in the Win32 runner — and a name that drifts is a
    // MissingPluginException at run time, on a platform nobody is looking at.
    test('WONEPRPD23-16: one channel name and one method, in all three',
        () {
      // The runners are the standalone application's; the Dart half that
      // calls them lives here, so the check reads across the package line.
      final app = '${findWebworkRepoRoot().path}/tom_webwork_app';
      String read(String path) => File('$app/$path').readAsStringSync();
      final linux = read('linux/runner/my_application.cc');
      final windows = read('windows/runner/flutter_window.cpp');

      expect(webworkClipboardChannel.name, 'tom_webwork_app/clipboard');
      for (final source in [linux, windows]) {
        expect(source, contains('"${webworkClipboardChannel.name}"'));
        expect(source, contains('"place"'));
        expect(source, contains('"html"'));
        expect(source, contains('"text"'));
      }
      expect(read('linux/runner/CMakeLists.txt'),
          contains('webwork_clipboard_gtk.cc'));
      expect(read('windows/runner/CMakeLists.txt'),
          contains('webwork_clipboard_win32.cpp'));
    });
  });
}
