/// woneprpd104 — every package's `example/` code compiles.
///
/// `tom_webwork_app/example/readme_example.dart` stopped compiling when
/// `webworkAnnotationStores` gained a required argument, and stayed broken
/// across three todos and several full ten-package runs. Nothing was looking:
/// `dart test`/`flutter test` do not analyze `example/`, and WONECODEPRPB4
/// compares the README's `## Example` with the example **as text** — a broken
/// example passes it as long as the README carries the same broken code.
///
/// So this analyzes them. The packages are DISCOVERED — every directory under
/// the repository root holding a `pubspec.yaml` and an `example/` — so a
/// package that gains an example is covered the day it does, and an empty
/// discovery fails rather than passing over nothing. Errors and warnings fail
/// (`dart analyze`'s own fatal set); infos are style, not breakage, and are
/// held by each package's ordinary analysis.
///
/// An example that legitimately cannot compile standalone goes in
/// [_cannotCompileStandalone] WITH its reason. None does today.
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_test_support/roots.dart';
import 'package:tom_test_support/dart_cli.dart';

/// Package name → why its example cannot be analyzed on its own.
const _cannotCompileStandalone = <String, String>{};

/// The most one analyzer run may take before the file gives up on it.
const _perPackage = Duration(minutes: 2);

/// Analyzer processes in flight at once: enough to overlap their start-up,
/// few enough not to starve the rest of the suite.
const _parallel = 4;

List<Directory> _packagesWithExamples(Directory root) => [
      for (final d in root.listSync().whereType<Directory>())
        if (File(p.join(d.path, 'pubspec.yaml')).existsSync() &&
            Directory(p.join(d.path, 'example')).existsSync())
          d,
    ]..sort((a, b) => a.path.compareTo(b.path));

Future<ProcessResult> _analyze(Directory package) => Process.run(
      requireTomDartCli('analyze the examples'),
      ['analyze', 'example'],
      workingDirectory: package.path,
    ).timeout(_perPackage);

void main() {
  final root = tomFindRepositoryRoot();
  final packages = _packagesWithExamples(root);

  test('D104-01: the discovery finds the examples [0930]', () {
    // Anti-vacuity: an empty list would make D104-02 pass having analyzed
    // nothing — a renamed root marker or a moved package tree looks exactly
    // like "every example compiles".
    expect(packages, isNotEmpty,
        reason: 'no package under ${root.path} has an example/ directory');
    for (final pkg in packages) {
      final dart = Directory(p.join(pkg.path, 'example'))
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      expect(dart, isNotEmpty,
          reason: '${p.basename(pkg.path)}/example holds no Dart file');
    }
    expect(
        _cannotCompileStandalone.keys
            .where((k) => !packages.any((d) => p.basename(d.path) == k)),
        isEmpty,
        reason: 'an exemption names a package with no example');
  });

  test('D104-02: every example compiles — no analyzer errors or warnings '
      '[0930]', () async {
    final broken = <String>[];
    final queue = [
      for (final pkg in packages)
        if (!_cannotCompileStandalone.containsKey(p.basename(pkg.path))) pkg,
    ];
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final pkg = queue.removeAt(0);
        final r = await _analyze(pkg);
        if (r.exitCode != 0) {
          final output = '${r.stdout}${r.stderr}'
              .split('\n')
              .where((l) => l.trim().isNotEmpty)
              .toList();
          // Diagnostics read ` - `; anything else (a crashed analysis
          // server, a resolution failure: an exit 4 with no diagnostic) is
          // shown as the output's tail, never dropped, so a failure always
          // carries its cause.
          final diagnostics = output.where((l) => l.contains(' - ')).take(8);
          final shown = diagnostics.isNotEmpty
              ? diagnostics
              : output.skip(output.length > 12 ? output.length - 12 : 0);
          broken.add('${p.basename(pkg.path)} (exit ${r.exitCode}):\n    '
              '${shown.join('\n    ')}');
        }
      }
    }

    await Future.wait([for (var i = 0; i < _parallel; i++) worker()]);
    expect(broken, isEmpty,
        reason: 'these examples do not compile. Fix the example — and the '
            'README `## Example` that WONECODEPRPB4 holds to it:\n'
            '${broken.join('\n')}');
  });
}
