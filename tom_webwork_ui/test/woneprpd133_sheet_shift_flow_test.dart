/// woneprpd133 — the shell's half of D7 §6.
///
/// Core rewrites a sheet and the sheets of its own document. What the shell
/// adds is what only the workspace can reach — a sheet in **another open
/// document** that reads this one, and the **annotation anchors** in the
/// folder's store — and that all of it is **one** Undo in the history of the
/// document where the gesture happened. Both entrances are tested: the grid's
/// command, and a script run that restructured a sheet and reported it.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = '00000000-0000-4000-8000-000000001330';
const _idHost = '00000000-0000-4000-8000-000000001331';
const _idReader = '00000000-0000-4000-8000-000000001332';
const _idScript = '00000000-0000-4000-8000-000000001333';
const _home = 'home.webwork';
const _other = 'other.webwork';

final class _MemoryStore extends WebworkAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

/// Restructures the host's sheet the way the D4rt host's replay does, inside
/// the run's own group, and reports the shift.
class _ShiftingScriptHost implements WebworkScriptHost {
  final WebworkSheetShift shift;
  _ShiftingScriptHost(this.shift);

  @override
  bool get isAvailable => true;

  @override
  Future<WebworkScriptResult> run(WebworkScriptRun run) async {
    await run.document.runGroupAsync('Run "Tidy"', () async {
      webworkRestructureSheet(run.document.sections[_idHost]!, shift);
    });
    return WebworkScriptResult(
      record: ScriptRunRecord.fromResolution(
        resolveScriptPermissions(
          profile: ScriptProfile.full,
          settings: ScriptingPermissionSet.empty,
          document: ScriptingPermissionSet.empty,
        ),
        runId: 'run-1',
        startedAt: DateTime.now().toUtc(),
        sourceHash: 'hash',
        status: ScriptRunStatus.ok,
        elapsed: Duration.zero,
      ),
      sheetShifts: [WebworkSheetShiftRecord(_idHost, shift)],
    );
  }

  @override
  Future<WebworkScriptAnalysis> analyze(WebworkScriptSource source) async =>
      WebworkScriptAnalysis.clean;
}

String? formulaAt(WebworkSection s, String a1) => const WebworkSheetCodec()
    .sheetFromSection(s)
    .cells[CellAddress.parse(a1)]
    ?.formula;

Future<WebworkAppState> openTwo(
  WidgetTester tester, {
  WebworkScriptHost? scriptHost,
}) async {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: InMemoryWebworkKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [LocalFileSystemStorage()],
    ),
    keys: keys,
    scripts: scriptHost == null
        ? null
        : WebworkScriptController(host: scriptHost),
    annotations: WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      createStore: (scope, backend, form) =>
          WebworkAnnotationStoreResult(_MemoryStore(scope)),
    ),
  );
  addTearDown(state.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ),
  );

  final home = WebworkDocument(rootId: _idRoot)
    ..adoptSection(
      WebworkSection(
        id: _idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: _idHost)),
          WebworkChild(ref: WebworkRef(sectionId: _idScript)),
        ],
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: _idHost,
        headline: 'Budget',
        type: WebworkSectionType.spreadsheet,
        content: {
          'columns': [
            {'key': 'A'},
            {'key': 'B'},
          ],
          'cells': {
            'A1': {'value': 2},
            'A2': {'value': 3},
            'B2': {'formula': '=A1+A2'},
          },
        },
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: _idScript,
        headline: 'Tidy',
        type: WebworkSectionType.script,
        content: {'language': 'dart', 'source': 'int main() => 0;'},
      ),
    );
  final other = WebworkDocument(rootId: _idRoot)
    ..adoptSection(
      WebworkSection(
        id: _idRoot,
        headline: 'Other root',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: _idReader))],
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: _idReader,
        headline: 'Reader',
        type: WebworkSectionType.spreadsheet,
        content: {
          'columns': [
            {'key': 'A'},
          ],
          'cells': {
            'A1': {'formula': "='$_home#$_idHost'!B2*2"},
          },
        },
      ),
    );
  state.workspace
    ..openDocument(WebworkOpenDocument(locator: _home, document: home))
    ..openDocument(WebworkOpenDocument(locator: _other, document: other));
  state.workspace.openSection(locator: _home, sectionId: _idHost);
  await tester.pumpAndSettle();

  final store = state.annotationsFor(_home)!;
  await store.addComment(
    _idHost,
    WebworkComment(
      id: 'c1',
      created: DateTime.utc(2026, 9, 30),
      author: 'ana',
      blockId: 'B2',
      body: 'check the sum',
    ),
  );
  return state;
}

