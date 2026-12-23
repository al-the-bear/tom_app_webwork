/// woneqr50 item 4 — Webforge's runners answer the rich clipboard the way
/// the standalone app's do: the Linux and Windows runners carry the
/// `tom_webwork_app/clipboard` handler, the same native code as
/// `tom_webwork_app`'s runners, and the Dart half the module's copy reaches
/// sends each the payload shape its runner reads (as in WONEPRPD23). The
/// macOS runner is the standalone app's too: the protected copy's channel
/// half, and no sandbox (WONECMPC33-4).
///
/// **Deadline.** The payload tests name the clipboard placement, which runs a
/// platform program on macOS (seam TEST-DEADLINE).
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_host_ui/desktop.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_test_support/roots.dart';

/// This package's directory, found from the repository root rather than the
/// working directory.
String get _example => '${tomFindRepositoryRoot().path}/tom_webwork_webforge';

String get _app => '${tomFindRepositoryRoot().path}/tom_webwork_app';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('WONEQR50-4 the runners answer the rich clipboard', () {
    test('WONEQR50-4-C: the Linux and Windows runners register the channel, '
        'the method and both arguments, and build the native half [1004]', () {
      String read(String path) => File('$_example/$path').readAsStringSync();
      final linux = read('linux/runner/my_application.cc');
      final windows = read('windows/runner/flutter_window.cpp');
      expect(webworkClipboardChannel.name, 'tom_webwork_app/clipboard');
      for (final source in [linux, windows]) {
        expect(source, contains('"${webworkClipboardChannel.name}"'));
        expect(source, contains('"place"'));
        expect(source, contains('"html"'));
        expect(source, contains('"text"'));
      }
      expect(
        linux,
        contains('FL_VALUE_TYPE_UINT8_LIST'),
        reason: 'GTK reads html as bytes',
      );
      expect(
        windows,
        contains('std::vector<uint8_t>'),
        reason: 'Win32 reads html as bytes',
      );
      expect(
        read('linux/runner/CMakeLists.txt'),
        contains('webwork_clipboard_gtk.cc'),
      );
      expect(
        read('windows/runner/CMakeLists.txt'),
        contains('webwork_clipboard_win32.cpp'),
      );
    });

    test('WONEQR50-4-D: the native clipboard code is the standalone app\'s, '
        'byte for byte, so the two cannot drift [1004]', () {
      for (final path in const [
        'linux/runner/webwork_clipboard_gtk.cc',
        'linux/runner/webwork_clipboard_gtk.h',
        'windows/runner/webwork_clipboard_win32.cpp',
        'windows/runner/webwork_clipboard_win32.h',
        'windows/runner/flutter_window.cpp',
        'windows/runner/flutter_window.h',
      ]) {
        expect(
          File('$_example/$path').readAsStringSync(),
          File('$_app/$path').readAsStringSync(),
          reason: path,
        );
      }
      // The GTK runner differs only in the window title.
      String handler(String path) {
        final source = File(path).readAsStringSync();
        return source.substring(
          source.indexOf('static void clipboard_method'),
          source.indexOf('// Implements GApplication::activate.'),
        );
      }

      expect(
        handler('$_example/linux/runner/my_application.cc'),
        handler('$_app/linux/runner/my_application.cc'),
      );
    });

    test('WONECMPC33-4: the macOS runner is the standalone app\'s — the '
        'protected copy\'s channel, and no sandbox, since the standalone AI '
        'transport runs the user\'s Node [1104]', () {
      for (final path in const [
        'macos/Runner/MainFlutterWindow.swift',
        'macos/Runner/Release.entitlements',
        'macos/Runner/DebugProfile.entitlements',
      ]) {
        expect(
          File('$_example/$path').readAsStringSync(),
          File('$_app/$path').readAsStringSync(),
          reason: path,
        );
      }
      final info = File(
        '$_example/macos/Runner/Configs/AppInfo.xcconfig',
      ).readAsStringSync();
      expect(info, contains('PRODUCT_NAME = Webforge'));
      expect(
        info,
        contains('PRODUCT_BUNDLE_IDENTIFIER = com.althebear.webforge'),
      );
    });

    group('WONEQR50-4-E the payload each runner reads', () {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      late List<MethodCall> runner;

      setUp(() {
        runner = [];
        messenger.setMockMethodCallHandler(webworkClipboardChannel, (
          call,
        ) async {
          runner.add(call);
          return true;
        });
        messenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => null,
        );
      });

      tearDown(() {
        messenger.setMockMethodCallHandler(webworkClipboardChannel, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });

      test('WONEQR50-4-E1: Linux — html as UTF-8 bytes, text as it is, both in '
          'one act [1004]', () async {
        final placed = await const TomRichClipboard(
          channel: webworkClipboardChannel,
          platform: 'linux',
        ).place(html: '<p>Grüße</p>', text: 'Grüße\nzwei');
        expect(placed, TomClipboardPlacement.both);
        final args = runner.single.arguments as Map;
        expect(runner.single.method, 'place');
        expect(utf8.decode(args['html'] as Uint8List), '<p>Grüße</p>');
        expect(args['text'], 'Grüße\nzwei');
      });

      test('WONEQR50-4-E2: Windows — html as a CF_HTML payload, text with CRLF '
          '[1004]', () async {
        final placed = await const TomRichClipboard(
          channel: webworkClipboardChannel,
          platform: 'windows',
        ).place(html: '<html><body><p>x</p></body></html>', text: 'a\nb');
        expect(placed, TomClipboardPlacement.both);
        final args = runner.single.arguments as Map;
        expect(
          latin1.decode((args['html'] as Uint8List).sublist(0, 12)),
          'Version:0.9\r',
        );
        expect(args['text'], 'a\r\nb');
      });
    });
  });
}
