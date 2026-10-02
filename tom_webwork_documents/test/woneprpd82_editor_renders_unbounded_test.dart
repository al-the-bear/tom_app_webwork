/// woneprpd82 — the `text` type's unbounded rendering is the text body.
///
/// The D6 editor **requires a bounded height**, and that is an upstream fact
/// rather than a choice: `AppFlowyEditor` stands up an `Overlay` of its own
/// for its floating toolbars, and an overlay asserts on infinite constraints
/// whatever `shrinkWrap` says. So the editor states the requirement and is
/// built only where it holds — a tab and a D5 §5 merge pane, both of which
/// bound it — and the §3.7 frame draws [WebworkTextSectionBody] instead,
/// which is the body D6 §1 (as amended) holds to rendering unbounded. This
/// asserts that half in the package that owns the type; the registration
/// that keeps the editor at depth 0 is asserted in `tom_webwork_views`.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idText = 'd8200000-0000-4000-8000-000000000001';

void main() {
  testWidgets('D82-01: the text body shows every block inside a scroll view '
      '[0930]', (tester) async {
    final section = WebworkSection(
      id: idText,
      headline: 'A note',
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          for (var i = 1; i <= 60; i++)
            {
              'id': 'blk-$i',
              'type': 'paragraph',
              'data': {
                'delta': [
                  {'insert': 'Paragraph $i'},
                ],
              },
            },
        ],
      },
    );
    final doc = WebworkDocument.of(rootId: idText, sections: [
      section,
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WebworkTextSectionBody(
              data: WebworkContentViewContext(
                scope: WebworkRenderScope(
                  document: doc,
                  registry: WebworkContentViewRegistry(),
                  resolver: doc.resolveRef,
                ),
                section: section,
                mode: WebworkViewMode.rendered,
                depth: 1,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Paragraph 1'), findsOneWidget);
    // All sixty are laid out; the host scrolls to the last.
    await tester.scrollUntilVisible(find.text('Paragraph 60'), 400);
    expect(find.text('Paragraph 60'), findsOneWidget);
  });
}
