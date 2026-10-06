/// woneqrb2 (item 3) — the Explorer tree's `external` flag carries through a
/// referenced document.
///
/// The tree walks into another document past a cross-document slot (D4
/// §6.1), resolving each level from the document that holds it (woneqr24).
/// The flag used to read the *slot* alone, so a node reached inside the
/// handbook through a bare `#uuid` looked like one of the root document's
/// own — and the Explorer offered it the moves that belong to the root
/// document. A node is external whenever its document is not the tree's.
///
/// Run under two working locations, with the decoys of the WONEQR24 tests.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idMain = 'b2000000-0000-4000-8000-0000000000c1';
const idChapter = 'b2000000-0000-4000-8000-0000000000c2';
const idNote = 'b2000000-0000-4000-8000-0000000000c3';
const idHbRoot = 'b2000000-0000-4000-8000-0000000000d1';
const idHb = 'b2000000-0000-4000-8000-0000000000d2';
const idHbInner = 'b2000000-0000-4000-8000-0000000000d3';
const idHbMissing = 'b2000000-0000-4000-8000-0000000000d4';
const idApp = 'b2000000-0000-4000-8000-0000000000e1';

WebworkSection text(String id, String headline,
        {List<WebworkChild> children = const []}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.text,
      children: children,
      content: {'format': webworkDocFormat, 'blocks': const []},
    );

WebworkChild slot(String? locator, String id) =>
    WebworkChild(ref: WebworkRef(documentLocator: locator, sectionId: id));

/// `docs/main.webwork`: a chapter referencing the handbook part, a note the
/// handbook points back at, and an orphan with the handbook's inner id for a
/// nested `#<uuid>` read from the wrong document to land on.
WebworkDocument mainDocument() => WebworkDocument.of(rootId: idMain, sections: [
      WebworkSection(
        id: idMain,
        headline: 'Main',
        type: WebworkSectionType.container,
        children: [slot(null, idChapter), slot(null, idNote)],
      ),
      text(idChapter, 'Chapter', children: [slot('../handbook.webwork', idHb)]),
      text(idNote, 'Main note'),
      text(idHbInner, 'WRONG main inner'),
    ]);

/// `handbook.webwork`: the part holds, by its own references, the appendix,
/// its inner part, a section it has not got, and main's note.
WebworkDocument handbook(String place) =>
    WebworkDocument.of(rootId: idHbRoot, sections: [
      WebworkSection(
        id: idHbRoot,
        headline: 'Handbook',
        type: WebworkSectionType.container,
        children: [slot(null, idHb)],
      ),
      text(idHb, 'Handbook part $place', children: [
        slot('appendix/app.webwork', idApp),
        slot(null, idHbInner),
        slot(null, idHbMissing),
        slot('docs/main.webwork', idNote),
      ]),
      text(idHbInner, 'Inner $place'),
    ]);

WebworkDocument appendix(String place) =>
    WebworkDocument.of(rootId: idApp, sections: [text(idApp, 'Appendix $place')]);

void main() {
  for (final (root, place) in [('/a/x', 'at-a'), ('/b/y', 'at-b')]) {
    test(
        'WONEQRB2-8: a node is external whenever its document is not the '
        'tree\'s — past a crossing slot, through a bare #uuid, and back into '
        'the root document ($root) [1002]', () {
      final main = mainDocument();
      final resolver = WebworkOpenDocuments({
        '$root/docs/main.webwork': main,
        '$root/handbook.webwork': handbook(place),
        '$root/appendix/app.webwork': appendix(place),
        // The locator taken as written.
        '../handbook.webwork': handbook('WRONG'),
        // The nested locator joined to main's folder, not the handbook's.
        '$root/docs/appendix/app.webwork': appendix('WRONG'),
      });
      final tree = const WebworkTreeBuilder().build(main, resolver: resolver)!;
      final byId = <String, WebworkTreeNode>{};
      void index(WebworkTreeNode node) {
        byId.putIfAbsent(node.sectionId, () => node);
        node.children.forEach(index);
      }

      index(tree);

      expect(tree.external, isFalse);
      expect(byId[idChapter]!.external, isFalse);
      // Main's own slot to the note, which the pre-order walk reaches after
      // the handbook's reference back to the same section.
      expect(tree.children[1].sectionId, idNote);
      expect(tree.children[1].external, isFalse, reason: 'main\'s own slot');

      final part = byId[idHb]!;
      expect(part.external, isTrue, reason: 'the crossing slot');
      expect(part.headline, 'Handbook part $place');
      final inner = part.children[1];
      expect(inner.sectionId, idHbInner);
      expect(inner.headline, 'Inner $place',
          reason: 'resolved in the handbook, not main\'s orphan');
      expect(inner.external, isTrue,
          reason: 'a bare #uuid inside the handbook is still outside main');
      final app = part.children[0];
      expect(app.headline, 'Appendix $place');
      expect(app.external, isTrue);
      final missing = part.children[2];
      expect(missing.unresolved, isTrue);
      expect(missing.external, isTrue,
          reason: 'an unresolved slot held by another document');
      final back = part.children[3];
      expect(back.sectionId, idNote);
      expect(back.headline, 'Main note');
      expect(back.external, isTrue,
          reason: 'reached through another document\'s slot, whose move '
              'would write that document');
      expect(byId.values.where((n) => n.headline.contains('WRONG')), isEmpty);
    });
  }
}
