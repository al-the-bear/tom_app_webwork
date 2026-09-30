/// wonecodeprpc11 — a peer's write hidden by a lagging read replica is
/// **converged by the poll loop**, not lost.
///
/// This is the offline counterpart of the live `WONEPRP11-L7`, and it exists
/// because that test's central claim is the one a live run can only
/// *demonstrate*: D28 §4's "push only shortens latency; polling alone is
/// correct". Live, the demonstration needs a token, a network, and a loop that
/// ticks up to ten times waiting for GitHub to replicate — which is a thing you
/// watch happen, not a regression test. The claim is the same either way, and
/// here it is decided in milliseconds by [FakeGitHubServer.staleRefReads].
///
/// **Why this is not a duplicate of `wonecodeprpc7`.** That group proves the
/// same invariant one layer down and one fidelity step back: a synthetic
/// `StaleHead` on `MemoryStorage`, driven through `engine.syncNow()`. What it
/// cannot show is the part that belongs to the real backend and the scheduler:
///
/// * the lag is the *modelled* one — a replica that answers with the sha it
///   still holds **and that sha's ETag**, so the reader's conditional poll is
///   answered `304 Not Modified` and is consistent with itself while behind;
/// * the read is the batched, workspace-wide one the scheduler makes, so "the
///   first tick notices nothing" has to remain true for a *workspace* while
///   costing one request;
/// * and the peer is a genuine second client with its own backend instance,
///   its own head cache and its own write-authority record — not a test
///   poking the remote behind the engine's back.
///
/// **The window is deliberately closed.** `refReplicaWindow` is the interval in
/// which `WebworkGitHubStorage` refuses to believe a read that would retract
/// *its own* landed write. A background poll cycle is the case where that
/// window has always expired — minutes pass between ticks — so this suite sets
/// it to zero and the only thing standing between a lagging replica and a
/// wrong answer is the loop being correct without it.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'package:tom_webwork_testkit/fake_github_server.dart';
import 'support/sync_workspace.dart';

