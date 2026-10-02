/// woneprpd63 — a heading inside a text body is rebased by the same rule.
///
/// A body drawn at depth 4 puts a stored level-2 heading on six and a stored
/// level-3 heading past it. The first is a heading; the second is a bold
/// paragraph, and the stored blocks are what they were.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idText = 'd6320000-0000-4000-8000-000000000001';

Map<String, Object?> heading(int level, String text) => {
      'type': 'heading',
      'data': {
        'level': level,
        'delta': [
          {'insert': text},
        ],
      },
    };

void main() {
  testWidgets(
      'WONEPRPD63-B1: at depth four, a stored level two is a level-six '
      'heading and a stored level three is a bold paragraph [0930]',
      (tester) async {
    final section = WebworkSection(
      id: idText,
      headline: 'Text',
      type: WebworkSectionType.text,
      content: {
        'blocks': [heading(2, 'Lands on six'), heading(3, 'Deeper than six')],
      },
    );
    final doc = WebworkDocument.of(rootId: idText, sections: [
      section,
    ]);
    final registry = WebworkContentViewRegistry()
      ..register(WebworkSectionType.text,
          (context, data) => WebworkTextSectionBody(data: data));

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: WebworkSectionView(
            section: section,
            depth: 4,
            scope: WebworkRenderScope(
              document: doc,
              registry: registry,
              resolver: doc.resolveRef,
            ),
          ),
        ),
      ),
    ));

    final headlines = {
      for (final h
          in tester.widgetList<WebworkHeadline>(find.byType(WebworkHeadline)))
        h.text: h,
    };
    expect(headlines['Text']!.level, 4);
    expect(headlines['Lands on six']!.level, 6);
    expect(headlines['Lands on six']!.clamped, isFalse);
    expect(headlines['Deeper than six']!.level, 6);
    expect(headlines['Deeper than six']!.clamped, isTrue);

    final blocks = section.content['blocks'] as List;
    expect(((blocks[1] as Map)['data'] as Map)['level'], 3,
        reason: 'only what is drawn is rebased');
  });
}
