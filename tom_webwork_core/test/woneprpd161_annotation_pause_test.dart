/// woneprpd161 — the Issues annotation store waits out a rate limit instead
/// of reporting it as an undelivered write.
///
/// This is the backend that meets content-creation blocks: an unpaced burst
/// of comments earns one, and issue and comment writes are what it refuses.
/// A block raised at once and was presented exactly as a dead network, with a
/// "retry" that met it again a minute later. Measured live (woneprpc126), a
/// client that stops at the refusal sees a block clear in a minute or two —
/// so it is a wait: the work goes to the journal, nothing more is sent until
/// the instant has passed, and the D28 loop delivers it then.
///
/// The block here is the fake server's `contentCreationBlocked`, which
/// refuses issue and comment writes and serves reads, as GitHub was measured
/// to.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_github_api/testing.dart';

const _slug = 'al-the-bear/docs';
const _idIntro = '7f3c9e21-2222-4a5b-8c6d-000000000002';
const _idTasks = '7f3c9e21-3333-4a5b-8c6d-000000000003';

final _t0 = DateTime.utc(2026, 10, 1, 9);

WebworkComment _comment(String id, String body) =>
    WebworkComment(id: id, created: _t0, author: 'alexis', body: body);

/// The D28 loop's view of a folder's queue — what the shell's
/// `_FolderRetry` is, over the store alone.
final class _StoreRetry implements TomSyncRetry {
  _StoreRetry(this.store);

  final WebworkAnnotationStore store;
  int retries = 0;

  @override
  String get key => 'annotations:${store.scope.folder}';

  @override
  bool get hasPending => store.offlineFailures.isNotEmpty;

  @override
  DateTime? get notBefore => store.pause?.until;

  @override
  void adoptBackoff(TomBackoffPolicy policy) => store.adoptBackoff(policy);

  @override
  Future<void> retry() async {
    retries++;
    await store.retryUndelivered();
  }
}

class _Rig {
  _Rig() {
    server.repo(_slug);
    store = WebworkGitHubIssueAnnotationStore(
      client: GitHubApiClient(
        token: 'test-token',
        httpClient: server.client,
        baseUrl: FakeGitHubServer.baseUrl,
        retryPolicy: GitHubRetryPolicy.none,
        minMutativeInterval: Duration.zero,
      ),
      owner: 'al-the-bear',
      repo: 'docs',
      scope: WebworkAnnotationScope('github:$_slug/handbook'),
      journal: journal,
      clock: () => now,
      listConsistencyWindow: Duration.zero,
    )..jitterSource = () => 0;
  }

  final server = FakeGitHubServer();
  final journal = WebworkMemoryAnnotationJournal();
  late final WebworkGitHubIssueAnnotationStore store;
  DateTime now = _t0;

  /// Comment bodies on GitHub for [sectionId]'s issue, in order.
  List<String> commentsOn(String sectionId) {
    final repo = server.repo(_slug);
    final issue = repo.issues.values.singleWhere(
      (i) => WebworkGitHubIssueAnnotationStore.sectionIdOf(i.body) == sectionId,
    );
    return [for (final c in issue.comments) c.body.split('\n').first];
  }

  /// One comment already delivered, so the section has its issue.
  Future<void> seeded() async {
    await store.load();
    await store.addComment(_idIntro, _comment('c-1', 'first'));
    await store.flush();
    expect(store.pause, isNull, reason: 'precondition: nothing refused yet');
  }
}

