/// wonecmps22 — the FILES-HOME seam: the file-system contract and its
/// implementations live in `tom_file_system`, the editing session, the tree
/// filter and the `.env` codec in `tom_file_session`, and no Webwork library
/// declares them again.
///
/// Exercised against the real tree, where it holds, and against synthetic
/// trees built to cross it, including the anti-vacuity branch.
// It names the local file system, whose trash runs a platform command, so the
// TEST-DEADLINE seam asks for a bound; nothing here waits on a child.
@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps22'));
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

  const contract = 'tom_ai/basics/tom_file_system/lib/src/file_system.dart';
  const editing = 'tom_ai/modules/tom_file_session/lib/src/file_session.dart';
  const contractSource =
      'abstract interface class TomFileSystem {}\n'
      'class TomLocalFileSystem {}\n'
      'bool tomLooksLikeText(List<int> bytes) => true;\n';
  const editingSource =
      'class ForgeFileSession {}\n'
      'class ForgeFilter {}\n'
      'class ForgeEnvFile {}\n';

  group('FILES-HOME', () {
    test('WONECMPS22-S1: the real tree holds, and the names are read from '
        'both homes', () {
      expect(auditFileSystemHome(webworkRoot, workspaceRoot), isEmpty);
      final names = fileSystemNames(workspaceRoot);
      expect(
        names.types,
        containsAll([
          'TomFileSystem',
          'TomLocalFileSystem',
          'TomMemoryFileSystem',
          'ForgeFileSession',
          'ForgeFilter',
          'ForgeEnvFile',
        ]),
      );
      expect(names.functions, contains('tomLooksLikeText'));
    });

    test(
      'WONECMPS22-S2: a copy — bare, with Webwork in place of Tom or Forge, or '
      'under a name Webwork\'s copy had — and a function copy are '
      'reported',
      () {
        final root = fixture({
          contract: contractSource,
          editing: editingSource,
          'app_webwork/tom_webwork_workspace/pubspec.yaml':
              'name: tom_webwork_workspace\n',
          'app_webwork/tom_webwork_workspace/lib/src/a.dart':
              'class WebworkFileSession {}\n'
              'abstract interface class WebworkFileTree {}\n'
              'class WebworkLocalFileTree {}\n',
          'app_webwork/tom_webwork_ui/pubspec.yaml': 'name: tom_webwork_ui\n',
          'app_webwork/tom_webwork_ui/lib/b.dart':
              'bool webworkLooksLikeText(List<int> bytes) => true;\n'
              'class ForgeFilter {}\n',
        });
        final found = auditFileSystemHome(p.join(root, 'app_webwork'), root);
        expect(found.map((v) => v.seam).toSet(), {'FILES-HOME'});
        final text = found.map((v) => v.message).join('\n');
        expect(text, contains('declares WebworkFileSession;'));
        expect(text, contains('declares WebworkFileTree;'));
        expect(text, contains('as TomFileSystem'));
        expect(text, contains('declares WebworkLocalFileTree;'));
        expect(text, contains('declares webworkLooksLikeText'));
        expect(text, contains('declares ForgeFilter;'));
        expect(found, hasLength(5));
      },
    );

    test('WONECMPS22-S3: naming the file system, and a type that delegates '
        'to the shared one, are the design', () {
      final root = fixture({
        contract: contractSource,
        editing: editingSource,
        'app_webwork/tom_webwork_workspace/pubspec.yaml':
            'name: tom_webwork_workspace\n',
        'app_webwork/tom_webwork_workspace/lib/src/a.dart':
            'class TomFileSessionListenable {\n'
            '  final ForgeFileSession session = ForgeFileSession();\n'
            '}\n'
            'class WebworkFileSystem {\n'
            '  final TomFileSystem inner = TomLocalFileSystem();\n'
            '}\n'
            'bool open(List<int> b) => tomLooksLikeText(b);\n',
      });
      expect(auditFileSystemHome(p.join(root, 'app_webwork'), root), isEmpty);
    });

    test('WONECMPS22-S4: a tree whose homes declare no file system fails '
        'rather than passing empty', () {
      final root = fixture({
        'tom_ai/basics/tom_file_system/lib/src/x.dart': 'class Unrelated {}\n',
        'app_webwork/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'app_webwork/tom_webwork_core/lib/a.dart': 'class A {}\n',
      });
      expect(
        auditFileSystemHome(p.join(root, 'app_webwork'), root).single.message,
        contains('prove nothing'),
      );
    });
  });
}
