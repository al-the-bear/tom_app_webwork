/// woneprpd117 — `DocumentHandle.find`'s `category:` facet means what a board
/// column's does: the section's **effective** categories (D2 §3.3).
///
/// D32 makes `find` the D8 §5.2 `match:` grammar and forbids a second query
/// language; reading the verbatim stored list instead was a second meaning of
/// the one word, under which a script and a board disagreed about the same
/// block — a child that states nothing was never found under its parent's
/// category.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-0000000011d1';
const idChild = '00000000-0000-4000-8000-0000000011d2';
const idRemoved = '00000000-0000-4000-8000-0000000011d3';

void main() {
  group('WONEPRPD117 DOM find resolves effective categories', () {
    test('WONEPRPD117-D1: an inheriting child is found under its parent\'s '
        'category, and a removing one is not [0930]', () {
      final document = WebworkDocument(rootId: idRoot)
        ..attachSection(
          WebworkSection(
            id: idRoot,
            headline: 'Root',
            type: WebworkSectionType.container,
            categories: const ['team'],
            children: const [
              WebworkChild(ref: WebworkRef(sectionId: idChild)),
              WebworkChild(ref: WebworkRef(sectionId: idRemoved)),
            ],
          ),
        )
        ..attachSection(
          WebworkSection(
            id: idChild,
            headline: 'Child',
            type: WebworkSectionType.text,
          ),
        )
        ..attachSection(
          WebworkSection(
            id: idRemoved,
            headline: 'Opted out',
            type: WebworkSectionType.text,
            categories: const ['-team'],
          ),
        );

      final found = WebworkDocumentHandle(
        document,
        WebworkLocalDomSink(document),
      ).find({'category': 'team'}).map((h) => h.id).toSet();
      expect(
        found,
        {idRoot, idChild},
        reason:
            'the child states nothing and inherits `team`; the second '
            'child removes it, and its stored list ("-team") must not be '
            'read as membership either',
      );
    });
  });
}
