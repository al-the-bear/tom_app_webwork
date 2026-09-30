/// woneprpd133 — D32 §2.4's four `SheetView` members, from a real script.
///
/// They go through the whole path a user's script takes — the bridge, the
/// worker's replica, the command stream, the owner's replay — and each one
/// crosses it as a single command, so the rewrite happens once per side in the
/// one implementation. What the run could not reach (other documents, the
/// annotation store) it reports, and only when it kept its writes.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000001331';
const idSheet = '7f3c9e21-3333-4a5b-8c6d-000000001332';
const idReader = '7f3c9e21-3333-4a5b-8c6d-000000001333';

WebworkDocument sampleDoc() => WebworkDocument(rootId: idRoot)
  ..adoptSection(
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [
        WebworkChild(ref: WebworkRef(sectionId: idSheet)),
        WebworkChild(ref: WebworkRef(sectionId: idReader)),
      ],
    ),
  )
  ..adoptSection(
    WebworkSection(
      id: idSheet,
      headline: 'Numbers',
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
      id: idReader,
      headline: 'Reader',
      type: WebworkSectionType.spreadsheet,
      content: {
        'columns': [
          {'key': 'A'},
        ],
        'cells': {
          'A1': {'formula': "='#$idSheet'!B2"},
        },
      },
    ),
  );

String? formulaAt(WebworkSection s, String a1) => const WebworkSheetCodec()
    .sheetFromSection(s)
    .cells[CellAddress.parse(a1)]
    ?.formula;

Future<WebworkScriptResult> runScript(
  WebworkD4rtScriptHost host,
  WebworkDocument document,
  String source,
) => host.run(
  WebworkScriptRun(
    document: document,
    source: WebworkScriptSource(
      source: source,
      sourceHash: webworkScriptSourceHash(source),
    ),
    profile: ScriptProfile.agent,
    settings: ScriptingPermissionSet.empty,
  ),
);

void main() {
  test('WONEPRPD133-S1: insertRow and deleteColumn keep every formula on its '
      'cells, in one undo entry, and the run reports them', () async {
    final doc = sampleDoc();
    final undo = WebworkUndoStack(doc);
    addTearDown(undo.dispose);
    final host = WebworkD4rtScriptHost();
    addTearDown(host.dispose);

    final result = await runScript(host, doc, '''
import 'package:webwork/webwork.dart';

int main() {
  var numbers = document.require('$idSheet').view;
  numbers.insertRow(0);
  numbers.insertColumn(0);
  // Read back through the replica: the script sees its own rewrite.
  return numbers.cell('C3').value;
}
''');

    expect(result.error?.message, isNull);
    expect(result.status, ScriptRunStatus.ok);
    expect(result.value, 5);
    expect(formulaAt(doc.sections[idSheet]!, 'C3'), '=B2+B3');
    expect(formulaAt(doc.sections[idReader]!, 'A1'), "='#$idSheet'!C3");
    expect(
      result.record.mutationCount,
      2,
      reason: 'one command per operation, not one per rewritten sheet',
    );
    expect(result.sheetShifts, [
      WebworkSheetShiftRecord(idSheet, WebworkSheetShift.insertRows(0)),
      WebworkSheetShiftRecord(idSheet, WebworkSheetShift.insertColumns(0)),
    ]);
    expect(undo.undoCount, 1);
    await undo.undo();
    expect(formulaAt(doc.sections[idSheet]!, 'B2'), '=A1+A2');
    expect(formulaAt(doc.sections[idReader]!, 'A1'), "='#$idSheet'!B2");
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('WONEPRPD133-S2: a run that fails after a shift reports none, and '
      'leaves nothing', () async {
    final doc = sampleDoc();
    final host = WebworkD4rtScriptHost();
    addTearDown(host.dispose);
    final before = Map<String, Object?>.of(doc.sections[idSheet]!.content);

    final result = await runScript(host, doc, '''
import 'package:webwork/webwork.dart';

int main() {
  document.require('$idSheet').view.deleteRow(0);
  throw StateError('after the shift');
}
''');

    expect(result.status, isNot(ScriptRunStatus.ok));
    expect(result.sheetShifts, isEmpty);
    expect(doc.sections[idSheet]!.content, before);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
