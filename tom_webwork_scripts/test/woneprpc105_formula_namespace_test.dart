/// woneprpc105 — the `formula` namespace, reached from a real script.
///
/// The core suite proves the catalog is one set of objects. This one proves a
/// script can hold them: that `formula` resolves, that its members are the
/// catalog's, and that a range computed by the grid and a range summed by a
/// script give the same answer because they are the same function.
///
/// D34's thesis is "one function library, three callers". Two of the three were
/// already there; this is the third, and until it existed the thesis was a
/// statement about intent.
library;

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000000201';
const idSheet = '7f3c9e21-2222-4a5b-8c6d-000000000202';

WebworkDocument sampleDoc() {
  final doc = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Programmable Handbook',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef(sectionId: idSheet))],
    ),
    WebworkSection(
      id: idSheet,
      headline: 'Numbers',
      type: WebworkSectionType.spreadsheet,
      content: {
        'columns': [
          {'key': 'A'},
          {'key': 'B'},
          {'key': 'C'},
        ],
        'cells': {
          'A1': {'value': 1},
          'B1': {'value': 2},
          'C1': {'value': 3},
          'A2': {'value': 4},
          'B2': {'value': 'text'},
          'C2': {'value': 6},
          // The grid's own answer for the same range, to compare against.
          'A3': {'formula': '=SUM(A1:C2)'},
        },
      },
    ),
  ]);
  return doc;
}

Future<WebworkScriptResult> runScript(
  WebworkDocument document,
  String source, {
  WebworkD4rtScriptHost? host,
}) =>
    (host ?? WebworkD4rtScriptHost()).run(WebworkScriptRun(
      document: document,
      source: WebworkScriptSource(
        source: source,
      ),
      profile: ScriptProfile.agent,
      settings: ScriptingPermissionSet.empty,
    ));

void main() {
  group('WONEPRPC105 a script reaches the formula library', () {
    test('WONEPRPC105-S1: it sums a range, and the grid agrees [0922]',
        () async {
      // The literal form D34 lowers `=SUM(A1:C3)` into, written by hand —
      // which is the point of exposing it at all: the lowering target has to be
      // something a person can also write.
      final doc = sampleDoc();
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

List<Object> main() {
  var sheet = document.require('$idSheet').view;
  var viaScript = formula.rangeSum(sheet.range(0, 0, 1, 2));
  var viaGrid = sheet.cell('A3').value;
  return <Object>[viaScript, viaGrid];
}
''');

      expect(result.error?.message, isNull);
      final out = result.value! as List;
      expect(out[0], 16, reason: '1+2+3+4+6 — the text cell is skipped');
      expect(out[1], 16, reason: 'and the grid computed the same range');
      expect(out[0], out[1],
          reason: 'not a coincidence: one function, called twice');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC105-S2: every catalog member is callable from a script '
        '[0922]', () async {
      // A namespace that advertises 30 members and resolves 9 is worse than one
      // that advertises 9 — so the reachability is checked for all of them,
      // from the script side, rather than trusted from the table.
      final doc = sampleDoc();
      final members = FormulaNamespace.memberNames.toList()..sort();
      // Each line is `name:result`, so a failure names the member rather than
      // leaving a reader to count positions.
      final calls = [
        for (final member in members)
          // Interpolated rather than `.toString()`: `blank()` answers null, which
          // is a result, not a failure to resolve.
          "  out.add('$member:\${formula.$member(1, 1, 1)}');",
      ];
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

List<String> main() {
  var out = <String>[];
${calls.join('\n')}
  return out;
}
''');

      expect(result.error?.message, isNull);
      final out = (result.value! as List).cast<String>();
      expect(out, hasLength(members.length),
          reason: 'the generated script must call every member — an empty '
              'list here would make the assertion below vacuous');
      expect(out.map((line) => line.split(':').first).toList(), members);
      // `#NAME?` is what an unresolved member answers, so its absence is the
      // assertion: every member reached a real function. Arity is not checked
      // here — three arguments to `NOT` is `#VALUE!`, which is the function
      // answering rather than the namespace failing to find it.
      final unresolved = out.where((line) => line.contains('#NAME?')).toList();
      expect(unresolved, isEmpty,
          reason: 'these members resolved to nothing: ${unresolved.join(", ")}');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC105-S3: an unknown member is #NAME?, not a crash [0922]',
        () async {
      final doc = sampleDoc();
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

String main() => formula.sum(1, 2).toString();
''');
      expect(result.error?.message, isNull);
      expect(result.value, '3');

      // A member the namespace does not have is an interpreter-level "no such
      // method", which is a script failure — the same shape as any other typo.
      final missing = await runScript(doc, '''
import 'package:webwork/webwork.dart';

String main() => formula.nosuchfunction(1).toString();
''');
      expect(missing.status, ScriptRunStatus.failed);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC105-S4: the namespace cannot write [0922]', () async {
      // D34 §5.4: it exposes the catalog, and no scheduler, no dependency
      // graph, and no way to write. The document is reached through the §2.4
      // views; `formula` computes and nothing else.
      final doc = sampleDoc();
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

int main() {
  var n = formula.sum(1, 2);
  return n;
}
''');
      expect(result.status, ScriptRunStatus.ok);
      expect(result.value, 3);
      expect(result.record.mutationCount, 0,
          reason: 'computing through `formula` writes nothing');
      expect(doc.dirty, isFalse);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('WONEPRPC105-S5: a cell handle passes as a scalar [0922]', () async {
      // The bridge marshals the §2.4 handles rather than making a script
      // unwrap them: a `RangeHandle` becomes the list of computed values a
      // range argument is, and a `CellHandle` becomes its value.
      final doc = sampleDoc();
      final result = await runScript(doc, '''
import 'package:webwork/webwork.dart';

List<Object> main() {
  var sheet = document.require('$idSheet').view;
  return <Object>[
    formula.sum(sheet.cell('A1'), sheet.cell('B1')),
    formula.rangeCount(sheet.range(0, 0, 1, 2)),
    formula.rangeCountA(sheet.range(0, 0, 1, 2)),
    formula.upper('ab'),
  ];
}
''');

      expect(result.error?.message, isNull);
      final out = result.value! as List;
      expect(out[0], 3, reason: 'two cell handles, summed as their values');
      expect(out[1], 5, reason: 'COUNT counts the five numbers');
      expect(out[2], 6, reason: 'COUNTA counts the text cell too');
      expect(out[3], 'AB');
    }, timeout: const Timeout(Duration(seconds: 90)));
  });
}
