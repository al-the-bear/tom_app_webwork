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
/// **The lock is the guard; the runner is the schedule.** Serialising by lock
/// alone was tried and measured, and it fails: under a full live run
/// `wonecodeprpb6` asked at 00:09, was still waiting at 11:18 while four
/// siblings acquired and released, and was killed at 12:00. Ordering the queue
/// would not have rescued it — seven of these suites total about fifteen
/// minutes, so fair or unfair somebody waits longer than a `setUpAll` may take.
///
/// And a suite cannot buy itself room to wait in. **Measured: a library-level
/// `@Timeout` does not bound `setUpAll` at all** — a 45-second `setUpAll`
/// survives a 20-second library timeout. **Why, from the source (woneprpd98):**
/// `package:test_api`'s `Declarer` builds the `(setUpAll)` synthetic test with
/// `_metadata.change(timeout: const Timeout(Duration(minutes: 12)))`, a
/// replacement, so every configured timeout is overridden for it and the
/// bound is twelve minutes fixed — which is the `TimeoutException after
/// 0:12:00` both killed suites reported. C80-06 pins that to the resolved
/// source. The first version of this guard
/// asserted that every live suite carried `@Timeout` *because* it let
/// `setUpAll` queue; the annotation is worth having for a suite's own long
/// tests, but that rationale was false, and a guard defending a property
/// nothing has is the same failure as the doc comment this todo began by
/// disproving.
///
/// So the schedule moves to the one place that can order the suites without
/// charging the wait to any test: `tool/run_live_tests.dart`, which passes
/// `--concurrency=1`. Not `dart_test.yaml` — concurrency has no per-tag form
/// there, and a global `concurrency: 1` would serialise all 1300 tests to fix
/// six. The runner already selects exactly the live suites, so it is the
/// natural owner; C80-02 is what keeps it the owner.
///
/// **Why not a retry.** `woneprpc80` forbids it and the reason is the point of
/// the suites: a blanket retry around a 40 MiB upload would also swallow a
/// real storage failure, and these are the only tests in the tree that make
/// claims about real GitHub. A failure has to stay meaningful.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';

import 'support/github_live.dart';

import '../tool/live_test_log.dart';

/// The call by which a suite declares it talks to the real account.
const _liveGate = 'GitHubLiveConfig.fromEnvironment(';

/// The call by which it serialises itself against its siblings.
const _takesLock = 'LiveGitHubLock.acquire(';

/// The flag by which the runner — not any suite — serialises the live suites.
const _concurrencyFlag = '--concurrency';

/// Where that flag has to appear. The runner is the only component that both
/// knows which suites are live and owns how they are scheduled.
const _runnerPath = 'tool/run_live_tests.dart';

