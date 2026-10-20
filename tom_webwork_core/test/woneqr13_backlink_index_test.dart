/// woneqr13 — D26 §2's `WebworkBacklinkIndex` and §3's `alias` slot field.
///
/// The index is derived and never persisted, scoped to the open documents and
/// keyed by `(locator, sectionId)`; an edge into a document that is not open is
/// pending, never dropped; it converges from the D2 §8.2 stream under every
/// slot edit, undo included; a removed section keeps its incoming edges; cycles
/// are two ordinary edges. The alias rides every conversion byte for byte and
/// is omitted when absent.
library;

import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

const locA = 'mem:docs/a.webwork';
const locB = 'mem:docs/b.webwork';
const idRootA = 'e0000000-0000-4000-8000-00000000000a';
const idRootB = 'e0000000-0000-4000-8000-00000000000b';
const idNote = 'e0000000-0000-4000-8000-000000000001';
const idPlan = 'e0000000-0000-4000-8000-000000000002';
const idTarget = 'e0000000-0000-4000-8000-000000000003';
const idGone = 'e0000000-0000-4000-8000-0000000000ff';
final t0 = DateTime.utc(2026, 10, 1, 9);

WebworkSection section(
  String id,
  String headline, {
  WebworkSectionType type = WebworkSectionType.text,
  List<WebworkChild> children = const [],
}) => WebworkSection(
  id: id,
  headline: headline,
  type: type,
  created: t0,
  children: children,
  content: type == WebworkSectionType.text
      ? {'format': webworkDocFormat, 'blocks': []}
      : null,
);

/// A: root → note (aliased), plan (embedded), b's target (relative locator),
/// and a broken ref. The plan links back to the root, closing a cycle.
WebworkDocument docA() => WebworkDocument(rootId: idRootA)
  ..attachSection(
    section(
      idRootA,
      'A',
      type: WebworkSectionType.container,
      children: [
        WebworkChild(ref: WebworkRef.section(idNote), alias: 'the note'),
        WebworkChild(ref: WebworkRef.section(idPlan), embedded: true),
        WebworkChild(
          ref: WebworkRef(documentLocator: 'b.webwork', sectionId: idTarget),
        ),
        WebworkChild(ref: WebworkRef.section(idGone)),
      ],
    ),
  )
  ..attachSection(section(idNote, 'Note'))
  ..attachSection(
    section(
      idPlan,
      'Plan',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef.section(idRootA))],
    ),
  )
  ..markClean();

WebworkDocument docB() => WebworkDocument(rootId: idRootB)
  ..attachSection(
    section(
      idRootB,
      'B',
      type: WebworkSectionType.container,
      children: [WebworkChild(ref: WebworkRef.section(idTarget))],
    ),
  )
  ..attachSection(section(idTarget, 'Target'))
  ..markClean();

/// An index that follows [docs]' change streams, as a shell would.
WebworkBacklinkIndex followed(Map<String, WebworkDocument> docs) {
  final index = WebworkBacklinkIndex.build(documents: docs);
  for (final doc in docs.values) {
    doc.changes.listen((event) => index.applyEvent(event, doc));
  }
  return index;
}

