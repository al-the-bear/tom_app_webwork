/// swd20 — Explorer tree / breadcrumb builder (spec_app_shell §5): pre-order
/// walk with embedded/external flags, unresolved-reference placeholders, and
/// cycle cutting at the closing edge, mirroring the TOC visitor.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idA = '00000000-0000-4000-8000-000000000002';
const idEmbed = '00000000-0000-4000-8000-000000000003';
const idBranch = '00000000-0000-4000-8000-000000000004';
const idMissing = '00000000-0000-4000-8000-0000000000ff';
const idExt = 'a91e0000-0000-4000-8000-00000000000a';

const otherLocator = '../other.webwork';

/// Root → [A (text), Embed (embedded text), Branch (container)]; Branch →
/// [back-ref to root (cycle), unresolved #idMissing, external other#idExt].
WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [
        WebworkChild(ref: WebworkRef(sectionId: idA)),
        WebworkChild(ref: WebworkRef(sectionId: idEmbed), embedded: true),
        WebworkChild(ref: WebworkRef(sectionId: idBranch)),
      ],
    ),
    WebworkSection(id: idA, headline: 'A', type: WebworkSectionType.text),
    WebworkSection(
    id: idEmbed, headline: 'Embedded', type: WebworkSectionType.text),
    WebworkSection(
      id: idBranch,
      headline: 'Branch',
      type: WebworkSectionType.container,
      children: [
        WebworkChild(ref: WebworkRef(sectionId: idRoot)), // cycle
        WebworkChild(ref: WebworkRef(sectionId: idMissing)), // unresolved
        WebworkChild(
            ref: WebworkRef(documentLocator: otherLocator, sectionId: idExt)),
      ],
    ),
  ]);
  return d;
}

Map<String, WebworkDocument> externals() {
  final other = WebworkDocument.of(rootId: idExt, sections: [
    WebworkSection(
    id: idExt, headline: 'External', type: WebworkSectionType.text),
  ]);
  return {otherLocator: other};
}

void main() {
  const builder = WebworkTreeBuilder();

  test('build returns null when the root section is missing', () {
    final d = WebworkDocument(rootId: idRoot);
    expect(builder.build(d), isNull);
  });

  test('root is depth-0, un-embedded, and lists its children in order', () {
    final root = builder.build(doc(), resolver: WebworkOpenDocuments(externals()))!;
    expect(root.sectionId, idRoot);
    expect(root.depth, 0);
    expect(root.embedded, isFalse);
    expect(root.children.map((c) => c.sectionId),
        [idA, idEmbed, idBranch]);
  });

  test('an embedded child slot is flagged embedded', () {
    final root = builder.build(doc(), resolver: WebworkOpenDocuments(externals()))!;
    final embed = root.children.firstWhere((c) => c.sectionId == idEmbed);
    expect(embed.embedded, isTrue);
    expect(root.children.firstWhere((c) => c.sectionId == idA).embedded,
        isFalse);
  });

  test('an unresolved reference becomes a broken-reference placeholder', () {
    final root = builder.build(doc(), resolver: WebworkOpenDocuments(externals()))!;
    final branch = root.children.firstWhere((c) => c.sectionId == idBranch);
    final broken = branch.children.firstWhere((c) => c.unresolved);
    expect(broken.sectionId, idMissing);
    expect(broken.type, isNull);
    expect(broken.headline, contains('unresolved'));
  });

  test('a cross-document reference resolves and is flagged external', () {
    final root = builder.build(doc(), resolver: WebworkOpenDocuments(externals()))!;
    final branch = root.children.firstWhere((c) => c.sectionId == idBranch);
    final ext = branch.children.firstWhere((c) => c.sectionId == idExt);
    expect(ext.external, isTrue);
    expect(ext.unresolved, isFalse);
    expect(ext.headline, 'External');
  });

  test('an external reference is unresolved when the doc is absent', () {
    final root = builder.build(doc())!; // no resolver supplied
    final branch = root.children.firstWhere((c) => c.sectionId == idBranch);
    final ext = branch.children.firstWhere((c) => c.sectionId == idExt);
    expect(ext.unresolved, isTrue);
    expect(ext.external, isTrue);
  });

  test('a cycle is cut at the closing edge with no further children', () {
    final root = builder.build(doc(), resolver: WebworkOpenDocuments(externals()))!;
    final branch = root.children.firstWhere((c) => c.sectionId == idBranch);
    final back = branch.children.firstWhere((c) => c.sectionId == idRoot);
    expect(back.cycle, isTrue);
    expect(back.children, isEmpty);
  });

  group('pathTo', () {
    test('returns the ancestor trail to a nested section', () {
      final trail = builder.pathTo(doc(), idBranch, resolver: WebworkOpenDocuments(externals()));
      expect(trail.map((n) => n.sectionId), [idRoot, idBranch]);
    });

    test('returns an empty trail for an unreachable section', () {
      final trail = builder.pathTo(doc(), 'no-such-id');
      expect(trail, isEmpty);
    });

    test('does not stop on the unresolved placeholder for the same id', () {
      // idMissing only ever appears as an unresolved node, so no real path.
      final trail = builder.pathTo(doc(), idMissing, resolver: WebworkOpenDocuments(externals()));
      expect(trail, isEmpty);
    });
  });
}
