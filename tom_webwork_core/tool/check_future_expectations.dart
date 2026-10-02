/// The command that finds an `expect` handed an un-awaited Future, in every
/// `tom_webwork_*` package's suites.
///
/// The suite runs the same scan (`woneprpd160_future_expectations_test`); this
/// is for running it alone, after a signature turned from synchronous to
/// asynchronous and before running fourteen suites to find out where.
///
/// ```bash
/// dart run tool/check_future_expectations.dart   # from tom_webwork_core
/// ```
///
/// Exit code 0 = no finding; 1 = at least one; 2 = a package's suite did not
/// resolve, so it was not measured.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'future_expectations.dart';
import 'package_seams.dart' show resolveWebworkRoot;

Future<void> main() async {
  final roots = webworkPackageRoots(resolveWebworkRoot(Directory.current.path));
  final report = await findFutureExpectations(
    roots,
    excluding: const ['test/fixtures/future_expectations/'],
  );
  final unmeasured = [
    for (final root in roots)
      if ((report.filesByRoot[root] ?? 0) > 0 &&
          (report.expectsByRoot[root] ?? 0) == 0)
        p.basename(root),
  ];
  for (final finding in report.findings) {
    stdout.writeln(finding);
  }
  for (final name in unmeasured) {
    stdout.writeln(
      'NOT MEASURED: $name — no expect resolved; run pub get there',
    );
  }
  stdout.writeln(
    '${report.findings.length} finding(s) in '
    '${report.filesByRoot.values.fold<int>(0, (a, b) => a + b)} file(s) '
    'across ${roots.length} package(s).',
  );
  exitCode = unmeasured.isNotEmpty ? 2 : (report.findings.isEmpty ? 0 : 1);
}
