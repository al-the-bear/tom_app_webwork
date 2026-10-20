/// woneprpd146 — pressing Run produces a finished real run.
///
/// `test/woneprpc108_script_end_to_end_test.dart` proves the press and the run
/// on two routes, because it has to: `testWidgets` runs its body in a
/// fake-async zone, and a future created there cannot complete while real
/// isolate work is in flight. So `WONEPRPC108-E1b` presses Run against a host
/// that never answers and checks that a run *started*, and `WONEPRPC108-E1`
/// runs a real D4rt program started from the controller rather than the
/// button. That a press yields a **completed real run** was inferred from the
/// two.
///
/// This test retires that inference. It runs on the integration binding —
/// a real clock, real async — so the tap and the real run are one gesture:
/// open a document with a script section, press Run in the section frame,
/// wait for the verdict, and assert what the run did and the one undo entry
/// it left. The two unit tests stay: they are fast, and they fail for
/// different reasons.
///
/// Run on a desktop device:
///
/// ```bash
/// flutter test integration_test -d macos
/// ```
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

const _locator = '/docs/handbook.webwork';
const _idRoot = '00000000-0000-4000-8000-0000000d1461';
const _idScript = '00000000-0000-4000-8000-0000000d1462';
const _idNote = '00000000-0000-4000-8000-0000000d1463';

/// A script that renames a sibling twice, so "one undo entry" is a claim worth
/// checking rather than a tautology.
WebworkDocument _document() => WebworkDocument.of(rootId: _idRoot, sections: [
  WebworkSection(
    id: _idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    children: const [
      WebworkChild(ref: WebworkRef(sectionId: _idScript)),
      WebworkChild(ref: WebworkRef(sectionId: _idNote)),
    ],
  ),
  WebworkSection(
        id: _idScript,
        headline: 'Tidy up',
        type: WebworkSectionType.script,
        content: const {
          'language': 'dart',
          'source':
              '''
  import 'package:webwork/webwork.dart';

  int main() {
    var note = document.require('$_idNote');
    note.headline = 'Renamed once';
    note.headline = 'Renamed twice';
    return document.sections.length;
  }
  ''',
        },
      ),
  WebworkSection(
    id: _idNote,
    headline: 'Notes',
    type: WebworkSectionType.text,
  ),
])
  ..markClean();

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'WONEPRPD146-1: pressing Run in the section frame finishes a real run '
    'and leaves one undo entry',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final keys = WebworkKeyController(
        provider: WebworkKeyProvider(),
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

      // The press — the frame bar's own menu, as a user reaches it.
      await tester.tap(find.byKey(const Key('webwork-action-script')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-script-run')));
      await tester.pump();
      expect(
        app.scripts.isRunning(_locator, _idScript),
        isTrue,
        reason: 'the press started a run',
      );

      // The verdict, in real time. Not `pumpAndSettle`: a run in flight shows a
      // progress indicator and a ticking clock, so there is nothing to settle to.
      final deadline = DateTime.now().add(const Duration(seconds: 60));
      while (app.scripts.isRunning(_locator, _idScript) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
      await tester.pump();

      expect(
        app.scripts.stateFor(_locator, _idScript),
        WebworkScriptRunState.finished,
      );
      final result = app.scripts.resultFor(_locator, _idScript)!;
      expect(result.error?.message, isNull);
      expect(result.status, ScriptRunStatus.ok);
      expect(result.value, 3, reason: 'the program saw the whole document');
      expect(doc.sections[_idNote]!.headline, 'Renamed twice');

      // The shell's own history: two writes, one entry.
      final undo = app.undoFor(_locator)!;
      expect(undo.undoCount, 1);
      await undo.undo();
      expect(
        doc.sections[_idNote]!.headline,
        'Notes',
        reason: 'one Undo reverses everything the pressed run did',
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
