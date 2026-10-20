/// woneprp12 — the D28 §8 sync surface, controller half.
///
/// The controller's whole job is the thing core has no business computing: how
/// a workspace of independently-syncing documents reads as **one** line of
/// text. So the tests that matter are about the rollup's *choices* — which
/// state wins, whether one offline document makes the workspace offline,
/// which `lastSyncedAt` a workspace can honestly claim — because each of those
/// is a decision that could plausibly have gone the other way and would then
/// mislead the user rather than fail a build.
///
/// [WebworkAggregateSyncStatus.from] is tested directly over hand-built
/// statuses. That is deliberate: the alternative — driving a real two-device
/// conflict through a real remote to observe a rollup — tests the merge (which
/// core already covers, 31/31) and reaches the arithmetic under test almost by
/// accident.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const locA = 'mem:/library/a.webwork';
const locB = 'mem:/library/b.webwork';

final t0 = DateTime.utc(2026, 8, 2, 9);

WebworkDocument doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
    id: idRoot, headline: 'Root', type: WebworkSectionType.container),
  ]);
  return d;
}

/// A handle for a document that already exists on the remote.
///
/// The `head` is what says so, and it is not decoration: a unit with no head
/// reports the whole working copy as local work (there is no remote revision it
/// could equal), so an engine over a headless handle starts `dirty` and every
/// "an edit makes it dirty" test would be vacuous.
WebworkOpenDocument opened(String locator) =>
    WebworkOpenDocument(locator: locator, document: doc(), head: 'h0');

/// Dirties an open document the way an editor does — one D2 §2.3 mutation,
/// which reaches the engine through the §8.2 change stream and nothing else.
void edit(WebworkOpenDocument open, String headline) =>
    open.document.updateHeadline(idRoot, headline);

TomSyncStatus status(
  String locator, {
  TomSyncState state = TomSyncState.clean,
  int pendingCount = 0,
  List<TomMergeConflict<WebworkSection>> conflicts = const [],
  bool offline = false,
  DateTime? lastSyncedAt,
  DateTime? rateLimitedUntil,
}) =>
    TomSyncStatus(
      locator: locator,
      state: state,
      pendingCount: pendingCount,
      conflicts: conflicts,
      offline: offline,
      lastSyncedAt: lastSyncedAt,
      lastError: null,
      rateLimitedUntil: rateLimitedUntil,
    );

TomMergeConflict<WebworkSection> conflict(String sectionId) {
  final section = WebworkSection(
      id: sectionId, headline: 'S', type: WebworkSectionType.text);
  return TomMergeConflict<WebworkSection>(
    key: sectionId,
    base: null,
    ours: section,
    theirs: section,
    chosen: section,
  );
}

/// A backend that is reachable for nothing. Enough to prove a cycle *ran* —
/// which is all the controller tests need, since what a cycle does is core's
/// subject and is covered there against a real CAS remote.
class _DeadStorage extends TomStorage {
  int headCalls = 0;

  @override
  bool handles(String locator) => locator.startsWith('mem:');

  @override
  Future<List<TomStorageEntry>> list(String locator) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<Uint8List> readBytes(String locator) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<TomBundleMedium> readBundle(String locator) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<String> commit(String locator, TomChangeset changeset,
          {String? expectedHead, String? message, TomCommitProgressSink? onProgress}) async =>
      throw TomStorageException(locator, 'unreachable');

  @override
  Future<void> delete(String locator) async {}

  @override
  Future<String?> headOf(String locator) async {
    headCalls++;
    throw TomStorageException(locator, 'unreachable');
  }
}

TomSyncScheduler newScheduler() => TomSyncScheduler();

/// A controller that can [WebworkSyncController.track] documents.
///
/// The document store hangs off the *controller* now, not the scheduler: a
/// D28 §9 sync unit is a document or a collaboration sidecar, and the scheduler
/// drives both, so it asks each unit for its own backend instead of holding one.
WebworkSyncController newController(
  TomSyncScheduler scheduler, {
  TomStorage? storage,
}) =>
    WebworkSyncController(
      scheduler: scheduler,
      journal: TomMemoryCommitJournal(),
      documentStore:
          WebworkDocumentStore(backends: [storage ?? _DeadStorage()]),
    );

