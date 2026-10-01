/// woneprpd162 — the live runner reads its own history back.
///
/// Every invocation leaves its runs in `testlog/live/<timestamp>/`, and nothing
/// schedules a run to watch an intermittent failure — no CI, by decision. So
/// the record is the runs developers already make, and `--history` reads it:
/// which tests failed in which runs, how often across all of them, and what
/// every slow settle cost. A test that fails in some runs and passes in others
/// must stand out from one that fails every time; that distinction is what the
/// counts are for.
///
/// The fixture under `test/fixtures/live_history/` is synthetic: a full run of
/// two suites (twice), a one-suite hunt whose names carry no file, and a
/// `flutter test` run with absolute paths that ended in a process death.
@Timeout(Duration(minutes: 4))
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_testkit/dart_cli.dart';

import '../tool/live_test_log.dart';

const _fixture = 'test/fixtures/live_history';
const _b1 = 'b_live_test.dart: B-1: issue lands [0925]';
const _c1 = 'c_live_test.dart: C-1: the panel posts [0927]';
const _death = 'tom_webwork_app: the test process was ended by SIGKILL';

void main() {
  final history = readLiveHistory(Directory(_fixture));

  test('WONEPRPD162-1: every invocation directory is read, oldest first, and '
      'nothing else is [1001]', () {
    expect(
      [for (final i in history) i.name],
      ['20260925T100000', '20260926T090000', '20260927T080000'],
      reason: 'ledger.tsv and notes/ are not invocations',
    );
    expect([for (final i in history) i.runs.length], [2, 1, 1]);
    expect(history.first.at, DateTime.utc(2026, 9, 25, 10));
  });

  test('WONEPRPD162-2: per-test failure counts across the history — a test '
      'that fails in some runs is told from one that fails in every run '
      '[1001]', () {
    final records = {for (final r in liveTestRecords(history)) r.test: r};

    expect(records.keys, {
      _b1,
      _c1,
      _death,
    }, reason: 'A-1 never failed; a process death is a failure');
    expect(
      records[_b1]!.ran,
      3,
      reason: "the one-suite hunt's bare names join the full runs' ones",
    );
    expect(records[_b1]!.failedIn, [
      '20260925T100000 run 1',
      '20260926T090000 run 1',
    ]);
    expect(records[_b1]!.intermittent, isTrue);
    expect(
      (records[_c1]!.failed, records[_c1]!.ran),
      (1, 1),
      reason: 'an absolute flutter path names the same file',
    );
    expect(records[_c1]!.intermittent, isFalse);
    expect((records[_death]!.failed, records[_death]!.ran), (1, 1));
    expect(
      liveTestRecords(history).first.test,
      _b1,
      reason: 'the intermittent one leads the list',
    );
  });

  test('WONEPRPD162-3: every settle line is kept with its run, and the report '
      'states the slowest [1001]', () {
    expect(history[0].runs[0].settles, [
      'live settle: the ref became visible after 5 reads over 3.4 s',
    ]);
    expect(history[1].runs[0].settles, [
      'live settle: the issue list became visible after 9 reads over 12.0 s',
    ]);
    final report = renderLiveHistory(history);
    expect(
      report,
      contains(
        'run 1 live settle: the issue list became '
        'visible after 9 reads over 12.0 s',
      ),
    );
    expect(report, contains('slow settles: 2, slowest 12.0 s'));
    expect(report, contains('INTERMITTENT failed 2 of 3 run(s)  $_b1'));
    expect(report, contains('EVERY RUN    failed 1 of 1 run(s)  $_c1'));
    expect(report, contains('2 run(s): 1 red, 1 green'));
  });

  test('WONEPRPD162-4: --since narrows the history to its date [1001]', () {
    final since = DateTime.utc(2026, 9, 26);
    final narrowed = readLiveHistory(Directory(_fixture), since: since);
    expect(
      [for (final i in narrowed) i.name],
      ['20260926T090000', '20260927T080000'],
    );
    final b1 = liveTestRecords(narrowed).singleWhere((r) => r.test == _b1);
    expect((b1.failed, b1.ran, b1.intermittent), (1, 1, false));
    expect(
      renderLiveHistory(narrowed, since: since),
      startsWith('live history since 2026-09-26: 2 invocation(s), 2 run(s)'),
    );
  });

  test('WONEPRPD162-5: the command prints the summary from the logs and runs '
      'no test [1001]', () {
    final before = Directory(_fixture).listSync(recursive: true).length;
    final r = Process.runSync(
      requireWebworkDartCli('run the live-test runner'),
      ['run', 'tool/run_live_tests.dart', '--history', '--logs', _fixture],
    );
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(
      '${r.stdout}',
      startsWith('live history: 3 invocation(s), 4 run(s)'),
    );
    expect('${r.stdout}', contains('INTERMITTENT failed 2 of 3 run(s)  $_b1'));
    expect(
      '${r.stdout}',
      isNot(contains('run_live_tests: logs →')),
      reason: 'no invocation was started',
    );
    expect(
      Directory(_fixture).listSync(recursive: true).length,
      before,
      reason: 'reading the history writes nothing',
    );

    final refused = Process.runSync(
      requireWebworkDartCli('run the live-test runner'),
      ['run', 'tool/run_live_tests.dart', '--history', '--repeat', '2'],
    );
    expect(refused.exitCode, 1);
    expect('${refused.stderr}', contains('runs nothing'));
  });
}
