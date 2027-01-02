/// woneprpd143 — D33 §3's analyzer-backed script editor, in the build a user
/// installs.
///
/// The opener must prove analysis works before offering the editor, a script
/// section must show it with its diagnostics, those diagnostics must be
/// advisory — Run is unaffected — and a build whose opening failed must keep
/// the §3.7 editor and say why in the log.
library;

// Section references: D33

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_dart_analysis/tom_dart_analysis.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_app/generated/summary_scopes.g.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_script_editor/tom_webwork_script_editor.dart';

const _locator = '/docs/handbook.webwork';
const _idRoot = '00000000-0000-4000-8000-0000000d1431';
const _idScript = '00000000-0000-4000-8000-0000000d1432';

WebworkDocument _document() => WebworkDocument.of(
  rootId: _idRoot,
  sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Handbook',
      type: WebworkBodyKind.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: _idScript))],
    ),
    WebworkSection(
      id: _idScript,
      headline: 'Tidy up',
      type: WebworkBodyKind.script,
      content: const {
        'language': 'dart',
        'source': 'int main() => document.sections.length;',
      },
    ),
  ],
)..markClean();

/// A host that records a run and answers at once.
class _RecordingHost implements WebworkScriptHost {
  final List<WebworkScriptRun> runs = [];

  @override
  bool get isAvailable => true;

  @override
  Future<WebworkScriptResult> run(WebworkScriptRun run) async {
    runs.add(run);
    return Completer<WebworkScriptResult>().future;
  }

  @override
  Future<WebworkScriptAnalysis> analyze(WebworkScriptSource source) async =>
      WebworkScriptAnalysis.clean;
}

void main() {
  testWidgets(
    'WONEPRPD143-A1: start-up proves the scope analyses, in memory, before '
    'offering the editor',
    (tester) async {
      final opening = (await tester.runAsync(
        () => openWebworkDartScriptEditor(
          initializeScopes: SummaryScopes.initialize,
        ),
      ))!;
      expect(opening.unavailableReason, isNull);
      expect(opening.editor, isNotNull);
    },
  );

  testWidgets(
    'WONEPRPD143-A2: a script section shows the analyzer-backed editor, a '
    'bad name is reported as advisory, and Run is unaffected',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final opening = (await tester.runAsync(
        () => openWebworkDartScriptEditor(
          initializeScopes: SummaryScopes.initialize,
        ),
      ))!;
      final keys = WebworkKeyController(
        provider: TomKdbxKeyProvider(),
        store: TomInMemoryKeyStore(),
      );
      final host = _RecordingHost();
      final app = WebworkAppState(
        workspace: WebworkWorkspaceController(),
        lifecycle: WebworkLifecycleController(
          keys: keys,
          backends: const [TomLocalFileSystemStorage()],
        ),
        keys: keys,
        scripts: WebworkScriptController(host: host),
      )..scriptSourceEditor = opening.editor;
      addTearDown(app.dispose);
      registerWebworkContentViews(app);
      final doc = _document();
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: app,
            child: const Scaffold(body: SafeArea(child: WebworkShell())),
          ),
        ),
      );
      app.workspace.openDocument(
        WebworkOpenDocument(locator: _locator, document: doc),
      );
      app.tabs.openSection(locator: _locator, sectionId: _idScript);
      await tester.pumpAndSettle();

      expect(find.byType(SummaryBackedDartCodeEditor), findsOneWidget);
      expect(
        find.byKey(const Key('webwork-script-source')),
        findsNothing,
        reason: 'the §3.7 field is the fallback, not the default',
      );

      // Edit through the editor's own text field.
      final field = find.descendant(
        of: find.byType(SummaryBackedDartCodeEditor),
        matching: find.byType(EditableText),
      );
      await tester.enterText(
        field.first,
        'int main() => docment.sections.length;',
      );
      await tester.pump();
      expect(
        const WebworkScriptCodec()
            .scriptFromContent(doc.sections[_idScript]!.content)
            .source,
        'int main() => docment.sections.length;',
        reason: 'every edit reaches the document at once',
      );

      // The analysis is debounced and asynchronous; wait for it in real time.
      for (
        var i = 0;
        i < 40 &&
            find
                .byKey(const Key('webwork-script-diagnostics'))
                .evaluate()
                .isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)),
        );
        await tester.pump(const Duration(milliseconds: 600));
      }
      expect(
        find.byKey(const Key('webwork-script-diagnostics')),
        findsOneWidget,
      );
      expect(find.textContaining('advisory'), findsOneWidget);

      // Run, with the error showing.
      await tester.tap(find.byKey(const Key('webwork-action-script')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-script-run')));
      await tester.pump();
      expect(
        host.runs,
        hasLength(1),
        reason: 'a red squiggle neither disables nor delays Run (§5.3)',
      );

      // Leave nothing running: cancel the run the host is holding, let the
      // editor's analysis debounce expire, and unmount.
      app.scripts.cancel(_locator, _idScript);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );

  testWidgets(
    'WONEPRPD143-A3: a build whose opening failed keeps the §3.7 editor and '
    'logs why',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync(
        'webwork-editor-fallback-',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      await tester.pumpWidget(
        WebworkApp(
          auditLog: AgentMemoryAuditLog(),
          aiTransports: (_) => const [],
          secrets: TomInMemorySecretStore(),
          dataDirectory: dir.path,
          scriptEditor: (editor: null, unavailableReason: 'no summaries here'),
        ),
      );
      await tester.pumpAndSettle();
      final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
      expect(app.scriptSourceEditor, isNull);
      final log = File('${dir.path}/logs/webwork.log').readAsStringSync();
      expect(log, contains('"operation":"script.editor.unavailable"'));
      expect(log, contains('no summaries here'));
    },
  );
}
