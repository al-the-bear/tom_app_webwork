/// woneprpb34 — one save writes **only what changed**, and is still one commit.
///
/// The todo that opened this file assumed a push serializes and re-writes every
/// section. Measured, that is not what happens: `WebworkBundleStore.save`
/// already compares each section's encoded fragment against the file the
/// manifest maps it to and skips the ones that match, so a one-word edit in a
/// 23-section document commits three paths — the section, its `.history/`
/// snapshot, and the manifest. The optimization D-WONEPRP10-14 called optional
/// was, incidentally, already there.
///
/// What was *not* there is anything holding it. The skip is one `continue` in
/// the middle of a save method with four other concerns in it, no test names
/// the property, and the two obvious ways to lose it — dropping the comparison,
/// or comparing against the wrong ancestor after a lost CAS race — both leave
/// every test in the suite green while turning every save into a full rewrite.
/// On the GitHub tier that is one blob upload per section per save, and a
/// commit history in which every section is touched every time.
///
/// So this file asserts the property rather than the mechanism, in the terms
/// that make it worth having:
///
///  * **A** — the changeset is proportional to the *edit*, not to the document.
///  * **B** — deletes and renames stay exact; a move is a write plus a delete.
///  * **C** — this changes what is *in* one commit, never how many there are.
///  * **D** — a CAS retry re-diffs against what the container **now** holds, so
///    the sections the winner already stored are not written back over
///    themselves.
///
/// The `.history/` claim runs through all four groups rather than in a group of
/// its own, because it is not a separate feature: a snapshot is written exactly
/// when a live file is displaced, so "only changed sections are written" and
/// "only changed sections gain history" are the same sentence read twice.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'package:tom_core_storage/testing.dart';
import 'support/section_fixtures.dart';
import 'support/sync_devices.dart';

// ── Fixtures ──────────────────────────────────────────────────────────────

/// A section id whose first eight hex characters are unique per [i].
///
/// The bundle names files `<slug>--<tomShortId>`, and `tomShortId` is the first eight
/// characters of the UUID — so ids that differ only in a late digit collide on
/// the filename, and a colliding file compares unequal to every section that
/// maps to it. That failure looks exactly like the bug under test, which is why
/// the fixture spells the discriminator out at the front.
String bulkId(int i) =>
    'bu1k${i.toString().padLeft(4, '0')}-0000-4a5b-8c6d-00000000${i.toString().padLeft(4, '0')}';

/// The seed document plus [count] further text sections.
///
/// Width is the whole point: a changeset that is minimal and a changeset that
/// is full are the same three paths in a three-section document.
Future<Device> seedWide(TomMemoryRemote remote, {int count = 40}) async {
  final device = await seedRemote(remote);
  for (var i = 0; i < count; i++) {
    device.addSection(text(bulkId(i), 'body $i', modified: t0));
  }
  await device.engine.syncNow();
  return device;
}

/// The paths written by the last commit that landed.
Set<String> lastWrites(TomMemoryRemote remote) =>
    remote.changesets.last.writes.keys.toSet();

Set<String> lastDeletes(TomMemoryRemote remote) => remote.changesets.last.deletes;

/// The `.history/` paths in the last changeset, as the section ids they belong
/// to — `.history/<uuid>/<stamp>.webwork.yaml`.
Set<String> lastHistoryIds(TomMemoryRemote remote) => {
      for (final path in lastWrites(remote))
        if (path.startsWith('.history/')) path.split('/')[1],
    };

/// The live section files in the last changeset, i.e. everything that is
/// neither the manifest nor a history snapshot.
Set<String> lastSectionFiles(TomMemoryRemote remote) => {
      for (final path in lastWrites(remote))
        if (path != WebworkBundleStore.manifestFileName &&
            !path.startsWith('.history/'))
          path,
    };

