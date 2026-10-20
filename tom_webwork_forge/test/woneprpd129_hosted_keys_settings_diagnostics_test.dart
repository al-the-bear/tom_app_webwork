/// woneprpd129 — D12 §5/§6: a hosted Webwork asks for a key through the
/// shell's dialog surface and keeps it, shows the same settings the standalone
/// app shows, and reports its diagnostics into Forge's Problems panel.
///
/// **Deadline.** A KDBX save and open run a key derivation.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = 'd1290000-0000-4000-8000-000000000001';
const _passphrase = 'correct horse';

WebworkDocument _doc() => WebworkDocument.of(rootId: _idRoot, sections: [
  WebworkSection(
    id: _idRoot,
    headline: 'Vault',
    type: WebworkSectionType.container,
  ),
]);

({DefaultShellApi shell, WebworkForgeModule module}) _hosted(
  GlobalKey<NavigatorState> navigatorKey,
) {
  final shell = DefaultShellApi.withDefaults(
    fileSystemSeed: const {},
    appName: 'forge',
    navigatorKey: navigatorKey,
  );
  final module = WebworkForgeModule(navigatorKey: navigatorKey);
  (shell.modules as DefaultModuleRegistry).register(module);
  module.activate(shell);
  return (shell: shell, module: module);
}

