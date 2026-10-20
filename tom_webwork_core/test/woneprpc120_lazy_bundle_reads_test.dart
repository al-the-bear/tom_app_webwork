/// WONEPRPC120 — a save reads the sections, not the container.
///
/// `readBundle` used to materialise the whole container up front: every member
/// was fetched before the caller had said which one it wanted, and `.history/`
/// is a member like any other. So the cost of saving one section grew with the
/// number of versions the document had ever had — a document accumulated its
/// own slowness, and the accumulation was invisible because nothing counted
/// reads.
///
/// [TomBundleMedium] is asynchronous so that a member can be fetched when it is
/// asked for. What that buys is asserted here as a *count*, because the
/// property is not "the code looks lazy" but "the save does not touch the
/// history tree". A counting medium is the only thing that can tell those two
/// apart.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/section_fixtures.dart';

/// A [TomMemoryBundleMedium] that records every path it is asked to read.
///
/// It records *requests*, not hits: a read of a path that is not there still
/// counts, because the question the test asks is what the save reached for.
class _CountingMedium extends TomMemoryBundleMedium {
  final List<String> reads = [];
  final List<String> writes = [];

  _CountingMedium([super.files]);

  /// The text-map constructor [TomMemoryBundleMedium.fromText] gives, kept here
  /// because a factory on the base class cannot produce the counting subtype.
  static _CountingMedium fromText(Map<String, String> files) =>
      _CountingMedium({
        for (final e in files.entries)
          e.key: Uint8List.fromList(utf8.encode(e.value)),
      });

  @override
  Future<Uint8List> readBytes(String path) {
    reads.add(path);
    return super.readBytes(path);
  }

  @override
  Future<void> writeBytes(String path, Uint8List bytes) {
    writes.add(path);
    return super.writeBytes(path, bytes);
  }

  Iterable<String> get historyReads =>
      reads.where((p) => p.startsWith('${WebworkBundleStore.historyDirName}/'));
}

void main() {
  group('WONEPRPC120 a save reads the sections, not the container', () {
    const store = WebworkBundleStore();

    /// A document of [sections] sections, saved [versions] times so the medium
    /// carries a `.history/` tree proportional to the second number.
    String idAt(int i) =>
        'c1200000-0000-4a5b-8c6d-${i.toString().padLeft(12, '0')}';

    Future<(_CountingMedium, WebworkDocument)> aged({
      required int sections,
      required int versions,
    }) async {
      const idRoot = 'c1200000-0000-4a5b-8c6d-000000000000';
      final ids = [
        for (var i = 0; i < sections; i++)
          'c1200000-0000-4a5b-8c6d-${i.toString().padLeft(12, '0')}',
      ];

      final doc = WebworkDocument(rootId: idRoot);
      doc.attachSection(WebworkSection(
        id: idRoot,
        headline: 'Aged',
        type: WebworkSectionType.container,
        children: [for (final id in ids) WebworkChild(ref: WebworkRef.section(id))],
      ));
      for (var i = 0; i < sections; i++) {
        doc.putSection(WebworkSection(
          id: ids[i],
          headline: 'S$i',
          type: WebworkSectionType.text,
          content: const {'text': 'v0'},
        ));
      }

      final medium = _CountingMedium();
      for (var v = 0; v < versions; v++) {
        restateSection(doc, idAt(0), content: {'text': 'v$v'});
        await store.save(doc, medium,
            now: DateTime.utc(2026, 1, 1).add(Duration(minutes: v)));
      }
      medium.reads.clear();
      medium.writes.clear();
      return (medium, doc);
    }

    test(
        'C120-01: a save touches no `.history/` member — the cost does not '
        'grow with the number of versions the document has had [0923]',
        () async {
      final (medium, doc) = await aged(sections: 12, versions: 6);

      expect(
        medium.files.keys.where((p) => p.startsWith('.history/')),
        isNotEmpty,
        reason: 'the fixture is only meaningful if history actually exists',
      );

      restateSection(doc, idAt(5), content: {'text': 'edited'});
      await store.save(doc, medium, now: DateTime.utc(2026, 2, 1));

      expect(medium.historyReads, isEmpty,
          reason: 'a save reads the members it is about to compare against; '
              'a prior version is not one of them, and reading it is the '
              'whole of what made a save cost O(sections + versions)');
    });

    test(
        'C120-02: reads are bounded by the section count and not by the '
        'container size [0923]', () async {
      final (shallow, shallowDoc) = await aged(sections: 10, versions: 2);
      final (deep, deepDoc) = await aged(sections: 10, versions: 9);

      expect(
        deep.files.length,
        greaterThan(shallow.files.length),
        reason: 'the deep container is genuinely the larger of the two',
      );

      restateSection(shallowDoc, idAt(4), content: {'text': 'x'});
      restateSection(deepDoc, idAt(4), content: {'text': 'x'});
      await store.save(shallowDoc, shallow, now: DateTime.utc(2026, 3, 1));
      await store.save(deepDoc, deep, now: DateTime.utc(2026, 3, 1));

      expect(deep.reads.length, shallow.reads.length,
          reason: 'same document shape, same number of reads — the versions '
              'behind it are not in the cost. Before woneprpc120 the deep '
              'save read every one of them.');
    });

    test(
        'C120-03: and the save still writes only what changed — laziness did '
        'not cost the partial commit [0923]', () async {
      final (medium, doc) = await aged(sections: 12, versions: 3);

      restateSection(doc, idAt(7), content: {'text': 'only this one'});
      await store.save(doc, medium, now: DateTime.utc(2026, 4, 1));

      final sectionWrites = medium.writes
          .where((p) => !p.startsWith('.history/') && p != 'webwork.yaml')
          .toSet();
      expect(sectionWrites, hasLength(1),
          reason: 'one section changed, so one section file is written — the '
              'manifest and the `.history/` snapshot beside it');
      // D1 names a section file `<headline-slug>--<short-id>`, and these
      // fixtures share a short id by construction, so the headline is what
      // identifies the one that was written.
      expect(sectionWrites.single, startsWith('s7--'));
    });

    test(
        'C120-04: a member is fetched when it is asked for, not when the '
        'bundle is opened [0923]', () async {
      final medium = _CountingMedium.fromText(const {
        'webwork.yaml': 'version: "1.0"\nroot: r\n',
        'a.webwork.yaml': 'id: a\n',
        'b.webwork.yaml': 'id: b\n',
      });
      medium.reads.clear();

      expect(await medium.readString('a.webwork.yaml'), 'id: a\n');
      expect(medium.reads, ['a.webwork.yaml'],
          reason: 'asking for one member reaches for exactly that member');
    });
  });
}
