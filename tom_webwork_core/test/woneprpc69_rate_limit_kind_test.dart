/// woneprpc69 — the three rate limits stop being one word on the status line.
///
/// woneprpb36 taught the storage layer to *choose* a wait for a secondary
/// limit, and chose two different ones: about a minute for an ordinary
/// throttle, a quarter of an hour for a content-creation block, both measured
/// rather than guessed. The loop has honoured them since. What did not follow
/// is the part a user sees — `WebworkStorage` surfaced one
/// `WebworkRateLimitException` whose only distinguishing field was a time, so
/// D28 §8 had one rendering for all three and said "Paused until T" to each.
///
/// That sentence is right for exactly one of them. A quota reset is a fact the
/// backend stated. A throttle's instant is one this layer picked, about a wait
/// that is over before the line has been read. A block's instant is picked
/// too, and is the one case where the honest answer is not "wait" but "come
/// back later".
///
/// The kind is carried rather than **derived from the duration**, and that is
/// the decision this file pins. Reading a long wait as a block works only
/// while every wait is one we chose: GitHub may state a `Retry-After` on
/// either kind (B36-4 proves it does), and then the duration says nothing
/// about which limit it is — the inference fails precisely where the backend
/// was most explicit.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';

import 'package:tom_webwork_testkit/fake_github_server.dart';
import 'woneprpb36_secondary_backoff_test.dart' as b36;

Future<WebworkRateLimitException> refused(
  ({FakeGitHubServer server, WebworkGitHubStorage storage}) b,
) async {
  try {
    await b.storage.headOf('github:al-the-bear/docs/a.webwork');
    fail('the canned refusal was not raised');
  } on WebworkRateLimitException catch (error) {
    return error;
  }
}

