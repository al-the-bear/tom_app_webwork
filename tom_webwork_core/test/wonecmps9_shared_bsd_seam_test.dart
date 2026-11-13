/// wonecmps9 — the direction for the shared BSD-3 packages: nothing under
/// `tom_ai/basics`, `tom_ai/core`, `tom_ai/core_extension`, `tom_ai/d4rt`,
/// `tom_ai/devops`, `tom_ai/modules` or `tom_worktracker` declares or imports
/// a copyleft package (`kdbx`, its retired fork `tom_kdbx`, `appflowy_editor`)
/// or a Webwork package. `tom_kdbx_store` is BSD-3 over `tom_kpasslib` (MIT)
/// and may be used (kpass3).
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

  test('WONECMPS9-B6: every listed tree exists in the workspace, so a '
      'relocated repository fails here instead of dropping out of the walk',
      () {
    final missing = [
      for (final tree in sharedBsdTrees)
        if (!Directory(p.join(workspaceRoot, tree)).existsSync()) tree,
    ];
    expect(missing, isEmpty);
  });

  test('WONECMPS9-B2: negative control — a BSD package over BSD packages '
      'passes', () {
    final root = fixture({
      '$pkg/pubspec.yaml':
          'name: tom_core_thing\ndependencies:\n  tom_core_storage:\n'
          '    path: ../tom_core_storage\n',
      '$pkg/lib/a.dart':
          "import 'package:tom_core_storage/settings.dart';\n",
    });
    expect(auditSharedBsdPackages(root), isEmpty);
  });

  test('WONECMPS9-B3: a tom_kdbx dependency, a kdbx import and a '
      'Webwork import each fire [1113]', () {
    final root = fixture({
      '$pkg/pubspec.yaml':
          'name: tom_core_thing\ndependencies:\n  tom_kdbx:\n'
          '    path: ../../xternal/tom_kdbx\n',
      '$pkg/lib/a.dart': "import 'package:kdbx/kdbx.dart';\n",
      '$pkg/lib/b.dart':
          "import 'package:tom_webwork_core/tom_webwork_core.dart';\n",
    });
    final messages = auditSharedBsdPackages(
      root,
    ).map((v) => v.message).join('\n');
    expect(messages, contains('declares tom_kdbx,'));
    expect(messages, contains('imports package:kdbx'));
    expect(messages, contains('imports package:tom_webwork_core'));
  });

  test('KPASS3-B7: tom_kdbx_store is BSD-3 and a shared package may use it '
      '[1113]', () {
    final root = fixture({
      '$pkg/pubspec.yaml':
          'name: tom_core_thing\ndependencies:\n  tom_kdbx_store:\n'
          '    path: ../../kdbx_store\n',
      '$pkg/lib/a.dart':
          "import 'package:tom_kdbx_store/tom_kdbx_store.dart';\n",
    });
    expect(auditSharedBsdPackages(root), isEmpty);
  });

  test('WONECMPS9-B5: the script worker, the todo model and Worktracker are '
      'shared BSD '
      'homes too', () {
    final root = fixture({
      'tom_ai/d4rt/tom_d4rt_host/pubspec.yaml':
          'name: tom_d4rt_host\ndependencies:\n  kdbx: ^2.4.0\n',
      'tom_worktracker/tom_worktracker_core/lib/a.dart':
          "import 'package:appflowy_editor/appflowy_editor.dart';\n",
      'tom_worktracker/tom_worktracker_core/pubspec.yaml':
          'name: tom_worktracker_core\n',
      'tom_ai/modules/tom_todo_model/pubspec.yaml':
          'name: tom_todo_model\ndependencies:\n  tom_webwork_core: any\n',
    });
    final messages = auditSharedBsdPackages(
      root,
    ).map((v) => v.message).join('\n');
    expect(messages, contains('tom_d4rt_host declares kdbx'));
    expect(messages, contains('tom_todo_model declares tom_webwork_core'));
    expect(
      messages,
      contains(
        'tom_worktracker_core/lib imports '
        'package:appflowy_editor',
      ),
    );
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
