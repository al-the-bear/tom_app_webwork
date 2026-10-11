/// woneprpc73 — the scale check's decisions, offline.
///
/// `woneprpb20_github_issue_scale_live_test.dart` needs a credential, a
/// network, and a repository it permanently grows. Its *decisions* need none of
/// those: which window a breached margin is asking for, the wording of the ask,
/// the shape of the ledger a standing check accumulates, and which files
/// `--scale` selects are all answerable in a millisecond.
///
/// That split is the whole reason `tool/scale_check.dart` exists. A decision
/// that can only be exercised by an hour-long account-gated run is a decision
/// nobody checks — and this file's subject is precisely the machinery that
/// fires when the check finally fails, which by construction has never run.
library;

import 'dart:io';

import 'package:test/test.dart';

import '../tool/live_test_log.dart';
import '../tool/scale_check.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';

void main() {
  group('woneprpc73 scale-check decisions', () {
    test(
        'C73-01: `--scale` selects the scale suites out of the live suites, '
        'and there is at least one to select [0921]', () {
      final groups = discoverLiveSuiteGroups(findWebworkRepoRoot());
      final live = [for (final g in groups) ...g.suites];
      final scale = live.where(isScaleSuite).toList();

      // Anti-vacuity, and the reason this case is first: `--scale` filters a
      // discovered set, so a renamed suite makes the filter select nothing.
      // The runner refuses on empty rather than falling through to "every live
      // suite, with the opt-in set" — but a guard that has stopped matching is
      // a guard that only reports at the moment somebody runs the check.
      expect(live, isNotEmpty,
          reason: 'no live suites were discovered at all, so this case proves '
              'nothing about the filter');
      expect(scale, isNotEmpty,
          reason: 'no live suite is named as a scale suite, so '
              '`run_live_tests.dart --scale` would refuse. Either the '
              'convention (a live suite whose file name contains "scale") or '
              'the suite name moved.');
      expect(scale, contains(contains('woneprpb20')));
      expect(scale.length, lessThan(live.length),
          reason: 'the filter must be a strict subset — if every live suite '
              'matched, `--scale` would be an expensive no-op');

      final selected = selectScaleSuites(groups);
      expect([for (final g in selected) ...g.suites], scale);
      expect(selected.length, lessThanOrEqualTo(groups.length),
          reason: 'a package with no scale suite contributes no group, or the '
              'runner spawns a process that runs nothing');

      // The contract the runner's refusal reads. A selector that fell back to
      // the input on no match would run EVERY live suite with the opt-in set,
      // which permanently seeds issues GitHub's REST API cannot delete.
      expect(
        selectScaleSuites([
          for (final g in groups)
            LiveSuiteGroup(
              packageDirectory: g.packageDirectory,
              package: g.package,
              isFlutter: g.isFlutter,
              suites: g.suites.where((s) => !isScaleSuite(s)).toList(),
            ),
        ]),
        isEmpty,
        reason: 'empty in, empty out — never "everything"',
      );
    });

    test(
        'C73-02: a scale suite is a live suite, so discovery finds it before '
        'the filter can [0921]', () {
      // The two conventions are independent predicates over the same name, and
      // `--scale` composes them in one direction only: it filters what
      // discovery already returned. A file called `scale_test.dart` with no
      // "live" in it would satisfy `isScaleSuite` and never be offered to it.
      expect(isScaleSuite('woneprpb20_github_issue_scale_live_test.dart'), isTrue);
      expect(isScaleSuite('woneprp5_github_storage_live_test.dart'), isFalse);
      expect(isScaleSuite('scale_helper.dart'), isFalse,
          reason: 'a helper is not a suite');
      expect(
        discoverLiveSuites(Directory('test'))
            .map((p) => p.split(Platform.pathSeparator).last)
            .where(isScaleSuite),
        isNotEmpty,
        reason: 'the scale suite must also match the LIVE convention, or '
            '`--scale` filters a set it is not in',
      );
    });

    test(
        'C73-03: the margin is the 2x rule exactly, and the boundary belongs '
        'to the passing side [0921]', () {
      const window = Duration(seconds: 15);
      expect(marginHolds(worst: const Duration(milliseconds: 7500), window: window),
          isTrue,
          reason: 'exactly 2x is what D11 §6.1 asks for');
      expect(marginHolds(worst: const Duration(milliseconds: 7501), window: window),
          isFalse);
      expect(marginOf(worst: const Duration(seconds: 6), window: window),
          closeTo(2.5, 0.001));
      expect(marginOf(worst: Duration.zero, window: window), double.infinity,
          reason: 'an unmeasurably fast index is not a division by zero');
    });

    test(
        'C73-04: the window a breach asks for is double the worst, rounded up '
        'to five seconds — never down [0921]', () {
      expect(nextConsistencyWindow(const Duration(milliseconds: 6100)),
          const Duration(seconds: 15));
      expect(nextConsistencyWindow(const Duration(milliseconds: 7600)),
          const Duration(seconds: 20),
          reason: '15.2 s must not round back to 15');
      expect(nextConsistencyWindow(const Duration(milliseconds: 8300)),
          const Duration(seconds: 20));
      expect(nextConsistencyWindow(const Duration(seconds: 10)),
          const Duration(seconds: 20),
          reason: 'an exact multiple stays put rather than jumping a step');

      // The property, not the table: whatever the lag, the answer clears the
      // margin it was asked to restore. Rounding to the NEAREST five would
      // return 15 s for a 7.6 s lag and re-fail on the next run, which is the
      // failure mode a table of examples can miss.
      for (var ms = 100; ms <= 30000; ms += 137) {
        final worst = Duration(milliseconds: ms);
        expect(marginHolds(worst: worst, window: nextConsistencyWindow(worst)),
            isTrue,
            reason: 'the proposed window must itself hold the margin at '
                '${ms}ms');
      }
    });

    test(
        'C73-05: the amendment names the constant, the file, the value and the '
        'spec section [0921]', () {
      final text = amendmentRequest(
        corpus: 465,
        samples: 3,
        worst: const Duration(milliseconds: 8300),
        window: const Duration(seconds: 15),
      );
      // A failure that says "raise the default" and stops has handed the reader
      // a research task at the moment they are least likely to take it. Each of
      // these is one lookup the reader does not have to do.
      expect(text, contains('defaultListConsistencyWindow'));
      expect(text, contains('lib/src/github/github_issue_store.dart'));
      expect(text, contains('**20 s**'), reason: 'the computed value, stated');
      expect(text, contains('wave1.spec_collaboration.webwork.md'));
      expect(text, contains('D11 §6.1'));
      expect(text, contains('465'));
      expect(text, contains('spec amendment, not a build break'));
      expect(text, contains('1.81'), reason: 'the margin it actually measured');
    });

    test(
        'C73-06: a ledger row is one table line, and an unmeasured run says so '
        'rather than leaving a blank [0921]', () {
      final at = DateTime.utc(2026, 9, 22, 1, 23, 45);
      final measured = scaleLedgerRow(
        at: at,
        repository: 'al-the-bear-automated/tom_webwork_livetest',
        corpus: 465,
        retired: 0,
        after: 465,
        worst: const Duration(milliseconds: 6400),
        window: const Duration(seconds: 15),
        verdict: ScaleVerdict.ok,
      );
      expect(measured, startsWith('| 2026-09-22 01:23:45Z |'));
      expect(measured.split('\n'), hasLength(1),
          reason: 'a row that wrapped would break the table it is appended to');
      expect('|'.allMatches(measured), hasLength(10));
      expect(measured, contains('6.4 s'));
      expect(measured, contains('2.34×'));
      expect(measured, contains('| ok |'));

      final unmeasured = scaleLedgerRow(
        at: at,
        repository: 'al-the-bear-automated/tom_webwork_livetest',
        corpus: 0,
        retired: 0,
        after: 0,
        worst: null,
        window: const Duration(seconds: 15),
        verdict: ScaleVerdict.notMeasured,
      );
      // A blank cell in a series reads as "nothing changed", which is the one
      // thing a run that did not measure the lag does not claim.
      expect(unmeasured, contains('not measured'));
      expect('|'.allMatches(unmeasured), hasLength(10));

      expect(scaleLedgerHeader, contains('| run (UTC) |'));
      expect(scaleLedgerHeader.trimRight(), endsWith('| --- |'),
          reason: 'the header must leave the table open for the first row');
    });

    test(
        'C73-07: report names are per-run and sort chronologically as plain '
        'strings [0921]', () {
      final early = scaleReportName(DateTime.utc(2026, 9, 22, 1, 23, 45));
      final later = scaleReportName(DateTime.utc(2026, 9, 22, 1, 23, 46));
      expect(early, '2026-09-22T01-23-45Z.md');
      expect(early.compareTo(later), lessThan(0),
          reason: 'the directory sorts itself, so nothing has to read the '
              'files to find the newest');
      expect(early, isNot(contains(':')),
          reason: 'a colon is not a filename character on every platform the '
              'fleet runs on');
      expect(scaleReportName(DateTime.utc(2026, 9, 22, 1, 23, 45).toLocal()),
          early,
          reason: 'named in UTC whatever the runner machine is set to, or two '
              'hosts interleave wrongly in one directory');
    });

    test(
        'C73-08: the flush arms are settable, and a malformed list refuses '
        'rather than silently running the expensive default [0921]', () {
      expect(scaleArms(null), defaultScaleArms);
      expect(scaleArms('   '), defaultScaleArms);
      expect(scaleArms('1'), [1]);
      expect(scaleArms(' 2 , 20 '), [2, 20],
          reason: 'typed by a human into a shell, so spaces survive — carried '
              'by `int.tryParse`, which tolerates them, rather than by a trim '
              'of our own');

      // Refusing is the point. A run that reached GitHub's content-creation
      // block left the stages after it unexercised, which is what made the
      // arms settable at all — and a typo in the command that is about to
      // spend an hour and seed issues nothing can delete must not quietly
      // become the full-size run the caller was trying to avoid.
      for (final bad in const ['0', '-1', '1,x', '1,,2', 'ten']) {
        expect(() => scaleArms(bad), throwsFormatException,
            reason: '"$bad" is not a list of flush sizes');
      }
    });

    test(
        'C73-09: the suite and the runner read the gate from one declaration '
        '[0921]', () {
      // The runner sets the opt-in and the suite reads it. Those are two
      // processes agreeing on a string, which is exactly the shape that drifts
      // — so neither may spell it out. This is a source check rather than a
      // behavioural one because a second declaration with the SAME value is
      // invisible until the day somebody changes one of them.
      final suite =
          File('test/woneprpb20_github_issue_scale_live_test.dart').readAsStringSync();
      expect(suite, contains("import '../tool/scale_check.dart'"));
      for (final name in const ['WEBWORK_SCALE_TEST', 'WEBWORK_SCALE_REPO']) {
        expect(suite, isNot(contains("= '$name'")),
            reason: '$name is declared in tool/scale_check.dart; the suite '
                'must import it, not re-declare it');
      }
      final runner = File('tool/run_live_tests.dart').readAsStringSync();
      expect(runner, contains("import 'scale_check.dart'"));
      expect(runner, isNot(contains("'WEBWORK_SCALE_TEST'")));
      expect(scaleOptInVar, 'WEBWORK_SCALE_TEST');
    });
  });
}
