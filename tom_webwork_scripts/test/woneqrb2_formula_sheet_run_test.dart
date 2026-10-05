/// woneqrb2 (item 2) — `formula.sheet(ref)` inside a script run resolves
/// from the run's document through the run's resolver (D34 §5.4).
///
/// The worker holds the run's replica under the run's own locator and a
/// *list* of the other open documents — the owner is across the isolate and
/// lends none of them (D32 §2.1 as built). So a reference the run's document
/// writes relative to itself resolves, and one into another open document
/// reads `#REF!` throughout: the value form of the refusal `dom.document()`
/// makes, because a formula is not allowed to abort. Run under two working
/// locations, as the core WONEQRB2 tests are.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = 'b2000000-0000-4000-8000-0000000000a1';
const idSheet = 'b2000000-0000-4000-8000-0000000000a2';
const idHbSheet = 'b2000000-0000-4000-8000-0000000000b1';

WebworkDocument mainDocument() => WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Main',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef.section(idSheet))],
      ),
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
          },
        },
      ),
    ]);

void main() {
  for (final root in ['/a/x', '/b/y']) {
    test(
        'WONEQRB2-7: in a worker, formula.sheet resolves the run\'s own '
        'document relative to its locator and reads another open document as '
        '#REF! ($root)', () async {
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);
      const source = '''
import 'package:webwork/webwork.dart';

List<Object?> main() {
  return <Object?>[
    formula.sheet('#$idSheet').cell(0, 0),
    formula.sheet('main.webwork#$idSheet').cell(0, 0),
    formula.sheet('./main.webwork#$idSheet').cell(0, 0),
    formula.sheet('../handbook.webwork#$idHbSheet').cell(0, 0).token,
    dom.documents.length,
  ];
}
''';
      final result = await host.run(
        WebworkScriptRun(
          document: mainDocument(),
          documentLocator: '$root/docs/main.webwork',
          openDocuments: ['$root/handbook.webwork'],
          source: WebworkScriptSource(source: source),
          profile: ScriptProfile.agent,
          settings: ScriptingPermissionSet.empty,
        ),
      );

      expect(result.error?.message, isNull);
      expect(result.value, [4, 4, 4, '#REF!', 2]);
    }, timeout: const Timeout(Duration(seconds: 90)));
  }
}
