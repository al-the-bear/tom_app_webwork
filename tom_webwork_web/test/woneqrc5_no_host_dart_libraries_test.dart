/// woneqrc5 — no library in the browser closure may be named `*host.dart`.
///
/// `flutter test --platform chrome` serves the test runner's own browser host
/// for **any** request whose path contains `host.dart.js`
/// (`flutter_tools/lib/src/test/flutter_web_platform.dart`,
/// `_handleStaticArtifact`). A library file named `script_host.dart` compiles
/// to `script_host.dart.js`, which that match catches: the harness runs a
/// second time in the module's place, the module defines nothing, and every
/// library that imports it reads `undefined` from it — in Chrome, at load,
/// with the test stuck at "loading" and no message in the runner's output.
/// Measured through DevTools on 2026-10-06, when the browser sign-in test
/// could not come up for `core/src/scripting/script_host.dart` (via
/// `ui/src/ai/audit_viewer.dart`). The two libraries in the closure were
/// renamed; this keeps a third from arriving.
///
/// The packages walked are the ones a browser test here can load: this root
/// and what it depends on in this repository.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_test_support/roots.dart';

/// The packages of the browser closure, each with the repository that holds
/// it (relative to the workspace): the libraries in tom_forge_modules, the
/// applications and their tooling in app_webwork.
const _packages = {
  'tom_webwork_core': 'tom_ai/modules_forge',
  'tom_webwork_ui': 'tom_ai/modules_forge',
  'tom_webwork_views': 'tom_ai/modules_forge',
  'tom_webwork_testkit': 'tom_ai/modules_forge',
  'tom_webwork_web': 'app_webwork',
};

void main() {
  test(
      'WONEQRC5-G1: no Dart library under lib/ in the browser closure ends in '
      'host.dart [1006]', () {
    final offenders = <String>[];
    var scanned = 0;
    final workspace = tomFindWorkspaceRoot()!.path;
    for (final MapEntry(key: package, value: repository) in _packages.entries) {
      final lib = Directory('$workspace/$repository/$package/lib');
      expect(lib.existsSync(), isTrue, reason: '${lib.path} must exist');
      for (final entity in lib.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        scanned++;
        if (entity.path.endsWith('host.dart')) offenders.add(entity.path);
      }
    }
    expect(scanned, greaterThan(100), reason: 'the walk saw the packages');
    expect(offenders, isEmpty,
        reason: 'flutter test --platform chrome serves its test host for any '
            'module path containing host.dart.js; rename these');
  });
}
