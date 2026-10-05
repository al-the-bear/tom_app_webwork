/// woneqr24 item 5 — a `webwork_page_break` block made in the editor starts
/// a new page in the D5 §8 print rendering.
///
/// The block is a labelled divider on screen; on paper it is a CSS page
/// break. The rule is **not** confined to `@media print`: the print path lays
/// out the same HTML a browser shows, and a paged renderer reads
/// `break-before` wherever it is stated.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'c2400000-0000-4000-8000-0000000000c1';
const idText = 'c2400000-0000-4000-8000-0000000000c2';

Map<String, Object?> paragraph(String text) => {
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
    WebworkSection(
      id: idText,
      headline: 'Note',
      type: WebworkSectionType.text,
      content: {
        'format': webworkDocFormat,
        'blocks': [
          paragraph('First sheet'),
          {'type': 'webwork_page_break', 'data': <String, Object?>{}},
          paragraph('Second sheet'),
        ],
      },
    ),
  ]);
  d.insertChild(idRoot, null, WebworkRef(sectionId: idText));
  return d;
}

void main() {
  test(
      'WONEQR24-B7: the print HTML carries the page break as a break-before '
      'element, between the text before it and the text after it [1005]', () {
    // Rooted at the text section, so that both cuts hold it.
    for (final scope in WebworkSerializeScope.values) {
      final html = webworkRenderPrint(
        document: doc(),
        rootId: idText,
        request: WebworkPrintRequest(scope: scope),
        printedAt: DateTime.utc(2026, 10, 5),
      ).html;
      const element = '<div class="webwork-page-break"></div>';
      expect(html, contains(element), reason: scope.name);
      expect(
        html,
        contains('.webwork-page-break { break-before: page; '
            'page-break-before: always;'),
        reason: scope.name,
      );
      final first = html.indexOf('First sheet');
      final at = html.indexOf(element);
      final second = html.indexOf('Second sheet');
      expect(first, lessThan(at), reason: scope.name);
      expect(at, lessThan(second), reason: scope.name);
      // Stated for every medium, not only under @media print.
      final rule = html.indexOf('.webwork-page-break {');
      final print = html.indexOf('@media print');
      expect(rule, lessThan(print), reason: scope.name);
    }
  });
}
