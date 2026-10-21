/// woneprpb33 — the loop learns about an edit **only** from the change stream.
///
/// Until the D2 §2.3 mutation API emitted (woneprpb27), the sync engine carried
/// a second route to "there is local work": a public `markEdited()` that every
/// caller had to remember. Two routes to one fact are tolerable while one of
/// them cannot fire and a latent bug once both can — an editor that forgot the
/// call produced a document dirty in fact and `clean` on screen, which is
/// silent data loss on close and precisely what seam S8 exists to prevent. The
/// route is now private and has exactly one caller, the unit's edit stream.
///
/// Which makes the D-WONEPRP10-9 origin exclusion load-bearing rather than
/// merely correct. The pull's merge rebuilds the document, and every section it
/// writes emits a §8.2 event; if those counted as local edits, every cycle
/// would re-dirty the document it had just settled and the loop would never
/// reach `clean`. So the file's centre of gravity is the C group: **the loop's
/// own writes must not look like work.**
///
/// The scenarios elsewhere (woneprp10 D group, woneprp13, the live suite)
/// exercise this path incidentally, because none of them nudges an engine by
/// hand any more. This file exercises it on purpose, one property at a time.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'package:tom_core_storage/testing.dart';
import 'support/section_fixtures.dart';
import 'support/sync_devices.dart';

