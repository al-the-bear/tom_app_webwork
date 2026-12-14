/// D33 §3.2's regeneration obligation for a composition root's committed
/// script-editor summaries, as a check both roots' suites run.
///
/// Held by a test because this project runs no CI: a stale bundle does not
/// fail loudly, it reports valid code as broken. The bundler is deterministic
/// (measured: byte-identical output on repeated runs), so a rebuild that
/// differs from what is committed is a real difference.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:tom_test_support/tom_test_support.dart';

/// The two committed bundle files every root carries, relative to its
/// `assets/summaries/`.
/// How long the bundler may take before the check calls it hung.
///
/// It builds the whole SDK summary. Measured on mbp (2026-11-09, Flutter
/// 3.47.9, load average about 190): 1 min 51 s with the check run alone, and
/// over 3 min inside a root's full parallel suite, where it competes with every
/// other test file — the bound the check had then, which it overran. Eight
/// minutes catches a hang and not a busy machine; a test file running the
/// check sets its own deadline to at least twice this.
const webworkScriptSummaryBuildBound = Duration(minutes: 8);

const webworkScriptSummaryFiles = [
  'sdk_summary.sum',
  'webwork-script/packages.sum',
];

/// Rebuilds the `webwork-script` scope from scratch with the bundler and
/// answers the committed files under [rootDirectory]`/assets/summaries/` that
/// differ from the fresh build — empty when everything is current.
///
/// [rootDirectory] is the composition root's package directory in
/// `app_webwork`; the analysis stub (in `tom_webwork_scripts`) and the bundler
/// are found in the libraries' repository, `tom_ai/modules_forge`.
Future<List<String>> staleWebworkScriptSummaries(String rootDirectory) async {
  final dart = requireTomDartCli('rebuild the script editor summaries');
  final root = Directory(rootDirectory).absolute.path;
  final libraries = p.join(root, '..', '..', 'tom_ai', 'modules_forge');
  final stub = p.normalize(
    p.join(libraries, 'tom_webwork_scripts', 'script_api'),
  );
  final bundler = p.normalize(
    p.join(
      libraries,
      'tom_dart_editor_bundler',
      'bin',
      'dart_editor_bundler.dart',
    ),
  );
  // A fresh clone has resolved neither: the bundler reads the stub's package
  // configuration, and `dart run` the bundler's.
  for (final package in [stub, p.dirname(p.dirname(bundler))]) {
    await _resolve(dart, package);
  }
  // In the workspace's scratch folder, never the system temporary one: the
  // bundler and the stub are found in the workspace, so it is there.
  final out = tomWorkspaceZtmp().createTempSync('webwork-summaries-');
  try {
    final config = File(p.join(out.path, 'buildkit.yaml'))
      ..writeAsStringSync('''
dart-editor-bundler:
  out-dir: out
  generated-helper: helper.g.dart
  sdk-summary: sdk_summary.sum
  bundles:
    - name: webwork-script
      packages:
        - $stub
      implicit-imports:
        - package:webwork/webwork.dart
      allowed-package-prefixes:
        - package:webwork/
''');
    final result = await Process.run(dart, [
      'run',
      bundler,
      '--config',
      config.path,
    ]).timeout(webworkScriptSummaryBuildBound);
    if (result.exitCode != 0) {
      throw StateError(
        'the bundler failed (exit ${result.exitCode}):\n'
        '${result.stdout}\n${result.stderr}',
      );
    }
    final stale = <String>[];
    for (final name in webworkScriptSummaryFiles) {
      final fresh = File(p.join(out.path, 'out', name)).readAsBytesSync();
      final committed = File(p.join(root, 'assets', 'summaries', name));
      if (!committed.existsSync() ||
          !_same(committed.readAsBytesSync(), fresh)) {
        stale.add(name);
      }
    }
    return stale;
  } finally {
    out.deleteSync(recursive: true);
  }
}

/// Runs `dart pub get` in [package] when it has no package configuration
/// yet; a resolved package is left as it is.
Future<void> _resolve(String dart, String package) async {
  if (File(
    p.join(package, '.dart_tool', 'package_config.json'),
  ).existsSync()) {
    return;
  }
  final result = await Process.run(dart, [
    'pub',
    'get',
  ], workingDirectory: package).timeout(webworkScriptSummaryBuildBound);
  if (result.exitCode != 0) {
    throw StateError(
      '`dart pub get` failed in $package (exit ${result.exitCode}):\n'
      '${result.stdout}\n${result.stderr}',
    );
  }
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
