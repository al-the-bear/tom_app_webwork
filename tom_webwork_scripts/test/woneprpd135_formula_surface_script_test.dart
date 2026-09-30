/// woneprpd135 — the rest of D34 §5.2, from a real script: the operators, the
/// literal constructors, an error a script can hold and hand back, and
/// `formula.sheet(ref)` resolved against the run's own document.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000001351';
const idSheet = '7f3c9e21-2222-4a5b-8c6d-000000001352';

WebworkDocument sampleDoc() => WebworkDocument(rootId: idRoot)
  ..adoptSection(
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef(sectionId: idSheet))],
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
        ],
        'cells': {
          'A1': {'value': 4},
          'A2': {'value': 6},
          'A3': {'formula': '=1/0'},
        },
      },
    ),
  );

void main() {
  test('WONEPRPD135-S1: operators, constructors, a held error and a sheet by '
      'reference, all through the one library', () async {
    final host = WebworkD4rtScriptHost();
    addTearDown(host.dispose);
    const source =
        '''
import 'package:webwork/webwork.dart';

List<Object?> main() {
  var sheet = formula.sheet('#$idSheet');
  var broken = formula.error('#REF!');
  return <Object?>[
    formula.add(2, 3),
    formula.concatenate('a', formula.boolean(true)),
    formula.number(7),
    formula.blank(),
    formula.rangeSum(sheet.range(0, 0, 1, 0)),
    sheet.cell(2, 0).token,
    broken.token,
    formula.add(broken, 1).token,
    formula.sheet('#nowhere').cell(0, 0).token,
    document.require('$idSheet').view.cell('A3').error,
  ];
}
''';
    final result = await host.run(
      WebworkScriptRun(
        document: sampleDoc(),
        source: WebworkScriptSource(
          source: source,
          sourceHash: webworkScriptSourceHash(source),
        ),
        profile: ScriptProfile.agent,
        settings: ScriptingPermissionSet.empty,
      ),
    );

    expect(result.error?.message, isNull);
    expect(result.value, [
      5,
      'aTRUE',
      7,
      null,
      10,
      '#DIV/0!',
      '#REF!',
      '#REF!',
      '#REF!',
      '#DIV/0!',
    ]);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
