/// woneprpd137 — the D35 §4 proxy from inside a real run.
///
/// Three facts, each across the isolate boundary: an agent-initiated run's own
/// `document` does not carry a password section; a user-initiated run's does
/// (§4.7); and an agent tool call from a user's script is scoped anyway,
/// because every agent tool call receives the proxy.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000001371';
const idNote = '7f3c9e21-2222-4a5b-8c6d-000000001372';
const idSecret = '7f3c9e21-3333-4a5b-8c6d-000000001373';

WebworkDocument sampleDoc() => WebworkDocument(rootId: idRoot)
  ..adoptSection(
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [
        WebworkChild(ref: WebworkRef(sectionId: idNote)),
        WebworkChild(ref: WebworkRef(sectionId: idSecret)),
      ],
    ),
  )
  ..adoptSection(
    WebworkSection(id: idNote, headline: 'Note', type: WebworkSectionType.text),
  )
  ..adoptSection(
    WebworkSection(
      id: idSecret,
      headline: 'Bank',
      type: WebworkSectionType.password,
      content: {'UserName': 'alexis', 'Password': 'hunter2'},
    ),
  );

Future<WebworkScriptResult> runScript(
  WebworkD4rtScriptHost host,
  WebworkDocument document,
  String source,
  ScriptProfile profile,
) => host.run(
  WebworkScriptRun(
    document: document,
    source: WebworkScriptSource(
      source: source,
      sourceHash: webworkScriptSourceHash(source),
    ),
    profile: profile,
    settings: ScriptingPermissionSet.empty,
  ),
);

void main() {
  late WebworkD4rtScriptHost host;
  setUp(() => host = WebworkD4rtScriptHost());
  tearDown(() => host.dispose());

  const readDocument =
      '''
import 'package:webwork/webwork.dart';

List<Object?> main() {
  var root = document.require('$idRoot');
  return <Object?>[
    document.section('$idSecret') == null,
    document.sections.length,
    root.children.length,
    root.children[1].isOpaque,
  ];
}
''';

  test('WONEPRPD137-S1: an agent-initiated run\'s document does not carry the '
      'password section, and its slot keeps its index', () async {
    final result = await runScript(
      host,
      sampleDoc(),
      readDocument,
      ScriptProfile.agent,
    );
    expect(result.error?.message, isNull);
    expect(result.value, [true, 2, 2, true]);
  }, timeout: const Timeout(Duration(seconds: 90)));

  test(
    'WONEPRPD137-S2: a user-initiated run\'s document is untouched (§4.7)',
    () async {
      final result = await runScript(
        host,
        sampleDoc(),
        readDocument,
        ScriptProfile.full,
      );
      expect(result.error?.message, isNull);
      expect(result.value, [false, 3, 2, false]);
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );

  test('WONEPRPD137-S3: an agent tool called from a user script is scoped '
      'anyway', () async {
    final result = await runScript(host, sampleDoc(), '''
import 'package:webwork/agents.dart';

List<String> main() {
  try {
    agents.invoke('webwork_get_section', {'sectionId': '$idSecret'});
    return <String>['found'];
  } catch (e) {
    return <String>[e.code, e.message];
  }
}
''', ScriptProfile.full);
    expect(result.error?.message, isNull);
    expect(result.value, ['E_NOT_FOUND', 'No such section.']);
  }, timeout: const Timeout(Duration(seconds: 90)));

  test(
    'WONEPRPD137-S4: an agent-initiated run cannot write what it cannot see, '
    'and the run rolls back',
    () async {
      final doc = sampleDoc();
      final result = await runScript(host, doc, '''
import 'package:webwork/webwork.dart';

int main() {
  document.require('$idNote').headline = 'Touched';
  document.require('$idRoot').children[1].remove();
  return 0;
}
''', ScriptProfile.agent);
      expect(result.status, isNot(ScriptRunStatus.ok));
      expect(doc.sections[idNote]!.headline, 'Note', reason: 'rolled back');
      expect(doc.sections[idRoot]!.children, hasLength(2));
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );
}
