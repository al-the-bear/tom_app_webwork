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
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'support/github_live.dart';

const shaWritten = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const shaPrevious = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

/// A backend whose visibility is scripted.
///
/// [answers] is consumed one entry per [headOf]; once it runs out the last
/// entry repeats forever, which is what lets a test say "never converges"
/// without writing an infinite list.
class ScriptedReader extends WebworkStorage {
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
  Future<List<WebworkStorageEntry>> list(String locator) async =>
      throw UnimplementedError();

  @override
  Future<Uint8List> readBytes(String locator) async =>
      throw UnimplementedError();

  @override
  Future<BundleMedium> readBundle(String locator) async =>
      throw UnimplementedError();

  @override
  Future<String> commit(
    String locator,
    WebworkChangeset changeset, {
    String? expectedHead,
    String? message,
    WebworkCommitProgressSink? onProgress,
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

  group('woneprpb38 LiveGitHubLock', () {
    // A name of its own: taking the real lock here would serialise this offline
    // test against a live suite that may be running, which is both slow and a
    // way for a token-free run to be blocked by a token-bearing one.
    final name = 'webwork_live_github_test_$pid.lock';
    final file = LiveGitHubLock.fileFor(name);

    tearDown(() {
      if (file.existsSync()) file.deleteSync();
    });

    test(
        'WONEPRPB38-06: a second holder waits for the first and gets the lock '
        'when it is released [0905]', () async {
      final first = await LiveGitHubLock.acquire('suite-a', name: name);

      var secondHeld = false;
      final second = LiveGitHubLock.acquire('suite-b', name: name)
          .then((lock) {
        secondHeld = true;
        return lock;
      });

      // Long enough for several acquire attempts at the 100–300 ms retry
      // cadence, and well inside the staleness window, so the only reason the
      // second is still waiting is that the first holds the lock.
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(secondHeld, isFalse, reason: 'the lock is exclusive');

      await first.release();
      await (await second).release();
      expect(secondHeld, isTrue);
      expect(file.existsSync(), isFalse, reason: 'released means gone');
    });

    test(
        'WONEPRPB38-07: a lock left behind by a run that died is broken by the '
        'next waiter [0905]', () async {
      // A file with no heartbeat behind it — exactly what a killed run leaves.
      // Without the break it would block the next run for the length of the
      // wait, which on a CI machine means the suite that was supposed to be
      // serialised is simply never run.
      file.writeAsStringSync('suite-dead pid=1 at=long-ago\n');

      final taken = await LiveGitHubLock.acquire(
        'suite-live',
        name: name,
        staleAfter: const Duration(milliseconds: 200),
      );

      expect(file.readAsStringSync(), startsWith('suite-live'));
      await taken.release();
    });

    test(
        'WONEPRPB38-08: a held lock is not broken while it keeps beating '
        '[0905]', () async {
      // The other half of WONEPRPB38-07, and the one that would make the lock
      // useless if it were wrong: a staleness break that fires on a *live*
      // holder hands the repository to two suites at once, which is the state
      // the lock exists to prevent.
      final holder = await LiveGitHubLock.acquire(
        'suite-a',
        name: name,
        staleAfter: const Duration(milliseconds: 300),
        heartbeat: const Duration(milliseconds: 60),
      );

      var broken = false;
      unawaited(LiveGitHubLock.acquire(
        'suite-b',
        name: name,
        staleAfter: const Duration(milliseconds: 300),
        heartbeat: const Duration(milliseconds: 60),
      ).then((lock) async {
        broken = true;
        await lock.release();
      }));

      // Several staleness windows' worth of beating.
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(broken, isFalse);
      expect(file.readAsStringSync(), startsWith('suite-a'));

      await holder.release();
      // Let the waiter take and release it, so the tearDown is not racing it.
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });

    test(
        'WONEPRPB38-09: giving up waiting fails with the holder named [0905]',
        () async {
      final holder = await LiveGitHubLock.acquire('suite-a', name: name);

      final message = await failureOf(() async {
        final lock = await LiveGitHubLock.acquire(
          'suite-b',
          name: name,
          maxWait: const Duration(milliseconds: 300),
        );
        await lock.release();
      });

      expect(message, isNotNull);
      expect(message, contains('suite-a'),
          reason: 'a run blocked for half an hour must say by whom');
      await holder.release();
    });
  });
}