/// A suite reading the credential past the gate. The gate lives inside
/// `GitHubLiveConfig.fromEnvironment`, so a suite that reads the token itself
/// would run on a credential alone — which is the state woneprpd97 removed.
///
/// Assembled from fragments rather than written out, because this file is
/// itself in the discovered set (its name says "live") and a literal needle
/// would find its own declaration — which the first run of C80-05 did.
final _bypasses = [
  "Platform.environment['" 'GITHUB_TEST_' "TOKEN']",
  'Platform.environment[' 'githubToken' 'Var]',
];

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
        'C80-02: and the runner serialises them, because a suite cannot '
        '[0922]', () {
      // NOT "every suite carries `@Timeout`", which is what this test asserted
      // first. That rule was defensible in prose and empty in fact: a library
      // `@Timeout` does not bound `setUpAll`, so it bought no queueing room,
      // and the guard would have gone on passing while the thing it described
      // did not exist.
      //
      // The property that does hold the line is the runner's flag. It is read
      // out of the runner's source rather than out of a comment, and the value
      // is checked as well as the flag — `--concurrency 4` would satisfy a
      // naive contains() and serialise nothing.
      final runner = File(_runnerPath);
      expect(runner.existsSync(), isTrue,
          reason: 'the live-suite runner is the schedule; without it there is '
              'no sanctioned path on which the suites do not contend');
      final source = runner.readAsStringSync();
      final flat = source.replaceAll(RegExp(r'\s+'), '');
      // The argument itself, not the whole file. `contains` over a flattened
      // 300-line source reports the source as its `Actual`, which buries the
      // one datum a reader needs — the same loss `run_live_tests` exists to
      // prevent, reproduced inside its own guard.
      final passed = RegExp("'$_concurrencyFlag',('[^']*')")
          .firstMatch(flat)
          ?.group(1);
      expect(passed, "'1'",
          reason: 'tool/run_live_tests.dart must pass '
              '`$_concurrencyFlag 1`. It is the one component that knows which '
              'suites are live AND owns how they are scheduled, and the only '
              'place a wait can be spent without being charged to some test\'s '
              'own budget. Measured: with the suites left to queue on '
              'LiveGitHubLock inside `setUpAll`, wonecodeprpb6 waited from '
              '00:09 to 12:00 and was killed — and no annotation could have '
              'saved it, because a library `@Timeout` does not bound '
              '`setUpAll`.');
    });

    test(
        'C80-04: the runner is what switches the live suites on — it sets '
        '$webworkLiveVar for its child [0930]', () {
      // woneprpd97: the live suites gate on `WEBWORK_LIVE` beside the
      // credential, so that a plain `dart test` with a token in the
      // environment skips them at once instead of starting them together.
      // That makes the runner the one sanctioned setter, and a runner that
      // stopped setting it would run zero live suites and report green —
      // exactly the tally-means-nothing failure it warns about for a missing
      // token. Read out of the source, and the VALUE is checked: an entry that
      // set it to '0' would satisfy a contains() and switch nothing on.
      final flat = File(_runnerPath)
          .readAsStringSync()
          .replaceAll(RegExp(r'\s+'), '');
      final set = RegExp("webworkLiveVar:('[^']*')").firstMatch(flat)?.group(1);
      expect(set, "'1'",
          reason: '$_runnerPath must pass `$webworkLiveVar: \'1\'` in the '
              "child's environment; it is the only thing that switches the "
              'live suites on');
    });

    test(
        'C80-05: no live suite reads the credential past the gate [0930]', () {
      // The gate is one call, so a suite that read `GITHUB_TEST_TOKEN` itself
      // would run on the token alone and be the one suite `testkit :test`
      // still starts. Scanned over the discovered suites — the same set C80-01
      // derives membership from — and the lock's own support file is outside
      // it on purpose: `LiveGitHubLock` reads the token to take the lock, and
      // is only ever reached from a suite that gated first.
      final bypassing = [
        for (final entry in live.entries)
          if (_bypasses.any(entry.value.contains)) entry.key,
      ];
      expect(bypassing, isEmpty,
          reason: 'these suites read the credential directly and so run on '
              'the token alone, past the $webworkLiveVar gate:\n'
              '${bypassing.join('\n')}');
      // And the gate itself is where it is claimed to be.
      final gate = File(
        '${findWebworkRepoRoot().path}/tom_webwork_testkit/lib/'
        'github_live_config.dart',
      ).readAsStringSync();
      expect(gate.replaceAll(RegExp(r'\s+'), ''),
          contains('if(!webworkLiveEnabled(env))returnnull;'),
          reason: 'GitHubLiveConfig.fromEnvironment must refuse without '
              '$webworkLiveVar — the gate the two checks above assume');
    });

    test(
        'C80-06: setUpAll is bounded by package:test\'s own fixed twelve '
        'minutes, pinned to the resolved source [0930]', () async {
      // The mechanism behind the "12:00" both killed suites reported, read
      // from the declarer this run actually resolves rather than from a
      // memory of it: the synthetic `(setUpAll)` test is given
      // `Timeout(Duration(minutes: 12))` by REPLACEMENT, so the library
      // `@Timeout`, a factor, `--timeout` and a per-test `timeout:` are all
      // overridden for it. The README and `LiveGitHubLock.acquire` state
      // this as fact; a `package:test` release that changed it would make
      // them false, and this is where that would be found.
      final uri = await Isolate.resolvePackageUri(
        Uri.parse('package:test_api/src/backend/declarer.dart'),
      );
      expect(uri, isNotNull, reason: 'test_api is resolvable under dart test');
      final flat = File.fromUri(uri!)
          .readAsStringSync()
          .replaceAll(RegExp(r'\s+'), '');
      expect(flat, contains('constTimeout(Duration(minutes:12))'),
          reason: 'the declarer\'s synthetic-test timeout is no longer a '
              'fixed twelve minutes; the README live-suite paragraph and '
              'LiveGitHubLock.acquire say it is');
      expect(flat, contains("_prefix('(setUpAll)'),_metadata.change(timeout:_timeout)"),
          reason: 'the (setUpAll) synthetic test no longer REPLACES its '
              'timeout with that constant; the docs say it does');
    });

    test(
        'C80-07: the lock gives up before the harness kills the waiter '
        '[0930]', () {
      // A waiter waits in `setUpAll`, and C80-06 says what bounds that: a
      // fixed twelve minutes. A `maxWait` at or past it is a wait nobody
      // reaches — the suite dies as `Test timed out` with no word of whose
      // run it queued behind, which is what both kills on 2026-09-22 looked
      // like. Under the bound, the lock times out first and says so.
      expect(LiveGitHubLock.maxWait, lessThan(const Duration(minutes: 12)),
          reason: 'LiveGitHubLock.maxWait must stay under package:test\'s '
              'fixed twelve-minute setUpAll bound, or its own timeout message '
              'is never the one a waiter sees');
    });

    test(
        'C80-03: the lock\'s own test is excluded by the rule, not by an '
        'exemption [0922]', () {
      // The one suite that must NOT take the shared lock: it exercises the lock
      // against a fake server of its own, and taking the real one would make
      // it wait for whatever it was about to test. It falls outside the rule already,
      // because it needs no live credential — which is why this file carries
      // no exemption list at all. Asserted so that a future edit giving it a
      // credential gate is caught rather than silently admitted.
      final ownTest = live['woneprpb38_live_settle_test.dart'];
      expect(ownTest, isNotNull, reason: 'the lock own-test was not found');
      expect(ownTest!.contains(_liveGate), isFalse,
          reason: 'it takes no live credential, so the rule does not reach it');
      expect(ownTest.contains(_takesLock), isTrue,
          reason: 'it does exercise the lock — against a fake server');
    });
  });
}
