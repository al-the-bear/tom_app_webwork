/// The command that audits the forty-three package-boundary seams. The
/// seams are [seamAudits], the one list this command and the test suite
/// share; the engine that runs them is `package:tom_build_base/seams.dart`.
///
/// D12 §8 requires the dependency direction to be enforced mechanically rather
/// than by convention, so it needs a command with an exit code — a test suite
/// is the right place for a developer to meet a violation, but not the right
/// thing for a build to gate on. The other seams ride along, because the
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

import 'package:tom_build_base/seams.dart';

import 'package_seams.dart';

void main(List<String> arguments) {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  exitCode = runSeamAudits(
    audits: seamAudits,
    repositoryRoot: webworkRoot,
    workspaceRoot: resolveWorkspaceRoot(webworkRoot),
    holds: 'All forty-three package boundaries hold.',
    quiet: arguments.contains('--quiet'),
  );
}
