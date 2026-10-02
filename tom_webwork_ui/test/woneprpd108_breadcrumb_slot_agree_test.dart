/// woneprpd108 — the breadcrumb and a "beside" insert name the same parent.
///
/// A tab carries no path (D4 §2.2), so a section referenced from two places is
/// shown and acted on by one accepted answer: its first place in reading
/// order. The breadcrumb computes it from the navigation tree; `slotOf`, which
/// every "beside" action asks, computes it in core. They are two walks, so
/// this pins them to one answer on the case where they could differ.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  test('D108-U1: for a section in two places, the breadcrumb\'s parent is the '
      'slot a "beside" insert uses [0930]', () {
    final doc = WebworkDocument.of(rootId: 'root', sections: [
      WebworkSection(
      id: 'root', headline: 'Root', type: WebworkSectionType.container),
    ]);
    // The map meets B first; the tree reads A first.
    doc.createSection(
        id: 'B', type: WebworkSectionType.container, parentId: 'root', index: 0);
    doc.createSection(
        id: 'S', type: WebworkSectionType.text, parentId: 'B', index: 0);
    doc.createSection(
        id: 'A', type: WebworkSectionType.container, parentId: 'root', index: 0);
    doc.insertChild('A', null, const WebworkRef(sectionId: 'S'));

    final trail = const WebworkTreeBuilder().pathTo(doc, 'S');
    expect(trail.map((n) => n.sectionId), ['root', 'A', 'S']);
    expect(doc.slotOf('S')!.parentId, trail[trail.length - 2].sectionId);
  });
}
