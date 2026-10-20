/// woneprp13 — the three claims D28 §9 makes that the earlier sync suites do
/// not reach.
///
/// woneprp10 proved the cycle and woneprp11 proved the batched tick, but both
/// were written when a sync unit could only be a document and every container
/// opened. §9 says two more things:
///
/// - **A** *"Each open document … is an independent sync unit with its own
///   state and cadence."* Independence is a claim about **interference**, so
///   every test here moves one document and asserts about another.
/// - **B** *"a … pull of an encrypted container that the default key cannot open
///   prompts for that file's key **before** merge (merge needs plaintext
///   sections)."* The observable content of "before" is that the working copy is
///   **untouched** when the container will not open — a loop that merged first
///   and asked afterwards would pass every status assertion and still be wrong.
/// - **C** *"each collaboration sidecar (D11) is an independent sync unit … The
///   collaboration file syncs by the **same loop**."* Tested by driving a
///   sidecar through the same [WebworkSyncEngine], on the same scheduler, into
///   the same conflict queue as a document — because "same loop" is a claim
///   about the code that runs, not about the outcome.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/memory_annotation_store.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'support/section_fixtures.dart';
import 'support/annotation_ids.dart';

const idRoot = 'c7a41b90-0000-4a5b-8c6d-000000000001';
const idIntro = 'c7a41b90-0000-4a5b-8c6d-000000000002';
const idTasks = 'c7a41b90-0000-4a5b-8c6d-000000000003';

const folder = 'mem:/library';
const sidecarLocator = 'mem:/library/collaboration.webwork.yaml';

final t0 = DateTime.utc(2026, 8, 2, 9);
DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

String locatorFor(int n) => 'mem:/library/doc$n.webwork';

WebworkDocument seedDoc() {
  final doc = WebworkDocument(rootId: idRoot);
  doc.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    created: t0,
    modified: t0,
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
    modified: t0,
    content: {'text': 'original intro'},
  ));
  doc.attachSection(WebworkSection(
    id: idTasks,
    headline: 'Tasks',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: {'text': 'original tasks'},
  ));
  return doc;
}

String textOf(WebworkDocument doc, String sectionId) =>
    doc.sections[sectionId]!.content['text'] as String;

/// Lets an edit notification reach the engine.
///
/// A unit reports its edits on a broadcast stream, so an annotation added and
/// a cycle started in the same synchronous run would race the notification —
/// the cycle would find nothing dirty and skip its push. That is not a defect:
/// the notification arrives immediately afterwards, marks the unit dirty and
/// the next cycle publishes it, which is exactly what a running app does
/// between two timer ticks. It is a *test* artifact, because a test has no
/// event loop turning underneath it, so the turn is taken here explicitly
/// rather than hidden behind an incidental `await`.
Future<void> settle() => pumpEventQueue();

/// Edits a section of an *open* document in place, as an editor does.
void editInPlace(
  WebworkOpenDocument open,
  String sectionId,
  String body, {
  required DateTime when,
}) {
  final doc = open.document;
  doc.updateContent(
      sectionId, {...doc.sections[sectionId]!.content, 'text': body});
  restateSection(doc, sectionId, modified: when);
}

/// A second device saving a document behind our back.
Future<void> otherDeviceEdits(
  MemoryRemote remote,
  String locator,
  String sectionId,
  String body, {
  required DateTime when,
}) async {
  final storage = MemoryStorage(remote);
  final store = WebworkDocumentStore(backends: [storage]);
  final open = await store.open(locator);
  editInPlace(open, sectionId, body, when: when);
  await store.save(open, now: when);
  store.close();
}

WebworkComment comment(String id, String body, {DateTime? updated}) =>
    WebworkComment(
      id: cid(id),
      created: t0,
      updated: updated,
      author: 'alexis',
      body: body,
    );

