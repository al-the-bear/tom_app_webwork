/// woneqr50 item 6 — D12 §4.3 and §4.2, the two halves of the module's
/// contract that had no test.
///
/// - **§4.3** `deactivate()` cancels the module's subscriptions to the shell
///   and releases every document state it opened: "no global state persists
///   across deactivate".
/// - **§4.2** when embedded, Webwork renders no top-level app shell of its
///   own: `buildMain` is the editor pane, and the D4 chrome around it — the
///   shell, the icon bar, the status line, the activity bar and side panel —
///   is Forge's to provide.
///
/// Both run against Forge's own `DefaultShellApi`, over documents written to
/// the workspace `ztmp` by Webwork's own lifecycle.
///
/// **Deadline.** Opening a document goes through the storage layer.
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = 'e0500000-0000-4000-8000-000000000061';

WebworkDocument _doc() => WebworkDocument.of(rootId: _idRoot, sections: [
      WebworkSection(
        id: _idRoot,
        headline: 'Handbook',
        type: WebworkSectionType.container,
      ),
    ]);

DefaultShellApi _shell() => DefaultShellApi.withDefaults(
      fileSystemSeed: const {},
      appName: 'forge',
      navigatorKey: GlobalKey<NavigatorState>(),
    );

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

bool _disposed(ChangeNotifier notifier) {
  try {
    ChangeNotifier.debugAssertNotDisposed(notifier);
    return false;
  } on FlutterError {
    return true;
  }
}

void main() {
  late Directory dir;
  late String zip, bundle;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = workspaceZtmp().createTempSync('woneqr50-lifecycle-');
    zip = '${dir.path}/handbook.webwork.zip';
    bundle = '${dir.path}/notes.webwork';
    final app = webworkForgeDefaultApp(WebworkForgeHosting.fresh());
    for (final locator in [zip, bundle]) {
      await app.lifecycle.save(
        WebworkOpenDocument(locator: locator, document: _doc()),
      );
    }
    app.dispose();
  });

  tearDownAll(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  group('WONEQR50-6 §4.3 deactivate', () {
    test('WONEQR50-6a: deactivate releases every opened document, its editor '
        'and its state [1004]', () async {
      final shell = _shell();
      final module = WebworkForgeModule();
      (shell.modules as DefaultModuleRegistry).register(module);
      module.activate(shell);

      final editors = [
        (await module.openDocument(zip))!,
        (await module.openDocument(bundle))!,
      ];
      expect(module.openEditors, hasLength(2));
      expect(module.activeEditor.value, isNotNull);

      module.deactivate();

      expect(module.openEditors, isEmpty);
      expect(module.activeEditor.value, isNull);
      for (final editor in editors) {
        expect(_disposed(editor.app), isTrue,
            reason: 'the document state ${editor.documentLocator} outlived '
                'the module that opened it');
        expect(_disposed(editor.isDirty as ChangeNotifier), isTrue,
            reason: 'the editor was not disposed');
      }
    });

    test('WONEQR50-6b: deactivate cancels the shell subscriptions — the old '
        'shell\'s events no longer reach the module [1004]', () async {
      final first = _shell();
      final module = WebworkForgeModule();
      module.activate(first);
      module.deactivate();

      // Re-activated on a second shell, with a document open there.
      final second = _shell();
      module.activate(second);
      addTearDown(module.deactivate);
      final editor = (await module.openDocument(zip))!;
      expect(module.openEditors.keys, [zip]);

      // The first shell now opens and closes that very editor. A subscription
      // still listening to it would read the close as this document's and
      // release it out from under the second shell.
      first.layout.openEditor(editor, editor.uri);
      await _settle();
      (first.layout as DefaultLayoutController).closeEditor(editor);
      await _settle();

      expect(module.openEditors.keys, [zip],
          reason: 'an event from a shell the module was deactivated on '
              'reached it, so deactivate left a subscription live');
      expect(_disposed(editor.app), isFalse);
    });
  });

  group('WONEQR50-6 §4.2 no D4 shell when embedded', () {
    testWidgets('WONEQR50-6c: buildMain renders the editor pane and none of '
        'the D4 shell chrome [1004]', (tester) async {
      final module = WebworkForgeModule();
      final shell = (await tester.runAsync(() async => _shell()))!;
      module.activate(shell);
      addTearDown(module.deactivate);
      final editor = (await tester.runAsync(() => module.openDocument(zip)))!;
      await tester.runAsync(_settle);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Builder(builder: editor.buildMain)),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(WebworkEditorPane), findsOneWidget,
          reason: 'the same pane the standalone shell renders');
      for (final chrome in const [
        WebworkShell,
        WebworkDesktopShell,
        WebworkPhoneShell,
        WebworkIconBar,
        WebworkStatusLine,
        WebworkOverlayCluster,
      ]) {
        expect(find.byType(chrome), findsNothing,
            reason: '$chrome is D4 shell chrome; embedded, Forge provides it');
      }
      // The activity bar and side panel are private to the desktop shell;
      // their keys are what is visible of them.
      expect(find.byKey(const Key('webwork-side-panel')), findsNothing);
      expect(find.byKey(const Key('webwork-action-save')), findsNothing,
          reason: 'the icon bar\'s save is Forge\'s File > Save here');
    });
  });
}