void main() {
  group('woneprpc69 the storage boundary names which limit it met', () {
    test(
      'C69-01: an ordinary secondary refusal is a throttle [0921]',
      () async {
        final b = b36.backend();
        b.server.canned.add(secondaryRateLimited());

        final error = await refused(b);

        expect(error.kind, WebworkRateLimitKind.throttle);
        expect(
          error.resetAt,
          isNotNull,
          reason:
              'a throttle still defers the loop — only the *label* '
              'changes, never the backoff',
        );
      },
    );

    test('C69-02: a content-creation block is a block [0921]', () async {
      final b = b36.backend();
      b.server.canned.add(secondaryRateLimited(blocked: true));

      final error = await refused(b);

      expect(error.kind, WebworkRateLimitKind.blocked);
    });

    test('C69-03: a primary quota refusal is a quota [0921]', () async {
      final b = b36.backend();
      b.server.canned.add(
        rateLimited(DateTime.now().toUtc().add(const Duration(minutes: 42))),
      );

      final error = await refused(b);

      expect(error.kind, WebworkRateLimitKind.quota);
      expect(
        error.resetAt,
        isNotNull,
        reason:
            'and its time is the backend\'s own, which is what makes it '
            'worth printing to the minute',
      );
    });

    test('C69-04: the kind is not a reading of the duration [0921]', () async {
      // The case that makes carrying the kind necessary rather than tidy. A
      // block with a stated `Retry-After` of thirty seconds is short *and* a
      // block; a throttle GitHub asked twenty minutes for is long *and* a
      // throttle. Any rule that classifies by length gets both backwards.
      final shortBlock = b36.backend();
      shortBlock.server.canned.add(
        secondaryRateLimited(
          blocked: true,
          retryAfter: const Duration(seconds: 30),
        ),
      );
      final longThrottle = b36.backend();
      longThrottle.server.canned.add(
        secondaryRateLimited(retryAfter: const Duration(minutes: 20)),
      );

      final blocked = await refused(shortBlock);
      final throttled = await refused(longThrottle);

      expect(blocked.kind, WebworkRateLimitKind.blocked);
      expect(throttled.kind, WebworkRateLimitKind.throttle);
      expect(
        blocked.resetAt!.isBefore(throttled.resetAt!),
        isTrue,
        reason:
            'the premise: the block is the shorter of the two here, so a '
            'duration-based rule would label each as the other',
      );
    });
  });

  group('woneprpc69 the kind reaches the status', () {
    test(
      'C69-05: a refused cycle publishes the kind beside the time [0921]',
      () async {
        final w = await b36.Workspace.of(1);
        addTearDown(w.dispose);
        w.server.canned.add(secondaryRateLimited(blocked: true));

        await w.engines.single.syncNow();
        final status = w.engines.single.status;

        expect(status.rateLimitedUntil, isNotNull);
        expect(status.rateLimitKind, WebworkRateLimitKind.blocked);
      },
    );

    test('C69-06: the kind is cleared with the wait, never outliving it '
        '[0921]', () async {
      // A kind that survived its own wait would label the *next* limit with
      // the last one's name — and the next one is most likely a different
      // kind, since a block is what an unpaced burst earns and a throttle is
      // what ordinary polling does.
      final w = await b36.Workspace.of(1);
      addTearDown(w.dispose);
      w.server.canned.add(secondaryRateLimited(blocked: true));
      await w.engines.single.syncNow();
      expect(
        w.engines.single.status.rateLimitKind,
        WebworkRateLimitKind.blocked,
      );

      w.engines.single.recordHeadsAnswered();

      expect(w.engines.single.status.rateLimitedUntil, isNull);
      expect(w.engines.single.status.rateLimitKind, isNull);
    });

    test('C69-15: a cycle that succeeds clears the kind with the wait '
        '[0921]', () async {
      // The other clearing path, and the one a running loop actually takes.
      // `recordHeadsAnswered()` is the scheduler telling an engine the quota
      // is back (C69-06); this is the engine finding out for itself by
      // completing a cycle. A kind that survived here would leave a status
      // carrying a limit's name with no limit — incoherent rather than merely
      // untidy, and invisible until something reads the kind without checking
      // the time first.
      final w = await b36.Workspace.of(1);
      addTearDown(w.dispose);
      w.server.canned.add(secondaryRateLimited(blocked: true));
      await w.engines.single.syncNow();
      expect(
        w.engines.single.status.rateLimitKind,
        WebworkRateLimitKind.blocked,
      );

      await w.engines.single.syncNow();

      expect(w.engines.single.status.rateLimitedUntil, isNull);
      expect(
        w.engines.single.status.rateLimitKind,
        isNull,
        reason: 'the pair is cleared together or not at all',
      );
    });

    test('C69-07: the same instant arriving as a different kind is news '
        '[0921]', () async {
      // `recordRateLimit` short-circuits when nothing changed, which is what
      // keeps a quiet backend from republishing every tick. The kind has to
      // be part of "changed": a throttle upgraded to a block at the same
      // instant is a different thing to show, and treating it as no news
      // would leave the old label under the new limit.
      final w = await b36.Workspace.of(1);
      addTearDown(w.dispose);
      final at = DateTime.now().toUtc().add(const Duration(minutes: 5));
      final seen = <WebworkRateLimitKind?>[];
      final sub = w.engines.single.statuses.listen(
        (status) => seen.add(status.rateLimitKind),
      );

      w.engines.single.recordRateLimit(
        WebworkRateLimitException(
          w.engines.single.locator,
          kind: WebworkRateLimitKind.throttle,
          resetAt: at,
        ),
      );
      w.engines.single.recordRateLimit(
        WebworkRateLimitException(
          w.engines.single.locator,
          kind: WebworkRateLimitKind.blocked,
          resetAt: at,
        ),
      );
      w.engines.single.recordRateLimit(
        WebworkRateLimitException(
          w.engines.single.locator,
          kind: WebworkRateLimitKind.blocked,
          resetAt: at,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(seen, [
        WebworkRateLimitKind.throttle,
        WebworkRateLimitKind.blocked,
      ], reason: 'the upgrade publishes, the repeat does not');
    });

    test('C69-08: a refused batched head read tells every document which '
        'limit it was [0921]', () async {
      // The scheduler's own path, which is the one a polling loop actually
      // takes: one refused `headsOf` defers the whole backend and reports to
      // each engine. Without the kind travelling with it, every document of a
      // blocked backend would read "Paused until T" while the storage layer
      // knew better.
      final w = await b36.Workspace.of(3);
      addTearDown(w.dispose);
      w.server.canned.add(secondaryRateLimited(blocked: true));

      await w.scheduler.tick();

      expect(
        w.engines.map((e) => e.status.rateLimitKind),
        everyElement(WebworkRateLimitKind.blocked),
      );
      expect(
        w.scheduler.deferredUntil,
        isNotNull,
        reason:
            'and the deferral itself is unchanged — this item moves a '
            'label, not a backoff',
      );
    });
  });
}