void main() {
  // ── A — a §2.3 mutation dirties, and nothing else does ───────────────────

  group('A: what counts as an edit', () {
    test('B33-1: a §2.3 mutation dirties the engine with no manual call '
        '[0905]', () async {
      final remote = TomMemoryRemote();
      await seedRemote(remote);
      final device = await joinRemote(remote);
      addTearDown(device.engine.dispose);
      expect(device.engine.state, TomSyncState.clean);

      device.document.updateHeadline(idIntro, 'Renamed');

      expect(device.engine.state, TomSyncState.dirty);
    });

    test('B33-2: the engine is dirty in the same turn as the mutation [0905]',
        () async {
      final remote = TomMemoryRemote();
      await seedRemote(remote);
      final device = await joinRemote(remote);
      addTearDown(device.engine.dispose);

      device.document.updateHeadline(idIntro, 'Renamed');

      // Asserted with no `await` between the mutation and the read. A shell
      // rebuilds in the turn the edit lands in, so a relay that cost a
      // microtask would paint `clean` over an already-dirty document.
      expect(device.engine.state, TomSyncState.dirty,
          reason: 'the unit relays §8.2 synchronously, as §8.2 delivers');
    });

    test('B33-3: a load-origin write does not dirty [0905]', () async {
      final remote = TomMemoryRemote();
      await seedRemote(remote);
      final device = await joinRemote(remote);
      addTearDown(device.engine.dispose);

      // What every store's read path and every fixture does.
      restateSection(device.document, idIntro, modified: at(4));

      expect(device.engine.state, TomSyncState.clean);
    });

    test('B33-4: an undo dirties, because undoing is editing [0905]', () async {
      final remote = TomMemoryRemote();
      await seedRemote(remote);
      final device = await joinRemote(remote);
      addTearDown(device.engine.dispose);

      // The constructor installs itself as the document's recorder, so there is
      // no second wiring step to forget.
      final stack = WebworkUndoStack(device.document);
      device.document.updateHeadline(idIntro, 'Renamed');
      await device.engine.syncNow();
      expect(device.engine.state, TomSyncState.clean);

      await stack.undo();

      expect(device.engine.state, TomSyncState.dirty,
          reason: 'the remote holds the renamed version; undoing it is a '
              'divergence like any other');
    });

    test('B33-5: a document that has never been committed is dirty on arrival '
        '[0905]', () async {
      final remote = TomMemoryRemote();
      final storage = TomMemoryStorage(remote);
      final store = WebworkDocumentStore(backends: [storage]);
      final device = Device.over(
        remote,
        WebworkOpenDocument(locator: locator, document: seedDoc()),
        storage: storage,
        store: store,
      );
      addTearDown(device.engine.dispose);

      // No head, so there is no remote revision the working copy could equal.
      // Without this the document would sit `clean`, never satisfy
      // `needsCycle`, and never reach the remote at all.
      expect(device.engine.state, TomSyncState.dirty);
      expect(device.engine.needsCycle(null), isTrue);
    });
  });

  // ── B — the subscription survives what the loop does to the document ─────

  group('B: the subscription follows the document', () {
    test('B33-6: an edit after a merge replaced the document still dirties '
        '[0905]', () async {
      final remote = TomMemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.edit(idIntro, 'a intro', when: at(1));
      await a.engine.syncNow();

      // B's cycle merges into the document it holds (D2 §7), so the unit's
      // one subscription is still the right one after it.
      await b.engine.syncNow();
      expect(b.engine.state, TomSyncState.clean);

      b.document.updateHeadline(idTasks, 'After the merge');

      expect(b.engine.state, TomSyncState.dirty);
    });

    test('B33-7: a merge keeps the document object, so an editor holding it '
        'is still heard [0905]', () async {
      final remote = TomMemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      final before = b.document;
      a.edit(idIntro, 'a intro', when: at(1));
      await a.engine.syncNow();
      await b.engine.syncNow();
      expect(identical(before, b.document), isTrue,
          reason: 'the merge edits the open document in place (D2 §7)');
      expect(before.sections[idIntro]!.content['text'], 'a intro');

      before.updateHeadline(idTasks, 'written after the merge');

      expect(b.engine.state, TomSyncState.dirty,
          reason: 'an editor bound before a merge is bound to the document '
              'the loop pushes');
    });
  });

  // ── C — the loop's own writes are not work (D-WONEPRP10-9) ───────────────

  group('C: a pull does not re-dirty', () {
    test('B33-8: pulling another device\'s change leaves us clean [0905]',
        () async {
      final remote = TomMemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.edit(idIntro, 'a intro', when: at(1));
      a.addSection(text(idNotes, 'a notes', modified: at(1)));
      await a.engine.syncNow();

      // B has no local work at all: everything the cycle writes into B's
      // document is A's, arriving with origin `merge`.
      await b.engine.syncNow();

      expect(b.document.sections[idIntro]!.content['text'], 'a intro');
      expect(b.document.sections[idNotes], isNotNull);
      expect(b.engine.state, TomSyncState.clean,
          reason: 'D-WONEPRP10-9: merge and load are the loop\'s own work '
              'coming back round');
    });

    test('B33-9: a second cycle over an unchanged remote does nothing [0905]',
        () async {
      final remote = TomMemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.edit(idIntro, 'a intro', when: at(1));
      await a.engine.syncNow();
      await b.engine.syncNow();

      final commits = remote.commits.length;
      final head = b.open.head;
      await b.engine.syncNow();

      // The settling claim, stated as a cost: if the pull re-dirtied, every
      // cycle would push a document nobody edited and the loop would spend a
      // commit per tick forever.
      expect(b.engine.state, TomSyncState.clean);
      expect(remote.commits, hasLength(commits));
      expect(b.open.head, head);
      expect(b.engine.needsCycle(head), isFalse);
    });

    test('B33-10: a settled conflict does not leave the loser side dirty '
        '[0905]', () async {
      final remote = TomMemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      // Both sides move off the base, and A's version is newer — so B's pull
      // overwrites B's *own* unpushed section. That is the merge's most
      // invasive write, and the one most likely to look like fresh local work.
      b.edit(idIntro, 'b intro', when: at(1));
      a.edit(idIntro, 'a intro', when: at(9));
      await a.engine.syncNow();

      await b.engine.syncNow();

      expect(b.document.sections[idIntro]!.content['text'], 'a intro');
      expect(b.engine.conflicts, hasLength(1),
          reason: 'the divergence is reported…');
      expect(b.engine.state, TomSyncState.conflicted);
      b.engine.clearConflicts();
      expect(b.engine.state, TomSyncState.clean,
          reason: '…but reviewing it leaves nothing to push: the section B '
              'now holds is the one the remote already has');
    });

    test('B33-11: local work made *before* a pull survives it [0905]',
        () async {
      final remote = TomMemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      addTearDown(a.engine.dispose);
      addTearDown(b.engine.dispose);

      a.edit(idIntro, 'a intro', when: at(1));
      await a.engine.syncNow();

      // The exclusion must not be a blanket "ignore everything during a
      // cycle": B's own edit is real work, and the same cycle has to carry it.
      b.edit(idTasks, 'b tasks', when: at(2));
      await b.engine.syncNow();

      expect(b.engine.state, TomSyncState.clean);
      await a.engine.syncNow();
      expect(a.document.sections[idTasks]!.content['text'], 'b tasks');
    });
  });
}
