/// What the README example prints, asserted.
///
/// `wonecodeprpb4_package_readme_test.dart` holds the README's fences to
/// `example/readme_example.dart` verbatim, and the analyzer holds that file to
/// the API. Neither shows that the example produces what its trailing comments
/// say it produces. This does: it runs the example's own `main()` and asserts
/// the lines. The expectations are written here rather than parsed out of the
/// comments, so the test states a claim of its own and does not agree with the
/// example by construction.
library;

import 'dart:async';

import 'package:test/test.dart';

import '../example/readme_example.dart' as example;

/// Runs [body] and returns every line it printed, in order.
///
/// A zone rather than a subprocess: the point is the values, and a subprocess
/// re-resolves the package to learn them.
Future<List<String>> _printed(FutureOr<void> Function() body) async {
  final lines = <String>[];
  await runZoned(
    () async => body(),
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => lines.addAll(line.split('\n')),
    ),
  );
  return lines;
}

void main() {
  test('WONECODEPRPD11-1: the core example saves one file per section plus '
      'the manifest, and loads the headline back', () async {
    expect(await _printed(example.main), [
      '[handbook--00000000.webwork.yaml, webwork.yaml]',
      'Handbook',
    ]);
  });
}
