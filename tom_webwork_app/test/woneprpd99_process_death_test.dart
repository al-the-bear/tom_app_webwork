/// woneprpd99 — what kills the live suites' test run without a word, kept
/// reproducible on demand.
///
/// Twice in twelve live runs the `tom_webwork_app` section stopped mid-test:
/// no `[E]`, no assertion, nothing on stderr, and a `flutter_tester` left
/// running for the runner to reap. These three cases reproduce each candidate
/// under a child `flutter test`, captured the way `run_live_tests` captures it,
/// and pin which of them has that signature:
///
/// - **SIGKILL to the tool** — stdout stops mid-test, stderr is empty, and the
///   test host OUTLIVES the tool. This is the observed failure, exactly, and it
///   is not something a suite does: SIGKILL cannot be caught and is delivered
///   from outside the test tree.
/// - **SIGTERM to the tool** — prints a failure. Not silent.
/// - **an error in the root zone inside `runAsync`** — the in-suite cause the
///   todo suspected first — fails with a message and leaks nothing.
///
/// A late unawaited error, a `runAsync` body still in flight at teardown and
/// the tester calling `exit` were measured the same way on 2026-09-30 and all
/// fail legibly (or pass) without leaking a host; they are not repeated here.
/// The runner's side — naming the signal instead of "may have died" — is
/// `describeProcessDeath` in `tom_webwork_core/tool/live_test_log.dart`.
@Timeout(Duration(minutes: 6))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The longest this file waits for one child `flutter test` to settle.
const _childDeadline = Duration(seconds: 90);

void main() {
  late final String flutter = _resolveFlutter();

  /// Runs the probe under `flutter test` in [mode]; when [signal] is given,
  /// sends it to the tool once the probe's test has started.
  Future<_Outcome> probe(String mode, {ProcessSignal? signal}) async {
    final before = _testers();
    final child = await Process.start(
      flutter,
      ['test', 'test/fixtures/woneprpd99_host_probe.dart', '--reporter',
          'expanded'],
      environment: {'D99_MODE': mode},
    );
    final out = <int>[], err = <int>[];
    final outDone = child.stdout.listen(out.addAll).asFuture<void>();
    final errDone = child.stderr.listen(err.addAll).asFuture<void>();
    if (signal != null) {
      final deadline = DateTime.now().add(_childDeadline);
      while (!utf8.decode(out, allowMalformed: true).contains('P1:')) {
        if (DateTime.now().isAfter(deadline)) {
          child.kill(ProcessSignal.sigkill);
          fail('the probe never started its test');
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      // Into the test body, so the host is busy when the tool goes.
      await Future<void>.delayed(const Duration(seconds: 2));
      Process.killPid(child.pid, signal);
    }
    final code = await child.exitCode.timeout(_childDeadline);
    await Future.wait([outDone, errDone]).timeout(const Duration(seconds: 10),
        onTimeout: () => const []);
    // A host left behind is the evidence, and then the mess: reap it.
    await Future<void>.delayed(const Duration(seconds: 1));
    final leaked = _testers().difference(before);
    for (final pid in leaked) {
      Process.killPid(pid, ProcessSignal.sigkill);
    }
    return _Outcome(
      exitCode: code,
      stdout: utf8.decode(out, allowMalformed: true),
      stderr: utf8.decode(err, allowMalformed: true),
      leakedHosts: leaked.length,
    );
  }

  test(
      'D99-01: SIGKILL to the tool is the silent death — stdout stops '
      'mid-test, stderr is empty, and the host outlives the tool [0930]',
      () async {
    final o = await probe('hang', signal: ProcessSignal.sigkill);
    expect(o.exitCode, -9);
    expect(o.stdout, contains('P1: the probe'));
    expect(o.stdout, isNot(contains('[E]')),
        reason: 'the reporter wrote no failure block — the observed shape');
    expect(o.stdout, isNot(contains('tests failed')));
    expect(o.stderr.trim(), isEmpty, reason: 'nothing on stderr either');
    expect(o.leakedHosts, greaterThanOrEqualTo(1),
        reason: 'the flutter_tester outlived the tool — what the runner\'s '
            'reaper found in the 2026-09-22 run');
  }, skip: Platform.isWindows ? 'POSIX signals' : null);

  test('D99-02: SIGTERM to the tool is NOT silent [0930]', () async {
    final o = await probe('hang', signal: ProcessSignal.sigterm);
    expect('${o.stdout}${o.stderr}', contains('[E]'),
        reason: 'a terminated tool still reports the test it abandoned');
    expect(o.leakedHosts, 0);
  }, skip: Platform.isWindows ? 'POSIX signals' : null);

  test(
      'D99-03: an error raised outside the test zone inside runAsync fails '
      'with a message and kills nothing [0930]', () async {
    final o = await probe('rootzone');
    expect(o.exitCode, isNot(0));
    expect(o.stdout, contains('[E]'));
    expect(o.leakedHosts, 0);
  });
}

class _Outcome {
  final int exitCode;
  final String stdout;
  final String stderr;
  final int leakedHosts;
  const _Outcome({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    required this.leakedHosts,
  });
}

Set<int> _testers() {
  final r = Process.runSync('pgrep', ['-f', 'flutter_tester']);
  if (r.exitCode != 0) return const {};
  return {
    for (final line in (r.stdout as String).split('\n'))
      if (int.tryParse(line.trim()) != null) int.parse(line.trim()),
  };
}

String _resolveFlutter() {
  final which = Platform.isWindows ? 'where' : 'which';
  final found = Process.runSync(which, ['flutter'], runInShell: false);
  final path = (found.stdout as String).trim().split('\n').first.trim();
  if (found.exitCode == 0 && path.isNotEmpty) return path;
  throw StateError('No `flutter` on PATH; this file spawns `flutter test`.');
}