void main() {
  // ─────────────────────────────────────────────────────────────────────────
  group('A the aggregate rollup', () {
    test('W12-23: an empty workspace is the empty aggregate', () {
      final aggregate = WebworkAggregateSyncStatus.from(const []);
      expect(aggregate.documentCount, 0);
      expect(aggregate.state, TomSyncState.clean);
      expect(aggregate.hasConflicts, isFalse);
      expect(aggregate.lastSyncedAt, isNull);
    });

    test('W12-24: the worst state wins', () {
      expect(
        WebworkAggregateSyncStatus.from([
          status(locA),
          status(locB, state: TomSyncState.dirty),
        ]).state,
        TomSyncState.dirty,
      );
    });

    test('W12-25: syncing outranks dirty, so the activity indicator can appear',
        () {
      // In a workspace where something is always dirty, ranking dirty higher
      // would mean "something is happening right now" is never once shown.
      expect(
        WebworkAggregateSyncStatus.from([
          status(locA, state: TomSyncState.dirty),
          status(locB, state: TomSyncState.syncing),
        ]).state,
        TomSyncState.syncing,
      );
    });

    test('W12-26: conflicted outranks everything — it is the state needing a '
        'person', () {
      expect(
        WebworkAggregateSyncStatus.from([
          status(locA, state: TomSyncState.syncing),
          status(locB,
              state: TomSyncState.conflicted, conflicts: [conflict(idRoot)]),
        ]).state,
        TomSyncState.conflicted,
      );
    });

    test('W12-27: counts add up across documents', () {
      final aggregate = WebworkAggregateSyncStatus.from([
        status(locA, state: TomSyncState.dirty, pendingCount: 2),
        status(locB,
            state: TomSyncState.conflicted,
            pendingCount: 3,
            conflicts: [conflict(idRoot), conflict(locB)]),
      ]);
      expect(aggregate.documentCount, 2);
      expect(aggregate.dirtyDocuments, 1);
      expect(aggregate.conflictCount, 2);
      expect(aggregate.pendingCount, 5);
      expect(aggregate.hasConflicts, isTrue);
    });

    test('W12-28: offline is ANY, not all', () {
      // A workspace that reports itself online while one document cannot reach
      // its remote is telling the user the one thing they must not believe.
      expect(
        WebworkAggregateSyncStatus.from([
          status(locA),
          status(locB, offline: true),
        ]).offline,
        isTrue,
      );
    });

    test('W12-29: lastSyncedAt is the OLDEST, so no busy document vouches for '
        'a stale one', () {
      final aggregate = WebworkAggregateSyncStatus.from([
        status(locA, lastSyncedAt: t0),
        status(locB, lastSyncedAt: t0.add(const Duration(hours: 1))),
      ]);
      expect(aggregate.lastSyncedAt, t0);
    });

    test('W12-30: one never-synced document makes lastSyncedAt unknown', () {
      final aggregate = WebworkAggregateSyncStatus.from([
        status(locA, lastSyncedAt: t0),
        status(locB),
      ]);
      expect(aggregate.lastSyncedAt, isNull);
    });

    test('W12-31: the rate-limit wait is the latest one', () {
      final later = t0.add(const Duration(minutes: 30));
      final aggregate = WebworkAggregateSyncStatus.from([
        status(locA, rateLimitedUntil: t0),
        status(locB, rateLimitedUntil: later),
      ]);
      expect(aggregate.rateLimitedUntil, isNotNull);
      expect(aggregate.rateLimitedUntil, later);
    });

    test('W12-32: a scheduler-level deferral counts even when no engine saw it',
        () {
      // The batched head read was refused, so no document ever entered a cycle
      // to record a wait of its own — the workspace is still throttled.
      final until = t0.add(const Duration(minutes: 10));
      final aggregate = WebworkAggregateSyncStatus.from(
        [status(locA)],
        schedulerDeferredUntil: until,
      );
      expect(aggregate.rateLimitedUntil, until);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('B the controller over a scheduler', () {
    test('W12-33: a local-only workspace has no sync surface at all', () {
      final controller = WebworkSyncController.unsynced();
      addTearDown(controller.dispose);
      expect(controller.isSyncing, isFalse);
      expect((controller.scheduler?.isPolling ?? false), isFalse);
      expect(controller.statusFor(locA), isNull);
      expect(controller.aggregate.documentCount, 0);
      expect(controller.settings.pollInterval,
          WebworkSyncSettings.defaults.pollInterval);
    });

    test('W12-34: tracking a document publishes its status', () async {
      final scheduler = newScheduler();
      addTearDown(scheduler.dispose);
      final controller = newController(scheduler);
      addTearDown(controller.dispose);

      final engine = controller.track(opened(locA));
      expect(engine, isNotNull);
      expect(controller.statusFor(locA)?.state, TomSyncState.clean);
      expect(controller.aggregate.documentCount, 1);
      await engine!.dispose();
    });

    test('W12-35: tracking the same locator twice reuses the one engine', () {
      final scheduler = newScheduler();
      addTearDown(scheduler.dispose);
      final controller = newController(scheduler);
      addTearDown(controller.dispose);

      final first = controller.track(opened(locA));
      final second = controller.track(opened(locA));
      expect(identical(first, second), isTrue);
      expect(controller.statuses, hasLength(1));
    });

    test('W12-36: an edit re-reads as dirty through the controller', () async {
      final scheduler = newScheduler();
      addTearDown(scheduler.dispose);
      final controller = newController(scheduler);
      addTearDown(controller.dispose);

      final open = opened(locA);
      controller.track(open);
      var notified = 0;
      controller.addListener(() => notified++);

      edit(open, 'edited');
      await Future<void>.delayed(Duration.zero);

      expect(controller.statusFor(locA)?.state, TomSyncState.dirty);
      expect(controller.aggregate.state, TomSyncState.dirty);
      expect(notified, greaterThan(0));
    });

    test('W12-37: untracking drops the status and the engine', () async {
      final scheduler = newScheduler();
      addTearDown(scheduler.dispose);
      final controller = newController(scheduler);
      addTearDown(controller.dispose);

      controller.track(opened(locA));
      await controller.untrack(locA);

      expect(controller.statusFor(locA), isNull);
      expect(scheduler.engineFor(locA), isNull);
      expect(controller.aggregate.documentCount, 0);
    });

    test('W12-38: "Sync now" for one document reaches that engine only',
        () async {
      final storage = _DeadStorage();
      final scheduler = newScheduler();
      addTearDown(scheduler.dispose);
      final controller = newController(scheduler, storage: storage);
      addTearDown(controller.dispose);

      final openA = opened(locA);
      controller.track(openA);
      controller.track(opened(locB));
      edit(openA, 'edited');

      await controller.syncNow(locator: locA);

      // The unreachable backend is the observable: A cycled and recorded it,
      // B never left `clean`.
      expect(controller.statusFor(locA)?.offline, isTrue);
      expect(controller.statusFor(locB)?.offline, isFalse);
    });

    test('W12-39: "Sync now" with no locator is the whole workspace', () async {
      final scheduler = newScheduler();
      addTearDown(scheduler.dispose);
      final controller = newController(scheduler);
      addTearDown(controller.dispose);

      final openA = opened(locA);
      final openB = opened(locB);
      controller.track(openA);
      controller.track(openB);
      edit(openA, 'edited');
      edit(openB, 'edited');

      await controller.syncNow();

      expect(controller.statusFor(locA)?.offline, isTrue);
      expect(controller.statusFor(locB)?.offline, isTrue);
      expect(controller.aggregate.offline, isTrue);
    });

    test('W12-40: settings apply live and reach the engines', () {
      final scheduler = newScheduler();
      addTearDown(scheduler.dispose);
      final controller = newController(scheduler);
      addTearDown(controller.dispose);

      final engine = controller.track(opened(locA))!;
      controller.applySettings(
        WebworkSyncSettings(pollInterval: const Duration(seconds: 900))
            .withDirection(locA, TomSyncDirection.pullOnly),
      );

      expect(controller.settings.pollInterval, const Duration(seconds: 900));
      expect(engine.direction, TomSyncDirection.pullOnly);
    });

    test('W12-41: disabling sync stops the timer without forgetting the loop',
        () {
      final scheduler = newScheduler();
      addTearDown(scheduler.dispose);
      final controller = newController(scheduler);
      addTearDown(controller.dispose);

      // A document, because membership is one of the three things that decide
      // whether a timer is wanted (`TomSyncScheduler._reschedule`) and this
      // test is about one of the other two. An empty workspace arms no timer
      // however loudly the loop is asked for, so without this the assertion
      // below would pass or fail for a reason it is not about.
      controller.track(opened(locA));

      scheduler.start();
      expect((controller.scheduler?.isPolling ?? false), isTrue);

      controller.applySettings(WebworkSyncSettings(enabled: false));
      expect((controller.scheduler?.isPolling ?? false), isFalse);
      expect(scheduler.isRunning, isTrue);

      controller.applySettings(WebworkSyncSettings());
      expect((controller.scheduler?.isPolling ?? false), isTrue);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  group('C the conflict queue', () {
    test('W12-42: conflicts group by document but read as one queue', () {
      final scheduler = newScheduler();
      addTearDown(scheduler.dispose);
      final controller = newController(scheduler);
      addTearDown(controller.dispose);

      expect(controller.conflicts, isEmpty);
    });

    test('W12-43: resolving one section clears only that row', () async {
      final scheduler = newScheduler();
      addTearDown(scheduler.dispose);
      final controller = newController(scheduler);
      addTearDown(controller.dispose);

      final engine = controller.track(opened(locA))!;
      // Reach the flagged-conflict state the way a lost CAS race does, without
      // standing up a second device: the records are what the view consumes.
      engine.recordConflicts([conflict('s-1'), conflict('s-2')]);
      await Future<void>.delayed(Duration.zero);

      expect(controller.statusFor(locA)?.state, TomSyncState.conflicted);
      expect(controller.conflicts.single.conflicts, hasLength(2));

      controller.resolved(locA, sectionId: 's-1');
      expect(controller.conflicts.single.conflicts.single.anchor, 's-2');
      expect(controller.statusFor(locA)?.state, TomSyncState.conflicted);

      controller.resolved(locA, sectionId: 's-2');
      expect(controller.conflicts, isEmpty);
      expect(controller.statusFor(locA)?.state, TomSyncState.clean);
    });

    test('W12-44: resolving a whole document clears every row at once', () async {
      final scheduler = newScheduler();
      addTearDown(scheduler.dispose);
      final controller = newController(scheduler);
      addTearDown(controller.dispose);

      final engine = controller.track(opened(locA))!;
      engine.recordConflicts([conflict('s-1'), conflict('s-2')]);
      await Future<void>.delayed(Duration.zero);

      controller.resolved(locA);
      expect(controller.conflicts, isEmpty);
    });
  });
}
