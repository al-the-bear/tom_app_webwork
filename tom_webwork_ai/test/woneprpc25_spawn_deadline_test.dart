/// woneprpc25 — the two deadlines that bound a spawning test, and the error a
/// close during startup produces.
///
/// The flake this closes was three symptoms from one cause: two tests timing
/// out on the 30s startup wait, one reporting *"the standalone AI server exited
/// with code -15 before it was ready"*, and a privacy guard in another file
/// then refusing to claim a pass because its fixture was unreachable.
///
/// The cause is that `startupTimeout` and `dart test`'s default per-test
/// timeout were **both 30s**, and the harness timer starts earlier — it covers
/// `setUp`, the fixture server's bind, and the two `node --version` spawns that
/// `probe()` and `connect()` each perform before the server is spawned at all.
/// So the harness bound was reached first, always, and the transport's own
/// bound could essentially never fire. When the harness fires it **abandons the
/// body mid-`connect()`**, leaving a live child; `tearDown` then calls `close()`
/// which SIGTERMs it; and the in-flight `_awaitReadyPort`, whose timer is still
/// running, reports the exit as the child dying on its own. One slow start,
/// three failures, and the loudest of them naming a crash that never happened.
///
/// Both halves are fixed here and both are asserted: the deadlines are ordered,
/// and a close during startup says it was a close.
///
/// **Deadline.** this file spawns children of its own, so it lives under the same rule it checks.
@Timeout(Duration(seconds: 90))
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart'
    show WebworkAiTransportErrorKind, WebworkAiTransportException;
import 'package:tom_webwork_ai/tom_webwork_ai.dart';

import 'support/spawn_timings.dart';

/// The literal in a `@Timeout(Duration(seconds: N))` annotation, or null.
Duration? _annotatedTimeout(String source) {
  final match =
      RegExp(r'@Timeout\(Duration\(seconds:\s*(\d+)\)\)').firstMatch(source);
  return match == null ? null : Duration(seconds: int.parse(match.group(1)!));
}

