/// woneprpb38 — the live suites' own scaffolding, tested offline.
///
/// The three live GitHub suites were intermittently failing in a subset that
/// moved between runs: not one broken assertion, but a different handful each
/// time. The cause was GitHub's eventual consistency — a client reading an
/// object another client (or it itself) had just committed can legitimately be
/// served a replica that does not have it yet — widened by two suites loading
/// one repository at once.
///
/// The fix was two pieces of scaffolding in `support/github_live.dart`: a
/// **settle** at every seam between a write and the read that depends on it,
/// and a **lock** that stops the suites widening each other's window. Both are
/// now load-bearing for whether those suites are trustworthy, and neither is
/// exercised by an ordinary `dart test` run, because the suites that use them
/// are skipped without a token.
///
/// So they are tested here, offline and with no credential, over a fake reader
/// whose visibility the test controls. The claims that matter are the ones the
/// todo named as the risk of building a settle at all:
///
/// * a remote that **never** converges fails, loudly, naming both shas — it is
///   not waited out and it does not hang;
/// * a **stale** read (an object that is there, but is the previous revision)
///   fails on the same terms rather than being retried away — which is the
///   whole difference between a settle and a blanket retry;
/// * a **not-yet-visible** read (nothing at the path) is reported as its own
///   case, because "no object yet" and "a different object" are different
///   claims about the remote;
/// * and a remote that converges on the *n*th look returns cleanly, having
///   actually looked *n* times.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/tom_github_api.dart';

import 'package:tom_github_api/testing.dart';
import 'support/github_live.dart';

const shaWritten = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const shaPrevious = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

/// A backend whose visibility is scripted.
///
/// [answers] is consumed one entry per [headOf]; once it runs out the last
/// entry repeats forever, which is what lets a test say "never converges"
/// without writing an infinite list.
class ScriptedReader extends TomStorage {
  final List<String?> answers;
  int reads = 0;

  ScriptedReader(this.answers);

  @override
  bool handles(String locator) => true;

  @override
  Future<String?> headOf(String locator) async {
    final answer = answers[reads < answers.length ? reads : answers.length - 1];
    reads++;
    return answer;
  }

  @override
  Future<List<TomStorageEntry>> list(String locator) async =>
      throw UnimplementedError();

  @override
  Future<Uint8List> readBytes(String locator) async =>
      throw UnimplementedError();

  @override
  Future<TomBundleMedium> readBundle(String locator) async =>
      throw UnimplementedError();

  @override
  Future<String> commit(
    String locator,
    TomChangeset changeset, {
    String? expectedHead,
    String? message,
    TomCommitProgressSink? onProgress,
  }) async =>
      throw UnimplementedError();

  @override
  Future<void> delete(String locator) async => throw UnimplementedError();
}

/// The message a settle failure carried, or `null` if it did not fail.
Future<String?> failureOf(Future<void> Function() body) async {
  try {
    await body();
    return null;
  } on TestFailure catch (failure) {
    return failure.message;
  }
}

