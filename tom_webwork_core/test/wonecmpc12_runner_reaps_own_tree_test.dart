/// wonecmpc12 — the live runner reaps what its own child left behind, and
/// nothing else.
///
/// It used to reap every `flutter_tester` that *appeared* while a suite ran.
/// A full `tom_webwork_app` run measured beside a live run lost its hosts to
/// that reaper twice in five runs — a whole run ending in "did not complete",
/// and shells "crashed with SIGTERM". Now the runner reads its child's process
/// tree while the child runs and kills only what of that tree outlives it.
///
/// **Deadline.** Every process here is bounded by its own `sleep 30`; the
/// harness bound is twice that (seam TEST-DEADLINE).
@Timeout(Duration(seconds: 60))
@TestOn('!windows')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_test_support/process_tree.dart';

import '../tool/live_test_log.dart';

void main() {
  test('WONECMPC12-1: a process the child left behind is reaped; a process '
      'with the same name outside its tree is not', () async {
    // Another session's process, the same executable as the one the child
    // leaves behind.
    final foreign = await Process.start('sleep', ['30']);
    addTearDown(() => foreign.kill(ProcessSignal.sigkill));

    // The child starts a `sleep` in the background and exits at once, after
    // the runner's first read of its tree has seen it.
    final result = await runReapingOwnTree(
      'sh',
      ['-c', 'sleep 30 & echo "\$!"; sleep 3'],
      workingDirectory: Directory.current.path,
      environment: const {},
    );

    final leftBehind = int.parse(String.fromCharCodes(result.stdout).trim());
    expect(result.exitCode, 0);
    expect(result.reaped, [leftBehind]);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(aliveAmong([leftBehind]), isEmpty);
    expect(aliveAmong([foreign.pid]), {foreign.pid});
  });
}