WebworkSection hostOf(WebworkAppState s) =>
    s.workspace.documents[_home]!.sections[_idHost]!;
WebworkSection readerOf(WebworkAppState s) =>
    s.workspace.documents[_other]!.sections[_idReader]!;
String? anchorOf(WebworkAppState s) =>
    s.annotationsFor(_home)!.annotationsFor(_idHost).comments.single.blockId;

void main() {
  testWidgets(
    'WONEPRPD133-U1: the grid command moves the sheet, the sheet in the '
    'other open document and the anchor, as one Undo',
    (tester) async {
      final state = await openTwo(tester);

      await runWebworkSheetShift(
        state,
        hostOf(state),
        WebworkSheetShift.insertRows(0),
      );
      await tester.pumpAndSettle();

      expect(formulaAt(hostOf(state), 'B3'), '=A2+A3');
      expect(formulaAt(readerOf(state), 'A1'), "='$_home#$_idHost'!B3*2");
      expect(anchorOf(state), 'B3');
      expect(state.undoFor(_home)!.undoCount, 1);
      expect(
        state.undoFor(_other)!.undoCount,
        0,
        reason: 'the gesture belongs to the document it was made in',
      );

      await state.undoFor(_home)!.undo();
      await tester.pumpAndSettle();
      expect(formulaAt(hostOf(state), 'B2'), '=A1+A2');
      expect(formulaAt(readerOf(state), 'A1'), "='$_home#$_idHost'!B2*2");
      expect(anchorOf(state), 'B2');
    },
  );

  testWidgets('WONEPRPD133-U2: the render scope a tab gets performs the whole '
      'operation', (tester) async {
    final state = await openTwo(tester);
    final scope = state.renderScopeFor(state.workspace.documents[_home]!);
    await scope.restructureSheet!(
      hostOf(state),
      WebworkSheetShift.deleteRows(0),
    );
    await tester.pumpAndSettle();
    expect(formulaAt(hostOf(state), 'B1'), '=#REF!+A1');
    expect(formulaAt(readerOf(state), 'A1'), "='$_home#$_idHost'!B1*2");
    expect(anchorOf(state), 'B1');
  });

  testWidgets(
    'WONEPRPD133-U3: a script run that restructured a sheet has the rest '
    'followed after it, in the same Undo',
    (tester) async {
      final state = await openTwo(
        tester,
        scriptHost: _ShiftingScriptHost(WebworkSheetShift.insertColumns(0)),
      );
      final script = state.workspace.documents[_home]!.sections[_idScript]!;

      runWebworkScriptSection(state, locator: _home, section: script);
      await tester.pumpAndSettle();

      expect(formulaAt(hostOf(state), 'C2'), '=B1+B2');
      expect(formulaAt(readerOf(state), 'A1'), "='$_home#$_idHost'!C2*2");
      expect(anchorOf(state), 'C2');
      expect(state.undoFor(_home)!.undoCount, 1);

      await state.undoFor(_home)!.undo();
      await tester.pumpAndSettle();
      expect(formulaAt(hostOf(state), 'B2'), '=A1+A2');
      expect(formulaAt(readerOf(state), 'A1'), "='$_home#$_idHost'!B2*2");
      expect(anchorOf(state), 'B2');
    },
  );
}