/// The sidecar container as another device left it.
Future<void> otherDeviceAnnotates(
  MemoryRemote remote,
  void Function(WebworkCollaboration) change,
) async {
  const codec = WebworkCollaborationCodec();
  final storage = MemoryStorage(remote);
  final existing = remote.textSnapshot(sidecarLocator)[
      TomChangeset.containerPath];
  final state =
      existing == null ? WebworkCollaboration() : codec.decode(existing);
  change(state);
  await storage.commit(
    sidecarLocator,
    TomChangeset.singleFile(
      Uint8List.fromList(utf8.encode(codec.encode(state))),
    ),
    expectedHead: remote.headOf(sidecarLocator),
    message: 'webwork: save annotations',
  );
}

void main() {
  // ── A. Independent units (D28 §9 "its own state and cadence") ────────────

  group('woneprp13 independent sync units', () {
    late MemoryRemote remote;
    late MemoryStorage storage;
    late WebworkDocumentStore store;
    late WebworkSyncScheduler scheduler;
    late List<WebworkOpenDocument> opens;
    late List<WebworkSyncEngine> engines;

    setUp(() async {
      remote = MemoryRemote();
      storage = MemoryStorage(remote);
      store = WebworkDocumentStore(backends: [storage]);
      scheduler = WebworkSyncScheduler();
      opens = [];
      engines = [];
      for (var n = 1; n <= 3; n++) {
        final open =
            WebworkOpenDocument(locator: locatorFor(n), document: seedDoc());
        await store.save(open, now: t0);
        final engine = WebworkSyncEngine(
          unit: WebworkDocumentSyncUnit(store: store, open: open),
          journal: TomMemoryCommitJournal(),
        );
        opens.add(open);
        engines.add(engine);
        scheduler.add(engine);
      }
    });

    tearDown(() async {
      await scheduler.dispose();
      for (final engine in engines) {
        await engine.dispose();
      }
      store.close();
    });

    WebworkSyncEngine engine(int n) => engines[n - 1];
    WebworkOpenDocument open(int n) => opens[n - 1];

    test('WONEPRP13-1: an edit to one document leaves the other two clean '
        '[0802]', () async {
      editInPlace(open(2), idIntro, 'only doc 2 moved', when: at(1));

      expect(engine(1).state, WebworkSyncState.clean);
      expect(engine(2).state, WebworkSyncState.dirty);
      expect(engine(3).state, WebworkSyncState.clean);

      // And the states are separate *objects*, not one shared reading: each
      // status is keyed by its own container.
      expect(
        engines.map((e) => e.status.locator),
        [locatorFor(1), locatorFor(2), locatorFor(3)],
      );
    });

    test('WONEPRP13-2: a tick cycles only the documents that moved, and the '
        'others keep their heads [0802]', () async {
      final headsBefore = [for (final o in opens) o.head];

      await otherDeviceEdits(remote, locatorFor(2), idTasks, 'theirs',
          when: at(2));
      await scheduler.tick();

      expect(open(1).head, headsBefore[0], reason: 'doc 1 never moved');
      expect(open(3).head, headsBefore[2], reason: 'doc 3 never moved');
      expect(open(2).head, isNot(headsBefore[1]));
      expect(textOf(open(2).document, idTasks), 'theirs');

      // One request for the whole workspace, not one per document — the reason
      // independence must not mean an independent request budget.
      expect(storage.headsOfCalls, 1);
    });

    test('WONEPRP13-3: a conflict on one document does not conflict the '
        'others [0802]', () async {
      // Both sides move the same section of doc 2 only.
      await otherDeviceEdits(remote, locatorFor(2), idIntro, 'theirs',
          when: at(5));
      editInPlace(open(2), idIntro, 'ours', when: at(6));

      await scheduler.tick();

      expect(engine(2).state, WebworkSyncState.conflicted);
      expect(engine(2).conflicts, hasLength(1));
      expect(engine(1).conflicts, isEmpty);
      expect(engine(3).conflicts, isEmpty);
      expect(engine(1).state, WebworkSyncState.clean);
      expect(engine(3).state, WebworkSyncState.clean);
    });

    test('WONEPRP13-4: each unit journals its own offline commit [0802]',
        () async {
      // Only doc 1 and doc 3 have work when the transport dies.
      editInPlace(open(1), idIntro, 'doc 1 offline', when: at(3));
      editInPlace(open(3), idIntro, 'doc 3 offline', when: at(3));
      storage.goOffline();

      await engine(1).syncNow();
      await engine(3).syncNow();

      expect(engine(1).status.pendingCount, 1);
      expect(engine(2).status.pendingCount, 0);
      expect(engine(3).status.pendingCount, 1);

      // Coming back up, each drains only its own queue.
      storage.goOnline();
      await engine(1).syncNow();
      expect(engine(1).status.pendingCount, 0);
      expect(engine(3).status.pendingCount, 1,
          reason: 'doc 3 has not cycled yet');
    });

    test('WONEPRP13-5: per-document direction gates only that document '
        '[0802]', () async {
      scheduler.applySettings(
        WebworkSyncSettings.defaults.copyWith(
          directions: {locatorFor(2): WebworkSyncDirection.pullOnly},
        ),
      );

      editInPlace(open(1), idIntro, 'ours 1', when: at(4));
      editInPlace(open(2), idIntro, 'ours 2', when: at(4));

      await scheduler.tick();

      expect(engine(1).state, WebworkSyncState.clean,
          reason: 'doc 1 pushed');
      expect(engine(2).state, WebworkSyncState.dirty,
          reason: 'doc 2 may not push, so its work is still unpublished');

      final elsewhere = await store.open(locatorFor(2));
      expect(textOf(elsewhere.document, idIntro), 'original intro');
    });
  });

  // ── B. Key before merge (D28 §9 "per-file KDBX keys") ────────────────────

  group('woneprp13 key before merge', () {
    late MemoryRemote remote;
    late MemoryStorage storage;
    late WebworkDocumentStore store;
    late WebworkOpenDocument open;
    late WebworkSyncEngine engine;

    setUp(() async {
      remote = MemoryRemote();
      storage = MemoryStorage(remote);
      store = WebworkDocumentStore(backends: [storage]);
      open = WebworkOpenDocument(locator: locatorFor(1), document: seedDoc());
      await store.save(open, now: t0);
      engine = WebworkSyncEngine(
        unit: WebworkDocumentSyncUnit(store: store, open: open),
        journal: TomMemoryCommitJournal(),
      );
    });

    tearDown(() async {
      await engine.dispose();
      store.close();
    });

    test('WONEPRP13-6: a container that will not open stops the cycle with the '
        'working copy untouched [0802]', () async {
      await otherDeviceEdits(remote, locatorFor(1), idTasks, 'theirs',
          when: at(2));
      editInPlace(open, idIntro, 'ours', when: at(3));
      final headBefore = open.head;
      storage.keyRequiredReason = 'no configured key opens this file';

      final status = await engine.syncNow();

      expect(status.keyRequiredReason, 'no configured key opens this file');
      expect(engine.needsKey, isTrue);
      // The observable meaning of "before merge": nothing of theirs arrived,
      // and our head still points at what we last read.
      expect(textOf(open.document, idTasks), 'original tasks');
      expect(textOf(open.document, idIntro), 'ours');
      expect(open.head, headBefore);
    });

    test('WONEPRP13-7: a locked container is not reported as offline [0802]',
        () async {
      await otherDeviceEdits(remote, locatorFor(1), idTasks, 'theirs',
          when: at(2));
      storage.keyRequiredReason = 'the configured key was rejected';

      final status = await engine.syncNow();

      // Telling the user to check their network for a container that
      // downloaded perfectly is the failure this ordering exists to prevent.
      expect(status.offline, isFalse);
      expect(status.rateLimitedUntil, isNull);
      expect(status.lastError, isA<TomKeyRequiredException>());
    });

    test('WONEPRP13-8: a unit waiting for its key spends no further polls, and '
        '"Sync now" still tries [0802]', () async {
      await otherDeviceEdits(remote, locatorFor(1), idTasks, 'theirs',
          when: at(2));
      storage.keyRequiredReason = 'no configured key opens this file';
      await engine.syncNow();

      final remoteHead = await storage.headOf(locatorFor(1));
      expect(engine.needsCycle(remoteHead), isFalse,
          reason: 'every automatic cycle would re-learn the same one fact');

      // The manual action deliberately does not consult needsCycle.
      final retried = await engine.syncNow();
      expect(retried.keyRequiredReason, isNotNull);
    });

    test('WONEPRP13-9: supplying the key releases the loop and merges what was '
        'waiting [0802]', () async {
      await otherDeviceEdits(remote, locatorFor(1), idTasks, 'theirs',
          when: at(2));
      editInPlace(open, idIntro, 'ours', when: at(3));
      storage.keyRequiredReason = 'no configured key opens this file';
      await engine.syncNow();

      storage.keyRequiredReason = null;
      final status = await engine.keySupplied();

      expect(engine.needsKey, isFalse);
      expect(status.state, WebworkSyncState.clean);
      // Both sides are present: the merge the block deferred ran on release.
      expect(textOf(open.document, idTasks), 'theirs');
      expect(textOf(open.document, idIntro), 'ours');

      final elsewhere = await store.open(locatorFor(1));
      expect(textOf(elsewhere.document, idIntro), 'ours');
    });

    test('WONEPRP13-10: one locked document does not block the rest of the '
        'workspace [0802]', () async {
      final other =
          WebworkOpenDocument(locator: locatorFor(2), document: seedDoc());
      await store.save(other, now: t0);
      final otherStorage = MemoryStorage(remote);
      final otherStore = WebworkDocumentStore(backends: [otherStorage]);
      final otherOpen = await otherStore.open(locatorFor(2));
      final otherEngine = WebworkSyncEngine(
        unit: WebworkDocumentSyncUnit(store: otherStore, open: otherOpen),
        journal: TomMemoryCommitJournal(),
      );
      final scheduler = WebworkSyncScheduler()
        ..add(engine)
        ..add(otherEngine);
      addTearDown(() async {
        await scheduler.dispose();
        await otherEngine.dispose();
        otherStore.close();
      });

      // The locked document has to have something to pull, or the cycle takes
      // the "nothing moved" fast path and never reads the container at all.
      await otherDeviceEdits(remote, locatorFor(1), idTasks, 'theirs',
          when: at(2));
      storage.keyRequiredReason = 'no configured key opens this file';
      await engine.syncNow();

      editInPlace(otherOpen, idIntro, 'the other document works', when: at(4));
      await scheduler.tick();

      expect(otherEngine.state, WebworkSyncState.clean);
      expect(engine.needsKey, isTrue,
          reason: 'the locked one stayed locked, and stayed out of the way');
    });
  });

  // ── C. The collaboration sidecar as a unit (D28 §9 / D11) ────────────────

  group('woneprp13 collaboration sidecar unit', () {
    late MemoryRemote remote;
    late MemoryStorage storage;
    late InMemoryAnnotationStore annotations;
    late WebworkCollaborationSyncUnit unit;
    late WebworkSyncEngine engine;

    setUp(() async {
      remote = MemoryRemote();
      storage = MemoryStorage(remote);
      annotations = InMemoryAnnotationStore(
        const WebworkAnnotationScope(folder),
      );
      await annotations.load();
      unit = WebworkCollaborationSyncUnit(
        annotations: annotations,
        storage: storage,
        folder: folder,
      );
      engine = WebworkSyncEngine(
        unit: unit,
        journal: TomMemoryCommitJournal(),
      );
    });

    tearDown(() async {
      await engine.dispose();
      await annotations.dispose();
    });

    test('WONEPRP13-11: the sidecar is addressed as a file inside the folder '
        '[0802]', () {
      expect(unit.locator, sidecarLocator);
      // A folder locator would make every document save in the folder move the
      // sidecar's head; the file has its own revision.
      expect(unit.locator, isNot(folder));
      // A trailing separator on the folder must not double the one the form
      // adds: the unit derives its own locator, so the two cannot disagree.
      //
      // Over a *second* store, because a unit claims its store's container on
      // construction (D11 §9 criterion 17) and a second unit over the same one
      // is the two-writer state, not a discardable probe.
      final trimmed = WebworkCollaborationSyncUnit(
        annotations: InMemoryAnnotationStore(
          const WebworkAnnotationScope(folder),
        ),
        storage: storage,
        folder: '$folder/',
      );
      addTearDown(trimmed.dispose);
      expect(trimmed.locator, sidecarLocator);
    });

    test('WONEPRP13-12: an annotation is published by the same cycle a document '
        'is [0802]', () async {
      await annotations.addComment(idIntro, comment('c1', 'first note'));
      await settle();
      expect(engine.state, WebworkSyncState.dirty);

      final status = await engine.syncNow();

      expect(status.state, WebworkSyncState.clean);
      expect(remote.exists(sidecarLocator), isTrue);
      expect(unit.head, isNotNull);

      const codec = WebworkCollaborationCodec();
      final landed = codec.decode(
        remote.textSnapshot(sidecarLocator)[TomChangeset.containerPath]!,
      );
      expect(landed.sections[idIntro]!.comments.single.body, 'first note');
    });

    test('WONEPRP13-13: a disjoint annotation from elsewhere merges in without '
        'a conflict [0802]', () async {
      await annotations.addComment(idIntro, comment('c1', 'ours'));
      await settle();
      await engine.syncNow();

      await otherDeviceAnnotates(remote, (state) {
        state.bucketFor(idTasks).comments.add(comment('c2', 'theirs'));
      });

      final status = await engine.syncNow();

      expect(status.conflicts, isEmpty);
      expect(annotations.annotationsFor(idIntro).comments.single.body, 'ours');
      expect(annotations.annotationsFor(idTasks).comments.single.body,
          'theirs');
    });

    test('WONEPRP13-14: two sides editing one comment surface as an annotation '
        'conflict in the same queue [0802]', () async {
      await annotations.addComment(idIntro, comment('c1', 'original'));
      await settle();
      await engine.syncNow();

      await otherDeviceAnnotates(remote, (state) {
        state.bucketFor(idIntro).comments
          ..clear()
          ..add(comment('c1', 'their edit', updated: at(9)));
      });
      await annotations.updateComment(
        idIntro,
        comment('c1', 'our edit', updated: at(10)),
      );
      await settle();

      final status = await engine.syncNow();

      expect(status.state, WebworkSyncState.conflicted);
      final conflict = status.conflicts.single;
      // Same queue, same interface — which is what lets one merge view read
      // both kinds (D5 §5).
      expect(conflict, isA<WebworkAnnotationConflict>());
      expect(conflict.sectionId, idIntro);
      final annotation = conflict as WebworkAnnotationConflict;
      expect(annotation.kind, WebworkAnnotationKind.comment);
      expect(annotation.id, cid('c1'));
      // Newer wins the auto-settle; the loser is carried, not dropped.
      expect(annotation.winner, WebworkAnnotationSide.ours);
      expect(annotation.loser!['body'], 'their edit');
    });

    test('WONEPRP13-15: resolving a sidecar conflict re-dirties the unit and '
        'the next cycle publishes the decision [0802]', () async {
      await annotations.addComment(idIntro, comment('c1', 'original'));
      await settle();
      await engine.syncNow();
      await otherDeviceAnnotates(remote, (state) {
        state.bucketFor(idIntro).comments
          ..clear()
          ..add(comment('c1', 'their edit', updated: at(9)));
      });
      await annotations.updateComment(
        idIntro,
        comment('c1', 'our edit', updated: at(10)),
      );
      await settle();
      final conflict =
          ((await engine.syncNow())).conflicts.single as WebworkAnnotationConflict;

      // The user picks the version that lost the auto-settle.
      await unit.applyResolution(conflict, conflict.theirs);
      engine.clearConflictRecord(conflict);
      await settle();

      expect(engine.state, WebworkSyncState.dirty,
          reason: 'a resolution is an edit, and edits are pushed');

      await engine.syncNow();

      const codec = WebworkCollaborationCodec();
      final landed = codec.decode(
        remote.textSnapshot(sidecarLocator)[TomChangeset.containerPath]!,
      );
      expect(landed.sections[idIntro]!.comments.single.body, 'their edit');
      expect(engine.state, WebworkSyncState.clean);
    });

    test('WONEPRP13-16: a document and its folder sidecar are two units on one '
        'scheduler, batched into one head read [0802]', () async {
      final store = WebworkDocumentStore(backends: [storage]);
      final open =
          WebworkOpenDocument(locator: locatorFor(1), document: seedDoc());
      await store.save(open, now: t0);
      final documentEngine = WebworkSyncEngine(
        unit: WebworkDocumentSyncUnit(store: store, open: open),
        journal: TomMemoryCommitJournal(),
      );
      final scheduler = WebworkSyncScheduler()
        ..add(engine)
        ..add(documentEngine);
      addTearDown(() async {
        await scheduler.dispose();
        await documentEngine.dispose();
        store.close();
      });

      await annotations.addComment(idIntro, comment('c1', 'a note'));
      editInPlace(open, idIntro, 'and a body edit', when: at(4));
      await settle();

      storage.headsOfCalls = 0;
      await scheduler.tick();

      expect(storage.headsOfCalls, 1,
          reason: 'two units, one backend, one request');
      expect(engine.state, WebworkSyncState.clean);
      expect(documentEngine.state, WebworkSyncState.clean);
      // Two containers, two revisions — the sidecar's head does not move when
      // the document is saved, and vice versa.
      expect(remote.headOf(sidecarLocator), isNotNull);
      expect(remote.headOf(locatorFor(1)), isNotNull);

      final sidecarHead = unit.head;
      editInPlace(open, idIntro, 'another body edit', when: at(5));
      await scheduler.tick();
      expect(unit.head, sidecarHead);
    });

    test('WONEPRP13-17: a sidecar edit made while the transport is down is '
        'journaled and replayed [0802]', () async {
      await annotations.addComment(idIntro, comment('c1', 'written offline'));
      await settle();
      storage.goOffline();

      final offline = await engine.syncNow();
      expect(offline.offline, isTrue);
      expect(offline.pendingCount, 1,
          reason: 'the changeset was built, so it is journaled (D3 §4)');

      storage.goOnline();
      final recovered = await engine.syncNow();

      expect(recovered.pendingCount, 0);
      expect(recovered.state, WebworkSyncState.clean);
      const codec = WebworkCollaborationCodec();
      final landed = codec.decode(
        remote.textSnapshot(sidecarLocator)[TomChangeset.containerPath]!,
      );
      expect(landed.sections[idIntro]!.comments.single.body, 'written offline');
    });
  });

  // ── D. A stale read is a cost, never a wrong answer (D28 §4) ─────────────
  //
  // `wonecodeprpc7` asked whether the live suite's intermittent failures were
  // the test's problem or the backend's. The answer is both halves of a split.
  //
  // The backend already refuses a ref answer it can **prove** is historical —
  // but only for commits it made itself (`WebworkGitHubStorage._authoritative`,
  // covered by the `wonecodeprpb5` group in the storage suite). A stale read of
  // *another* device's commit carries no such proof and must be believed. That
  // is not a defect to fix; it is what eventual consistency is, and the live
  // suite's settles are the right answer for a test that needs a specific
  // cycle to happen.
  //
  // What was never asserted is the claim that makes believing it safe: D28 §4's
  // "polling alone is correct". These four cases are that claim, over a fake
  // whose head reads lie on demand — which is the one thing a live remote
  // cannot be asked to do on cue.

  group('wonecodeprpc7 a stale head costs a cycle, never a merge', () {
    late MemoryRemote remote;
    late MemoryStorage storage;
    late WebworkDocumentStore store;
    late WebworkOpenDocument open;
    late WebworkSyncEngine engine;

    setUp(() async {
      remote = MemoryRemote();
      storage = MemoryStorage(remote);
      store = WebworkDocumentStore(backends: [storage]);
      open = WebworkOpenDocument(locator: locatorFor(1), document: seedDoc());
      await store.save(open, now: t0);
      engine = WebworkSyncEngine(
        unit: WebworkDocumentSyncUnit(store: store, open: open),
        journal: TomMemoryCommitJournal(),
      );
    });

    tearDown(() async {
      await engine.dispose();
      store.close();
    });

    test('WONECODEPRPC7-1: a head read that answers null while the remote has '
        'moved makes the cycle a no-op, not an error [0917]', () async {
      await otherDeviceEdits(remote, locatorFor(1), idTasks, 'theirs',
          when: at(2));
      final headBefore = open.head;

      // The 404-shaped answer: a replica that has not seen the ref at all.
      storage.staleHead = const StaleHead(null);
      final status = await engine.syncNow();

      // Nothing merged, nothing written, nothing claimed to be wrong. The
      // engine's `_pull` fast path reads a null head as "nobody else changed
      // the container", which is the only thing it can read it as.
      expect(status.lastError, isNull);
      expect(status.offline, isFalse,
          reason: 'the remote answered; it just answered stale');
      expect(status.state, WebworkSyncState.clean);
      expect(textOf(open.document, idTasks), 'original tasks');
      expect(open.head, headBefore);
    });

    test('WONECODEPRPC7-2: the next cycle converges once the read is truthful '
        '— polling alone is correct [0917]', () async {
      await otherDeviceEdits(remote, locatorFor(1), idTasks, 'theirs',
          when: at(2));
      storage.staleHead = const StaleHead(null);
      await engine.syncNow();
      expect(textOf(open.document, idTasks), 'original tasks');

      // The replica catches up. No push, no notification, no retry logic —
      // the same periodic cycle, run again.
      storage.staleHead = null;
      final status = await engine.syncNow();

      expect(status.state, WebworkSyncState.clean);
      expect(textOf(open.document, idTasks), 'theirs',
          reason: 'D28 §4: a stale poll delays convergence and does not '
              'prevent it');
    });

    test('WONECODEPRPC7-3: a stale head that names an OLDER commit is refused '
        'by the CAS — it can never be merged against [0917]', () async {
      // The worse shape: not "nothing there" but a real, superseded sha. A
      // loop that trusted it would push against an ancestor and could
      // overwrite the commit it could not see.
      //
      // The knob lies for the whole cycle, including every CAS retry, which is
      // harsher than a real replica — one normally catches up inside three
      // round trips. That is deliberate: the claim worth having is the
      // conservative one, that even a read which NEVER catches up cannot
      // produce a wrong merge. It produces a refused write.
      final ourHead = open.head;
      await otherDeviceEdits(remote, locatorFor(1), idTasks, 'theirs',
          when: at(2));
      editInPlace(open, idIntro, 'ours', when: at(3));

      storage.staleHead = StaleHead(ourHead);
      final status = await engine.syncNow();

      // Refused, every attempt, because `expectedHead` names an ancestor and
      // the container is not there any more. This is the same ending
      // WONEPRP11-L5 reaches against a genuinely busy container — a stale read
      // is indistinguishable from contention, and safe for the same reason.
      expect(status.lastError, isA<WebworkCasExhaustedException>());
      expect(status.offline, isFalse,
          reason: 'the remote answered every time; it answered stale');
      expect(status.isRateLimited, isFalse);
      expect(status.pendingCount, 0,
          reason: 'nothing journalled — the changeset was rebuildable');
      expect(status.state, WebworkSyncState.dirty,
          reason: 'the document still owes the remote a write');

      // Nothing was lost on either side: ours is in the working copy, theirs
      // is still on the remote, and neither overwrote the other.
      expect(textOf(open.document, idIntro), 'ours');
      final untouched = await store.open(locatorFor(1));
      expect(textOf(untouched.document, idTasks), 'theirs');
      expect(textOf(untouched.document, idIntro), 'original intro',
          reason: 'the refused push wrote nothing');

      // And the next truthful cycle converges, which is the half that makes
      // the refusal a cost rather than a failure.
      storage.staleHead = null;
      final settled = await engine.syncNow();
      expect(settled.state, WebworkSyncState.clean);
      expect(settled.lastError, isNull);
      final landed = await store.open(locatorFor(1));
      expect(textOf(landed.document, idIntro), 'ours');
      expect(textOf(landed.document, idTasks), 'theirs');
    });

    test('WONECODEPRPC7-4: a document with local work is still dirty after a '
        'stale cycle, so nothing is dropped [0917]', () async {
      editInPlace(open, idIntro, 'typed while the replica lagged', when: at(3));
      storage.staleHead = const StaleHead(null);

      // A stale *read* does not stop a push: `_pull` takes the fast path and
      // `_push` runs on the local changes, so this cycle actually lands. The
      // claim is that whichever way it goes, the work is still accounted for.
      final status = await engine.syncNow();
      expect(status.lastError, isNull);
      expect(textOf(open.document, idIntro), 'typed while the replica lagged');

      storage.staleHead = null;
      final settled = await engine.syncNow();
      expect(settled.state, WebworkSyncState.clean);
      final elsewhere = await store.open(locatorFor(1));
      expect(textOf(elsewhere.document, idIntro),
          'typed while the replica lagged');
    });

    test('WONECODEPRPC7-5: a stale batched head does not make an engine spend '
        'a second request re-checking [0917]', () async {
      // The other half of `wonecodeprpc7`'s diagnosis. The live suite's L7
      // asserts the D-WONEPRP11-2 accounting — one batched `headsOf` per tick,
      // and no engine reading its own head — and the todo suspected a stale
      // read would break it by provoking a re-check.
      //
      // It does not, and the reason is worth pinning: the scheduler hands the
      // head it read to `syncNow`, and the cycle *spends* that value rather
      // than validating it. A stale one therefore costs exactly what a
      // truthful one costs; it is the following tick that converges. Trusting
      // the handed-over value is what makes the batching affordable, and the
      // CAS is what makes trusting it safe (WONECODEPRPC7-3).
      final scheduler = WebworkSyncScheduler()..add(engine);
      addTearDown(scheduler.dispose);
      await otherDeviceEdits(remote, locatorFor(1), idTasks, 'theirs',
          when: at(2));

      storage.staleHead = const StaleHead(null);
      storage.headOfCalls = 0;
      storage.headsOfCalls = 0;
      await scheduler.tick();

      expect(storage.headsOfCalls, 1,
          reason: 'one batched head check, stale or not');
      expect(storage.headOfCalls, 0,
          reason: 'a stale answer is spent, not re-validated — an engine that '
              'double-checked would make the batching cost two requests');
      expect(textOf(open.document, idTasks), 'original tasks');

      // And the next tick, on a truthful read, converges.
      storage.staleHead = null;
      await scheduler.tick();
      expect(textOf(open.document, idTasks), 'theirs');
    });
  });
}
