/// wonecodeprpb1 — the §8.4 unresolved-conflict record survives a save.
///
/// A conflict that a merge auto-settles is only half-settled: the winner is
/// live, the loser is in history, and a person still has to look at it. §8.4
/// says the document itself remembers that, in the manifest `conflicts:` list
/// (mode a) or the `webwork.conflicts` meta custom-data (mode b). These tests
/// assert the memory survives the round-trip in **both** modes, that the two
/// modes spell the loser the way their own container addresses history — a
/// `.history/` path against an entry-history index — and that resolving a
/// conflict removes the record while leaving the retained state in history.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'support/section_fixtures.dart';

const idRoot = 'b1000000-1111-4a5b-8c6d-000000000001';
const idIntro = 'b1000000-2222-4a5b-8c6d-000000000002';
const idNotes = 'b1000000-3333-4a5b-8c6d-000000000003';

final t0 = DateTime.utc(2026, 8, 2, 9, 0, 0);

WebworkDocument sampleDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    created: t0,
    children: [
      WebworkChild(ref: WebworkRef(sectionId: idIntro)),
      WebworkChild(ref: WebworkRef(sectionId: idNotes)),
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
    id: idNotes,
    headline: 'Notes',
    type: WebworkSectionType.text,
    created: t0,
    content: {'text': 'base notes'},
  ));
  return doc;
}

/// Produces the one-conflict merge these tests are about: both sides edit
/// `idIntro` differently, theirs later, so theirs wins and ours is retained.
WebworkMergeResult conflictingMerge(WebworkDocument stored) {
  final ancestor = stored.clone();
  final ours = stored.clone();
  final theirs = stored.clone();
  restateSection(ours, idIntro,
      content: {'text': 'our intro edit'},
      modified: DateTime.utc(2026, 8, 2, 9, 10, 0));
  restateSection(theirs, idIntro,
      content: {'text': 'their intro edit'},
      modified: DateTime.utc(2026, 8, 2, 9, 20, 0));
  return webworkMergeDocuments(ours, theirs, base: ancestor);
}