void main() {
  group('the store', () {
    test('WONEPRPD161-1: a write that meets a block is kept and the store '
        'pauses — the flush does not fail [1001]', () async {
      final rig = _Rig();
      addTearDown(rig.store.dispose);
      await rig.seeded();

      rig.server.contentCreationBlocked = true;
      await rig.store.addComment(_idIntro, _comment('c-2', 'during'));
      await rig.store.flush();

      expect(rig.server.refusedLog, hasLength(1));
      expect(
        rig.store.pause,
        WebworkAnnotationPause(
          kind: TomRateLimitKind.blocked,
          until: _t0.add(TomBackoffPolicy.defaults.blockFallback),
        ),
        reason:
            'GitHub states no Retry-After on a block, so the wait is the '
            'block fallback',
      );
      expect(
        TomBackoffPolicy.defaults.blockFallback,
        const Duration(minutes: 5),
      );
      expect(
        await rig.journal.pending(),
        hasLength(1),
        reason: 'the write is durable, not dropped',
      );
      expect(
        rig.store.offlineFailures[_idIntro],
        rig.store.pause,
        reason: 'the indicator counts it, and can say it is a wait',
      );
    });

    test('WONEPRPD161-2: while paused, a further write sends nothing — sending '
        'through a block is what extends it [1001]', () async {
      final rig = _Rig();
      addTearDown(rig.store.dispose);
      await rig.seeded();
      rig.server.contentCreationBlocked = true;
      await rig.store.addComment(_idIntro, _comment('c-2', 'during'));
      await rig.store.flush();

      rig.now = _t0.add(const Duration(minutes: 2));
      // The mutator reads the new section's thread first; a block does not
      // refuse reads, and that read is not the flush.
      await rig.store.addComment(_idTasks, _comment('c-3', 'elsewhere'));
      final requestsBefore = rig.server.requestLog.length;
      await rig.store.flush();

      expect(
        rig.server.requestLog.length,
        requestsBefore,
        reason: 'not even a read: the flush only journals',
      );
      expect(await rig.journal.pending(), hasLength(2));
      expect(rig.store.offlineFailures.keys, {_idIntro, _idTasks});
    });

    test('WONEPRPD161-3: an explicit retry does not send into a block — it '
        'waits for the instant, as "Sync now" does [1001]', () async {
      final rig = _Rig();
      addTearDown(rig.store.dispose);
      await rig.seeded();
      rig.server.contentCreationBlocked = true;
      await rig.store.addComment(_idIntro, _comment('c-2', 'during'));
      await rig.store.addComment(_idTasks, _comment('c-3', 'elsewhere'));
      await rig.store.flush();
      expect(
        rig.server.refusedLog,
        hasLength(1),
        reason: 'the second section was held, not sent into the block',
      );
      final pause = rig.store.pause;

      rig.now = _t0.add(const Duration(minutes: 1));
      final requestsBefore = rig.server.requestLog.length;
      await rig.store.retryUndelivered();

      expect(rig.server.requestLog.length, requestsBefore);
      expect(rig.store.pause, pause);
      expect(rig.store.offlineFailures.keys, {_idIntro, _idTasks});
    });

    test(
      'WONEPRPD161-3b: an explicit retry asks through a throttle, once, and a '
      'throttle still in force renews the pause [1001]',
      () async {
        final rig = _Rig();
        addTearDown(rig.store.dispose);
        await rig.seeded();
        rig.server.canned.add(secondaryRateLimited());
        await rig.store.addComment(_idIntro, _comment('c-2', 'during'));
        await rig.store.flush();
        expect(rig.store.pause?.kind, TomRateLimitKind.throttle);

        rig.now = _t0.add(const Duration(seconds: 20));
        rig.server.canned.add(secondaryRateLimited());
        await rig.store.retryUndelivered();

        expect(
          rig.store.pause?.until,
          rig.now.add(TomBackoffPolicy.defaults.throttleFallback),
        );
        expect(await rig.journal.pending(), hasLength(1));

        await rig.store.retryUndelivered();
        expect(rig.commentsOn(_idIntro), [
          'first',
          'during',
        ], reason: 'asked again, and this time answered');
        expect(rig.store.pause, isNull);
      },
    );

    test('WONEPRPD161-4: a quota refusal waits for the reset GitHub stated '
        '[1001]', () async {
      final rig = _Rig();
      addTearDown(rig.store.dispose);
      await rig.seeded();
      final reset = DateTime.utc(2026, 10, 1, 9, 40);
      rig.server.canned.add(rateLimited(reset));

      await rig.store.addComment(_idIntro, _comment('c-2', 'during'));
      await rig.store.flush();

      expect(
        rig.store.pause,
        WebworkAnnotationPause(kind: TomRateLimitKind.quota, until: reset),
      );
      expect(await rig.journal.pending(), hasLength(1));
    });

    test('WONEPRPD161-5: a pause is over when its instant has passed, and the '
        'next write is sent [1001]', () async {
      final rig = _Rig();
      addTearDown(rig.store.dispose);
      await rig.seeded();
      rig.server.contentCreationBlocked = true;
      await rig.store.addComment(_idIntro, _comment('c-2', 'during'));
      await rig.store.flush();

      rig.server.contentCreationBlocked = false;
      rig.now = rig.store.pause!.until;
      expect(rig.store.pause, isNull);

      await rig.store.addComment(_idIntro, _comment('c-3', 'after'));
      await rig.store.flush();

      expect(
        rig.commentsOn(_idIntro),
        ['first', 'during', 'after'],
        reason: 'the held write goes first, in the order it was made',
      );
      expect(await rig.journal.pending(), isEmpty);
      expect(rig.store.offlineFailures, isEmpty);
    });
  });

  group('the loop', () {
    test('WONEPRPD161-6: the timer leaves a paused queue alone, wakes at the '
        'instant, and delivers it [1001]', () async {
      final rig = _Rig();
      addTearDown(rig.store.dispose);
      await rig.seeded();
      final scheduler = TomSyncScheduler(clock: () => rig.now);
      addTearDown(scheduler.dispose);
      final member = _StoreRetry(rig.store);
      scheduler.addRetry(member);

      rig.server.contentCreationBlocked = true;
      await rig.store.addComment(_idIntro, _comment('c-2', 'during'));
      await rig.store.flush();
      final until = rig.store.pause!.until;

      rig.now = _t0.add(const Duration(minutes: 2));
      await scheduler.tick();
      expect(member.retries, 0, reason: 'inside the wait');
      expect(
        scheduler.nextDelay,
        until.difference(rig.now),
        reason: 'woken at the instant, not at the next poll',
      );

      rig.server.contentCreationBlocked = false;
      rig.now = until;
      await scheduler.tick();

      expect(member.retries, 1);
      expect(rig.commentsOn(_idIntro), ['first', 'during']);
      expect(await rig.journal.pending(), isEmpty);
      expect(rig.store.offlineFailures, isEmpty);
      expect(member.hasPending, isFalse);
    });

    test('WONEPRPD161-7: "Sync now" holds a queue paused by a block, and '
        'delivers one paused by a throttle [1001]', () async {
      final rig = _Rig();
      addTearDown(rig.store.dispose);
      await rig.seeded();
      final scheduler = TomSyncScheduler(clock: () => rig.now);
      addTearDown(scheduler.dispose);
      final member = _StoreRetry(rig.store);
      scheduler.addRetry(member);
      rig.server.contentCreationBlocked = true;
      await rig.store.addComment(_idIntro, _comment('c-2', 'during'));
      await rig.store.flush();

      rig.server.contentCreationBlocked = false;
      await scheduler.syncAll();
      expect(rig.commentsOn(_idIntro), [
        'first',
      ], reason: 'a block is waited out, not asked into');

      rig.now = rig.store.pause!.until;
      rig.server.canned.add(secondaryRateLimited());
      await scheduler.tick();
      expect(rig.store.pause?.kind, TomRateLimitKind.throttle);

      await scheduler.syncAll();
      expect(rig.commentsOn(_idIntro), ['first', 'during']);
      expect(
        rig.store.pause,
        isNull,
        reason: 'delivered, so the next write is sent rather than held',
      );
    });

    test('WONEPRPD161-8: the store waits as long as the sync group says — the '
        'loop hands it the backoff [1001]', () async {
      final rig = _Rig();
      addTearDown(rig.store.dispose);
      await rig.seeded();
      const blockWait = Duration(minutes: 2);
      final scheduler = TomSyncScheduler(
        clock: () => rig.now,
        policy: WebworkSyncSettings.defaults.copyWith(
          backoff: TomBackoffPolicy.defaults.copyWith(
            blockFallback: blockWait,
          ),
        ),
      );
      addTearDown(scheduler.dispose);
      scheduler.addRetry(_StoreRetry(rig.store));

      rig.server.contentCreationBlocked = true;
      await rig.store.addComment(_idIntro, _comment('c-2', 'during'));
      await rig.store.flush();

      expect(rig.store.pause?.until, _t0.add(blockWait));
    });
  });
}
