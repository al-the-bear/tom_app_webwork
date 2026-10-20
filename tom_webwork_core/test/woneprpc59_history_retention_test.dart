/// woneprpc59 — history has a retention policy, and it is one policy.
///
/// D1 §8.2 says how a prior version is *retained* in each mode and left when
/// one stops being retained to "application policy". Nothing implemented that
/// policy, so `.history/`, `KdbxEntry.history` and the recycle bin grew for the
/// life of a document.
///
/// The bound is not a tidiness preference. `TomGitHubStorage.readBundle`
/// fetches **every** blob under the container — it has to, because the save
/// diffs against what it read — so on the D28 GitHub tier each retained
/// snapshot costs one request on **every open**. Unbounded history makes
/// opening a document cost a function of its *age* rather than of its size.
///
/// What makes pruning safe is that nothing but the §8.4 record *needs*
/// history: the merge takes its base from the open document, not from the
/// container. So the one rule that cannot bend is that a version a record
/// names is never pruned — and the two modes reach it differently, which is
/// where the interesting half is:
///
///  * mode a names a snapshot by **path**, and removing a sibling does not
///    move it (C59-03);
///  * mode b names one by **position**, and removing an earlier element
///    shifts it — so the prune has to re-point the record in the same pass
///    (C59-06). A prune that forgot would load successfully and show the
///    *wrong* superseded side, which is worse than showing none.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import 'support/section_fixtures.dart';

const idRoot = 'c5900000-1111-4a5b-8c6d-000000000001';
const idIntro = 'c5900000-2222-4a5b-8c6d-000000000002';

final t0 = DateTime.utc(2026, 9, 21, 9, 0, 0);
final testKey = Credentials(ProtectedValue.fromString('c59'));

WebworkDocument sampleDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    created: t0,
    children: [WebworkChild(ref: WebworkRef.section(idIntro))],
  ));
  doc.attachSection(WebworkSection(
    id: idIntro,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    created: t0,
    content: {'text': 'v0'},
  ));
  return doc;
}

WebworkMergeResult conflictingMerge(WebworkDocument stored) {
  final ancestor = stored.clone();
  final ours = stored.clone();
  final theirs = stored.clone();
  restateSection(ours, idIntro,
      content: {'text': 'ours'}, modified: DateTime.utc(2026, 9, 21, 9, 10));
  restateSection(theirs, idIntro,
      content: {'text': 'theirs'}, modified: DateTime.utc(2026, 9, 21, 9, 20));
  return webworkMergeDocuments(ours, theirs, base: ancestor);
}