void main() {
  late Directory dir;
  late String kdbx;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = Directory.systemTemp.createTempSync('woneprpd129');
    kdbx = '${dir.path}/vault.webwork.kdbx';
    final hosting = WebworkForgeHosting.fresh();
    await hosting.keys.registerOverride(
      kdbx,
      const TomKeyMaterial(passphrase: _passphrase),
    );
    final app = webworkForgeDefaultApp(hosting);
    await app.lifecycle.save(
      WebworkOpenDocument(locator: kdbx, document: _doc()),
    );
    app.dispose();
  });

  tearDownAll(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  group('WONEPRPD129 §5 keys', () {
    testWidgets(
      'WONEPRPD129-1: a missing key is asked for on the shell\'s navigator, '
      'and Webwork keeps it [0930]',
      (tester) async {
        final navigatorKey = GlobalKey<NavigatorState>();
        final h = _hosted(navigatorKey);
        addTearDown(h.module.deactivate);
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigatorKey,
            home: const Scaffold(body: SizedBox()),
          ),
        );

        late Future<ForgeWebworkEditor?> opening;
        await tester.runAsync(() async {
          opening = h.module.openDocument(kdbx);
          await Future<void>.delayed(const Duration(milliseconds: 500));
        });
        await tester.pumpAndSettle();
        final field = find.byKey(const Key('webwork-key-passphrase'));
        expect(
          field,
          findsOneWidget,
          reason: 'the W11 prompt, raised on the host\'s navigator',
        );
        expect(
          tester.widget<TextField>(field).obscureText,
          isTrue,
          reason: 'a masked field — not Forge\'s clear-text input box',
        );
        await tester.enterText(field, _passphrase);
        await tester.tap(find.byKey(const Key('webwork-key-confirm')));
        await tester.pumpAndSettle();
        final editor = await tester.runAsync(() => opening);
        expect(
          editor,
          isNotNull,
          reason: 'the entered key opened the container',
        );

        // Held by Webwork: closing and reopening needs no second prompt.
        (h.shell.layout as DefaultLayoutController).closeEditor(editor!);
        await tester.runAsync(() async {
          opening = h.module.openDocument(kdbx);
          await Future<void>.delayed(const Duration(milliseconds: 500));
        });
        await tester.pumpAndSettle();
        expect(field, findsNothing);
        expect(await tester.runAsync(() => opening), isNotNull);
      },
    );

    test('WONEPRPD129-2: nothing in the adapter touches Forge\'s secrets, '
        'config or module storage [0930]', () {
      // The rule is structural — the shell renders, Webwork owns — so it is
      // checked where it would be broken. Comments are stripped: they explain
      // the rule by naming these.
      final lib = Directory(
        '${findWebworkRepoRoot().path}/tom_webwork_forge/lib',
      );
      final offenders = <String>[];
      for (final file in lib.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final code = file
            .readAsStringSync()
            .replaceAll(RegExp(r'//.*'), '')
            .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');
        if (RegExp(r'\.(secrets|config|storage)\b').hasMatch(code)) {
          offenders.add(file.path);
        }
      }
      expect(
        offenders,
        isEmpty,
        reason: 'a Webwork key or setting must never reach a Forge store',
      );
    });
  });

  group('WONEPRPD129 §5 settings', () {
    testWidgets(
      'WONEPRPD129-3: the config panel shows exactly the standalone settings '
      'sections [0930]',
      (tester) async {
        Set<Type> sections(WidgetTester tester) => {
          for (final element
              in find
                  .descendant(
                    of: find.byKey(const Key('webwork-settings-panel')),
                    matching: find.byWidgetPredicate(
                      (w) =>
                          w.runtimeType.toString().endsWith('SettingsSection'),
                    ),
                  )
                  .evaluate())
            element.widget.runtimeType,
        };

        // The standalone rendering: the panel over a plain state.
        final standalone = webworkForgeDefaultApp(WebworkForgeHosting.fresh());
        addTearDown(standalone.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WebworkAppScope(
                state: standalone,
                child: const WebworkSettingsPanel(),
              ),
            ),
          ),
        );
        final expected = sections(tester);
        expect(expected, isNotEmpty);

        // The Forge rendering: the module's config panel over an open document.
        final navigatorKey = GlobalKey<NavigatorState>();
        final h = _hosted(navigatorKey);
        addTearDown(h.module.deactivate);
        final bundle = '${dir.path}/notes.webwork';
        await tester.runAsync(() async {
          final app = webworkForgeDefaultApp(WebworkForgeHosting.fresh());
          await app.lifecycle.save(
            WebworkOpenDocument(locator: bundle, document: _doc()),
          );
          app.dispose();
          await h.module.openDocument(bundle);
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigatorKey,
            home: Scaffold(
              body: Builder(builder: h.module.configPanels.single.builder),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          sections(tester),
          expected,
          reason:
              'a group added to the settings panel appears in both hosts '
              'with no edit to the adapter',
        );
      },
    );
  });

  group('WONEPRPD129 §6 diagnostics', () {
    test('WONEPRPD129-4: a failed open is a problem in Forge\'s Problems panel '
        '[0930]', () async {
      final h = _hosted(GlobalKey<NavigatorState>());
      addTearDown(h.module.deactivate);
      final missing = '${dir.path}/missing.webwork.zip';
      expect(await h.module.openDocument(missing), isNull);
      final problems = (h.shell.diagnostics as DefaultDiagnosticManager).all;
      final problem = problems.singleWhere((d) => d.source == 'webwork');
      expect(problem.code, 'document.open.failed');
      expect(problem.uri, Uri.file(missing));
      expect(problem.severity.name, 'error');
    });

    test('WONEPRPD129-5: only warnings and errors reach the panel, and each '
        'document keeps its newest [0930]', () {
      final h = _hosted(GlobalKey<NavigatorState>());
      addTearDown(h.module.deactivate);
      final collection = h.shell.diagnostics.createCollection('probe');
      final sink = WebworkForgeDiagnostics(collection, perDocument: 2);
      for (final level in TomDiagnosticLevel.values) {
        sink.log(
          TomDiagnosticEvent(
            level: level,
            operation: 'probe.${level.name}',
            fields: const {'locator': '/w/a.webwork.zip'},
          ),
        );
      }
      sink.log(
        TomDiagnosticEvent(
          level: TomDiagnosticLevel.warn,
          operation: 'probe.nowhere',
          fields: const {},
        ),
      );
      final manager = h.shell.diagnostics as DefaultDiagnosticManager;
      expect(
        manager.forUri(Uri.file('/w/a.webwork.zip')).map((d) => d.code),
        ['probe.error', 'probe.warn'],
        reason: 'error and warn; info and debug stay in the log',
      );
      expect(
        manager.forUri(WebworkForgeDiagnostics.workspaceUri),
        hasLength(1),
      );

      for (var i = 0; i < 3; i++) {
        sink.log(
          TomDiagnosticEvent(
            level: TomDiagnosticLevel.error,
            operation: 'probe.more$i',
            fields: const {'locator': '/w/a.webwork.zip'},
          ),
        );
      }
      expect(
        manager.forUri(Uri.file('/w/a.webwork.zip')).map((d) => d.code),
        ['probe.more1', 'probe.more2'],
        reason: 'the newest per document',
      );
    });
  });
}
