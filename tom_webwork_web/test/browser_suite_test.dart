/// Runs the browser-only tests, so that they run at all.
///
/// `test/browser/` carries `@TestOn('browser')` files. An ordinary
/// `flutter test` **skips** them silently — which would make them the same
/// defect they exist to fix: a durability guarantee that nothing checks. So the
/// package's own suite drives them on Chrome and fails if they do not pass.
///
/// This is the pattern `web_build_test.dart` already established here, for the
/// same reason it gave: an opt-in check in a repository with no working CI is a
/// check that never runs. The cost is one Chrome compile per suite run, which
/// is the price of the only place `TomIndexedDbBundleMedium` is ever
/// executed.
@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('WONEPRPC117 the browser-only suite runs', () {
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    final flutter = flutterRoot == null
        ? null
        : '$flutterRoot/bin/${Platform.isWindows ? "flutter.bat" : "flutter"}';

    // Every skip names what would make it run.
    String? skipReason() {
      if (Platform.environment['TOM_SKIP_BROWSER_TESTS'] == '1') {
        return 'TOM_SKIP_BROWSER_TESTS=1 is set; unset it to exercise '
            'IndexedDB in a real browser';
      }
      if (flutter == null || !File(flutter).existsSync()) {
        return 'FLUTTER_ROOT does not point at a flutter executable '
            '(${flutterRoot ?? 'unset'})';
      }
      if (!Directory('test/browser').existsSync()) {
        return 'no test/browser directory in this package';
      }
      return null;
    }

    final skip = skipReason();

    test('WONEPRPC117-D1: test/browser passes on Chrome [0923]', () async {
      // `--platform chrome` is what selects the browser halves (the download,
      // the sign-in state, `tom_core_storage`'s IndexedDB medium) over the
      // stubs. On the VM the same files would run against a
      // `TomMemoryBundleMedium` and prove nothing about durability, which is why
      // they are `@TestOn('browser')` and why this driver exists.
      final result = await Process.run(
        flutter!,
        const ['test', '--platform', 'chrome', 'test/browser'],
        workingDirectory: Directory.current.absolute.path,
      );

      expect(
        result.exitCode,
        0,
        reason: 'the browser-only suite failed. It is the only place the '
            'two browser halves are executed rather than compiled: '
            '`TomIndexedDbBundleMedium`, on which the D3 §4 journal\'s '
            'durability rests, and the export\'s download.\n'
            'stdout:\n${result.stdout}\nstderr:\n${result.stderr}',
      );

      // Anti-vacuity: `flutter test` over a directory whose files were all
      // skipped exits 0 and asserts nothing. The run must say it ran something.
      expect(
        '${result.stdout}',
        contains('All tests passed'),
        reason: 'the Chrome run exited 0 without reporting a passing suite, '
            'which is what a fully-skipped directory looks like',
      );
    }, skip: skip);
  });
}
