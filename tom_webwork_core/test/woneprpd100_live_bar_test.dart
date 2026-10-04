/// woneprpd100 — the standing live-verification bar: ten green FULL runs,
/// each at least twenty hours after the last one counted, no red since.
///
/// "Ten consecutive full runs" was the bar before, and it is unreachable: the
/// runs themselves trip GitHub's secondary rate limit (`liveBarGap` carries
/// the arithmetic). The bar is read off the ledger each hand-started
/// `run_live_tests --ledger` run appends to; these tests pin how it is read.
///
/// D100-06 spawns the runner four times to watch it refuse; each refusal is
/// argument parsing and returns in seconds.
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_testkit/dart_cli.dart';

import '../tool/live_test_log.dart';

final _t0 = DateTime.utc(2026, 10, 1, 5);

LiveLedgerEntry _e(Duration after, String verdict) => LiveLedgerEntry(
      at: _t0.add(after),
      verdict: verdict,
      suites: 17,
      failures: verdict == 'red' ? 1 : 0,
      log: 'testlog/live/x',
    );

List<LiveLedgerEntry> _daily(int n, {String verdict = 'green'}) =>
    [for (var i = 0; i < n; i++) _e(Duration(days: i), verdict)];

void main() {
  group('woneprpd100 the standing bar', () {
    test('D100-01: ten daily green runs meet it; nine do not [1001]', () {
      expect(liveBarStatus(_daily(10)).met, isTrue);
      final nine = liveBarStatus(_daily(9));
      expect(nine.met, isFalse);
      expect(nine.counted, 9);
      expect(nine.sentence, contains('9 of 10'));
    });

    test('D100-02: a burst does not count — runs closer than the gap are '
        'passed over [1001]', () {
      // Twelve runs in four hours: the exact shape that tripped the limit.
      final burst = [
        for (var i = 0; i < 12; i++) _e(Duration(minutes: 20 * i), 'green')
      ];
      expect(liveBarStatus(burst).counted, 1);
    });

    test('D100-03: a red run ends the count and is named [1001]', () {
      final entries = [
        ..._daily(10),
        _e(const Duration(days: 10), 'red'),
        _e(const Duration(days: 11), 'green'),
      ];
      final status = liveBarStatus(entries);
      expect(status.counted, 1, reason: 'only the green after the red counts');
      expect(status.met, isFalse);
      expect(status.sentence, contains('since the red run'));
    });

    test('D100-04: a skipped run measured nothing — neither counts nor resets '
        '[1001]', () {
      final entries = [
        ..._daily(5),
        _e(const Duration(days: 5), 'skipped'),
        for (var i = 6; i < 11; i++) _e(Duration(days: i), 'green'),
      ];
      expect(liveBarStatus(entries).met, isTrue);
    });

    test('D100-05: a ledger row round-trips, and a torn row costs only itself '
        '[1001]', () {
      final e = _e(Duration.zero, 'green');
      final back = LiveLedgerEntry.fromLine(e.toLine())!;
      expect(back.at, e.at);
      expect(back.verdict, 'green');
      expect(back.suites, 17);
      expect(LiveLedgerEntry.fromLine('2026-10-01T05:00:00Z\tgre'), isNull);
      expect(LiveLedgerEntry.fromLine('x\tgreen\t1\t0\tlog'), isNull);
    });

    test('D100-06: --ledger refuses anything but one full run [1001]', () {
      for (final extra in [
        ['--scale'],
        ['--repeat', '2'],
        ['--name', 'X'],
        ['--file', 'test/woneprp5_github_storage_live_test.dart'],
      ]) {
        final r = Process.runSync(requireWebworkDartCli('run the live-test runner'),
            ['run', 'tool/run_live_tests.dart', '--ledger', ...extra]);
        expect(r.exitCode, 1, reason: 'with $extra');
        expect('${r.stderr}', contains('--ledger records the standing bar'),
            reason: 'with $extra');
      }
    });
  });
}
