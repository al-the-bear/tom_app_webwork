// intentionally-not-discovered: a fixture scanned by woneprpd160_future_expectations_test, never run
/// The shapes `tool/future_expectations.dart` must and must not report.
///
/// Not a test file — nothing runs it; `woneprpd160_future_expectations_test`
/// scans it. A line the check must report ends in `// REPORTED`, and the test
/// compares the two sets exactly, so a shape reported that should not be is
/// as much a failure as one missed.
library;

import 'dart:async';

import 'package:test/test.dart';

Future<List<int>> readBytes() async => [1];
Future<List<int>> pending() async => [];
FutureOr<int> maybe() => 1;

void main() {
  test('the shapes', () async {
    // The two that cost woneprpc120 its suite runs.
    expect(readBytes(), [1]); // REPORTED
    expect(pending(), isEmpty); // REPORTED
    expect(readBytes(), equals([1])); // REPORTED

    // Awaited, or handed to a matcher built for a Future.
    expect(await readBytes(), [1]);
    expect(readBytes(), completion([1]));
    expect(readBytes(), completes);
    await expectLater(readBytes(), completion(isNotEmpty));
    expect(Future<void>.error(StateError('x')), throwsStateError);

    // Asked about the Future itself.
    expect(readBytes(), isA<Future<List<int>>>());
    expect(readBytes(), isNotNull);

    // Deliberately maybe-synchronous.
    expect(maybe(), 1);
  });

  test('a synchronous body is the same hole', () {
    expect(readBytes(), [1]); // REPORTED
  });
}