void main() {
  group('wonecodeprpc11 a peer write behind a lagging replica', () {
    late Workspace w;
    late FakeGitHubServer server;
    late WebworkSyncScheduler scheduler;
    late Map<String, WebworkSyncEngine> engines;
    late List<String> locators;

    setUp(() async {
      w = await workspace();
      server = w.server;
      scheduler = w.scheduler;
      engines = w.engines;
      locators = w.locators;
    });

    tearDown(() => w.dispose());

    Future<void> peerMovesTheMiddleOne({int staleReads = 1}) =>
        w.peerMovesTheMiddleOne(staleReads: staleReads);
    int refReads(int from) => w.refReadsSince(from);

    test('WONECODEPRPC11-1: the armed lag really is in front of A — the '
        'precondition the rest of the suite rests on [0802]', () async {
      await peerMovesTheMiddleOne();

      // Stated as an assertion rather than assumed, because every test below
      // would pass vacuously if B's own save had spent the budget: A would
      // simply read the truth on the first tick and converge, and "the first
      // tick notices nothing" would be false for the right reason while the
      // suite reported it true.
      expect(server.repo(slug).staleRefBudget[branchRef], 1,
          reason: 'B\'s save must leave the lag armed for the next reader');
      expect(server.repo(slug).supersededRefs[branchRef], isNotNull,
          reason: 'a superseded sha, not a 404: the branch existed before B');
    });

    test('WONECODEPRPC11-2: the first tick notices nothing, reports no error '
        'and defers nothing — a stale read is not a failure [0802]', () async {
      await peerMovesTheMiddleOne();

      await scheduler.tick();

      // The whole point of the invariant: being handed yesterday's answer is
      // the documented behaviour of a read replica, not an outage, not a
      // refusal and not something to retry inside the tick.
      expect(scheduler.lastError, isNull);
      expect(scheduler.deferredUntil, isNull);
      for (final engine in engines.values) {
        expect(engine.status.offline, isFalse,
            reason: 'the remote answered; it answered stale');
        expect(engine.status.lastError, isNull);
        expect(engine.status.lastSyncedAt, isNull,
            reason: 'no document had a reason to spend a cycle');
      }
      expect(textOf(engines[locators[1]]!.open.document, idIntro),
          'original intro',
          reason: 'A cannot see a commit the replica has not served it');
    });

    test('WONECODEPRPC11-3: and it costs one conditional request for the whole '
        'workspace, answered 304 [0802]', () async {
      await peerMovesTheMiddleOne();
      final from = server.requestLog.length;
      final notModifiedBefore = server.notModifiedCount;

      await scheduler.tick();

      expect(refReads(from), 1,
          reason: 'three documents on one branch, one batched head read');
      expect(server.notModifiedCount, notModifiedBefore + 1,
          reason: 'the replica is consistent with itself: it answers with the '
              'superseded sha AND that sha\'s ETag, so A\'s conditional poll '
              'is a 304 and reads no commit and no tree');
      expect(
        server.requestLog.skip(from).where((r) => r.contains('/git/trees/')),
        isEmpty,
        reason: 'a tick that noticed nothing must not walk a tree',
      );
    });

    test('WONECODEPRPC11-4: a later tick converges the moved document to the '
        'peer\'s content — polling alone is correct [0802]', () async {
      await peerMovesTheMiddleOne();
      await scheduler.tick();
      expect(textOf(engines[locators[1]]!.open.document, idIntro),
          'original intro');

      // The replica catches up. No push, no notification, no retry, no
      // shortened interval — the same periodic tick, run again.
      await scheduler.tick();

      final moved = engines[locators[1]]!;
      expect(moved.status.lastError, isNull);
      expect(moved.status.state, WebworkSyncState.clean);
      expect(moved.status.lastSyncedAt, isNotNull);
      expect(textOf(moved.open.document, idIntro), 'B moved the middle one',
          reason: 'D28 §4: a stale poll delays convergence, it does not '
              'prevent it');
    });

    test('WONECODEPRPC11-5: and only the moved one cycles, on the tick that '
        'converges it as much as on the one that did not [0802]', () async {
      await peerMovesTheMiddleOne();
      await scheduler.tick();

      await scheduler.tick();

      for (final locator in [locators[0], locators[2]]) {
        expect(engines[locator]!.status.lastSyncedAt, isNull,
            reason: 'an unmoved document with no local work has no reason to '
                'spend a cycle, whatever its neighbour is doing');
        expect(textOf(engines[locator]!.open.document, idIntro),
            'original intro');
      }
    });

    test('WONECODEPRPC11-6: neither tick costs more because the workspace is '
        'bigger — the head check is batched, lag or no lag [0802]', () async {
      // The accounting claim L7 makes with `headsOfCalls == 1`, made here in
      // the only terms the real backend has: requests. A count is the wrong
      // thing to pin — the converging tick legitimately re-reads the ref to
      // fetch the tree the head check told it about, and pinning that number
      // would make this test a tripwire on an implementation detail the todo
      // explicitly forbids tuning. What is worth pinning is the shape: whatever
      // a tick costs, it must cost the same for a workspace twice the size.
      //
      // Both ticks are measured, because they fail differently. A per-document
      // head read would show up on the stale tick; a cycle that ran for
      // documents whose head did not move would show up on the converging one.
      Future<(int stale, int converging)> costOf(int documents) async {
        final w = await workspace(documents: documents);
        await w.peerMovesTheMiddleOne();

        final beforeStale = w.server.requestLog.length;
        await w.scheduler.tick();
        final stale = w.server.requestLog.length - beforeStale;

        final beforeConverging = w.server.requestLog.length;
        await w.scheduler.tick();
        final converging = w.server.requestLog.length - beforeConverging;

        await w.dispose();
        return (stale, converging);
      }

      final small = await costOf(3);
      final large = await costOf(6);

      expect(large.$1, small.$1,
          reason: 'six documents, one batched head read — a stale tick that '
              'cost more for a bigger workspace would be polling per document');
      expect(large.$2, small.$2,
          reason: 'only the moved document cycles, so doubling the workspace '
              'adds nothing to the tick that converges it');
      // Anti-vacuity: a measurement of zero would make both equalities hold
      // while proving the scheduler never ran.
      expect(small.$1, greaterThan(0));
      expect(small.$2, greaterThan(small.$1),
          reason: 'the converging tick really did read the container');
    });

    test('WONECODEPRPC11-7: a replica that lags for several ticks costs '
        'several ticks and nothing else [0802]', () async {
      // The conservative shape, and the one that says the loop needs no help:
      // the budget outlives two whole ticks, so convergence is simply later.
      await peerMovesTheMiddleOne(staleReads: 3);

      for (var i = 0; i < 3; i++) {
        await scheduler.tick();
        expect(scheduler.lastError, isNull, reason: 'tick $i');
        expect(textOf(engines[locators[1]]!.open.document, idIntro),
            'original intro',
            reason: 'tick $i still reads the superseded sha');
      }
      expect(server.repo(slug).staleRefBudget[branchRef], 0);

      await scheduler.tick();
      expect(textOf(engines[locators[1]]!.open.document, idIntro),
          'B moved the middle one');
    });
  });
}
