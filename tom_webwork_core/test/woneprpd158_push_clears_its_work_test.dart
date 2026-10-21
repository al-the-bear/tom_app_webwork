/// woneprpd158 — a unit that has pushed its work no longer asks for a cycle.
///
/// What a stale "I have local work" costs: the scheduler's `needsCycle` says
/// yes on **every tick for the rest of the session**, so a synced document
/// spends a request per tick against the backend's budget while the indicator
/// reads `clean`. On the GitHub tier that is a real quota and a real secondary
/// rate limit. Nothing caught it: the engine kept its own copy of the flag and
/// cleared that, so the unit's own clear could be deleted with every test
/// green. The engine now reads the unit's answer live, and a push clears
/// exactly what it carried — which these cases hold in both directions: the
/// work that landed stops costing a cycle, and work that did not land, or
/// arrived while the push was in flight, keeps one.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_core_storage/testing.dart';

import 'support/memory_annotation_store.dart';
import 'support/sync_devices.dart';

TomSyncEngine _engineOver(Device device) => TomSyncEngine(
  unit: WebworkDocumentSyncUnit(store: device.store, open: device.open),
  journal: TomMemoryCommitJournal(),
);

void main() {
  group('the document unit', () {
    test('WONEPRPD158-1: a document with a head, edited and pushed, costs no '
        'further cycle per tick [1001]', () async {
      // Dirty for the flag's reason and not the missing-head one: a document
      // never committed goes clean on the head alone, which is why the cycle
      // tests before this could not see a push that forgot to clear.
      final remote = TomMemoryRemote();
      final a = await seedRemote(remote);
      final engine = _engineOver(a);
      addTearDown(engine.dispose);
      expect(engine.needsCycle(a.open.head), isFalse, reason: 'precondition');

      a.edit(idIntro, 'edited', when: at(5));
      expect(engine.needsCycle(a.open.head), isTrue);
      await engine.syncNow();

      expect(
        engine.needsCycle(a.open.head),
        isFalse,
        reason:
            'still true would mean a request against the backend on '
            'every tick for the rest of the session, for a document with '
            'nothing to send',
      );
      expect(engine.state, TomSyncState.clean);
    });

    test('WONEPRPD158-2: an edit made while the push is in flight keeps one '
        'more cycle, and is sent by it [1001]', () async {
      final remote = TomMemoryRemote();
      final a = await seedRemote(remote);
      final engine = _engineOver(a);
      addTearDown(engine.dispose);
      a.edit(idIntro, 'first', when: at(5));
      var edited = false;
      a.storage.onCommit = () {
        if (edited) return;
        edited = true;
        a.edit(idIntro, 'second, during the commit', when: at(6));
      };

      await engine.syncNow();
      expect(
        engine.needsCycle(a.open.head),
        isTrue,
        reason: 'the second edit was not in the bytes that landed',
      );
      await engine.syncNow();
      expect(engine.needsCycle(a.open.head), isFalse);
      final b = await joinRemote(remote);
      expect(
        b.document.sections[idIntro]!.content['text'],
        'second, during the commit',
      );
    });

    test(
      'WONEPRPD158-3: a push that did not land keeps its work [1001]',
      () async {
        final remote = TomMemoryRemote();
        final a = await seedRemote(remote);
        final engine = _engineOver(a);
        addTearDown(engine.dispose);
        a.storage.goOffline();
        a.edit(idIntro, 'offline', when: at(5));
        await engine.syncNow();
        expect(
          WebworkDocumentSyncUnit(store: a.store, open: a.open).hasLocalChanges,
          isFalse,
          reason: 'a fresh unit has seen no edit — the point is the old one',
        );
        expect(
          engine.unit.hasLocalChanges,
          isTrue,
          reason: 'nothing was carried, so nothing may be cleared',
        );
      },
    );

    test('WONEPRPD158-4: a save that lost a race and merged keeps following '
        'the merged document [1001]', () async {
      final remote = TomMemoryRemote();
      final a = await seedRemote(remote);
      final b = await joinRemote(remote);
      // The unit is pushed directly, with no pull before it, so the save
      // itself meets the moved container: it loses the race and merges into
      // the open document. Through the engine the cycle's pull would merge
      // first and hide a push that lost track of the document.
      final unit = WebworkDocumentSyncUnit(store: b.store, open: b.open);
      addTearDown(unit.dispose);

      a.edit(idTasks, 'theirs', when: at(4));
      await a.store.save(a.open);
      b.edit(idIntro, 'ours', when: at(5));
      final before = b.open.document;
      await unit.push();
      expect(
        identical(before, b.open.document),
        isTrue,
        reason: 'the save merged into the document it was given (D2 §7)',
      );
      expect(
        b.open.document.sections[idTasks]!.content['text'],
        'theirs',
        reason: 'precondition: the save merged',
      );
      expect(unit.hasLocalChanges, isFalse, reason: 'precondition: it landed');

      b.edit(idIntro, 'ours, after the merge', when: at(7));
      expect(
        unit.hasLocalChanges,
        isTrue,
        reason:
            'an edit to the merged document has to reach the unit, or '
            'it is never sent',
      );
    });
  });

  group('the collaboration unit', () {
    const folder = 'mem:/library';
    late TomMemoryRemote remote;
    late InMemoryAnnotationStore annotations;
    late TomMemoryStorage storage;
    late TomSyncEngine engine;

    setUp(() async {
      remote = TomMemoryRemote();
      storage = TomMemoryStorage(remote);
      annotations = InMemoryAnnotationStore(
        const WebworkAnnotationScope(folder),
      );
      await annotations.load();
      engine = TomSyncEngine(
        unit: WebworkCollaborationSyncUnit(
          annotations: annotations,
          storage: storage,
          folder: folder,
        ),
        journal: TomMemoryCommitJournal(),
      );
    });
    tearDown(() => engine.dispose());

    WebworkComment note(String id, String body) =>
        WebworkComment(id: id, created: t0, author: 'alexis', body: body);

    test('WONEPRPD158-5: an annotation pushed costs no further cycle per tick '
        '[1001]', () async {
      await annotations.addComment(idIntro, note('c1', 'a note'));
      expect(engine.needsCycle(engine.unit.head), isTrue);
      await engine.syncNow();
      expect(
        engine.needsCycle(engine.unit.head),
        isFalse,
        reason:
            'still true would mean a request per tick for a sidecar '
            'with nothing to send',
      );
    });

    test('WONEPRPD158-6: an annotation written while the commit is in flight '
        'stays pending [1001]', () async {
      await annotations.addComment(idIntro, note('c1', 'first'));
      var written = false;
      storage.onCommit = () {
        if (written) return;
        written = true;
        // Not awaited: the commit is synchronous inside `onCommit`, and the
        // dirty mark lands before the bytes are applied.
        unawaited(annotations.addComment(idTasks, note('c2', 'during the commit')));
      };
      await engine.syncNow();
      expect(
        engine.needsCycle(engine.unit.head),
        isTrue,
        reason: 'the second note was not in the bytes that landed',
      );
    });
  });
}
