/// woneprpc58 — a §8.4 record whose superseded state is gone, in both modes.
///
/// `woneprpb17` made `webworkMergeDocuments` the one merge for both serializations,
/// which puts weight on converting a document that still carries **unresolved**
/// conflicts. The round trip itself was already closed and is covered by
/// `WONECODEPRPB1-11`: a record converts between a `.history/` path and an
/// entry-history index in both directions, carrying its losing state across,
/// because `retained` — not the locator — is what travels.
///
/// What was **not** settled is the case where the locator no longer resolves,
/// and the two loaders disagreed about it: the bundle kept such a record with a
/// null `retained`, and the KDBX loader dropped it. D1 §9.6 now settles that in
/// favour of keeping, in both modes, for one reason: the record carries two
/// facts and only one of them has gone. *Which section is unsettled* is not
/// re-derivable from anything else in the container, and a document that comes
/// back looking settled is the worse failure — the merge picked a winner and
/// nobody ever confirmed it.
///
/// Keeping it costs two obligations, and both are asserted here: the loss is
/// stated where a person sees it (the D5 §5 row, in `tom_webwork_ui`), and the
/// next save reports the record it could not write rather than dropping it in
/// silence.
library;

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import 'support/section_fixtures.dart';

const idRoot = 'c5800000-1111-4a5b-8c6d-000000000001';
const idIntro = 'c5800000-2222-4a5b-8c6d-000000000002';

final t0 = DateTime.utc(2026, 9, 21, 9, 0, 0);
final testKey = Credentials(ProtectedValue.fromString('c58'));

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
    content: {'text': 'base intro'},
  ));
  return doc;
}

WebworkMergeResult conflictingMerge(WebworkDocument stored) {
  final ancestor = stored.clone();
  final ours = stored.clone();
  final theirs = stored.clone();
  restateSection(ours, idIntro,
      content: {'text': 'our intro edit'},
      modified: DateTime.utc(2026, 9, 21, 9, 10, 0));
  restateSection(theirs, idIntro,
      content: {'text': 'their intro edit'},
      modified: DateTime.utc(2026, 9, 21, 9, 20, 0));
  return webworkMergeDocuments(ours, theirs, base: ancestor);
}

/// A bundle holding one unresolved conflict, with its `.history/` snapshot.
Future<TomMemoryBundleMedium> conflictedBundle(WebworkBundleStore store) async {
  final medium = TomMemoryBundleMedium();
  await store.save(sampleDoc(), medium, now: DateTime.utc(2026, 9, 21, 9, 5, 0));
  final result = conflictingMerge(await store.load(medium));
  await store.save(result.merged, medium,
      extraHistory: result.losersForHistory,
      now: DateTime.utc(2026, 9, 21, 9, 30, 0));
  return medium;
}

