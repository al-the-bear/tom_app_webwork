/// woneqr49 item 3 — D33 §3.3: two open script sections share one parsed
/// summary store.
///
/// `SummaryScopeRegistry` holds one parsed model per scope; every editor of the
/// scope builds its own cheap driver over it. The upstream suite holds the
/// registry to that. This holds Webwork to it: through this root's generated
/// `SummaryScopes.initialize` and the shell, with two script sections open side
/// by side and both analysing, the registry still holds one `webwork-script`
/// scope — the one start-up parsed — and the adapter each editor builds
/// resolves to that same model. A second start-up call parses nothing.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_dart_analysis/tom_dart_analysis.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_app/generated/summary_scopes.g.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_script_editor/tom_webwork_script_editor.dart';

const _locator = '/docs/two_scripts.webwork';
const _idRoot = '00000000-0000-4000-8000-0000000e4901';
const _idFirst = '00000000-0000-4000-8000-0000000e4902';
const _idSecond = '00000000-0000-4000-8000-0000000e4903';

WebworkSection _script(String id, String headline) => WebworkSection(
      id: id,
      headline: headline,
      type: WebworkBodyKind.script,
      content: const {
        'language': 'dart',
        // An undefined name, so each editor's analysis has something to say
        // and its arrival shows that editor analysed.
        'source': 'void main() { declaredNowhere; }',
      },
    );

WebworkDocument _document() => WebworkDocument.of(rootId: _idRoot, sections: [
      WebworkSection(
        id: _idRoot,
        headline: 'Scripts',
        type: WebworkBodyKind.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: _idFirst)),
          WebworkChild(ref: WebworkRef(sectionId: _idSecond)),
        ],
      ),
      _script(_idFirst, 'First'),
      _script(_idSecond, 'Second'),
    ])
      ..markClean();

void main() {
  testWidgets(
    'WONEQR49-3-A: two script sections open side by side analyse over the one '
    'parsed store start-up registered',
    (tester) async {
      tester.view.physicalSize = const Size(2000, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final opening = (await tester.runAsync(
        () => openWebworkDartScriptEditor(
          initializeScopes: SummaryScopes.initialize,
        ),
      ))!;
      expect(opening.unavailableReason, isNull);
      final registry = SummaryScopeRegistry.instance;
      final scope = registry.scope(webworkScriptEditorScope);
      expect(scope, isNotNull);
      final scopes = registry.length;

      final keys = WebworkKeyController(
        provider: TomKdbxKeyProvider(),
        store: TomInMemoryKeyStore(),
      );
      final app = WebworkAppState(
        workspace: WebworkWorkspaceController(),
        lifecycle: WebworkLifecycleController(
          keys: keys,
          backends: const [TomLocalFileSystemStorage()],
        ),
        keys: keys,
      )..scriptSourceEditor = opening.editor;
      addTearDown(app.dispose);
      registerWebworkContentViews(app);
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: app,
            child: const Scaffold(body: SafeArea(child: WebworkShell())),
          ),
        ),
      );
      app.workspace.openDocument(
            WebworkOpenDocument(locator: _locator, document: _document()));
      app.tabs
        ..openSection(locator: _locator, sectionId: _idFirst)
        ..openSection(locator: _locator, sectionId: _idSecond, split: true);
      await tester.pumpAndSettle();

      final editors = find.byType(SummaryBackedDartCodeEditor);
      expect(editors, findsNWidgets(2), reason: 'both sections are on screen');
      for (final editor in tester.widgetList<SummaryBackedDartCodeEditor>(
        editors,
      )) {
        expect(editor.scope, webworkScriptEditorScope,
            reason: 'an editor of the scope resolves the registry\'s store; '
                'one given asset paths would parse its own');
      }

      // Both analyse — the diagnostics strip of each arrives.
      final strips = find.byKey(const Key('webwork-script-diagnostics'));
      for (var i = 0; i < 40 && strips.evaluate().length < 2; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)),
        );
        await tester.pump(const Duration(milliseconds: 600));
      }
      expect(strips, findsNWidgets(2));

      // And the registry still holds the one model start-up parsed.
      expect(registry.length, scopes);
      expect(identical(registry.scope(webworkScriptEditorScope), scope),
          isTrue);

      // What each editor builds, built twice: both resolve that model.
      final first = SummaryBackedDartAnalysisAdapter.scope(
        webworkScriptEditorScope,
      );
      final second = SummaryBackedDartAnalysisAdapter.scope(
        webworkScriptEditorScope,
      );
      await tester.runAsync(() async {
        await first.ensureInitialized();
        await second.ensureInitialized();
      });
      expect(identical(first.debugResolvedScope!.model, scope!.model), isTrue);
      expect(identical(second.debugResolvedScope!.model, scope.model), isTrue);

      // A second start-up registration reuses it rather than parsing again.
      await tester.runAsync(SummaryScopes.initialize);
      expect(identical(registry.scope(webworkScriptEditorScope)!.model,
          scope.model), isTrue);
      registry.release(webworkScriptEditorScope);

      // Let the editors' analysis debounce expire, and unmount.
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );
}
