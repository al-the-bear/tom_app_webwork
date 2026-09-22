/// woneprpc80 — every suite that talks to the shared GitHub account takes the
/// lock that serialises them.
///
/// On 2026-08-09 a full `dart test` reported one failure — `B15L-1`, the
/// 40 MiB upload at the published object ceiling — in a test that had not been
/// touched. Alone it passed in 28 s; the next full run passed 713/713. The
/// diagnosis is resource contention, and it is not a guess: `dart test` runs
/// suites concurrently by default and every live suite targets the **same**
/// repository, the same 5000/hour REST budget, the same 30/minute search
/// budget, the same ~80/minute content-creation limit and the same uplink.
///
/// **The remedy already existed, and the failing suite was outside it.**
/// `LiveGitHubLock` has serialised live suites since `woneprpb38`, and its own
/// doc calls itself "the lock every live GitHub suite takes". That was false:
/// four suites took it and seven did not, `woneprpb15` among them. A rule
/// stated in a doc comment and enforced by nobody is a rule that holds until
/// the next file is written from the nearest neighbour.
///
/// **The membership rule is derivable, so there is no list here to rot.** A
/// suite that calls `GitHubLiveConfig.fromEnvironment()` has said, in its own
/// code, that it talks to the real account — that is the same signal it uses
/// to decide whether to run at all. So: *that* call implies the lock, and
/// nothing else needs deciding. `woneprpb38` is excluded by the rule rather
/// than by an exemption, because it is the lock's own test and takes no live
/// credential; so are the two offline harness suites whose filenames merely
/// contain "live".
///
/// **Why not `dart_test.yaml`.** Concurrency is a *runner* setting with no
/// per-tag form, so a tag could not express this; a global `concurrency: 1`
/// would serialise all 1300 tests to fix six. The lock is the only mechanism
/// that costs nothing when the suites are not running together.
///
/// **Why not a retry.** `woneprpc80` forbids it and the reason is the point of
/// the suites: a blanket retry around a 40 MiB upload would also swallow a
/// real storage failure, and these are the only tests in the tree that make
/// claims about real GitHub. A failure has to stay meaningful.
library;

import 'dart:io';

import 'package:test/test.dart';

import '../tool/live_test_log.dart';

/// The call by which a suite declares it talks to the real account.
const _liveGate = 'GitHubLiveConfig.fromEnvironment(';

/// The call by which it serialises itself against its siblings.
const _takesLock = 'LiveGitHubLock.acquire(';

/// The library annotation `setUpAll` needs in order to queue for the lock.
///
/// Without it the default 30-second `setUpAll` timeout applies, and a suite
/// waiting behind the scale run — minutes, by design — is killed while
/// queueing. So the lock and the timeout are one requirement, not two, and a
/// guard that checked only the first would turn a contention failure into a
/// timeout failure and call it progress.
const _hasTimeout = '@Timeout(';

void main() {
  group('woneprpc80 the live suites are serialised', () {
    late Map<String, String> live;

    setUpAll(() {
      live = {
        for (final path in discoverLiveSuites(Directory('test')))
          path.split(Platform.pathSeparator).last:
              File(path).readAsStringSync(),
      };
    });

    test(
        'C80-01: every suite that reaches the real account takes the lock '
        '[0922]', () {
      // Anti-vacuity, and it is load-bearing twice over: the discovery is a
      // filename convention, so a renamed suite silently leaves the set, and
      // the rule is keyed on a source string, so a renamed helper silently
      // matches nothing. Both failures look exactly like "all clear".
      expect(live, isNotEmpty, reason: 'no live suites were discovered at all');
      final gated = live.entries.where((e) => e.value.contains(_liveGate));
      expect(gated.length, greaterThan(5),
          reason: 'only ${gated.length} suites match `$_liveGate`, which is '
              'too few to be this tree — the rule, not the suites, is what '
              'changed');

      final unlocked = [
        for (final entry in gated)
          if (!entry.value.contains(_takesLock)) entry.key,
      ];
      expect(unlocked, isEmpty,
          reason: 'these suites reach the shared account and do not serialise '
              'against their siblings. `dart test` runs them concurrently, so '
              'they contend for one repository, one hourly quota and one '
              '30/minute search budget — which is how `B15L-1` failed once and '
              'passed alone:\n${unlocked.join('\n')}');
    });

    test(
        'C80-02: and carries the library timeout that lets it queue [0922]',
        () {
      // Keyed on the **live gate**, exactly as C80-01 is, and not on "takes a
      // lock". The first draft keyed on the latter and flagged the lock's own
      // test, which acquires locks *of its own name* and therefore never
      // queues behind a sibling. The requirement follows from queueing, not
      // from calling `acquire`.
      final missing = [
        for (final entry in live.entries)
          if (entry.value.contains(_liveGate) &&
              !entry.value.contains(_hasTimeout))
            entry.key,
      ];
      expect(missing, isEmpty,
          reason: 'these suites take the lock without a library `@Timeout`. '
              '`setUpAll` then runs under the 30-second default and is killed '
              'while waiting for a sibling — turning a contention failure into '
              'a timeout failure rather than removing it:\n'
              '${missing.join('\n')}');
    });

    test(
        'C80-03: the lock\'s own test is excluded by the rule, not by an '
        'exemption [0922]', () {
      // The one suite that must NOT take the shared lock: it manipulates a
      // lock file of its own, and taking the real one would make it wait for
      // whatever it was about to test. It falls outside the rule already,
      // because it needs no live credential — which is why this file carries
      // no exemption list at all. Asserted so that a future edit giving it a
      // credential gate is caught rather than silently admitted.
      final ownTest = live['woneprpb38_live_settle_test.dart'];
      expect(ownTest, isNotNull, reason: 'the lock own-test was not found');
      expect(ownTest!.contains(_liveGate), isFalse,
          reason: 'it takes no live credential, so the rule does not reach it');
      expect(ownTest.contains(_takesLock), isTrue,
          reason: 'it does exercise the lock — with a name of its own');
    });
  });
}