void main() {
  group('§2.1 what it answers', () {
    test('WONEQR13-1: built from open documents, it answers backrefs with the '
        'slot\'s position, embedded marker and alias [1001]', () {
      final index = WebworkBacklinkIndex.build(
        documents: {locA: docA(), locB: docB()},
      );

      final toNote = index.backrefsOf(locA, idNote).single;
      expect(toNote.sourceLocator, locA);
      expect(toNote.sourceId, idRootA);
      expect(toNote.childIndex, 0);
      expect(toNote.alias, 'the note');
      expect(toNote.embedded, isFalse);
      expect(index.backrefsOf(locA, idPlan).single.embedded, isTrue);

      final toTarget = index.backrefsOf(locB, idTarget);
      expect(
        [for (final e in toTarget) e.sourceLocator],
        [locA, locB],
        reason:
            'a relative locator resolves against its document, and '
            'the order is source locator, then section, then slot',
      );
      expect(index.isPending(toTarget.first), isFalse);
      expect(index.hasBackrefs(locA, idNote), isTrue);
      expect(index.hasBackrefs(locA, idRootB), isFalse);
      expect(index.backrefsOf(locA, idRootB), isEmpty, reason: 'never null');
      expect(index.forwardRefsOf(locA, idRootA), hasLength(4));
    });

    test('WONEQR13-2: a broken reference is indexed and pending; a cycle is '
        'two ordinary edges (§2.4) [1001]', () {
      final index = WebworkBacklinkIndex.build(documents: {locA: docA()});
      final broken = index.backrefsOf(locA, idGone).single;
      expect(index.isPending(broken), isTrue);
      expect(index.backrefsOf(locA, idRootA).single.sourceId, idPlan);
      expect(index.backrefsOf(locA, idPlan).single.sourceId, idRootA);
    });
  });

  group('§2.2 scope', () {
    test('WONEQR13-3: an edge into a document that is not open is pending; '
        'opening it attaches the edge, closing it makes it pending again '
        '[1001]', () {
      final index = WebworkBacklinkIndex.build(documents: {locA: docA()});
      final edge = index.backrefsOf(locB, idTarget).single;
      expect(index.isPending(edge), isTrue);

      index.openDocument(locB, docB());
      expect(index.isPending(index.backrefsOf(locB, idTarget).first), isFalse);
      expect(index.backrefsOf(locB, idTarget), hasLength(2));

      index.closeDocument(locB);
      final again = index.backrefsOf(locB, idTarget);
      expect(again.single.sourceLocator, locA, reason: 'B\'s own edges go');
      expect(index.isPending(again.single), isTrue);
    });
  });

  group('§2.3 incremental maintenance', () {
    test('WONEQR13-4: insert, move, alias edit, remove and create-with-parent '
        'each converge it, and every change is announced [1001]', () {
      final a = docA();
      final index = followed({locA: a});
      var announced = 0;
      index.changes.listen((_) => announced++);

      a.insertChild(idNote, null, WebworkRef.section(idPlan), label: 'Link');
      expect(
        index.backrefsOf(locA, idPlan).map((e) => e.sourceId),
        unorderedEquals([idRootA, idNote]),
      );

      a.moveChild(idRootA, 0, idRootA, 2, label: 'Move');
      expect(index.backrefsOf(locA, idNote).single.childIndex, 2);

      final slots = a.sections[idRootA]!.children;
      a.setChildren(idRootA, [
        for (final s in slots)
          s.ref == WebworkRef.section(idNote)
              ? WebworkChild(ref: s.ref, alias: 'renamed')
              : s,
      ], label: 'Rename link');
      expect(index.backrefsOf(locA, idNote).single.alias, 'renamed');

      a.removeChild(idNote, 0, label: 'Unlink');
      expect(index.backrefsOf(locA, idPlan).single.sourceId, idRootA);

      a.createSection(
        id: 'e0000000-0000-4000-8000-000000000009',
        type: WebworkSectionType.text,
        headline: 'New',
        parentId: idPlan,
      );
      expect(
        index.backrefsOf(locA, 'e0000000-0000-4000-8000-000000000009'),
        hasLength(1),
      );
      expect(announced, 5);

      a.updateHeadline(idNote, 'Renamed note', label: 'Rename');
      expect(announced, 5, reason: 'a meta edit cannot move an edge');
    });

    test('WONEQR13-5: deleting a section drops its outgoing edges; edges '
        'into it from another document are kept, now pending; undo brings '
        'everything back [1001]', () async {
      // D2's deleteSection removes the slots naming the section in its own
      // document, so the incoming edges §2.3 keeps are the ones a deletion
      // cannot reach — from other documents.
      final a = docA();
      final b = docB()
        ..insertChild(
          idRootB,
          null,
          WebworkRef(documentLocator: 'a.webwork', sectionId: idPlan),
          label: 'Link into A',
        );
      final index = followed({locA: a, locB: b});
      final stack = WebworkUndoStack(a);

      a.deleteSection(idPlan, label: 'Delete plan');
      expect(index.forwardRefsOf(locA, idPlan), isEmpty);
      expect(
        index.backrefsOf(locA, idRootA),
        isEmpty,
        reason: 'the plan\'s own edge went with it',
      );
      final incoming = index.backrefsOf(locA, idPlan);
      expect(
        incoming.single.sourceLocator,
        locB,
        reason: 'never erased by a deletion',
      );
      expect(index.isPending(incoming.single), isTrue);

      await stack.undo();
      expect(index.backrefsOf(locA, idRootA).single.sourceId, idPlan);
      expect(index.backrefsOf(locA, idPlan), hasLength(2));
      expect(index.isPending(index.backrefsOf(locA, idPlan).first), isFalse);
    });

    test('WONEQR13-6: an index built fresh agrees with one that followed the '
        'edits [1001]', () {
      final a = docA();
      final index = followed({locA: a});
      a.insertChild(idNote, 0, WebworkRef.section(idRootA), label: 'Link');
      a.removeChild(idRootA, 1, label: 'Unlink');
      final fresh = WebworkBacklinkIndex.build(documents: {locA: a});
      expect(
        [for (final e in index.entries) e.payload],
        [for (final e in fresh.entries) e.payload],
      );
    });
  });

  group('contract and storage', () {
    test('WONEQR13-7: it is an instance of the D2 §6a contract — query filters '
        'edges by their source section [1001]', () {
      final index = WebworkBacklinkIndex.build(documents: {locA: docA()});
      final fromContainers = index.query(
        const WebworkMatchCondition(types: [WebworkSectionType.container]),
        today: t0,
      );
      expect(fromContainers.map((e) => e.sectionId).toSet(), {idRootA, idPlan});
    });

    test('WONEQR13-8: it is never persisted — a save with an index open '
        'writes what a save without one writes [1001]', () async {
      const store = WebworkBundleStore();
      final plain = TomMemoryBundleMedium();
      await store.save(docA(), plain, now: t0);
      final withIndex = TomMemoryBundleMedium();
      final a = docA();
      followed({locA: a});
      await store.save(a, withIndex, now: t0);
      expect(withIndex.files.keys, unorderedEquals(plain.files.keys));
      for (final path in plain.files.keys) {
        expect(withIndex.files[path], plain.files[path], reason: path);
      }
    });

    test('WONEQR13-9: a relative locator and its absolute form are inverses '
        '[1001]', () {
      for (final (from, to) in [
        ('mem:docs/a.webwork', 'mem:docs/b.webwork'),
        ('mem:docs/a.webwork', 'mem:other/c.webwork'),
        ('github:o/r/docs/a.webwork', 'github:o/r/notes/b.webwork'),
        ('/home/x/a.webwork', '/home/y/b.webwork'),
      ]) {
        final relative = webworkRelativeLocator(from: from, to: to);
        expect(
          webworkAbsoluteLocator(base: from, ref: relative),
          to,
          reason: '$from → $relative',
        );
      }
      expect(
        webworkAbsoluteLocator(base: locA, ref: 'github:o/r/x.webwork'),
        'github:o/r/x.webwork',
      );
    });
  });

  group('§3 alias', () {
    test('WONEQR13-10: an aliased slot round-trips byte for byte through '
        'bundle, zip and KDBX, in the key order \$ref, embedded, alias, and '
        'is omitted when absent [1001]', () async {
      const codec = WebworkSectionCodec();
      final a = docA();
      final fragment = codec.encode(a.sections[idRootA]!);
      // The aliased slot's own entry: from its `$ref` to the next entry.
      final start = fragment.indexOf('#$idNote');
      final next = fragment.indexOf(r'$ref', start);
      final entry = fragment.substring(start, next);
      final embedded = entry.indexOf('embedded:');
      final alias = entry.indexOf('alias: the note');
      expect(alias, greaterThan(0));
      expect(
        embedded == -1 || embedded < alias,
        isTrue,
        reason: 'key order \$ref, embedded, alias',
      );
      expect(codec.encode(a.sections[idNote]!), isNot(contains('alias')));
      expect(
        RegExp('alias:').allMatches(fragment).length,
        1,
        reason: 'only the aliased slot carries the key',
      );

      const bundles = WebworkBundleStore();
      final zip = await _zip(bundles, a, now: t0);
      final fromZip = await bundles.load(TomMemoryBundleMedium.fromZip(zip));
      expect(codec.encode(fromZip.sections[idRootA]!), fragment);

      final kdbx = WebworkKdbxStore();
      final key = Credentials(ProtectedValue.fromString('woneqr13'));
      final file = await kdbx.load(
        await kdbx.saveBytes(kdbx.create(fromZip, key)),
        key,
      );
      expect(codec.encode(kdbx.read(file).sections[idRootA]!), fragment);
    });

    test('WONEQR13-11: an alias survives integration and is never an '
        'identity — the target resolves by \$ref alone [1001]', () {
      final host = WebworkDocument(rootId: idRootA)
        ..attachSection(
          section(
            idRootA,
            'A',
            type: WebworkSectionType.container,
            children: [
              WebworkChild(
                ref: WebworkRef(documentLocator: locB, sectionId: idTarget),
                alias: 'the target',
              ),
            ],
          ),
        );
      webworkIntegrateReferences(
        host: host,
        integrations: const [
          WebworkIntegration(
            sourceLocator: locB,
            mode: WebworkIntegrationMode.shallow,
          ),
        ],
        resolver: WebworkOpenDocuments({locB: docB()}),
        hostEncrypted: false,
      );
      final slot = host.sections[idRootA]!.children.single;
      expect(slot.ref, WebworkRef.section(idTarget));
      expect(slot.alias, 'the target');
      expect(host.resolveRef(slot.ref)?.headline, 'Target');
    });
  });
}

/// [doc] saved as a `.webwork.zip` by [store] — the ZIP flavour of the bundle.
Future<Uint8List> _zip(
  WebworkBundleStore store,
  WebworkDocument doc, {
  DateTime? now,
}) async {
  final medium = TomMemoryBundleMedium();
  await store.save(doc, medium, now: now);
  return medium.toZip();
}
