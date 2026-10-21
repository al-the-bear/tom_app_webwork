/// woneprpb17 — **one** merge contract governs both serializations.
///
/// D1 §8.3 describes a per-UUID *three-way* classification. Mode b used to
/// carry a second, entirely different merge — `KdbxFile.merge`, wrapped as
/// `WebworkKdbxStore.merge` — under a spec clause claiming the two were
/// equivalent. Group B measures that claim rather than restating it, and it is
/// false in three independent ways; group A shows what replaced it, and group C
/// checks the §8.2 history rule against the classification in both formats.
///
/// The conclusion is the same one D11 §7.2 already reached for the
/// collaboration sidecar: **KDBX entries supply per-section history, not merge
/// semantics.**
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import 'package:tom_core_storage/testing.dart';
import 'support/section_fixtures.dart';

const idRoot = 'b1700000-1111-4a5b-8c6d-000000000001';
const idIntro = 'b1700000-2222-4a5b-8c6d-000000000002';
const idTasks = 'b1700000-3333-4a5b-8c6d-000000000003';

final t0 = DateTime.utc(2026, 8, 9, 12, 0, 0);

WebworkDocument seedDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    created: t0,
    children: [
      WebworkChild(ref: WebworkRef(sectionId: idIntro)),
      WebworkChild(ref: WebworkRef(sectionId: idTasks)),
    ],
  ));
  doc.attachSection(WebworkSection(
    id: idIntro,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    created: t0,
    content: {'text': 'base intro'},
  ));
  doc.attachSection(WebworkSection(
    id: idTasks,
    headline: 'Open Tasks',
    type: WebworkSectionType.text,
    created: t0,
    content: {'text': 'base tasks'},
  ));
  return doc;
}

/// [seedDoc] with one section edited — the ordinary "this side changed it".
WebworkDocument edited(String id, String text, DateTime when) {
  final doc = seedDoc();
  restateSection(doc, id, content: {'text': text}, modified: when);
  return doc;
}

/// [seedDoc] with one section gone — a deletion, which §8.3 rule 1 treats as a
/// version like any other.
WebworkDocument deleted(String id) => seedDoc()..detachSection(id);

Credentials get testKey =>
    Credentials(ProtectedValue.fromString('woneprpb17-key'));

WebworkDocumentStore storeOver(TomMemoryStorage storage) => WebworkDocumentStore(
      backends: [storage],
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(
          keys: TomKdbxKeyProvider(defaultKey: testKey),
        ),
      ],
    );

/// A KDBX container holding [doc], saved and reopened.
///
/// The round trip is not incidental. `KdbxObject.modify` only pushes a history
/// snapshot when the entry is not *already* dirty, and every entry of a
/// freshly created, never-saved container is dirty — so a group-C assertion made
/// against `create()`'s return value would be measuring a container no user can
/// ever have, and would read an empty history as a history bug. Saving seals the
/// seed; the next write is then the first modification, exactly as it is in
/// production.
Future<KdbxFile> sealedContainer(
  WebworkKdbxStore store,
  WebworkDocument doc,
) async =>
    await store.load(await store.saveBytes(store.create(doc, testKey)), testKey);

/// The outcome of one contended save, reduced to the facts §8.3 fixes.
typedef Settled = ({
  String? conflictSection,
  String? chosenText,
  String? loserText,
  bool recorded,
  String? liveIntro,
  String? liveTasks,
});

/// Runs the same two-device race over [locator] and reports how §8.3 settled
/// it. Device two opens *before* device one saves, so its `base` really is the
/// common ancestor and the merge has a genuine three-way classification to
/// make.
Future<Settled> raceOn(String locator) async {
  final remote = TomMemoryRemote();
  final one = storeOver(TomMemoryStorage(remote));
  final two = storeOver(TomMemoryStorage(remote));

  await one.create(locator, seedDoc(), now: t0);

  final deviceTwo = await two.open(locator);
  final deviceOne = await one.open(locator);

  restateSection(deviceOne.document, idIntro,
      content: {'text': 'one intro'},
      modified: DateTime.utc(2026, 8, 9, 12, 10));
  await one.save(deviceOne, now: DateTime.utc(2026, 8, 9, 12, 11));

  // Device two edits the same section later, and a second section nobody else
  // touched — the case that must stay conflict-free.
  restateSection(deviceTwo.document, idIntro,
      content: {'text': 'two intro'},
      modified: DateTime.utc(2026, 8, 9, 12, 20));
  restateSection(deviceTwo.document, idTasks,
      content: {'text': 'two tasks'},
      modified: DateTime.utc(2026, 8, 9, 12, 21));
  final result =
      await two.save(deviceTwo, now: DateTime.utc(2026, 8, 9, 12, 22));

  final conflict = result.conflicts.length == 1 ? result.conflicts.single : null;
  final reopened = ((await two.open(locator))).document;
  return (
    conflictSection: conflict?.key,
    chosenText: conflict?.chosen.content['text'] as String?,
    loserText: conflict?.loser?.content['text'] as String?,
    recorded: reopened.conflictFor(idIntro) != null,
    liveIntro: reopened.sections[idIntro]?.content['text'] as String?,
    liveTasks: reopened.sections[idTasks]?.content['text'] as String?,
  );
}

