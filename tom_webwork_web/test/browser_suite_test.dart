/// Runs the browser-only tests, so that they run at all.
///
/// `test/browser/` carries `@TestOn('browser')` files, which an ordinary
/// `flutter test` skips silently. They are the only place the browser halves
/// are executed rather than compiled: `tom_core_storage`'s IndexedDB medium,
/// on which the D3 §4 journal's durability rests, the export's download and
/// the sign-in state. So the package's own suite drives them on Chrome
/// (`tom_test_support`'s `TomBrowserSuite`) and fails if they do not pass.
@Timeout(Duration(minutes: 10))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_test_support/tom_test_support.dart';

void main() {
  final suite = TomBrowserSuite();

  test('WONEPRPC117-D1: test/browser passes on Chrome [0923]', () async {
    final failure = TomBrowserSuite.failureOf(await suite.run());
    expect(failure, isNull, reason: failure);
  }, skip: suite.skipReason);
}
