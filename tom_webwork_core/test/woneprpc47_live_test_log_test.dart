/// woneprpc47 — the live-run harness's decisions, made offline.
///
/// `WONEPRP5-L4` failed once during `woneprpb13` and then passed eleven
/// consecutive runs. Its assertion message was lost: the output had been piped
/// through `tail`, so what survived was the `Failing tests:` footer — a list of
/// NAMES. The one datum that separates "flake" from "finding" was the one cut
/// off, and it cannot be recovered by re-running, because re-running is what
/// fails to reproduce it.
///
/// `tool/run_live_tests.dart` retains every run's output and re-prints the
/// failure blocks LAST, so that the habit which lost the message now preserves
/// it. This suite decides the parsing without a credential, a network, or a
/// live failure to parse — which is the only way it can be decided at all: the
/// harness exists for a case that happens once in twelve runs, so a harness
/// tested only by using it is a harness tested once a fortnight.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../tool/live_test_log.dart';
import 'package:tom_test_support/roots.dart';

/// A real `--reporter expanded` failure, shape-for-shape: the reporter line
/// ending in `[E]`, the matcher's own lines, a blank line inside the block, the
/// `reason:` and the stack, then the next reporter line.
const _expandedFailure = '''
00:00 +0: loading test/woneprp5_github_storage_live_test.dart
00:04 +3: woneprp5 live WONEPRP5-L4: a deliberately raced save is caught by CAS [0727]
00:06 +3 -1: woneprp5 live WONEPRP5-L4: a deliberately raced save is caught by CAS [0727] [E]
  Expected: <2>
    Actual: <1>

  A lost the race, then converged

  package:matcher                                expect
  test/woneprp5_github_storage_live_test.dart 271:7  main.<fn>.<fn>

00:06 +3 -1: Some tests failed.

Failing tests:
  test/woneprp5_github_storage_live_test.dart: woneprp5 live WONEPRP5-L4
''';