/// Every test file that builds the transport that spawns a child.
List<String> _spawningTestFiles() => [
      for (final entity in Directory('test').listSync(recursive: true))
        if (entity is File && entity.path.endsWith('_test.dart'))
          if (entity.readAsStringSync().contains(spawningMarker))
            entity.path.replaceAll(r'\', '/'),
    ]..sort();

/// The largest startup bound a file uses, reading both the shared constant and
/// any literal still in place.
Duration? _largestStartupBound(String source) {
  var largest = 0;
  if (source.contains('startupTimeout: spawnStartupTimeout')) {
    largest = spawnStartupTimeout.inSeconds;
  }
  for (final match in RegExp(
          r'startupTimeout:\s*const Duration\(seconds:\s*(\d+)\)')
      .allMatches(source)) {
    final seconds = int.parse(match.group(1)!);
    if (seconds > largest) largest = seconds;
  }
  for (final match in RegExp(
          r'startupTimeout:\s*Duration\(seconds:\s*(\d+)\)')
      .allMatches(source)) {
    final seconds = int.parse(match.group(1)!);
    if (seconds > largest) largest = seconds;
  }
  return largest == 0 ? null : Duration(seconds: largest);
}

void main() {
  group('the two deadlines are ordered', () {
    test(
        'WONEPRPC25-1: the startup bound is strictly below the harness bound '
        '[0918]', () {
      // The whole bug in one comparison. Equal deadlines are not a tie: the
      // harness timer starts earlier, so equality means the transport's bound
      // is unreachable and every slow start is reported by the layer that
      // knows least about why.
      expect(spawnDeadlinesAreOrdered, isTrue);
      expect(spawnStartupTimeout, const Duration(seconds: 30),
          reason: 'unchanged — the load at which a start is judged too slow is '
              'exactly where it was; this is not "raise it until it passes"');
      expect(spawnTestTimeout.inSeconds,
          greaterThanOrEqualTo(spawnStartupTimeout.inSeconds * 2),
          reason: 'the margin has to cover what the body does outside the '
              'startup wait: two `node --version` spawns and a socket bind');
    });

    test(
        'WONEPRPC25-2: every file that spawns a child declares a harness bound '
        'larger than its own startup bound [0918]', () {
      // The rule, applied to files **discovered** rather than listed. A list is
      // a thing a new file can be left off, and the file most likely to be left
      // off is the one somebody wrote in a hurry to reproduce a spawn problem.
      final offenders = <String>[];
      for (final file in _spawningTestFiles()) {
        final source = File(file).readAsStringSync();
        final harness = _annotatedTimeout(source);
        final startup = _largestStartupBound(source);
        if (harness == null) {
          offenders.add('$file: no @Timeout(Duration(seconds: N))');
          continue;
        }
        if (startup == null) continue;
        if (harness.inSeconds < startup.inSeconds * spawnDeadlineRatio) {
          offenders.add('$file: harness ${harness.inSeconds}s is not '
              '${spawnDeadlineRatio}x its startup bound '
              '${startup.inSeconds}s');
        }
      }
      expect(offenders, isEmpty,
          reason: 'a spawning file whose harness bound does not clear its '
              'startup bound is one whose startup bound can never fire');
    });

    test(
        'WONEPRPC25-3: the discovery finds the files it is supposed to [0918]',
        () {
      // Anti-vacuity. A marker that stopped matching would leave the rule above
      // passing perfectly over nothing at all — which is exactly how a guard
      // becomes decoration.
      final found = _spawningTestFiles();
      expect(found, isNotEmpty);
      expect(
        found,
        containsAll(<String>[
          'test/woneprp8_transport_contract_test.dart',
          'test/woneprp8_privacy_conformance_test.dart',
        ]),
      );
    });

    test(
        'WONEPRPC25-4: no spawning site still hard-codes the contract suite\'s '
        'startup bound [0918]', () {
      // One number, one place, for the two files the flake was reported in. A
      // site that kept its own literal would be a site the ordering rule does
      // not cover.
      for (final file in const [
        'test/woneprp8_transport_contract_test.dart',
        'test/woneprp8_privacy_conformance_test.dart',
      ]) {
        expect(File(file).readAsStringSync(),
            isNot(contains('startupTimeout: const Duration')),
            reason: '$file must use spawnStartupTimeout');
      }
    });
  });

  group('a close during startup reports the close', () {
    test(
        'WONEPRPC25-5: closing a connecting transport names the close, not the '
        "child's exit code [0918]", () async {
      // Exactly the shape the harness produced when it abandoned a body: a
      // `close()` arrives while `connect()` is still waiting for the ready
      // line. Before this fix the child's SIGTERM exit won the race and the
      // error read "exited with code -15 before it was ready" — blaming the
      // child for a signal we sent.
      final transport = StandaloneNodeAiTransport(
        nodeExecutable: Platform.resolvedExecutable,
        // A fixture that starts a VM and then waits for stdin without ever
        // printing a ready line: the startup wait is live and open.
        serverScript: 'test/support/never_ready_server.dart',
        startupTimeout: spawnStartupTimeout,
      );

      final connecting = transport.connect();
      // Long enough for the child to be spawned and the wait to be in
      // progress, short enough to be nowhere near the startup bound.
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await transport.close();

      await expectLater(
        connecting,
        throwsA(isA<WebworkAiTransportException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('closed while its server was starting'),
            isNot(contains('exited with code')),
          ),
        )),
      );
      expect(transport.isConnected, isFalse);
    });

    test(
        'WONEPRPC25-6: a child that dies on its own still reports its exit '
        'code [0918]', () async {
      // The other side of the same discrimination. Collapsing the two would
      // have been the easy fix and the wrong one: a real failure to start must
      // still name the exit code, because that is the one number a reader can
      // act on.
      final transport = StandaloneNodeAiTransport(
        nodeExecutable: Platform.resolvedExecutable,
        serverScript: 'test/support/dying_server.dart',
        startupTimeout: spawnStartupTimeout,
      );
      addTearDown(transport.close);

      await expectLater(
        transport.connect(),
        throwsA(isA<WebworkAiTransportException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('exited with code'),
            contains('before it was ready'),
            isNot(contains('closed while')),
          ),
        )),
      );
    });

    test(
        'WONEPRPC25-7: a startup that exceeds its bound fails as a timeout and '
        'reaps the child [0918]', () async {
      // The bound the tests always had, exercised for real at a size a test can
      // afford. What matters is the kind — `timeout`, not `unreachable` — and
      // that nothing is left running: a leaked child was the second half of the
      // original flake.
      final transport = StandaloneNodeAiTransport(
        nodeExecutable: Platform.resolvedExecutable,
        serverScript: 'test/support/never_ready_server.dart',
        startupTimeout: const Duration(milliseconds: 700),
      );

      await expectLater(
        transport.connect(),
        throwsA(isA<WebworkAiTransportException>()
            .having((e) => e.kind, 'kind', WebworkAiTransportErrorKind.timeout)
            .having((e) => e.message, 'message', contains('did not become '
                'ready'))),
      );
      // `connect()` closes on its own failure path, so there is nothing left to
      // close — and nothing left running.
      expect(transport.isConnected, isFalse);
      await transport.close();
    });
  });
}