void main() {
  // ── A — the changeset is sized by the edit, not by the document ──────────

  group('A: a save writes only what changed', () {
    test('B34-1: a one-section edit writes that section, its snapshot and the '
        'manifest — nothing else [0905]', () async {
      final remote = TomMemoryRemote();
      final device = await seedWide(remote);
      addTearDown(device.engine.dispose);

      device.edit(idIntro, 'one word changed', when: at(5));
      await device.engine.syncNow();

      // Stated as three exact claims rather than one set literal, because the
      // history path carries a wall-clock stamp this test cannot name. Between
      // them they still pin the changeset exactly: three paths, and each of the
      // three identified.
      expect(lastWrites(remote), hasLength(3),
          reason: 'the DONE WHEN clause: the section, its snapshot, the '
              'manifest — in a 43-section document');
      expect(
        lastSectionFiles(remote),
        {webworkSectionFileName(idIntro, device.document.sections[idIntro]!.headline)},
      );
      expect(lastWrites(remote), contains(WebworkBundleStore.manifestFileName));
      expect(lastHistoryIds(remote), {idIntro},
          reason: 'exactly one section was displaced, so exactly one snapshot');
      expect(lastDeletes(remote), isEmpty,
          reason: 'the headline did not change, so the file kept its name');
    });

    test('B34-2: the changeset does not grow with the document [0905]',
        () async {
      final narrow = TomMemoryRemote();
      final wide = TomMemoryRemote();
      final small = await seedWide(narrow, count: 2);
      final large = await seedWide(wide, count: 60);
      addTearDown(small.engine.dispose);
      addTearDown(large.engine.dispose);

      small.edit(idIntro, 'one word changed', when: at(5));
      large.edit(idIntro, 'one word changed', when: at(5));
      await small.engine.syncNow();
      await large.engine.syncNow();

      // The claim the GitHub tier actually cares about: a save costs blob
      // uploads proportional to the edit. Asserted as an equality between the
      // two documents rather than as a magic number, because the number is
      // uninteresting and the *independence* is the property.
      expect(large.document.sections, hasLength(63));
      expect(lastWrites(wide), hasLength(lastWrites(narrow).length));
      expect(lastWrites(wide), hasLength(3));
    });

    test('B34-3: an untouched section keeps the history it had [0905]',
        () async {
      final remote = TomMemoryRemote();
      final device = await seedWide(remote, count: 5);
      addTearDown(device.engine.dispose);

      // Give one section a history entry, then edit a *different* one.
      device.edit(bulkId(0), 'first revision', when: at(1));
      await device.engine.syncNow();
      final establishedHistory = remote
          .snapshot(locator)
          .keys
          .where((p) => p.startsWith('.history/${bulkId(0)}/'))
          .toSet();
      expect(establishedHistory, hasLength(1));

      device.edit(idIntro, 'unrelated edit', when: at(2));
      await device.engine.syncNow();

      expect(lastHistoryIds(remote), {idIntro},
          reason: 'a section nobody touched must not be snapshotted again — '
              'a `.history/` entry per section per save is how a history '
              'folder becomes larger than the document');
      expect(
        remote
            .snapshot(locator)
            .keys
            .where((p) => p.startsWith('.history/${bulkId(0)}/'))
            .toSet(),
        establishedHistory,
        reason: 'and the entry it already had is still exactly there',
      );
    });

    test('B34-4: a save with no section changes writes the manifest alone '
        '[0905]', () async {
      final remote = TomMemoryRemote();
      final device = await seedWide(remote, count: 5);
      addTearDown(device.engine.dispose);

      // Straight to the store: the engine would decline the cycle (b33), which
      // is the right behaviour and the wrong subject — the claim here is about
      // what the *serializer* emits when asked.
      await device.store.save(device.open);

      expect(lastWrites(remote), {WebworkBundleStore.manifestFileName},
          reason: 'the version counter bumps on every save (D3 §2.1), so the '
              'manifest is the one file a no-op save must still write');
      expect(lastDeletes(remote), isEmpty);
    });
  });

  // ── B — a move is a write plus a delete, and nothing else ────────────────

  group('B: deletes and renames stay exact', () {
    test('B34-5: removing a section deletes its file and snapshots it [0905]',
        () async {
      final remote = TomMemoryRemote();
      final device = await seedWide(remote, count: 5);
      addTearDown(device.engine.dispose);
      final doomed = bulkId(3);
      final file =
          webworkSectionFileName(doomed, device.document.sections[doomed]!.headline);

      device.document.detachSection(doomed);
      await device.engine.syncNow();

      expect(lastDeletes(remote), {file});
      expect(lastSectionFiles(remote), isEmpty,
          reason: 'nothing else moved, so no live file is rewritten');
      expect(lastHistoryIds(remote), {doomed},
          reason: 'a removal is history-preserving: the content is snapshotted '
              'before the file goes');
      expect(remote.snapshot(locator).containsKey(file), isFalse);
    });

    test('B34-6: a headline rename is one delete plus one write [0905]',
        () async {
      final remote = TomMemoryRemote();
      final device = await seedWide(remote, count: 5);
      addTearDown(device.engine.dispose);
      final oldFile =
          webworkSectionFileName(idIntro, device.document.sections[idIntro]!.headline);

      device.document.updateHeadline(idIntro, 'Completely Different');
      await device.engine.syncNow();

      final newFile = webworkSectionFileName(idIntro, 'Completely Different');
      expect(newFile, isNot(oldFile));
      expect(lastDeletes(remote), {oldFile});
      expect(lastSectionFiles(remote), {newFile});
      expect(lastHistoryIds(remote), {idIntro});
      // The section is reachable under exactly one name afterwards. A rename
      // that wrote the new file without deleting the old one would leave a
      // second, stale copy that the next load ignores and every reader finds.
      expect(remote.snapshot(locator).containsKey(oldFile), isFalse);
      expect(remote.snapshot(locator).containsKey(newFile), isTrue);
    });
  });

  // ── C — what is in a commit, never how many commits there are ────────────

  group('C: still one atomic commit per save', () {
    test('B34-7: a save touching three sections is one commit [0905]',
        () async {
      final remote = TomMemoryRemote();
      final device = await seedWide(remote, count: 5);
      addTearDown(device.engine.dispose);
      final before = remote.commits.length;

      device.edit(idIntro, 'a', when: at(1));
      device.edit(bulkId(0), 'b', when: at(1));
      device.document.detachSection(bulkId(1));
      await device.engine.syncNow();

      expect(remote.commits.length - before, 1,
          reason: 'D28 §9: one save is one atomic commit. Making the changeset '
              'smaller must not make it plural');
      expect(lastSectionFiles(remote), hasLength(2));
      expect(lastDeletes(remote), hasLength(1));
    });

    test('B34-8: three saves are three commits [0905]', () async {
      final remote = TomMemoryRemote();
      final device = await seedWide(remote, count: 5);
      addTearDown(device.engine.dispose);
      final before = remote.commits.length;

      for (var i = 1; i <= 3; i++) {
        device.edit(idIntro, 'revision $i', when: at(i));
        await device.engine.syncNow();
      }

      // The other half of the same claim: coalescing is D-D28-4's business
      // inside a cycle, not something a smaller changeset may start doing
      // across cycles.
      expect(remote.commits.length - before, 3);
      expect(device.engine.state, TomSyncState.clean);
    });
  });

  // ── D — a CAS retry re-diffs against the NEW ancestor ────────────────────

  group('D: a lost race rebuilds the partial set', () {
    test('B34-9: the retry does not write back the sections the winner stored '
        '[0905]', () async {
      final remote = TomMemoryRemote();
      final a = await seedWide(remote, count: 5);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      // A lands first; B is still pinned to the pre-A head, so B's save loses
      // the CAS, converges against A's container and retries.
      a.edit(bulkId(0), 'a body', when: at(9));
      await a.engine.syncNow();

      b.open.document.updateContent(
          idTasks, {...b.document.sections[idTasks]!.content, 'text': 'b body'});
      restateSection(b.open.document, idTasks, modified: at(9));
      final result = await b.store.save(b.open);

      expect(result.attempts, 2, reason: 'the race was genuinely lost');
      expect(result.conflicts, isEmpty,
          reason: 'different sections, so the merge settles without one');
      // If the retry had diffed against B's *stale* ancestor it would have seen
      // A's section as changed and written it back over itself — a wasted blob
      // and, worse, a spurious `.history/` entry recording a version that was
      // never displaced.
      expect(
        lastSectionFiles(remote),
        {webworkSectionFileName(idTasks, b.document.sections[idTasks]!.headline)},
        reason: "the container already holds A's section; only B's is new",
      );
      expect(lastHistoryIds(remote), {idTasks});
    });

    test('B34-10: the retry still carries our own work, and converges [0905]',
        () async {
      final remote = TomMemoryRemote();
      final a = await seedWide(remote, count: 5);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.edit(bulkId(0), 'a body', when: at(9));
      await a.engine.syncNow();
      b.open.document.updateContent(
          idTasks, {...b.document.sections[idTasks]!.content, 'text': 'b body'});
      restateSection(b.open.document, idTasks, modified: at(9));
      await b.store.save(b.open);

      // The minimality must not have cost anything: the container holds both
      // edits, and A converges onto it.
      await a.engine.syncNow();
      expect(a.document.sections[bulkId(0)]!.content['text'], 'a body');
      expect(a.document.sections[idTasks]!.content['text'], 'b body');
      expect(await docEquals(a.document, b.document), isTrue);
    });

    test('B34-11: a contended save is still exactly one commit [0905]',
        () async {
      final remote = TomMemoryRemote();
      final a = await seedWide(remote, count: 5);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.edit(bulkId(0), 'a body', when: at(9));
      await a.engine.syncNow();
      final before = remote.commits.length;

      b.open.document.updateContent(
          idTasks, {...b.document.sections[idTasks]!.content, 'text': 'b body'});
      restateSection(b.open.document, idTasks, modified: at(9));
      final result = await b.store.save(b.open);

      // Two attempts, one landing. A rejected attempt uploads blobs but never
      // reaches `createCommit`, so the history stays one entry per save even
      // when the save had to be retried.
      expect(result.attempts, 2);
      expect(remote.commits.length - before, 1);
    });
  });
}