void main() {
  group('woneprpc47 the live-run harness', () {
    test(
        'WONEPRPC47-01: the assertion survives, not just the footer — which is '
        'the whole defect [0918]', () {
      final failures = extractFailures(_expandedFailure);
      expect(failures, hasLength(1));
      final failure = failures.single;
      expect(failure.test, contains('WONEPRP5-L4'));
      // The three things `tail` cut off, and the reason the red could not be
      // classified afterwards.
      expect(failure.detail, contains('Expected: <2>'));
      expect(failure.detail, contains('Actual: <1>'));
      expect(failure.detail, contains('A lost the race, then converged'));
    });

    test(
        'WONEPRPC47-02: a blank line inside the block does not end it [0918]',
        () {
      // The near-miss. An expanded failure contains several blank lines — one
      // before the reason and one before the stack — so framing the block on
      // "until blank" truncates it at exactly the matcher output and loses the
      // reason, which is the most useful line of the three.
      final failure = extractFailures(_expandedFailure).single;
      expect(failure.detail, contains('package:matcher'),
          reason: 'the stack sits after two blank lines');
    });

    test(
        'WONEPRPC47-03: the block stops at the next reporter line, so it does '
        'not swallow the rest of the run [0918]', () {
      final failure = extractFailures(_expandedFailure).single;
      expect(failure.detail, isNot(contains('Some tests failed')));
      expect(failure.detail, isNot(contains('Failing tests:')));
    });

    test('WONEPRPC47-04: a green run yields no failure blocks [0918]', () {
      const green = '''
00:00 +0: loading test/woneprp5_github_storage_live_test.dart
00:09 +6: All tests passed!
''';
      expect(extractFailures(green), isEmpty);
    });

    test(
        'WONEPRPC47-05: two failures in one run are two blocks [0918]', () {
      const extra = '00:07 +3 -2: suite ANOTHER-01: something else [E]\n'
          '  Expected: true\n'
          '00:07 +3 -2: Some tests failed.\n';
      const two = '$_expandedFailure$extra';
      final failures = extractFailures(two);
      expect(failures, hasLength(2));
      expect(failures.last.test, contains('ANOTHER-01'));
    });

    test(
        'WONEPRPC47-06: an intermittent that did not recur is reported as a '
        'BOUND, never as an absence [0918]', () {
      // The sentence the DONE WHEN asks for. "12 runs, all green" about a known
      // intermittent is evidence of a frequency, not of a fix, and phrasing it
      // as "passed" is how a live red gets quietly forgotten.
      const tally = LiveRunTally(runs: 12, failedRuns: []);
      final summary = tally.summary('WONEPRP5-L4');
      expect(summary, contains('12'));
      expect(summary, contains('bound'));
      expect(summary, isNot(contains('passed')));

      const reproduced = LiveRunTally(runs: 12, failedRuns: [4, 9]);
      expect(reproduced.summary('WONEPRP5-L4'), contains('2 of 12'));
      expect(reproduced.summary('WONEPRP5-L4'), contains('4, 9'),
          reason: 'which runs failed is what tells you which log to open');
    });

    test(
        'WONEPRPC47-07: zero runs establish nothing, and say so [0918]', () {
      const tally = LiveRunTally(runs: 0, failedRuns: []);
      expect(tally.summary('X'), contains('nothing was established'));
      expect(tally.allGreen, isTrue,
          reason: 'no run failed — which is exactly why the summary must not '
              'let the caller read that as a pass');
    });

    test(
        'WONEPRPC47-08: the live suites are discovered, not listed [0918]', () {
      // A hand-written list is a second register of a set the directory holds,
      // and the eleventh suite is the one that would be missing from it — which
      // here means silently not being re-run when somebody is hunting an
      // intermittent.
      final found = discoverLiveSuites(Directory('test'));
      expect(found, isNotEmpty,
          reason: 'anti-vacuity: an empty discovery makes the runner refuse, '
              'and a test that passed over nothing would hide that');
      expect(found.every((p) => p.contains('live')), isTrue);
      expect(found.every((p) => p.endsWith('_test.dart')), isTrue);
      expect(
        found.any((p) => p.contains('woneprp5_github_storage_live_test.dart')),
        isTrue,
        reason: 'the suite this tool was built for must be in the set',
      );
      expect(discoverLiveSuites(Directory('test/does-not-exist')), isEmpty);
    });

    test(
        'WONEPRPC63-01: discovery spans every package, because live suites do '
        '[0921]', () {
      // The harness walked `tom_webwork_core/test` and nothing else, which was
      // right while core held every live suite and silently wrong the moment
      // one landed elsewhere. `tom_webwork_ai`'s Anthropic suite had been
      // outside its reach for months under a tally that says "every live
      // suite"; `tom_webwork_app`'s composition-root suite joined it.
      final groups = discoverLiveSuiteGroups(tomFindRepositoryRoot());
      expect(groups, isNotEmpty, reason: 'anti-vacuity');
      final byPackage = {for (final g in groups) g.package: g};
      expect(byPackage.keys, contains('tom_webwork_core'));
      expect(byPackage.keys, contains('tom_webwork_ai'),
          reason: 'the suite that was outside the harness before this');
      expect(byPackage.keys, contains('tom_webwork_app'));
      // A package with no live suite contributes no group: an empty one would
      // print as a package that ran nothing, which reads like a skip.
      expect(byPackage.keys, isNot(contains('tom_webwork_documents')));
      expect(byPackage['tom_webwork_core']!.suites,
          everyElement(startsWith('test/')),
          reason: 'package-relative, because each group runs in its own '
              'working directory');
    });

    test(
        'WONEPRPC47-13: discovery follows path dependencies, because live '
        'suites move with the code they test [1026]', () {
      // The shared packages Webwork's code moved into took their live suites
      // with them: the GitHub client's and git's, the credential contract's,
      // the Agent SDK transports'. Walking this repository alone dropped them
      // from the bar with nothing failing — 30 suites became 25.
      final groups = discoverLiveSuiteGroups(tomFindRepositoryRoot());
      final byPackage = {for (final g in groups) g.package: g};
      expect(byPackage.keys,
          containsAll(['tom_git', 'tom_test_support', 'tom_core_agent_sdk']));
      expect(byPackage['tom_git']!.suites,
          contains('test/live_github_test.dart'));
      // Reached through more than one consumer, still one group.
      expect(groups.where((g) => g.package == 'tom_test_support'),
          hasLength(1));
      // Order is stable across runs.
      final names = [for (final g in groups) g.package];
      expect(names, orderedEquals([...names]..sort()));
    });

    test(
        'WONEPRPC63-02: the runner is chosen from the pubspec, because '
        '`dart test` fails at load in a Flutter package [0921]', () {
      final groups = discoverLiveSuiteGroups(tomFindRepositoryRoot());
      final byPackage = {for (final g in groups) g.package: g};
      expect(byPackage['tom_webwork_app']!.isFlutter, isTrue);
      expect(byPackage['tom_webwork_core']!.isFlutter, isFalse);
      expect(byPackage['tom_webwork_ai']!.isFlutter, isFalse);
    });

    test(
        'WONEPRPC63-03: the Flutter test matches the dependency form, not the '
        '`flutter:` section every asset-bearing package carries [0921]', () {
      expect(declaresFlutterSdk('''
dependencies:
  flutter:
    sdk: flutter
'''), isTrue);
      expect(declaresFlutterSdk('''
dependencies:
  yaml: ^3.1.0

flutter:
  assets:
    - assets/
'''), isFalse,
          reason: 'a plain Dart package with a `flutter:` block would be run '
              'with the wrong command, and the failure would look like the '
              'suite\'s');
      expect(declaresFlutterSdk('# sdk: flutter\n'), isFalse,
          reason: 'commented out is not declared');
    });

    test(
        'WONEPRPC63-04: a directory with no packages yields nothing rather '
        'than a group that runs the world [0921]', () {
      expect(discoverLiveSuiteGroups(Directory('test/does-not-exist')),
          isEmpty);
      // `test/support` holds no pubspec, so it is not a package — the walk
      // must not treat every directory as one.
      expect(discoverLiveSuiteGroups(Directory('test')), isEmpty);
    });

    test(
        'WONEPRPC47-10: the retained log is decoded as UTF-8, not as bytes — '
        'found by reading the first log this tool wrote [0918]', () {
      // The first version used `String.fromCharCodes`, which treats bytes as
      // code units, and the retained log came back with `skipped â set` where
      // the reporter had written an em-dash. This project's assertion messages
      // are full of them, so a harness that exists to preserve a message was
      // corrupting it — and the corruption reads as the program's own output.
      final bytes = utf8.encode('  reason: A lost the race — then converged\n');
      final decoded = decodeProcessOutput(bytes, const []);
      expect(decoded, contains('—'));
      expect(decoded, isNot(contains('â')));

      // Evidence, not a parse: bytes that are not UTF-8 arrive as replacement
      // characters rather than taking the whole log down and losing everything
      // written before them.
      final broken = decodeProcessOutput(const [0x41, 0xa3, 0x42], const []);
      expect(broken, startsWith('A'));
      expect(broken, endsWith('B'));
    });

    test(
        'WONEPRPC47-11: a run that skipped everything establishes NOTHING, and '
        'must not read as a bound [0918]', () {
      // The false-evidence case, and the one this whole todo is about. An
      // unconfigured machine runs the live suites, every case skips, the exit
      // code is 0 — and "12 runs, no reproduction" is then a number somebody
      // quotes later about a test that never executed.
      expect(runWasEntirelySkipped('00:00 +0 ~1: All tests skipped.'), isTrue);
      expect(runWasEntirelySkipped('00:09 +6: All tests passed!'), isFalse);

      const tally =
          LiveRunTally(runs: 12, failedRuns: [], skippedRuns: [1, 2, 3, 4, 5, 6,
            7, 8, 9, 10, 11, 12]);
      final summary = tally.summary('WONEPRP5-L4');
      expect(summary, contains('nothing was established'));
      expect(summary, isNot(contains('bound')));
      expect(summary, contains('GITHUB_TEST_TOKEN'),
          reason: 'the reader has to be told what to fix, not just that the '
              'run was worthless');
    });

    test(
        'WONEPRPC47-12: a run is skipped entirely only when EVERY package '
        'skipped, not when one package of several did [1026]', () {
      // A run spans several packages, and one of them can have nothing but
      // suites gated on something else (the Agent SDK suites need their own
      // switch). Reading the whole run's text for one package's "All tests
      // skipped." called a run in which twenty-four suites passed worthless.
      String section(String package, String summary) =>
          '$livePackageHeaderPrefix$package ───\n'
          '${liveSuitesLinePrefix}test/a_live_test.dart\n'
          '$summary\n';

      final oneSkipped =
          section('tom_webwork_ai', '00:00 +0 ~2: All tests skipped.') +
              section('tom_webwork_core', '20:39 +88 ~10: All tests passed!');
      expect(runWasEntirelySkipped(oneSkipped), isFalse);

      final allSkipped =
          section('tom_webwork_ai', '00:00 +0 ~2: All tests skipped.') +
              section('tom_webwork_core', '00:01 +0 ~18: All tests skipped.');
      expect(runWasEntirelySkipped(allSkipped), isTrue);
    });

    test('WONEPRPC47-09: one log directory per invocation, UTC [0918]', () {
      final name = liveLogDirName(DateTime.utc(2026, 9, 18, 7, 4, 5));
      expect(name, '20260918T070405');
      expect(name, isNot(contains(':')),
          reason: 'a colon is not a path character on every fleet platform');
    });
  });
}
