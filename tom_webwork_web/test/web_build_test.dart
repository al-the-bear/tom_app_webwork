/// Does the browser root still compile for the browser?
///
/// This used to be a GitHub Actions workflow
/// (`app_webwork/.github/workflows/web-build.yaml`, `wonecodeprpc6`). It never
/// passed — not once, in twelve runs — and `wonecodeprpc19` found out why:
///
/// ```
/// Because tom_webwork_web depends on tom_github_api from path which doesn't
/// exist (could not find package tom_github_api at
/// "../../tom_ai/devops/tom_github_api"), version solving failed.
/// ```
///
/// The web root's dependency closure reaches `tom_basics` and `tom_forge`,
/// which are *different repositories*. A workflow in `tom_app_webwork` checks
/// out `tom_app_webwork`, so `pub get` cannot resolve and the job dies before
/// it compiles anything. That is not a bug in the workflow; it is the wrong
/// level for it. The workspace container is the only level at which every
/// sibling is present, and putting it there needs a credential the container
/// repository does not yet hold (see `wonecodeprpd20`).
///
/// Meanwhile the badge was red and five todos were closed saying
/// "`flutter build web --release` green in CI". A permanently-red workflow is
/// worse than none: it is a claim nobody checks, and it was believed.
///
/// So the guarantee lives here instead, in the suite that actually runs, which
/// is the same conclusion `wonecodeprpb7` reached for the Forge editors: an
/// opt-in check in a repository with no working CI is a check that never runs.
///
/// **Why not `package:tom_web_build_probe`**, the shared probe
/// `wonecodeprpc18` extracted for exactly this. Because it lives in
/// `tom_forge`, and a dev dependency on it would add a fifth cross-repository
/// path edge to this package's closure — the class of edge that has just been
/// demonstrated to break a build the moment it is resolved anywhere but this
/// working copy. Four apps sharing one probe is worth a shared package; one app
/// is not worth a new cross-repo dependency.
@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' show tzDataDefaultFilename;

void main() {
  group('WONECODEPRPC19 the browser root compiles for the browser', () {
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    final flutter = flutterRoot == null
        ? null
        : '$flutterRoot/bin/${Platform.isWindows ? "flutter.bat" : "flutter"}';

    // Every skip names what would make it run. A skip reason that says only
    // "unavailable" is a test nobody ever turns back on.
    String? skipReason() {
      if (Platform.environment['TOM_SKIP_WEB_BUILD'] == '1') {
        return 'TOM_SKIP_WEB_BUILD=1 is set; unset it to measure the web build';
      }
      if (!Directory('web').existsSync()) {
        return 'no web/ scaffold in this package — run '
            '`flutter create --platforms=web .` here';
      }
      if (flutter == null || !File(flutter).existsSync()) {
        return 'FLUTTER_ROOT does not point at a flutter executable '
            '(${flutterRoot ?? 'unset'})';
      }
      return null;
    }

    final skip = skipReason();

    test('WONECODEPRPC19-01: flutter build web --release succeeds [0803]', () async {
      // The real application, not core's dart2js-linkability guard. That guard
      // (`wonecodeprpb3`) stops at `tom_webwork_core`'s default entry point; the
      // shell pulls in `appflowy_editor`, `pluto_grid` and `table_calendar`, and
      // a content view that stops linking for the browser is invisible to
      // anything that stops at core. This is the finding-detector the root
      // exists to be.
      final result = await Process.run(flutter!, const [
        'build',
        'web',
        '--release',
      ], workingDirectory: Directory.current.absolute.path);

      expect(
        result.exitCode,
        0,
        reason:
            'flutter build web failed for tom_webwork_web, so constraint 2 '
            "— web as a supported platform — no longer holds for the product "
            'rather than merely for core. The compiler names the offending '
            'library and the import chain that reached it, which is the entire '
            'diagnostic value.\n'
            'stdout:\n${result.stdout}\nstderr:\n${result.stderr}',
      );

      // Anti-vacuity: a zero exit code from a command that silently did nothing
      // would pass the assertion above.
      expect(
        File('build/web/main.dart.js').existsSync(),
        isTrue,
        reason:
            'flutter build web reported success but produced no '
            'main.dart.js — the build did not actually compile anything',
      );

      // webtzdb1: the time-zone database the browser fetches at startup
      // (`packages/timezone/data/<tzDataDefaultFilename>`, relative to the
      // page) is in the built page, copied from web/.
      final database = File(
        'build/web/packages/timezone/data/$tzDataDefaultFilename',
      );
      expect(
        database.existsSync() && database.lengthSync() > 0,
        isTrue,
        reason:
            'the built page carries no time-zone database at '
            '${database.path}: startup would fail to set the reader\'s zone '
            '(test/webtzdb1_timezone_database_test.dart names the copy)',
      );
    }, skip: skip);
  });
}