void main() async {
  group('woneprpb17 A — one merge contract, both serializations', () {
    test(
        'WONEPRPB17-01: a contended save settles identically in mode a and '
        'mode b, because both converge through webworkMergeDocuments [0809]',
        () async {
      final bundle = await raceOn('mem:handbook.webwork');
      final kdbx = await raceOn('mem:handbook.webwork.kdbx');

      // The §8.3 facts, in both formats: one conflict on the contended
      // section, the newer edit chosen, the older retained, a §8.4 record on
      // the container, and the uncontended section merged in silently.
      for (final settled in [bundle, kdbx]) {
        expect(settled.conflictSection, idIntro);
        expect(settled.chosenText, 'two intro');
        expect(settled.loserText, 'one intro');
        expect(settled.recorded, isTrue);
        expect(settled.liveIntro, 'two intro');
        expect(settled.liveTasks, 'two tasks');
      }
      // Stated as an equality as well, so a future divergence fails here
      // rather than in whichever half a reader happens to look at.
      expect(kdbx, bundle);
    });

    test(
        'WONEPRPB17-02: no library file reaches the kdbx-native merge — one '
        'document merge, not two [0809]', () {
      final offenders = <String>[];
      for (final file in Directory('lib').listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        final source = _withoutComments(file.readAsStringSync());
        if (source.contains('MergeContext') ||
            RegExp(r'\.merge\(').hasMatch(source)) {
          offenders.add(file.path);
        }
      }
      expect(
        offenders,
        isEmpty,
        reason: 'D1 §8.3 is the only document merge. A second one in mode b '
            'would be exactly the divergence group B measures.',
      );
    });
  });

  group('woneprpb17 B — why the kdbx-native merge is not that contract', () {
    /// Two divergent KDBX copies of [seedDoc], each already saved once.
    Future<(KdbxFile, KdbxFile)> divergentPair(
      WebworkDocument a,
      WebworkDocument b,
    ) async {
      final store = WebworkKdbxStore();
      final bytes = await store.saveBytes(store.create(seedDoc(), testKey));
      final fileA = await store.load(Uint8List.fromList(bytes), testKey);
      final fileB = await store.load(Uint8List.fromList(bytes), testKey);
      store.writeInto(a, fileA);
      store.writeInto(b, fileB);
      return (fileA, fileB);
    }

    test(
        'WONEPRPB17-03: the kdbx-native merge does not merge meta custom-data, '
        'so §8.3 rule 4 and §8.4 have no counterpart in mode b [0809]',
        () async {
      final store = WebworkKdbxStore();

      // Their side is two saves ahead of ours and carries an unresolved §8.4
      // record. Both of those live in meta custom-data (`webwork.version`,
      // `webwork.conflicts`), which is document-scoped and so belongs to no
      // entry — and `KdbxFile.merge` reconciles entries.
      final ours = edited(idIntro, 'A intro', DateTime.utc(2026, 8, 9, 13));
      final theirs = edited(idTasks, 'B tasks', DateTime.utc(2026, 8, 9, 13))
        ..recordConflict(TomConflictRecord<WebworkSection>(
          key: idTasks,
          retained: seedDoc().sections[idTasks]!,
        ));
      final (fileA, fileB) = await divergentPair(ours, theirs);
      store.writeInto(theirs, fileB);

      final ourVersion = store.read(fileA).version;
      expect(store.read(fileB).version, greaterThan(ourVersion));
      expect(store.read(fileB).conflictFor(idTasks), isNotNull);

      fileA.merge(fileB);
      final native = store.read(fileA);

      // Rule 4: "the merged document's `version` is the maximum of both
      // sides". Measured: ours is unmoved, so the next CAS save writes a
      // counter that has already been used.
      expect(
        native.version,
        ourVersion,
        reason: 'measured, not desired: this is the divergence',
      );
      // And their unsettled section arrives with its §8.4 record **dangling**,
      // which is worse than arriving without one.
      //
      // Corrected under woneprpc58, which measured what this case had only
      // inferred. The record does come across — meta custom-data *is* merged —
      // and the merged entry's history is not the history the index was
      // written against, so the record points at a snapshot that is not there.
      // The old reading ("the record is stripped") was our own loader dropping
      // the dangling pointer, not the merge declining to carry it. The
      // conclusion is unchanged and the reason is stronger: a native merge
      // hands the reader a pointer into the wrong history.
      expect(native.sections[idTasks]!.content['text'], 'B tasks');
      final carried = native.conflictFor(idTasks);
      expect(carried, isNotNull,
          reason: 'the conflicts key is carried onto the target');
      expect(carried!.retained, isNull,
          reason: 'and its index does not address the merged history, so the '
              'three-way view has no superseded side to show');

      // The same divergence, classified.
      final classified = webworkMergeDocuments(
        store.read(fileA),
        store.read(fileB),
        base: seedDoc(),
      );
      expect(classified.merged.version, store.read(fileB).version);
      expect(classified.merged.conflictFor(idTasks), isNotNull);
    });

    test(
        'WONEPRPB17-04: the kdbx-native merge settles a genuine both-sides '
        'conflict silently — nothing to record under §8.4 [0809]', () async {
      final ours = edited(idIntro, 'A intro', DateTime.utc(2026, 8, 9, 13));
      final theirs =
          edited(idIntro, 'B intro', DateTime.utc(2026, 8, 9, 13, 30));
      final (fileA, fileB) = await divergentPair(ours, theirs);

      final context = fileA.merge(fileB);
      final native = WebworkKdbxStore().read(fileA);

      // It picks the newer side, which happens to agree with §8.3's tie-break
      // — but it reports the pick as an ordinary *change*, not a conflict, so
      // no §8.4 record exists and the D5 §5 three-way view is never raised.
      expect(native.sections[idIntro]!.content['text'], 'B intro');
      expect(context.changes, isNotEmpty);
      expect(
        native.conflicts,
        isEmpty,
        reason: 'measured: the user is never told the two sides disagreed',
      );

      // The same divergence, classified: a surfaced conflict with a retained
      // loser and a record the container carries.
      final classified = webworkMergeDocuments(
        edited(idIntro, 'A intro', DateTime.utc(2026, 8, 9, 13)),
        edited(idIntro, 'B intro', DateTime.utc(2026, 8, 9, 13, 30)),
        base: seedDoc(),
      );
      expect(classified.conflicts, hasLength(1));
      expect(classified.merged.conflictFor(idIntro), isNotNull);
    });

    test(
        'WONEPRPB17-05: the kdbx-native merge lets a deletion outrank an edit, '
        'which §8.3 rule 3 forbids outright [0809]', () async {
      // We edit; they delete the same section. §8.3: the edit wins, always —
      // the deleting user can delete again, the editing user cannot retype.
      final ours = edited(idTasks, 'A tasks', DateTime.utc(2026, 8, 9, 13));
      final (fileA, fileB) = await divergentPair(ours, deleted(idTasks));

      fileB.merge(fileA);
      final native = WebworkKdbxStore().read(fileB);
      expect(
        native.sections.containsKey(idTasks),
        isFalse,
        reason: "measured: their deletion swallowed our edit",
      );

      final classified = webworkMergeDocuments(
        edited(idTasks, 'A tasks', DateTime.utc(2026, 8, 9, 13)),
        deleted(idTasks),
        base: seedDoc(),
      );
      expect(classified.merged.sections[idTasks]!.content['text'], 'A tasks');
    });
  });

  group('woneprpb17 C — §8.2 history against the §8.3 classification', () {
    test(
        'WONEPRPB17-06: mode a retains the losing edit and the ancestor it '
        'replaced [0809]', () async {
      final store = WebworkBundleStore();
      final medium = TomMemoryBundleMedium();
      await store.save(seedDoc(), medium, now: t0);

      final result = webworkMergeDocuments(
        edited(idIntro, 'ours', DateTime.utc(2026, 8, 9, 13)),
        edited(idIntro, 'theirs', DateTime.utc(2026, 8, 9, 13, 30)),
        base: seedDoc(),
      );
      await store.save(result.merged, medium,
          extraHistory: result.losersForHistory,
          now: DateTime.utc(2026, 8, 9, 13, 45));

      final texts = (await store.historyVersions(medium, idIntro))
          .map((s) => s.content['text'])
          .toSet();
      expect(texts, {'base intro', 'ours'});
      expect(((await store.load(medium))).sections[idIntro]!.content['text'], 'theirs');
    });

    test(
        'WONEPRPB17-07: a losing *deletion* contributes no history entry in '
        'either mode, but the ancestor it lost to is still retained [1005]',
        () async {
      // We edit, they delete. §8.3: the edit wins; the losing side has no
      // version to snapshot.
      WebworkMergeResult classify() => webworkMergeDocuments(
            edited(idIntro, 'ours', DateTime.utc(2026, 8, 9, 13)),
            deleted(idIntro),
            base: seedDoc(),
          );

      // D28 §5: keepModifiedOverDelete surfaces nothing.
      expect(classify().conflicts, isEmpty);
      expect(classify().losersForHistory, isEmpty);

      final bundleStore = WebworkBundleStore();
      final medium = TomMemoryBundleMedium();
      await bundleStore.save(seedDoc(), medium, now: t0);
      final a = classify();
      await bundleStore.save(a.merged, medium,
          extraHistory: a.losersForHistory,
          now: DateTime.utc(2026, 8, 9, 13, 45));
      expect(
        (await bundleStore.historyVersions(medium, idIntro))
            .map((s) => s.content['text']),
        ['base intro'],
      );

      final kdbxStore = WebworkKdbxStore();
      final file = await sealedContainer(kdbxStore, seedDoc());
      final b = classify();
      kdbxStore.writeInto(b.merged, file, extraHistory: b.losersForHistory);
      expect(
        liveEntry(file, idIntro).history.map(kdbxSectionText),
        ['base intro'],
      );
    });

    test(
        'WONEPRPB17-08: a *winning* one-sided deletion is retained in both '
        'modes — mode a in .history/, mode b as the entry it was [0809]',
        () async {
      final classified =
          webworkMergeDocuments(deleted(idTasks), seedDoc(), base: seedDoc());
      expect(classified.merged.sections.containsKey(idTasks), isFalse);

      final bundleStore = WebworkBundleStore();
      final medium = TomMemoryBundleMedium();
      await bundleStore.save(seedDoc(), medium, now: t0);
      await bundleStore.save(classified.merged, medium,
          now: DateTime.utc(2026, 8, 9, 13, 45));
      expect(
        (await bundleStore.historyVersions(medium, idTasks))
            .map((s) => s.content['text']),
        ['base tasks'],
      );

      final kdbxStore = WebworkKdbxStore();
      final file = await sealedContainer(kdbxStore, seedDoc());
      kdbxStore.writeInto(classified.merged, file);
      expect(kdbxStore.read(file).sections.containsKey(idTasks), isFalse);
      final binned = file.recycleBin?.entries
              .where((e) => tomCanonicalFromKdbxUuid(e.uuid) == idTasks)
              .toList() ??
          const <KdbxEntry>[];
      expect(binned, hasLength(1));
      expect(kdbxSectionText(binned.single), 'base tasks');
    });

    test(
        'WONEPRPB17-09: mode b restores a deleted entry rather than minting a '
        'second one with the same UUID [0809]', () async {
      final kdbxStore = WebworkKdbxStore();
      final file = await sealedContainer(kdbxStore, seedDoc());

      // Delete it, as a one-sided deletion would.
      kdbxStore.writeInto(deleted(idTasks), file);
      expect(file.recycleBin?.entries, hasLength(1));

      // Then the other device's edit wins it back (§8.3 rule 3).
      kdbxStore.writeInto(
        edited(idTasks, 'restored tasks', DateTime.utc(2026, 8, 9, 13)),
        file,
      );

      final withUuid = file.body.rootGroup
          .getAllEntries()
          .where((e) => tomCanonicalFromKdbxUuid(e.uuid) == idTasks)
          .toList();
      expect(
        withUuid,
        hasLength(1),
        reason: 'a KDBX file with two entries sharing one UUID is malformed, '
            'and every other reader (TomPass, D14) sees it',
      );
      expect(
        kdbxStore.read(file).sections[idTasks]!.content['text'],
        'restored tasks',
      );
      // The section's past survives the round trip through the recycle bin.
      expect(withUuid.single.history.map(kdbxSectionText),
          contains('base tasks'));
    });
  });
}

/// [source] with its `//` comments removed.
///
/// The guard above asks whether any library file **reaches** the kdbx-native
/// merge, and prose reaches nothing — the very note explaining why the merge is
/// gone names it, and would otherwise be reported as the thing it forbids.
///
/// Line-based, because this package uses no block comments. The failure mode is
/// over-stripping (a `//` inside a string literal), which can only make the
/// guard permissive about a name in a string — never blind to a call.
String _withoutComments(String source) => source
    .split('\n')
    .map((line) {
      final start = line.indexOf('//');
      return start == -1 ? line : line.substring(0, start);
    })
    .join('\n');

/// The live (non-recycled) entry for [sectionId].
KdbxEntry liveEntry(KdbxFile file, String sectionId) =>
    file.body.rootGroup.entries.firstWhere(
      (e) => tomCanonicalFromKdbxUuid(e.uuid) == sectionId,
    );

String? kdbxSectionText(KdbxEntry entry) {
  final fragment = entry.getString(WebworkKdbxStore.keyContent)?.getText();
  if (fragment == null) return null;
  return const WebworkSectionCodec().decode(fragment).content['text'] as String?;
}
