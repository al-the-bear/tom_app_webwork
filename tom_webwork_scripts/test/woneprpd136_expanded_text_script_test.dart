/// woneprpd136 — from a real script: a section that embeds another reads as a
/// reader sees it through `expandedText`, while `text` stays the section's own
/// words. The run reads its replica, so this crosses the worker boundary.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

const idRoot = '7f3c9e21-1111-4a5b-8c6d-000000001361';
const idHost = '7f3c9e21-2222-4a5b-8c6d-000000001362';
const idInner = '7f3c9e21-3333-4a5b-8c6d-000000001363';

Map<String, Object?> paragraph(String id, String text) => {
  'id': id,
  'type': 'paragraph',
  'data': {
    'delta': [
      {'insert': text},
    ],
  },
};

WebworkDocument sampleDoc() => WebworkDocument(rootId: idRoot)
  ..adoptSection(
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef(sectionId: idHost))],
    ),
  )
  ..adoptSection(
    WebworkSection(
      id: idHost,
      headline: 'Host',
      type: WebworkSectionType.text,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          paragraph('b1', 'Before.'),
          {
            'id': 'e1',
            'type': webworkEmbedBlockType,
            'data': {webworkEmbedRefKey: '#$idInner'},
          },
          paragraph('b2', 'After.'),
        ],
      },
      children: [
        WebworkChild(ref: WebworkRef(sectionId: idInner), embedded: true),
      ],
    ),
  )
  ..adoptSection(
    WebworkSection(
      id: idInner,
      headline: 'Inner',
      type: WebworkSectionType.text,
      content: {
        'format': webworkDocFormat,
        'blocks': [paragraph('i1', 'Embedded words.')],
      },
    ),
  );

void main() {
  test(
    'WONEPRPD136-S1: expandedText carries the embed; text does not',
    () async {
      final host = WebworkD4rtScriptHost();
      addTearDown(host.dispose);
      const source =
          '''
import 'package:webwork/webwork.dart';

List<String> main() {
  var view = document.require('$idHost').view;
  return <String>[view.text, view.expandedText];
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
        'Before.\nAfter.',
        'Before.\nInner\nEmbedded words.\nAfter.',
      ]);
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );
}
