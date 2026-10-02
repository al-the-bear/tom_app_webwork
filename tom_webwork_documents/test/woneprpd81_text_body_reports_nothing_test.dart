/// woneprpd81 — `WebworkTextSectionBody` never reports a block selection.
///
/// The embedded text renderer draws blocks whose ids the section resolves, so
/// it is the one unreporting body for which a report would have *anchored* —
/// on a section that is not the tab's subject (D2 §4.1: an embed keeps the
/// discarding default). The shell's `C67-33` asserts that a host hands an
/// embed a discarding context; this asserts the body would not report even if
/// it were handed a recording one, so the rule does not rest on the host.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idText = 'd8100000-0000-4000-8000-000000000011';

void main() {
  testWidgets('D81-11: tapping every block of an embedded text body reports '
      'nothing [0930]', (tester) async {
    final section = WebworkSection(
      id: idText,
      headline: 'A note',
      type: WebworkSectionType.text,
      content: {
        'blocks': [
          {
            'id': 'blk-head',
            'type': 'heading',
            'data': {
              'level': 1,
              'delta': [
                {'insert': 'Heading'},
              ],
            },
          },
          {
            'id': 'blk-para',
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Hello'},
              ],
            },
          },
        ],
      },
    );
    final doc = WebworkDocument.of(rootId: idText, sections: [
      section,
    ]);
    // Both ids resolve — a report *would* have anchored.
    expect(webworkSectionHasBlock(section, 'blk-head'), isTrue);
    expect(webworkSectionHasBlock(section, 'blk-para'), isTrue);

    final reports = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WebworkTextSectionBody(
            data: WebworkContentViewContext(
              scope: WebworkRenderScope(
                document: doc,
                registry: WebworkContentViewRegistry(),
                resolver: doc.resolveRef,
              ),
              section: section,
              mode: WebworkViewMode.rendered,
              depth: 1,
              onBlockSelected: reports.add,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Heading'));
    await tester.tap(find.text('Hello'));
    await tester.pumpAndSettle();
    expect(reports, isEmpty);
  });
}
