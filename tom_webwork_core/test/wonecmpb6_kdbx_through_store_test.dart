/// wonecmpb6 — KDBX-STORE: Webwork reaches KDBX only through
/// `tom_kdbx_store`. No package in the repository declares a KDBX library
/// (`tom_kpasslib`, upstream `kpasslib`, the retired `tom_kdbx` / `kdbx`), and
/// no file of one imports one, tests included.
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
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmpb6'));
  var counter = 0;

  /// A synthetic repository holding [files], with a `tom_webwork_core` that
  /// takes `tom_kdbx_store` unless [withStore] is false.
  String fixture(Map<String, String> files, {bool withStore = true}) {
    final root = p.join(scratch.path, 'seam${counter++}');
    final dir = Directory(root);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    final all = {
      'tom_webwork_core/pubspec.yaml': withStore
          ? 'name: tom_webwork_core\ndependencies:\n  tom_kdbx_store:\n'
                '    path: ../../tom_ai/kdbx_store\n'
          : 'name: tom_webwork_core\n',
      'tom_webwork_core/lib/a.dart':
          "import 'package:tom_kdbx_store/tom_kdbx_store.dart';\n",
      ...files,
    };
    for (final entry in all.entries) {
      final file = File(p.join(root, entry.key));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    return root;
  }

  String messages(String root) =>
      auditKdbxThroughStore(root).map((v) => v.message).join('\n');

  test('WONECMPB6-1: the real tree holds', () {
    expect(auditKdbxThroughStore(webworkRoot), isEmpty);
  });

  test('WONECMPB6-2: negative control — a package over tom_kdbx_store, and a '
      'test holding a kdbx import inside a string, pass', () {
    final root = fixture({
      'tom_webwork_core/test/a_test.dart':
          "import 'package:test/test.dart';\n\n"
          "const source = '''\n"
          "import 'package:tom_kpasslib/kpasslib.dart';\n"
          "''';\n",
      'tom_webwork_core/test/b_test.dart':
          "import 'package:tom_kdbx_store/testing.dart';\n",
    });
    expect(auditKdbxThroughStore(root), isEmpty);
  });

  test('WONECMPB6-3: a declaration in any section fires, in a nested example '
      'and in a package folder of its own too', () {
    final root = fixture({
      'tom_webwork_ui/pubspec.yaml':
          'name: tom_webwork_ui\ndependencies:\n  tom_kpasslib: ^1.1.2\n',
      'tom_webwork_app/pubspec.yaml':
          'name: tom_webwork_app\ndev_dependencies:\n  tom_kdbx: any\n',
      'tom_webwork_web/pubspec.yaml':
          'name: tom_webwork_web\ndependency_overrides:\n  tom_kpasslib:\n'
          '    path: ../../tom_ai/xternal/tom_kpasslib\n',
      'tom_webwork_forge/example/pubspec.yaml':
          'name: forge_example\ndependencies:\n  kpasslib: any\n',
      'shared/tom_widget_kit/pubspec.yaml':
          'name: tom_widget_kit\ndependencies:\n  tom_kdbx: any\n',
    });
    final text = messages(root);
    expect(text, contains('(tom_webwork_ui) declares tom_kpasslib'));
    expect(text, contains('(tom_webwork_app) declares tom_kdbx'));
    expect(text, contains('(tom_webwork_web) declares tom_kpasslib'));
    expect(text, contains('(forge_example) declares kpasslib'));
    expect(text, contains('(tom_widget_kit) declares tom_kdbx'));
  });

  test('WONECMPB6-4: an import or export in lib, test or tool fires', () {
    final root = fixture({
      'tom_webwork_core/lib/src/x.dart':
          "import 'package:tom_kpasslib/kpasslib.dart';\n",
      'tom_webwork_core/test/x_test.dart':
          "import 'package:kdbx/kdbx.dart' show KdbxDao;\n",
      'tom_webwork_core/tool/x.dart': "export 'package:tom_kdbx/kdbx.dart';\n",
    });
    final text = messages(root);
    // The audit names files with / on every host.
    expect(text, contains('tom_webwork_core/lib/src/x.dart'));
    expect(text, contains('tom_webwork_core/test/x_test.dart'));
    expect(text, contains('tom_webwork_core/tool/x.dart'));
    expect(text, contains('package:tom_kdbx/kdbx.dart'));
  });

  test('WONECMPB6-5: no store dependency in tom_webwork_core is a check '
      'that proved nothing', () {
    final root = fixture(const {}, withStore: false);
    expect(messages(root), contains('confines nothing'));
  });
}
