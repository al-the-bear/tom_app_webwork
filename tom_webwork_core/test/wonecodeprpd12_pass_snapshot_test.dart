/// wonecodeprpd12 — inside one scheduler pass, a branch is asked for once.
///
/// `WebworkGitHubStorage` validates its cached tree with a conditional ref read
/// on every call. That is right for a call that arrives on its own, and it was
/// wasteful inside a tick: the batched head read validated the branch, and
/// then every document the tick converged asked again, microseconds later, and
/// was answered `304`. A tick therefore spent `1 + N` ref reads for `N` moved
/// documents.
///
/// A pass ([WebworkStorage.withinPass]) is the explicit notion that removes
/// them: inside it, a snapshot the pass itself validated is served without
/// asking again. What it must not do is reach the write path — a save drops
/// the snapshot and re-reads the ref, pass or no pass, because that read is the
/// compare half of the compare-and-swap.
library;

import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/sync_workspace.dart';

void main() {
  group('wonecodeprpd12 one ref read per pass', () {
    test('WONECODEPRPD12-1: a tick that converges N documents reads the ref '
        'once, for any N', () async {
      for (final documents in const [1, 3, 6]) {
        final w = await workspace(documents: documents);
        await w.peerMovesEveryOne();

        final before = w.server.requestLog.length;
        await w.scheduler.tick();

        expect(w.refReadsSince(before), 1,
            reason: '$documents document(s) moved: the head check validated '
                'the branch, and nothing in the same tick may ask again');
        // Anti-vacuity: the tick really converged every one of them.
        for (final locator in w.locators) {
          expect(textOf(w.engines[locator]!.open.document, idIntro),
              'B moved this one',
              reason: '$locator, in a workspace of $documents');
        }
        await w.dispose();
      }
    });

    test('WONECODEPRPD12-2: outside a pass every call validates, as before',
        () async {
      final w = await workspace(documents: 1);
      final before = w.server.requestLog.length;

      await w.a.storage.headOf(w.locators.single);
      await w.a.storage.headOf(w.locators.single);

      expect(w.refReadsSince(before), 2);
      await w.dispose();
    });

    test('WONECODEPRPD12-3: a pass ends — the call after it validates',
        () async {
      final w = await workspace(documents: 1);
      final locator = w.locators.single;

      final before = w.server.requestLog.length;
      await w.a.storage.withinPass(() async {
        await w.a.storage.headOf(locator);
        await w.a.storage.headOf(locator);
      });
      expect(w.refReadsSince(before), 1);

      await w.a.storage.headOf(locator);
      expect(w.refReadsSince(before), 2,
          reason: 'freshness belongs to the pass, not to the cache');
      await w.dispose();
    });

    test('WONECODEPRPD12-4: a save inside a pass still reads the ref, and '
        'still loses a race it lost', () async {
      final w = await workspace(documents: 1);
      final locator = w.locators.single;
      final mine = await w.a.store.open(locator);

      await w.a.storage.withinPass(() async {
        // The pass validates the branch ...
        final seen = await w.a.storage.headOf(locator);
        // ... a peer moves it ...
        await w.peerMovesEveryOne();
        // ... and a read inside the pass is allowed not to know.
        expect(await w.a.storage.headOf(locator), seen);

        // A write is not. It must meet the branch as it is.
        editInPlace(mine, idTasks, 'A wrote against the old head',
            when: at(5));
        final before = w.server.requestLog.length;
        final changeset = WebworkChangeset(
          writes: {'probe.txt': Uint8List.fromList([1, 2, 3])},
        );
        await expectLater(
          w.a.storage.commit(locator, changeset, expectedHead: seen),
          throwsA(isA<WebworkCasConflictException>()),
        );
        expect(w.refReadsSince(before), greaterThanOrEqualTo(1),
            reason: 'the save asked the branch rather than the pass');
      });
      await w.dispose();
    });

    test('WONECODEPRPD12-5: a pass on one backend instance says nothing '
        'about another', () async {
      final w = await workspace(documents: 1);
      final locator = w.locators.single;

      await w.a.storage.withinPass(() async {
        await w.a.storage.headOf(locator);
        final before = w.server.requestLog.length;
        await w.b.storage.headOf(locator);
        await w.b.storage.headOf(locator);
        expect(w.refReadsSince(before), 2,
            reason: 'the peer opened no pass');
      });
      await w.dispose();
    });
  });
}
