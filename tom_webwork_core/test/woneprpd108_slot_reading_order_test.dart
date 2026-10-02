/// woneprpd108 — "beside" means beside the section's first place in reading
/// order, the place the breadcrumb names.
///
/// The shell's tabs carry no path (D4 §2.2): a section reached through several
/// `$ref` children is opened by id, and which occurrence the user was looking
/// at is not recorded. The accepted answer is the first occurrence in a
/// pre-order walk from the root — what the breadcrumb shows and where the
/// Explorer first lists it. `slotOf` used to return the first slot in the
/// section map's INSERTION order instead, so a summary inserted "beside" a
/// section could land under a parent the breadcrumb was not naming.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// root → [A, B]; S under both. The section map meets B (and B's slot) FIRST,
/// the tree reads A first.
WebworkDocument _twoPlaces() {
  final doc = WebworkDocument(rootId: 'root');
  doc.attachSection(WebworkSection(
      id: 'root', headline: 'Root', type: WebworkSectionType.container));
  doc.createSection(
      id: 'B', type: WebworkSectionType.container, parentId: 'root', index: 0);
  doc.createSection(
      id: 'S', type: WebworkSectionType.text, parentId: 'B', index: 0);
  doc.createSection(
      id: 'A', type: WebworkSectionType.container, parentId: 'root', index: 0);
  doc.insertChild('A', null, const WebworkRef(sectionId: 'S'));
  return doc;
}

void main() {
  group('woneprpd108 slotOf reads in reading order', () {
    test('D108-01: the fixture is the ambiguous case it claims to be [0930]',
        () {
      final doc = _twoPlaces();
      expect(doc.sections['root']!.children.map((c) => c.ref.sectionId),
          ['A', 'B'],
          reason: 'A reads before B');
      final holders = [
        for (final s in doc.sections.values)
          if (s.children.any((c) => c.ref.sectionId == 'S')) s.id,
      ];
      expect(holders, ['B', 'A'],
          reason: 'and the map meets B first — so the two orders disagree');
    });

    test('D108-02: the slot is under the parent the tree reads first [0930]',
        () {
      final slot = _twoPlaces().slotOf('S');
      expect(slot, (parentId: 'A', index: 0));
    });

    test('D108-03: a section only an unreachable parent holds still answers '
        '[0930]', () {
      final doc = _twoPlaces();
      doc.createSection(id: 'Loose', type: WebworkSectionType.container);
      doc.createSection(
          id: 'T', type: WebworkSectionType.text, parentId: 'Loose', index: 0);
      expect(doc.slotOf('T'), (parentId: 'Loose', index: 0));
      expect(doc.slotOf('root'), isNull);
    });

    test('D108-04: a cycle through references does not hang the walk [0930]',
        () {
      final doc = _twoPlaces();
      doc.insertChild('S', null, const WebworkRef(sectionId: 'A'));
      expect(doc.slotOf('B'), (parentId: 'root', index: 1));
      expect(doc.slotOf('nowhere'), isNull);
    });
  });
}