void main() {
  group('woneprpb38 settleObject', () {
    test(
        'WONEPRPB38-01: a remote that never serves the object fails with both '
        'shas named, rather than being waited out [0905]', () async {
      final reader = ScriptedReader([shaPrevious]);

      final message = await failureOf(
        () => settleObject(
          reader,
          'github://o/r@main/doc.webwork',
          expected: shaWritten,
          timeout: const Duration(milliseconds: 600),
        ),
      );

      expect(message, isNotNull, reason: 'a settle that never settles fails');
      // The two shas are the whole diagnostic value: without them the report
      // says only "it did not converge", which is what the old silent
      // give-up-and-let-the-assertion-speak version effectively said.
      expect(message, contains(shaWritten));
      expect(message, contains(shaPrevious));
      expect(message, contains('github://o/r@main/doc.webwork'));
      expect(reader.reads, greaterThan(1), reason: 'it polled, once is a peek');
    });

    test(
        'WONEPRPB38-02: a stale read is a failure, not something the settle '
        'retries away [0905]', () async {
      // The distinction the todo was explicit about: a settle exists so that a
      // *later* assertion is honest, not so that a wrong answer eventually
      // becomes a right one. An object that is present but is the previous
      // revision is a wrong answer, and it stays one.
      final reader = ScriptedReader([shaPrevious]);

      final message = await failureOf(
        () => settleObject(
          reader,
          'doc',
          expected: shaWritten,
          timeout: const Duration(milliseconds: 400),
        ),
      );

      expect(message, contains('a different object is there'));
      expect(
        message,
        isNot(contains('nothing at that path yet')),
        reason: 'a stale object and a missing one are different claims',
      );
    });

    test(
        'WONEPRPB38-03: nothing at the path is reported as not-yet-visible, '
        'not as a mismatch [0905]', () async {
      final reader = ScriptedReader([null]);

      final message = await failureOf(
        () => settleObject(
          reader,
          'doc',
          expected: shaWritten,
          timeout: const Duration(milliseconds: 400),
        ),
      );

      expect(message, contains('nothing at that path yet'));
      expect(message, contains(shaWritten),
          reason: 'the sha that was written is still what was expected');
    });

    test(
        'WONEPRPB38-04: a remote that converges on a later look returns '
        'cleanly, having looked that many times [0905]', () async {
      // The ordinary live case: a replica catches up after a moment. Two
      // not-yet-visible answers, then a stale one, then the object.
      final reader =
          ScriptedReader([null, null, shaPrevious, shaWritten, shaPrevious]);

      await settleObject(reader, 'doc', expected: shaWritten);

      expect(reader.reads, 4,
          reason: 'it stopped at the first sight of the object');
    });

    test(
        'WONEPRPB38-05: an object already visible costs exactly one read '
        '[0905]', () async {
      final reader = ScriptedReader([shaWritten]);
      await settleObject(reader, 'doc', expected: shaWritten);
      expect(reader.reads, 1,
          reason: 'the common case must not pay for the rare one');
    });
  });

  group('woneprpc131 a slow settle reports its cost on the success path', () {
    /// Everything [body] prints, captured rather than let through.
    Future<List<String>> printsOf(Future<void> Function() body) async {
      final lines = <String>[];
      await runZoned(body,
          zoneSpecification: ZoneSpecification(
            print: (self, parent, zone, line) => lines.add(line),
          ));
      return lines;
    }

    test(
        'WONEPRPC131-1: a settle that returned on its first read prints '
        'nothing [0928]', () async {
      final lines = await printsOf(() => settleObject(
          ScriptedReader([shaWritten]), 'doc',
          expected: shaWritten));
      expect(lines, isEmpty,
          reason: 'a green run whose settles were immediate says nothing extra');
    });

    test(
        'WONEPRPC131-2: a settle past the threshold prints its cost exactly '
        'once, naming the locator [0928]', () async {
      // Three reads is two waits (200 ms, then 300 ms) — past a 100 ms
      // threshold, and nowhere near the deadline.
      final lines = await printsOf(() => settleObject(
            ScriptedReader([null, shaPrevious, shaWritten]),
            'github:o/r@b/handbook.webwork',
            expected: shaWritten,
            slowAfter: const Duration(milliseconds: 100),
          ));
      expect(lines, hasLength(1));
      expect(lines.single, contains('github:o/r@b/handbook.webwork'));
      expect(lines.single, contains('3 reads'));
      expect(lines.single, isNot(contains(RegExp('warn|fail|error',
          caseSensitive: false))),
          reason: 'a slow settle is an observation, not a fault — colouring it '
              'as one teaches people to filter it');
    });

    test(
        'WONEPRPC131-3: under the threshold a converging settle stays quiet '
        '[0928]', () async {
      final lines = await printsOf(() => settleObject(
          ScriptedReader([null, shaWritten]), 'doc',
          expected: shaWritten));
      expect(lines, isEmpty,
          reason: 'the default threshold (2 s) is above the ordinary case');
    });
  });

  group('woneprpb38 LiveGitHubLock (on the remote, woneprpc132)', () {
    // Two clients on one fake server stand in for two machines: each holds its
    // own connection and neither shares state with the other except through
    // the repository — which is the whole point of moving the lock there.
    late FakeGitHubServer server;
    const slug = 'al-the-bear/lock-test';
    const fast = Duration(milliseconds: 20);

    GitHubApiClient host() => GitHubApiClient(
          token: 'test-token',
          httpClient: server.client,
          baseUrl: FakeGitHubServer.baseUrl,
          retryPolicy: GitHubRetryPolicy.none,
          minMutativeInterval: Duration.zero,
        );

    Future<LiveGitHubLock> take(
      String suite,
      GitHubApiClient client, {
      Duration staleAfter = const Duration(minutes: 5),
      Duration heartbeat = const Duration(minutes: 5),
      Duration maxWait = const Duration(seconds: 10),
    }) =>
        LiveGitHubLock.acquire(
          suite,
          client: client,
          repoSlug: slug,
          staleAfter: staleAfter,
          heartbeat: heartbeat,
          poll: fast,
          maxWait: maxWait,
        );

    String? head() => server.repo(slug).refs[LiveGitHubLock.ref];

    Future<String> messageOfHead(GitHubApiClient client) async => (await client
            .git
            .getCommit(owner: 'al-the-bear', repo: 'lock-test', sha: head()!))
        .message;

    setUp(() {
      server = FakeGitHubServer();
      server.repo(slug);
    });

    test(
        'WONEPRPB38-06: a second host waits for the first and gets the lock '
        'when it is released [0928]', () async {
      final a = host(), b = host();
      final first = await take('suite-a', a);

      var secondHeld = false;
      final second = take('suite-b', b).then((lock) {
        secondHeld = true;
        return lock;
      });
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(secondHeld, isFalse, reason: 'the lock is exclusive across hosts');

      await first.release();
      await (await second).release();
      expect(secondHeld, isTrue);
      expect(head(), isNull, reason: 'released means the ref is gone');
    });

    test(
        'WONEPRPB38-07: a lock left by a run that died is taken over once it '
        'has not moved for the stale window [0928]', () async {
      final dead = host();
      // What a killed run leaves: a lock that nothing heartbeats.
      final corpse = await take('suite-dead', dead);
      corpse.detachForTest();

      final live = host();
      final taken = await take('suite-live', live,
          staleAfter: const Duration(milliseconds: 150));
      expect(await messageOfHead(live), startsWith('suite-live'));
      await taken.release();
    });

    test(
        'WONEPRPB38-08: a lock is not taken over while its holder keeps '
        'beating [0928]', () async {
      final holder = await take('suite-a', host(),
          heartbeat: const Duration(milliseconds: 40));

      var broken = false;
      unawaited(take('suite-b', host(),
              staleAfter: const Duration(milliseconds: 200))
          .then((lock) async {
        broken = true;
        await lock.release();
      }));

      // Several stale windows of beating: the waiter sees the head move.
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(broken, isFalse,
          reason: 'breaking a live holder hands the repository to two suites');
      expect(holder.lost, isFalse);

      await holder.release();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(broken, isTrue, reason: 'and the waiter gets it on release');
    });

    test(
        'WONEPRPB38-09: giving up waiting fails with the holder named '
        '[0928]', () async {
      final holder = await take('suite-a', host());
      final message = await failureOf(() async {
        final lock = await take('suite-b', host(),
            maxWait: const Duration(milliseconds: 200));
        await lock.release();
      });
      expect(message, isNotNull);
      expect(message, contains('suite-a'),
          reason: 'a run blocked for half an hour must say by whom');
      await holder.release();
    });

    test(
        'WONEPRPC132-1: a takeover that loses the race to another breaker is '
        'refused, and the loser keeps waiting [0928]', () async {
      final a = host();
      final corpse = await take('suite-dead', a);
      corpse.detachForTest();
      final stale = head()!;

      // A rival breaker's takeover: a commit on top of the stale head, which
      // the fake lands in the instant before ours is applied — the one
      // interleaving a timing-based test cannot produce on demand.
      final rival = (await a.git.createCommit(
        owner: 'al-the-bear',
        repo: 'lock-test',
        message: 'suite-rival took it',
        treeSha: (await a.git.getCommit(
                owner: 'al-the-bear', repo: 'lock-test', sha: stale))
            .treeSha,
        parentShas: [stale],
      ))
          .sha;
      server.beforeRefUpdate = () => server.repo(slug).refs[LiveGitHubLock.ref] =
          rival;

      final c = host();
      final lock = await take('suite-c', c,
          staleAfter: const Duration(milliseconds: 100));

      final mine = await c.git
          .getCommit(owner: 'al-the-bear', repo: 'lock-test', sha: head()!);
      expect(mine.message, startsWith('suite-c'));
      expect(mine.parentShas, [rival],
          reason: 'its first takeover (from the dead run) must have been '
              'refused — a forced push would have silently overwritten the '
              'rival and left two holders — so it waited out the rival\'s lock '
              'too and took over from *that*');
      await lock.release();
    });

    test(
        'WONEPRPC132-2: a holder whose lock was taken over learns it, and its '
        'release does not delete the new holder\'s lock [0928]', () async {
      final slow = await take('suite-slow', host(),
          heartbeat: const Duration(hours: 1));
      // It stops beating (a suspended laptop), so another host takes over.
      final other = await take('suite-other', host(),
          staleAfter: const Duration(milliseconds: 100));

      await slow.beatForTest();
      expect(slow.lost, isTrue,
          reason: 'its next beat is not a fast-forward from its own head');

      await slow.release();
      expect(head(), isNotNull,
          reason: 'releasing a lost lock must leave the new holder\'s ref');
      await other.release();
      expect(head(), isNull);
    });

    // A heartbeat runs on a timer nobody awaits, so whatever it throws lands
    // in the zone of the `setUpAll` that took the lock: a DNS failure in the
    // scale run of 2026-11-06 failed a run whose every stage had passed. A
    // dropped connection is the transient failure the next beat recovers
    // from, well inside `staleAfter`.
    test(
        'QIMLIVE2-1: a heartbeat that loses the network neither throws nor '
        'loses the lock, and the next one moves it [0928]', () async {
      final transport = _SwitchableClient(server.client);
      final client = GitHubApiClient(
        token: 'test-token',
        httpClient: transport,
        baseUrl: FakeGitHubServer.baseUrl,
        retryPolicy: GitHubRetryPolicy.none,
        minMutativeInterval: Duration.zero,
      );
      final lock = await take('suite-offline', client,
          heartbeat: const Duration(hours: 1));
      final before = head();

      transport.offline = true;
      await lock.beatForTest();
      expect(lock.lost, isFalse);
      expect(head(), before, reason: 'nothing reached the remote');

      transport.offline = false;
      await lock.beatForTest();
      expect(head(), isNot(before), reason: 'the next beat moves the ref');
      await lock.release();
      expect(head(), isNull);
    });

    test(
        'QIMLIVE2-2: a release that cannot reach the remote returns and leaves '
        'the lock to go stale [0928]', () async {
      final transport = _SwitchableClient(server.client);
      final client = GitHubApiClient(
        token: 'test-token',
        httpClient: transport,
        baseUrl: FakeGitHubServer.baseUrl,
        retryPolicy: GitHubRetryPolicy.none,
        minMutativeInterval: Duration.zero,
      );
      final lock = await take('suite-offline', client,
          heartbeat: const Duration(hours: 1));

      transport.offline = true;
      await lock.release();
      expect(head(), isNotNull,
          reason: 'unreachable: the ref stays, and the next waiter breaks it '
              'once it has not moved for staleAfter');
    });
  });
}

/// An HTTP client that fails every request the way a dropped connection does
/// (`package:http` reports a socket error as a [http.ClientException]) while
/// [offline] is set.
class _SwitchableClient extends http.BaseClient {
  final http.Client _inner;
  bool offline = false;

  _SwitchableClient(this._inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (offline) {
      throw http.ClientException('Failed host lookup: offline', request.url);
    }
    return _inner.send(request);
  }
}
