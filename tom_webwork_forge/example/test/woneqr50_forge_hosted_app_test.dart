/// woneqr50 item 4 — the Forge-hosted Webwork application (D12 §1.2) boots,
/// registers the module, keeps its settings in its own directory, and its
/// runners answer the rich clipboard the way the standalone app's do.
///
/// - **Boot.** The application is pumped whole — Forge's `ForgeShellScaffold`
///   over a real workspace folder — with a document named on its "command
///   line"; the document opens through the module into a Forge tab, and the
///   Webwork panels are docked.
/// - **Settings (woneqr28 a).** The module is given
///   `webworkForgeDeviceSettings(directory: <the app-support directory>)`, so
///   the container is this application's own file, beside nothing of the
///   standalone app's.
/// - **Clipboard (woneqr28 b).** The Linux and Windows runners carry the
///   `tom_webwork_app/clipboard` handler, the same native code as
///   `tom_webwork_app`'s runners, and the Dart half the module's copy reaches
///   sends each the payload shape its runner reads (as in WONEPRPD23).
///
/// **Deadline.** The settings container runs a key derivation, and the
/// payload tests name the clipboard placement, which runs a platform program
/// on macOS (seam TEST-DEADLINE).
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_reusable_ui/desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_forge_example/webwork_forge_example.dart';
import 'package:tom_test_support/roots.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = 'e0500000-0000-4000-8000-000000000041';

/// This package's directory, found from the repository root rather than the
/// working directory.
String get _example =>
    '${tomFindRepositoryRoot().path}/tom_webwork_forge/example';

String get _app => '${tomFindRepositoryRoot().path}/tom_webwork_app';

