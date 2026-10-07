/// The command that runs the unreferenced-export audit (woneqrc9): every
/// public symbol a `tom_webwork_*` package exports from `lib/` that no other
/// `lib/` or `bin/` file in the workspace names, unless it is a declared test
/// seam (`@visibleForTesting`) a test uses. The rules and the allowlist
/// are in `unreferenced_exports.dart`, the one library this command and
/// `test/woneqrc9_unreferenced_exports_test.dart` share.
///
/// ```bash
/// dart run tool/check_unreferenced_exports.dart          # from tom_webwork_core
/// dart run tool/check_unreferenced_exports.dart --quiet  # findings only
/// ```
///
/// Exit code 0 = every exported symbol is named by a consumer or excused with
/// a reason; 1 = at least one is not, or an allowlist entry is stale; 2 = the
/// scan checked nothing, so it proved nothing.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'package_seams.dart' show resolveWebworkRoot, resolveWorkspaceRoot;
import 'unreferenced_exports.dart';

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

  final report = auditUnreferencedExports(
    webworkRoot: webworkRoot,
    workspaceRoot: workspaceRoot,
  );

  if (report.symbolsChecked == 0) {
    stderr.writeln('NOT MEASURED: no exported symbol was found under '
        '$webworkRoot, so the audit proved nothing.');
    exit(2);
  }

  String? package;
  for (final finding in report.unreferenced) {
    if (finding.symbol.package != package) {
      package = finding.symbol.package;
      stdout.writeln('FAIL  $package');
    }
    final where = p.relative(finding.symbol.file, from: webworkRoot);
    stdout.writeln('        $where:${finding.symbol.line}  '
        '${finding.symbol.symbol} (${finding.symbol.kind}) — '
        '${finding.verdict}');
  }
  for (final entry in report.stale) {
    stdout.writeln('STALE allowlist entry: ${entry.package} ${entry.symbol} — '
        'no longer unreferenced, or no longer exists. Remove it.');
  }
  if (!quiet) {
    for (final (entry, finding) in report.allowed) {
      stdout.writeln('allow ${entry.package} ${entry.symbol} '
          '(${finding.namedByTests ? 'tests only' : 'nowhere'}): '
          '${entry.reason}');
    }
  }

  final failed = report.unreferenced.length + report.stale.length;
  if (failed > 0) {
    stderr.writeln('\n${report.unreferenced.length} unreferenced export(s), '
        '${report.stale.length} stale allowlist entr${report.stale.length == 1 ? 'y' : 'ies'} '
        '(${report.symbolsChecked} symbols checked against '
        '${report.consumerFiles} consumer files).');
    exit(1);
  }
  if (!quiet) {
    stdout.writeln('\nEvery exported symbol is referenced: '
        '${report.symbolsChecked} checked against ${report.consumerFiles} '
        'consumer files; ${report.testSeams} declared test seam(s) '
        '(@visibleForTesting, named by a test), ${report.allowed.length} '
        'allowlisted with a reason.');
  }
}
