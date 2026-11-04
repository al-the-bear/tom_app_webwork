/// wonecmpc33 — the release packaging both desktop roots run
/// (`packaging.dart`): the arguments it takes, and where it finds a build's
/// executable directory on each platform. That a plain build is refused and
/// a packaged one passes is each root's own release-gate test, run through
/// its `tool/package_app.dart`.
///
/// **Deadline.** The packaging can start `flutter build`; these cases stop
/// before it does, and the file states its bound all the same (seam
/// TEST-DEADLINE).
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_test_support/roots.dart';
import 'package:tom_webwork_ai/packaging.dart';

void main() {
  late Directory app;

  setUp(() => app = tomWorkspaceZtmp().createTempSync('wonecmpc33_packaging_'));
  tearDown(() => app.deleteSync(recursive: true));

  test('WONECMPC33-P1: an unknown platform and a cross-build are usage '
      'errors; --help is not an error', () async {
    final err = StringBuffer();
    final out = StringBuffer();
    expect(await webworkPackageDesktopApp(['ios'],
        appDirectory: app.path, out: out, err: err), 2);
    expect('$err', contains('Unknown platform "ios"'));
    final other = webworkDesktopPlatforms
        .firstWhere((p) => p != Platform.operatingSystem);
    expect(await webworkPackageDesktopApp([other],
        appDirectory: app.path, out: out, err: err), 2);
    expect('$err', contains('Cross-building is not supported'));
    expect(await webworkPackageDesktopApp(['--help'],
        appDirectory: app.path, out: out, err: err), 0);
    expect('$out', contains(webworkPackageAppUsage));
  });

  test('WONECMPC33-P2: --verify without a build says so and fails, a flag '
      'in first position is not a platform', () async {
    final err = StringBuffer();
    expect(await webworkPackageDesktopApp(['--verify'],
        appDirectory: app.path, out: StringBuffer(), err: err), 1);
    expect('$err', contains('No release build found'));
  });

  test('WONECMPC33-P3: the executable directory of each platform\'s build '
      'layout, under the application named', () {
    final sep = Platform.pathSeparator;
    expect(webworkExecutableDirFor('macos', appDirectory: app.path), isNull);
    final products = Directory([app.path, 'build', 'macos', 'Build',
        'Products', 'Release', 'Webforge.app', 'Contents', 'MacOS']
        .join(sep))..createSync(recursive: true);
    expect(webworkExecutableDirFor('macos', appDirectory: app.path),
        products.path);
    final linux = Directory([app.path, 'build', 'linux', 'arm64', 'release',
        'bundle'].join(sep))..createSync(recursive: true);
    expect(webworkExecutableDirFor('linux', appDirectory: app.path), linux.path);
    final windows = Directory([app.path, 'build', 'windows', 'x64', 'runner',
        'Release'].join(sep))..createSync(recursive: true);
    expect(webworkExecutableDirFor('windows', appDirectory: app.path),
        windows.path);
  });
}