void main() {
  late Directory scratch, workspace, settings;
  late String zip;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    scratch = tomWorkspaceZtmp().createTempSync('woneqr50-example-');
    workspace = Directory('${scratch.path}/workspace')..createSync();
    settings = Directory('${scratch.path}/app-support')..createSync();
    zip = '${workspace.path}/handbook.webwork.zip';
    final app = webworkForgeDefaultApp(WebworkForgeHosting.fresh());
    await app.lifecycle.save(WebworkOpenDocument(
      locator: zip,
      document: WebworkDocument.of(rootId: _idRoot, sections: [
        WebworkSection(
          id: _idRoot,
          headline: 'Handbook',
          type: WebworkSectionType.container,
        ),
      ]),
    ));
    app.dispose();
  });

  tearDownAll(() {
    if (scratch.existsSync()) scratch.deleteSync(recursive: true);
  });

  group('WONEQR50-4 the Forge-hosted application', () {
    testWidgets('WONEQR50-4a: it boots a Forge shell with the module '
        'registered, and a document on its command line opens in a Forge tab '
        '[1004]', (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(WebworkForgeExampleApp(
        settingsDirectory: settings.path,
        workspace: workspace,
        open: [zip],
        secrets: TomInMemorySecretStore(),
        // No AI: probing the transports is a port scan.
        aiTransports: (_) => (_) => const [],
      ));
      final host = tester
          .state<WebworkForgeExampleAppState>(
              find.byType(WebworkForgeExampleApp))
          .host!;
      expect(find.byType(ForgeShellScaffold), findsOneWidget);
      expect(
        (host.shell.modules as DefaultModuleRegistry).allModules,
        contains(same(host.webwork)),
        reason: 'the application registers WebworkForgeModule',
      );

      await tester.runAsync(() async {
        await host.webwork.settingsLoaded;
        for (var i = 0; i < 200 && host.webwork.openEditors.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();
      expect(host.webwork.openEditors.keys, [zip]);
      expect(
        host.shell.systemState.openEditors.whereType<ForgeWebworkEditor>(),
        hasLength(1),
      );
      expect(find.byType(WebworkEditorPane), findsOneWidget,
          reason: 'the document renders in Forge\'s middle panel');
      expect(find.byType(WebworkExplorerPanel), findsOneWidget,
          reason: 'the Webwork panels dock in Forge\'s side panels');

      // woneqr28 (a): Webwork's settings, in this application's directory.
      expect(host.webwork.settings, isNotNull);
      final editor = host.webwork.openEditors[zip]!;
      await tester.runAsync(() async {
        expect(
          await editor.app.preferences.apply(const WebworkRoamingPreferences(
              themeMode: WebworkThemeMode.dark)),
          isTrue,
          reason: 'saved, not "applied, but not saved"',
        );
      });
      expect(
        File('${settings.path}/$webworkSettingsFileName')
            .existsSync(),
        isTrue,
        reason: 'the container is in the directory the application named',
      );

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });

    test('WONEQR50-4b: main hands the module its own app-support directory '
        '[1004]', () {
      final main = File('$_example/lib/main.dart').readAsStringSync();
      expect(main, contains('getApplicationSupportDirectory()'));
      expect(main, contains('settingsDirectory: support.path'));
      final host =
          File('$_example/lib/webwork_forge_example.dart').readAsStringSync();
      expect(host, contains('webworkForgeDeviceSettings(directory: '
          'settingsDirectory)'));
      expect(host, isNot(contains('placeOnClipboard')),
          reason: 'the copy reaches the runners through the default path');
    });
  });

  group('WONEQR50-4 the runners answer the rich clipboard', () {
    test('WONEQR50-4c: the Linux and Windows runners register the channel, '
        'the method and both arguments, and build the native half [1004]',
        () {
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
      expect(linux, contains('FL_VALUE_TYPE_UINT8_LIST'),
          reason: 'GTK reads html as bytes');
      expect(windows, contains('std::vector<uint8_t>'),
          reason: 'Win32 reads html as bytes');
      expect(read('linux/runner/CMakeLists.txt'),
          contains('webwork_clipboard_gtk.cc'));
      expect(read('windows/runner/CMakeLists.txt'),
          contains('webwork_clipboard_win32.cpp'));
    });

    test('WONEQR50-4d: the native clipboard code is the standalone app\'s, '
        'byte for byte, so the two cannot drift [1004]', () {
      for (final path in const [
        'linux/runner/webwork_clipboard_gtk.cc',
        'linux/runner/webwork_clipboard_gtk.h',
        'windows/runner/webwork_clipboard_win32.cpp',
        'windows/runner/webwork_clipboard_win32.h',
        'windows/runner/flutter_window.cpp',
        'windows/runner/flutter_window.h',
      ]) {
        expect(File('$_example/$path').readAsStringSync(),
            File('$_app/$path').readAsStringSync(),
            reason: path);
      }
      // The GTK runner differs only in the window title.
      String handler(String path) {
        final source = File(path).readAsStringSync();
        return source.substring(source.indexOf('static void clipboard_method'),
            source.indexOf('// Implements GApplication::activate.'));
      }

      expect(handler('$_example/linux/runner/my_application.cc'),
          handler('$_app/linux/runner/my_application.cc'));
    });

    group('WONEQR50-4e the payload each runner reads', () {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      late List<MethodCall> runner;

      setUp(() {
        runner = [];
        messenger.setMockMethodCallHandler(webworkClipboardChannel,
            (call) async {
          runner.add(call);
          return true;
        });
        messenger.setMockMethodCallHandler(
            SystemChannels.platform, (call) async => null);
      });

      tearDown(() {
        messenger.setMockMethodCallHandler(webworkClipboardChannel, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });

      test(
          'WONEQR50-4e1: Linux — html as UTF-8 bytes, text as it is, both in '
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

      test(
          'WONEQR50-4e2: Windows — html as a CF_HTML payload, text with CRLF '
          '[1004]', () async {
        final placed = await const TomRichClipboard(
          channel: webworkClipboardChannel,
          platform: 'windows',
        ).place(html: '<html><body><p>x</p></body></html>', text: 'a\nb');
        expect(placed, TomClipboardPlacement.both);
        final args = runner.single.arguments as Map;
        expect(latin1.decode((args['html'] as Uint8List).sublist(0, 12)),
            'Version:0.9\r');
        expect(args['text'], 'a\r\nb');
      });
    });
  });
}