void main() async {
  const store = WebworkBundleStore();

  group('wonecodeprpb1 - the merge stamps the record onto the document', () {
    test(
        'WONECODEPRPB1-01: webworkMergeDocuments records every surfaced conflict on '
        'the merged document, carrying the losing state [0802]', () {
      final result = conflictingMerge(sampleDoc());

      expect(result.conflicts, hasLength(1));
      expect(result.merged.hasConflicts, isTrue);
      final record = result.merged.conflictFor(idIntro)!;
      expect(record.key, idIntro);
      // The locator is storage's to assign — nothing has been saved yet.
      expect(record.loser, isNull);
      expect(record.retained!.content['text'], 'our intro edit');
      expect(result.merged.sections[idIntro]!.content['text'],
          'their intro edit');
    });

    test(
        'WONECODEPRPB1-02: a losing deletion gets no record — §8.4 defines the '
        'record by its retained state, and a deletion has none [1005]', () {
      final stored = sampleDoc();
      final ancestor = stored.clone();
      final ours = stored.clone();
      final theirs = stored.clone();
      // We edit; they delete. The edit wins (§8.3), and D28 §5 settles this
      // class silently: nothing surfaces and nothing is recorded.
      restateSection(ours, idIntro,
          content: {'text': 'our intro edit'},
          modified: DateTime.utc(2026, 8, 2, 9, 10, 0));
      theirs.detachSection(idIntro);

      final result = webworkMergeDocuments(ours, theirs, base: ancestor);
      expect(result.conflicts, isEmpty);
      expect(result.merged.hasConflicts, isFalse);
      expect(result.merged.sections[idIntro]!.content['text'],
          'our intro edit');
    });
  });

  group('wonecodeprpb1 - mode a: manifest conflicts:', () {
    test(
        'WONECODEPRPB1-03: a saved conflict lands in the manifest with a '
        '.history/ loser and reloads with its record intact [0802]', () async {
      final medium = TomMemoryBundleMedium();
      await store.save(sampleDoc(), medium, now: DateTime.utc(2026, 8, 2, 9, 5, 0));

      final result = conflictingMerge(await store.load(medium));
      await store.save(result.merged, medium,
          extraHistory: result.losersForHistory,
          now: DateTime.utc(2026, 8, 2, 9, 30, 0));

      final manifest = await medium.readString(WebworkBundleStore.manifestFileName);
      expect(manifest, contains('conflicts:'));
      expect(manifest, contains('section: $idIntro'));

      final reloaded = await store.load(medium);
      expect(reloaded.hasConflicts, isTrue);
      final record = reloaded.conflictFor(idIntro)!;
      expect(record.loser,
          startsWith('${WebworkBundleStore.historyDirName}/$idIntro/'));
      // Rehydrated from the file the locator names — the record is a pairing of
      // a section with a state, not a bare pointer.
      expect(record.retained!.content['text'], 'our intro edit');
      // The live section is still the auto-chosen winner.
      expect(reloaded.sections[idIntro]!.content['text'], 'their intro edit');
      // A load is not a mutation.
      expect(reloaded.dirty, isFalse);
    });

    test(
        'WONECODEPRPB1-04: the loser snapshot is written once — a re-save '
        'reuses the path it already named [0802]', () async {
      final medium = TomMemoryBundleMedium();
      await store.save(sampleDoc(), medium, now: DateTime.utc(2026, 8, 2, 9, 5, 0));

      final result = conflictingMerge(await store.load(medium));
      await store.save(result.merged, medium,
          extraHistory: result.losersForHistory,
          now: DateTime.utc(2026, 8, 2, 9, 30, 0));
      final afterMerge = ((await store.historyFiles(medium, idIntro))).toSet();
      final recordedPath = ((await store.load(medium))).conflictFor(idIntro)!.loser;

      // Save the reloaded document again, without re-supplying the loser: the
      // record already names a snapshot that is still there.
      final reloaded = await store.load(medium);
      await store.save(reloaded, medium, now: DateTime.utc(2026, 8, 2, 9, 40, 0));

      expect(((await store.historyFiles(medium, idIntro))).toSet(), afterMerge);
      expect(((await store.load(medium))).conflictFor(idIntro)!.loser, recordedPath);
    });

    test(
        'WONECODEPRPB1-05: resolving a conflict removes the record and leaves '
        'the retained state in history [0802]', () async {
      final medium = TomMemoryBundleMedium();
      await store.save(sampleDoc(), medium, now: DateTime.utc(2026, 8, 2, 9, 5, 0));

      final result = conflictingMerge(await store.load(medium));
      await store.save(result.merged, medium,
          extraHistory: result.losersForHistory,
          now: DateTime.utc(2026, 8, 2, 9, 30, 0));

      final doc = await store.load(medium);
      final historyBefore = ((await store.historyFiles(medium, idIntro))).toSet();
      expect(doc.resolveConflict(idIntro), isNotNull);
      expect(doc.hasConflicts, isFalse);
      expect(doc.dirty, isTrue);
      // Resolving the same conflict twice says so rather than pretending.
      expect(doc.resolveConflict(idIntro), isNull);

      await store.save(doc, medium, now: DateTime.utc(2026, 8, 2, 9, 50, 0));
      final manifest = await medium.readString(WebworkBundleStore.manifestFileName);
      expect(manifest, isNot(contains('conflicts:')));
      expect(((await store.load(medium))).hasConflicts, isFalse);
      // "The superseded states remain in history" (§8.4).
      expect(((await store.historyFiles(medium, idIntro))).toSet(),
          containsAll(historyBefore));
      expect(
        (await store.historyVersions(medium, idIntro))
            .map((s) => s.content['text'])
            .toSet(),
        contains('our intro edit'),
      );
    });

    test(
        'WONECODEPRPB1-06: a clean document emits no conflicts: key at all '
        '[0802]', () async {
      final medium = TomMemoryBundleMedium();
      await store.save(sampleDoc(), medium, now: DateTime.utc(2026, 8, 2, 9, 5, 0));
      expect(await medium.readString(WebworkBundleStore.manifestFileName),
          isNot(contains('conflicts')));
      expect(((await store.load(medium))).hasConflicts, isFalse);
    });
  });

  group('wonecodeprpb1 - mode b: webwork.conflicts meta custom-data', () {
    Future<KdbxFile> storedFile(WebworkKdbxStore kdbxStore, Credentials creds,
        WebworkDocument doc) async {
      final file = kdbxStore.create(doc, creds);
      return await kdbxStore.load(await kdbxStore.saveBytes(file), creds);
    }

    test(
        'WONECODEPRPB1-07: a saved conflict lands in webwork.conflicts with an '
        'entry-history index loser and reloads intact [0802]', () async {
      final kdbxStore = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('conflict-key'));
      final file = await storedFile(kdbxStore, creds, sampleDoc());

      final result = conflictingMerge(kdbxStore.read(file));
      kdbxStore.writeInto(result.merged, file,
          extraHistory: result.losersForHistory);

      final fragment =
          file.body.meta.customData[WebworkKdbxStore.keyConflicts];
      expect(fragment, isNotNull);
      expect(fragment, contains(idIntro));

      final reopened = await kdbxStore.load(
          await kdbxStore.saveBytes(file), creds);
      final reloaded = kdbxStore.read(reopened);
      expect(reloaded.hasConflicts, isTrue);
      final record = reloaded.conflictFor(idIntro)!;
      // Mode b names the loser by index, not by path — a §8.4 fact, not an
      // inconsistency between the modes.
      expect(int.tryParse(record.loser!), isNotNull);
      expect(record.retained!.content['text'], 'our intro edit');
      expect(reloaded.sections[idIntro]!.content['text'], 'their intro edit');
      expect(reloaded.dirty, isFalse);

      final entry = reopened.body.rootGroup.entries.singleWhere(
          (KdbxEntry e) => tomCanonicalFromKdbxUuid(e.uuid) == idIntro);
      expect(entry.history, isNotEmpty);
      expect(int.parse(record.loser!), lessThan(entry.history.length));
    });

    test(
        'WONECODEPRPB1-08: a re-write reuses the history index it already '
        'named rather than pushing a second snapshot [0802]', () async {
      final kdbxStore = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('reuse-key'));
      final file = await storedFile(kdbxStore, creds, sampleDoc());

      final result = conflictingMerge(kdbxStore.read(file));
      kdbxStore.writeInto(result.merged, file,
          extraHistory: result.losersForHistory);
      final entry = file.body.rootGroup.entries.singleWhere(
          (KdbxEntry e) => tomCanonicalFromKdbxUuid(e.uuid) == idIntro);
      final historyLength = entry.history.length;
      final index = result.merged.conflictFor(idIntro)!.loser;

      // Write the same document again with no extraHistory.
      kdbxStore.writeInto(result.merged, file);
      expect(entry.history, hasLength(historyLength));
      expect(result.merged.conflictFor(idIntro)!.loser, index);
    });

    test(
        'WONECODEPRPB1-09: resolving removes webwork.conflicts and leaves the '
        'history snapshot alone [0802]', () async {
      final kdbxStore = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('resolve-key'));
      final file = await storedFile(kdbxStore, creds, sampleDoc());

      final result = conflictingMerge(kdbxStore.read(file));
      kdbxStore.writeInto(result.merged, file,
          extraHistory: result.losersForHistory);

      final doc = kdbxStore.read(file);
      final entry = file.body.rootGroup.entries.singleWhere(
          (KdbxEntry e) => tomCanonicalFromKdbxUuid(e.uuid) == idIntro);
      final historyLength = entry.history.length;
      final retainedIndex = int.parse(doc.conflictFor(idIntro)!.loser!);

      expect(doc.resolveConflict(idIntro), isNotNull);
      kdbxStore.writeInto(doc, file);

      // Gone, not blanked: mode a omits the manifest key when there is nothing
      // to say, and §9 asks both modes to spell "nothing" the same way.
      expect(
        file.body.meta.customData.containsKey(WebworkKdbxStore.keyConflicts),
        isFalse,
      );
      final reloaded = kdbxStore
          .read(await kdbxStore.load(await kdbxStore.saveBytes(file), creds));
      expect(reloaded.hasConflicts, isFalse);
      // The superseded state is still exactly where the record pointed.
      expect(entry.history, hasLength(historyLength));
      expect(
        kdbxStore.read(file).sections[idIntro]!.content['text'],
        'their intro edit',
      );
      expect(
        entry.history[retainedIndex]
            .getString(WebworkKdbxStore.keyContent)!
            .getText(),
        contains('our intro edit'),
      );
    });

    test(
        'WONECODEPRPB1-10: a document that never conflicted never grows the '
        'webwork.conflicts key [0802]', () async {
      final kdbxStore = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('clean-key'));
      final file = await storedFile(kdbxStore, creds, sampleDoc());
      expect(
        file.body.meta.customData.containsKey(WebworkKdbxStore.keyConflicts),
        isFalse,
      );
      expect(kdbxStore.read(file).hasConflicts, isFalse);
    });
  });

  group('wonecodeprpb1 - §9 cross-mode conversion of an unresolved conflict',
      () {
    test(
        'WONECODEPRPB1-11: a record converts between a .history/ path and an '
        'entry-history index in both directions [0802]', () async {
      final medium = TomMemoryBundleMedium();
      await store.save(sampleDoc(), medium, now: DateTime.utc(2026, 8, 2, 9, 5, 0));
      final result = conflictingMerge(await store.load(medium));
      await store.save(result.merged, medium,
          extraHistory: result.losersForHistory,
          now: DateTime.utc(2026, 8, 2, 9, 30, 0));

      // (a) → (b): the bundle's path is meaningless to KDBX, so the record's
      // retained state — not its locator — is what carries it over.
      final fromBundle = await store.load(medium);
      final kdbxStore = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('convert-key'));
      final kdbxFile = kdbxStore.create(fromBundle, creds);
      final inKdbx = kdbxStore
          .read(await kdbxStore.load(await kdbxStore.saveBytes(kdbxFile), creds));
      final kdbxRecord = inKdbx.conflictFor(idIntro)!;
      expect(int.tryParse(kdbxRecord.loser!), isNotNull);
      expect(kdbxRecord.retained!.content['text'], 'our intro edit');

      // (b) → (a): and back to a path.
      final medium2 = TomMemoryBundleMedium();
      await store.save(inKdbx, medium2, now: DateTime.utc(2026, 8, 2, 10, 0, 0));
      final backInBundle = await store.load(medium2);
      final bundleRecord = backInBundle.conflictFor(idIntro)!;
      expect(bundleRecord.loser,
          startsWith('${WebworkBundleStore.historyDirName}/$idIntro/'));
      expect(bundleRecord.retained!.content['text'], 'our intro edit');
      expect(
          backInBundle.sections[idIntro]!.content['text'], 'their intro edit');
    });
  });

  group('wonecodeprpb1 - the record on the change stream', () {
    test(
        'WONECODEPRPB1-12: recording and resolving emit conflictsChanged, and '
        'indexes ignore it [0802]', () async {
      final doc = sampleDoc();
      final seen = <WebworkChangeEvent>[];
      final sub = doc.changes.listen(seen.add);

      doc.recordConflict(TomConflictRecord<WebworkSection>(
        key: idIntro,
        retained: doc.sections[idIntro]!.clone(),
      ));
      doc.resolveConflict(idIntro);

      expect(seen.map((e) => e.kind),
          everyElement(WebworkChangeKind.conflictsChanged));
      expect(seen.map((e) => e.origin),
          [WebworkChangeOrigin.merge, WebworkChangeOrigin.user]);
      // A conflict is anchored on a section but changes no content, so an
      // incremental index has nothing to do.
      expect(seen.map((e) => e.sectionId), everyElement(idIntro));
      expect(seen.map((e) => e.isSectionScoped), everyElement(isFalse));

      await sub.cancel();
      await doc.dispose();
    });

    test(
        'WONECODEPRPB1-13: clone carries the records without replaying them as '
        'transitions [0802]', () {
      final result = conflictingMerge(sampleDoc());
      final copy = result.merged.clone();
      expect(copy.conflictFor(idIntro)!.retained!.content['text'],
          'our intro edit');
      // A deep copy: resolving on the copy leaves the original alone.
      copy.resolveConflict(idIntro);
      expect(result.merged.hasConflicts, isTrue);
    });
  });
}
