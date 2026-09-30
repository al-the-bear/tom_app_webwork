/// The shared Dart CLI resolver (`dart_cli.dart`).
///
/// Moved here from `tom_webwork_core`'s web-safety suite (woneprpc98), with
/// its tests, when a third package needed it (woneprpd121).
///
/// **Deadline.** `webworkDartCli` may ask the PATH, which spawns `which`, so
/// this file states its own harness bound (seam TEST-DEADLINE).
@Timeout(Duration(seconds: 30))
library;

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_webwork_testkit/dart_cli.dart';

void main() {
  group('WONECODEPRPC98 the Dart CLI is located, not assumed', () {
    test('WONECODEPRPC98-1: under `dart test` the runner is the CLI, and '
        'nothing is spawned [0922]', () {
      var asked = false;
      expect(
        webworkDartFrom('/sdk/bin/dart', () {
          asked = true;
          return '/elsewhere/dart';
        }),
        '/sdk/bin/dart',
      );
      expect(
        asked,
        isFalse,
        reason:
            'the PATH was consulted although the runner was already the '
            'Dart CLI',
      );
    });

    test('WONECODEPRPC98-2: under another runner the PATH answers [0922]', () {
      expect(
        webworkDartFrom(
          '/flutter/cache/artifacts/engine/x/flutter_tester',
          () => '/sdk/bin/dart',
        ),
        '/sdk/bin/dart',
      );
    });

    test('WONECODEPRPC98-3: with no Dart CLI anywhere the answer is null, not '
        'the runner [0922]', () {
      expect(webworkDartFrom('/flutter/x/flutter_tester', () => null), isNull);
      expect(
        webworkDartFrom('/flutter/x/flutter_tester', () => ''),
        isNull,
        reason: 'an empty `which` result is a miss, not a path',
      );
    });

    test('WONECODEPRPC98-5: this machine resolves one [0922]', () {
      final dart = webworkDartCli();
      expect(dart, isNotNull);
      expect(p.basenameWithoutExtension(dart!), 'dart');
    });

    test('WONEPRPD121-1: a missing CLI fails naming the runner and the remedy '
        '[0930]', () {
      final reason = webworkMissingDartReason('stand in for Node');
      expect(
        reason,
        contains('stand in for Node'),
        reason: 'which test needed it',
      );
      expect(reason, contains('dart test'), reason: 'the remedy');
      expect(
        reason,
        contains('flutter_tester'),
        reason: 'the runner that is not a Dart CLI, named',
      );
    });
  });
}
