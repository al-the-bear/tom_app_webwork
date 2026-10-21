/// wonecmps9 — the licence direction for the shared BSD-3 packages: nothing
/// under `tom_ai/basics`, `tom_ai/core` or `tom_ai/devops` declares or imports
/// `kdbx`, `appflowy_editor`, `tom_kdbx_store` or a Webwork package.
///
/// Against the real tree, where it holds, and against synthetic trees built to
/// cross it, including the anti-vacuity branch.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps9'));
  var counter = 0;

  String fixture(Map<String, String> files) {
    final root = p.join(scratch.path, 'seam${counter++}');
    final dir = Directory(root);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    for (final entry in files.entries) {
      final file = File(p.join(root, entry.key));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    return root;
  }

  const pkg = 'tom_ai/core/tom_core_thing';

  test('WONECMPS9-B1: the real tree holds', () {
    expect(auditSharedBsdPackages(workspaceRoot), isEmpty);
  });

  test('WONECMPS9-B2: negative control — a BSD package over BSD packages '
      'passes', () {
    final root = fixture({
      '$pkg/pubspec.yaml':
          'name: tom_core_thing\ndependencies:\n  tom_core_settings:\n'
          '    path: ../tom_core_settings\n',
      '$pkg/lib/a.dart':
          "import 'package:tom_core_settings/tom_core_settings.dart';\n",
    });
    expect(auditSharedBsdPackages(root), isEmpty);
  });

  test('WONECMPS9-B3: a tom_kdbx_store dependency, a kdbx import and a '
      'Webwork import each fire', () {
    final root = fixture({
      '$pkg/pubspec.yaml':
          'name: tom_core_thing\ndependencies:\n  tom_kdbx_store:\n'
          '    path: ../../xternal/tom_kdbx_store\n',
      '$pkg/lib/a.dart': "import 'package:kdbx/kdbx.dart';\n",
      '$pkg/lib/b.dart':
          "import 'package:tom_webwork_core/tom_webwork_core.dart';\n",
    });
    final messages = auditSharedBsdPackages(
      root,
    ).map((v) => v.message).join('\n');
    expect(messages, contains('declares tom_kdbx_store'));
    expect(messages, contains('imports package:kdbx'));
    expect(messages, contains('imports package:tom_webwork_core'));
  });

  test('WONECMPS9-B4: no shared package at all is a check that proved '
      'nothing', () {
    final root = fixture({'elsewhere/pubspec.yaml': 'name: x\n'});
    expect(
      auditSharedBsdPackages(root).single.message,
      contains('proved nothing'),
    );
  });
}
