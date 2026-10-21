/// The command that audits the thirty-three package-boundary seams
/// (woneprpb16, woneprpb27, woneprpb30, woneprpc8, woneprpc13, woneqr34,
/// woneqr56, woneqr58, wonecmps4, wonecmps5). The seams are [seamAudits], the one list this command
/// and the test suite share.
///
/// D12 §8 requires the licence direction to be enforced mechanically rather
/// than by convention, so it needs a command with an exit code — a test suite
/// is the right place for a developer to meet a violation, but not the right
/// thing for a build to gate on. The other seven seams ride along, because the
/// audit is one pass and splitting it would mean several commands that drift.
///
/// ```bash
/// dart run tool/check_package_seams.dart          # from tom_webwork_core
/// dart run tool/check_package_seams.dart --quiet  # violations only
/// ```
///
/// Exit code 0 = every seam holds; 1 = at least one boundary is crossed.
library;

import 'dart:io';

import 'package_seams.dart';

void main(List<String> arguments) {
  final quiet = arguments.contains('--quiet');
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);

  if (!quiet) {
    stdout
      ..writeln('webwork root:   $webworkRoot')
      ..writeln('workspace root: $workspaceRoot')
      ..writeln();
  }

  final seams = <String, List<SeamViolation>>{
    for (final audit in seamAudits)
      audit.label: audit.run(webworkRoot, workspaceRoot),
  };

  var failed = 0;
  for (final entry in seams.entries) {
    failed += entry.value.length;
    if (entry.value.isEmpty) {
      if (!quiet) stdout.writeln('ok    ${entry.key}');
      continue;
    }
    stdout.writeln('FAIL  ${entry.key}');
    for (final violation in entry.value) {
      stdout.writeln('        ${violation.message}');
    }
  }

  if (failed > 0) {
    stderr.writeln('\n$failed package-boundary violation(s).');
    exit(1);
  }
  if (!quiet) stdout.writeln('\nAll thirty-three package boundaries hold.');
}