void main() async {
  const store = WebworkBundleStore();
  final kdbxStore = WebworkKdbxStore();

  /// Saves [edits] successive versions of `idIntro` into a fresh bundle.
  Future<TomMemoryBundleMedium> bundleWith(int edits, {int? depth}) async {
    final medium = TomMemoryBundleMedium();
    var doc = sampleDoc();
    await store.save(doc, medium,
        now: t0, historyDepth: depth ?? tomHistoryDepth);
    for (var i = 1; i <= edits; i++) {
      doc = await store.load(medium);
      doc.updateContent(idIntro, {'text': 'v$i'});
      await store.save(doc, medium,
          now: t0.add(Duration(minutes: i)),
          historyDepth: depth ?? tomHistoryDepth);
    }
    return medium;
  }

  Future<List<String>> historyOf(TomMemoryBundleMedium medium) =>
      store.historyFiles(medium, idIntro);

  group('WONEPRPC59 mode a keeps the newest N per section', () {
    test('C59-01: history below the bound is untouched [0921]', () async {
      expect(await historyOf(await bundleWith(3, depth: 5)), hasLength(3));
    });

    test('C59-02: history above the bound is trimmed to it, oldest first '
        '[0921]', () async {
      final medium = await bundleWith(8, depth: 3);
      final kept = await historyOf(medium);
      expect(kept, hasLength(3));
      // Lexicographic order is chronological (§8.2's fixed stamp), so the
      // survivors are the last three saves.
      final texts = [
        for (final path in kept)
          const WebworkSectionCodec().decode(await medium.readString(path))
              .content['text'],
      ];
      expect(texts, ['v5', 'v6', 'v7'],
          reason: 'the newest are kept; v0..v4 go');
    });

    test(
        'C59-03: a snapshot a §8.4 record names survives, even below the bound '
        '[0921]', () async {
      // The rule that cannot bend. Pruning it would manufacture, in a routine
      // save, exactly the unreachable-loser state woneprpc58 had to teach the
      // merge view to render.
      final medium = TomMemoryBundleMedium();
      await store.save(sampleDoc(), medium, now: t0);
      final merged = conflictingMerge(await store.load(medium));
      await store.save(merged.merged, medium,
          extraHistory: merged.losersForHistory,
          now: t0.add(const Duration(minutes: 1)));

      final protectedPath = ((await store.load(medium))).conflictFor(idIntro)!.loser!;

      // Now push the protected snapshot far past the bound.
      var doc = await store.load(medium);
      for (var i = 2; i <= 10; i++) {
        doc.updateContent(idIntro, {'text': 'v$i'});
        await store.save(doc, medium,
            now: t0.add(Duration(minutes: i)), historyDepth: 2);
        doc = await store.load(medium);
      }

      expect(await medium.exists(protectedPath), isTrue);
      final record = ((await store.load(medium))).conflictFor(idIntro);
      expect(record!.retained, isNotNull,
          reason: 'still resolvable, which is the point of protecting it');
      expect(record.loser, protectedPath, reason: 'and still named the same');
    });

    test(
        'C59-04: a deleted section\'s history is pruned too [0921]', () async {
      // The case a live-section walk would miss, and the one where growth
      // otherwise stops being touched ever again.
      final medium = await bundleWith(8, depth: 3);
      final doc = await store.load(medium);
      doc.deleteSection(idIntro);
      await store.save(doc, medium,
          now: t0.add(const Duration(hours: 1)), historyDepth: 3);

      expect(await store.historyFiles(medium, idIntro), hasLength(3),
          reason: 'the deletion adds one snapshot and the bound still holds');
      expect(((await store.load(medium))).sections.containsKey(idIntro), isFalse);
    });

    test(
        'C59-05: the D11 sidecar tree is not this policy\'s to prune [0921]', () async {
      final medium = await bundleWith(8, depth: 1);
      await medium.writeString('.history/collaboration/20260101T000000000.yaml', 'x');
      final doc = await store.load(medium);
      doc.updateContent(idIntro, {'text': 'again'});
      await store.save(doc, medium,
          now: t0.add(const Duration(hours: 2)), historyDepth: 1);

      expect(
          await medium.exists('.history/collaboration/20260101T000000000.yaml'),
          isTrue,
          reason: 'that tree is the collaboration file\'s, and D11 §2.1 has '
              'its own retention rule (woneprpd72); a path with no section '
              'segment is not a section\'s history');
    });
  });

  group('WONEPRPC59 mode b keeps the same N, and re-points the record', () {
    /// The `text` of a snapshot, read the way the store reads a section body.
    ///
    /// Needed because a length assertion cannot tell "kept the newest three"
    /// from "kept the oldest three" — which a mutation proved, by not firing.
    String textOf(KdbxEntry snapshot) => (snapshot
        .getString(WebworkKdbxStore.keyContent)!
        .getText()!
        .split('\n')
        .firstWhere((l) => l.trimLeft().startsWith('text:')))
        .split(':')
        .last
        .trim();

    KdbxEntry entryFor(KdbxFile file) => file.body.rootGroup
        .getAllEntries()
        .firstWhere((e) =>
            e.getString(KdbxKeyCommon.TITLE)!.getText()!.contains('Introduction'));

    test('C59-06: history above the bound is trimmed to it [0921]', () async {
      // Saved and reloaded between writes, because that is the only shape in
      // which `KdbxEntry.history` grows at all: kdbx.dart pushes an entry's
      // prior state when a **persisted** entry is modified, so eight writes
      // into one in-memory file accumulate nothing. Measured while this case
      // was failing, and worth knowing before someone reads a zero as a prune
      // bug — the real save path reloads, because the codec writes into the
      // container it just read.
      var doc = sampleDoc();
      var file = kdbxStore.create(doc, testKey, historyDepth: 3);
      for (var i = 1; i <= 8; i++) {
        doc = kdbxStore.read(file);
        doc.updateContent(idIntro, {'text': 'v$i'});
        kdbxStore.writeInto(doc, file, historyDepth: 3);
        file = await kdbxStore.load(await kdbxStore.saveBytes(file), testKey);
      }
      final kept = entryFor(file).history;
      expect(kept, hasLength(3));
      expect([for (final h in kept) textOf(h)], ['v5', 'v6', 'v7'],
          reason: 'the *newest* three. A length assertion alone cannot tell '
              'this from keeping the oldest three, which is what a mutation '
              'demonstrated by not firing');
    });

    test(
        'C59-07: a record\'s index is re-pointed at where its snapshot ended '
        'up [0921]', () async {
      // The protected snapshot is deliberately put in the **middle** of the
      // history, not at its start. A record at index 0 is re-pointed to index
      // 0, so a prune that never renumbered would pass — which is exactly what
      // the first version of this case did, proved by a mutation that removed
      // the renumbering and stayed green.
      var doc = sampleDoc();
      var file = kdbxStore.create(doc, testKey, historyDepth: 20);

      // Two ordinary edits first, so the conflict's loser lands above them.
      for (var i = 1; i <= 2; i++) {
        doc = kdbxStore.read(file);
        doc.updateContent(idIntro, {'text': 'v$i'});
        kdbxStore.writeInto(doc, file, historyDepth: 20);
        file = await kdbxStore.load(await kdbxStore.saveBytes(file), testKey);
      }

      final merged = conflictingMerge(kdbxStore.read(file));
      kdbxStore.writeInto(merged.merged, file,
          extraHistory: merged.losersForHistory, historyDepth: 20);
      file = await kdbxStore.load(await kdbxStore.saveBytes(file), testKey);
      final before = kdbxStore.read(file).conflictFor(idIntro)!;
      expect(int.parse(before.loser!), greaterThan(0),
          reason: 'the fixture only tests renumbering if there is something '
              'below the protected index to remove');

      // Now push past the bound so the entries below it are pruned away.
      for (var i = 3; i <= 10; i++) {
        doc = kdbxStore.read(file);
        doc.updateContent(idIntro, {'text': 'v$i'});
        kdbxStore.writeInto(doc, file, historyDepth: 3);
        file = await kdbxStore.load(await kdbxStore.saveBytes(file), testKey);
      }

      final reloaded = kdbxStore.read(file);
      final record = reloaded.conflictFor(idIntro);
      expect(record, isNotNull);
      expect(record!.retained, isNotNull,
          reason: 'the index still addresses a snapshot, which is what '
              're-pointing buys');
      expect(record.retained!.content['text'], 'ours',
          reason: 'and the *right* one — a prune without renumbering resolves '
              'to whatever version moved into that slot, which is a '
              'successful load showing the wrong superseded side');
    });

    test(
        'C59-08: the protected snapshot is kept even when it falls below the '
        'bound [0921]', () async {
      final medium = TomMemoryBundleMedium();
      await store.save(sampleDoc(), medium, now: t0);
      final merged = conflictingMerge(await store.load(medium));
      await store.save(merged.merged, medium,
          extraHistory: merged.losersForHistory,
          now: t0.add(const Duration(minutes: 1)));

      var doc = await store.load(medium);
      var file = kdbxStore.create(doc, testKey, historyDepth: 20);
      for (var i = 2; i <= 10; i++) {
        doc = kdbxStore.read(file);
        doc.updateContent(idIntro, {'text': 'v$i'});
        kdbxStore.writeInto(doc, file, historyDepth: 2);
        file = await kdbxStore.load(await kdbxStore.saveBytes(file), testKey);
      }

      // The bound is 2, and the protected one is a third — honouring the bound
      // by breaking the pointer would trade a size guarantee for a
      // correctness one.
      expect(entryFor(file).history.length, greaterThanOrEqualTo(2));
      expect(kdbxStore.read(file).conflictFor(idIntro)!.retained, isNotNull);
    });

    test(
        'C59-11: a recycled section\'s history is pruned too, as mode a\'s is '
        '[0921]', () async {
      // The asymmetry this case exists to stop: mode a prunes a deleted
      // section's `.history/` tree (C59-04), and a walk driven by the live
      // entry map would leave mode b's recycled entry growing forever. One
      // number has to mean one thing in both containers.
      var doc = sampleDoc();
      var file = kdbxStore.create(doc, testKey, historyDepth: 3);
      for (var i = 1; i <= 8; i++) {
        doc = kdbxStore.read(file);
        doc.updateContent(idIntro, {'text': 'v$i'});
        kdbxStore.writeInto(doc, file, historyDepth: 3);
        file = await kdbxStore.load(await kdbxStore.saveBytes(file), testKey);
      }

      doc = kdbxStore.read(file);
      doc.deleteSection(idIntro);
      kdbxStore.writeInto(doc, file, historyDepth: 2);
      file = await kdbxStore.load(await kdbxStore.saveBytes(file), testKey);

      final recycled = file.body.rootGroup.getAllEntries().where((e) =>
          e.getString(KdbxKeyCommon.TITLE)?.getText()?.contains('Introduction') ??
          false);
      expect(recycled, isNotEmpty, reason: 'recycled, not destroyed (§8.2)');
      for (final entry in recycled) {
        expect(entry.history.length, lessThanOrEqualTo(2),
            reason: 'and bounded by the same number the live entries are');
      }
      expect(kdbxStore.read(file).sections.containsKey(idIntro), isFalse);
    });
  });

  group('WONEPRPC59 one policy, two mechanisms', () {
    test('C59-09: the depth is declared once and shared [0921]', () {
      expect(tomHistoryDepth, 20,
          reason: 'a bound rather than a measurement, but a *stated* one — '
              'and one number, because §8.2 is one rule and a per-mode '
              'policy would make a conversion lose versions in one '
              'direction only');
    });

    test(
        'C59-10: a negative depth means "do not prune", explicitly [0921]',
        () async {
      // The escape hatch the todo\'s option (i) asks for, reachable rather
      // than described: a caller that wants unbounded history says so.
      expect(await historyOf(await bundleWith(8, depth: -1)), hasLength(8));
    });
  });
}