void main() async {
  const store = WebworkBundleStore();
  final kdbxStore = WebworkKdbxStore();

  group('WONEPRPC58 a resolvable record still round-trips', () {
    test(
        'C58-01: a→b→a keeps the section unsettled and the losing content '
        'reachable [0921]', () async {
      // The DONE WHEN's first clause, restated end to end rather than as two
      // one-hop conversions, because the todo asks for the round trip.
      final medium = await conflictedBundle(store);
      final fromBundle = await store.load(medium);

      final inKdbx = kdbxStore.read(await kdbxStore
          .load(await kdbxStore.saveBytes(kdbxStore.create(fromBundle, testKey)),
              testKey));
      final back = TomMemoryBundleMedium();
      await store.save(inKdbx, back, now: DateTime.utc(2026, 9, 21, 10, 0, 0));
      final reopened = await store.load(back);

      final record = reopened.conflictFor(idIntro);
      expect(record, isNotNull, reason: 'still unsettled after a→b→a');
      expect(record!.retained!.content['text'], 'our intro edit',
          reason: 'and the losing content is still reachable');
      expect(record.loser,
          startsWith('${WebworkBundleStore.historyDirName}/$idIntro/'),
          reason: 'spelled the way mode a addresses history');
      expect(reopened.sections[idIntro]!.content['text'], 'their intro edit');
    });
  });

  group('WONEPRPC58 an unresolvable record is kept, in both modes', () {
    test(
        'C58-02: the bundle keeps a record whose `.history/` snapshot is gone '
        '[0921]', () async {
      final medium = await conflictedBundle(store);
      final path = ((await store.load(medium))).conflictFor(idIntro)!.loser!;
      // Pruned `.history/` — a real state: the tree is a folder a user, a
      // backup tool or another git client can touch.
      await medium.delete(path);

      final reopened = await store.load(medium);
      final record = reopened.conflictFor(idIntro);
      expect(record, isNotNull,
          reason: 'which section is unsettled is not re-derivable from '
              'anything else in the container');
      expect(record!.retained, isNull);
      expect(record.loser, path, reason: 'the locator is kept as it was read');
    });

    test(
        'C58-03: the KDBX loader keeps one too, where it used to drop it '
        '[0921]', () async {
      final medium = await conflictedBundle(store);
      final file = kdbxStore.create(await store.load(medium), testKey);
      final bytes = await kdbxStore.saveBytes(file);
      final reloaded = await kdbxStore.load(bytes, testKey);

      // Trim the entry history the record's index addresses. This is what a
      // native `KdbxFile.merge` produces on its own — WONEPRPB17-03 measures
      // it — so the state is reachable without anybody editing a container.
      final entry = reloaded.body.rootGroup
          .getAllEntries()
          .firstWhere((e) => e.getString(KdbxKeyCommon.TITLE)!
              .getText()!
              .contains('Introduction'));
      entry.history.clear();

      final doc = kdbxStore.read(reloaded);
      final record = doc.conflictFor(idIntro);
      expect(record, isNotNull,
          reason: 'the two modes now agree; the KDBX loader used to drop this '
              'and the bundle kept it, which is the asymmetry woneprpc58 was '
              'filed for');
      expect(record!.retained, isNull);
    });
  });

  group('WONEPRPC58 the loss is reported rather than silent', () {
    test('C58-04: a bundle save says which record it could not write [0921]',
        () async {
      final medium = await conflictedBundle(store);
      final path = ((await store.load(medium))).conflictFor(idIntro)!.loser!;
      await medium.delete(path);
      final reopened = await store.load(medium);

      final result =
          await store.save(reopened, medium, now: DateTime.utc(2026, 9, 21, 11, 0));

      expect(result.warnings, hasLength(1));
      expect(result.warnings.single, contains(idIntro));
      expect(result.warnings.single, contains('no longer recorded'));
      expect(((await store.load(medium))).conflictFor(idIntro), isNull,
          reason: 'it genuinely is not written — the warning is what makes '
              'that visible rather than what avoids it');
    });

    test(
        'C58-05: both serializations report it in the same words [0921]',
        () async {
      // D1 §9.6 asks the two modes to spell this alike, so a reader cannot
      // tell from the sentence which container they were in.
      final medium = await conflictedBundle(store);
      final path = ((await store.load(medium))).conflictFor(idIntro)!.loser!;
      await medium.delete(path);
      final doc = await store.load(medium);

      final bundleWarnings = (await store.save(doc, TomMemoryBundleMedium(),
              now: DateTime.utc(2026, 9, 21, 11)))
          .warnings;
      final kdbxWarnings = <String>[];
      kdbxStore.create(doc, testKey, warnings: kdbxWarnings);

      expect(bundleWarnings, hasLength(1));
      expect(kdbxWarnings, hasLength(1));
      expect(kdbxWarnings.single, bundleWarnings.single);
    });

    test(
        'C58-07: the warning reaches a caller through the document store, on '
        'the KDBX path [0921]', () async {
      // The shell shows `WebworkSaveResult.warnings` (woneprpc50), and that
      // mechanism is tested there. What is new is the KDBX codec delivering
      // into it — until woneprpc58 it declared outright that a KDBX save
      // carries no warnings, which was true only while stripping was the one
      // thing that produced them.
      final medium = await conflictedBundle(store);
      final path = ((await store.load(medium))).conflictFor(idIntro)!.loser!;
      await medium.delete(path);
      final doc = await store.load(medium);

      final warnings = <String>[];
      kdbxStore.create(doc, testKey, warnings: warnings);
      expect(warnings.single, contains(idIntro),
          reason: 'the sink the codec passes down is the one the save result '
              'is built from');
    });

    test(
        'C58-06: a record that can still be written raises no warning [0921]',
        () async {
      // Anti-vacuity: the warning has to be about the loss, not about every
      // document that carries a conflict.
      final medium = await conflictedBundle(store);
      final doc = await store.load(medium);

      expect(
          (await store.save(doc, TomMemoryBundleMedium(),
                  now: DateTime.utc(2026, 9, 21, 11)))
              .warnings,
          isEmpty);
      final kdbxWarnings = <String>[];
      kdbxStore.create(doc, testKey, warnings: kdbxWarnings);
      expect(kdbxWarnings, isEmpty);
    });
  });
}
