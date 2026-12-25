/// woneprpd141 — a script run started from the shell names its document by the
/// document's real locator, not by the `(current document)` placeholder.
///
/// The shell passes the locator on `WebworkScriptRun`; what this asserts is the
/// far end of that argument — what the **script** is told, through the D35
/// agents corpus, in the worker isolate the real host runs it in. Only the
/// composition root can host this test: it is the one layer that may name both
/// the shell and the interpreter.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_webwork_scripts/d4rt.dart';

const _locator = '/docs/handbook.webwork.kdbx';
const _idRoot = '00000000-0000-4000-8000-0000000d1411';
const _idScript = '00000000-0000-4000-8000-0000000d1412';
const _idNote = '00000000-0000-4000-8000-0000000d1413';

WebworkDocument _document() => WebworkDocument.of(rootId: _idRoot, sections: [
  WebworkSection(
    id: _idRoot,
    headline: 'Handbook',
    type: WebworkBodyKind.container,
    children: const [
      WebworkChild(ref: WebworkRef(sectionId: _idScript)),
      WebworkChild(ref: WebworkRef(sectionId: _idNote)),
    ],
  ),
  WebworkSection(
        id: _idScript,
        headline: 'Where am I',
        type: WebworkBodyKind.script,
        content: const {
          'language': 'dart',
          'source': '''
  import 'package:webwork/webwork.dart';
  import 'package:webwork/agents.dart';

  String main() {
    var listed = agents.invoke('webwork_list_documents', {});
    var found = agents.invoke('webwork_find_sections', {'query': 'Quarterly'});
    return 'listed=\$listed found=\$found';
  }
  ''',
        },
      ),
  WebworkSection(
    id: _idNote,
    headline: 'Quarterly notes',
    type: WebworkBodyKind.richtext,
  ),
])
  ..markClean();

void main() {
  testWidgets(
    'WONEPRPD141-1: the agents corpus names the document by its locator',
    (tester) async {
      final keys = WebworkKeyController(
        provider: TomKdbxKeyProvider(),
        store: TomInMemoryKeyStore(),
      );
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);
      final app = WebworkAppState(
        workspace: WebworkWorkspaceController(),
        lifecycle: WebworkLifecycleController(
          keys: keys,
          backends: const [TomLocalFileSystemStorage()],
        ),
        keys: keys,
        scripts: WebworkScriptController(host: host),
      );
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
      app.workspace.openSection(locator: _locator, sectionId: _idScript);
      await tester.pumpAndSettle();

      // Through the shell's own controller, which is what a press of Run calls.
      final result = await tester.runAsync(
        () => app.scripts.run(
          document: doc,
          locator: _locator,
          section: doc.sections[_idScript]!,
        ),
      );
      await tester.pumpAndSettle();

      expect(result!.error?.message, isNull);
      expect(result.status, ScriptRunStatus.ok);
      final said = result.value! as String;
      expect(
        said,
        contains('listed=[{documentLocator: $_locator'),
        reason: 'webwork_list_documents reports the real locator',
      );
      expect(
        said,
        contains('documentLocator: $_locator, sectionId: $_idNote'),
        reason: 'and so does every search hit',
      );
      expect(said, isNot(contains(webworkCurrentDocumentLocator)));
      // Both calls are on the app's trail. Each spans every open document
      // rather than naming one, so neither records a document — and the
      // placeholder is nowhere.
      expect(
        [for (final e in app.audit.entries) e.toolName],
        ['webwork_list_documents', 'webwork_find_sections'],
      );
      expect(
        app.audit.entries.map((e) => e.locator),
        everyElement(isNull),
      );
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );
}
