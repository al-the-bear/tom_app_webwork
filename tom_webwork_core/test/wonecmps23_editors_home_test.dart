/// wonecmps23 — the EDITORS-HOME seam: the text, `.env`, YAML and Markdown
/// editors, their host interface, the source editor and the schema cache live
/// in `tom_reusable_ui`, and no Webwork library declares them again.
///
/// Exercised against the real tree, where it holds, and against synthetic
/// trees built to cross it, including the anti-vacuity branch.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps23'));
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

  const ui = 'app_webwork/reusable/tom_reusable_ui/lib/src';
  final homes = {
    '$ui/file_editor/host.dart':
        'abstract interface class TomFileEditorHost {}\n'
        'class TomTextSource {}\n',
    '$ui/text_editor/text.dart':
        'class TomTextFileEditor {}\n'
        'String tomLineEndingsOf(String text) => text;\n',
    '$ui/env_editor/env.dart': 'class TomEnvFileEditor {}\n',
    '$ui/yaml_editor/yaml.dart': 'class TomYamlFileEditor {}\n',
    '$ui/markdown_editor/markdown.dart': 'class TomMarkdownFileEditor {}\n',
  };

  group('EDITORS-HOME', () {
    test('WONECMPS23-S1: the real tree holds, and the names are read from '
        'every home', () {
      expect(auditFileEditorHome(webworkRoot, workspaceRoot), isEmpty);
      final names = fileEditorNames(workspaceRoot);
      expect(
        names.types,
        containsAll([
          'TomFileEditorHost',
          'TomMarkdownEditorHost',
          'TomTextSource',
          'TomSchemaCache',
          'TomTextFileEditor',
          'TomEnvFileEditor',
          'TomYamlFileEditor',
          'TomMarkdownFileEditor',
          'TomMarkdownRendered',
        ]),
      );
      expect(names.functions,
          containsAll(['tomMarkdownOutline', 'tomLineEndingsOf']));
    });

    test('WONECMPS23-S2: a copy — bare, or with Webwork in place of Tom — '
        'and a function copy are reported', () {
      final root = fixture({
        ...homes,
        'app_webwork/tom_webwork_workspace/pubspec.yaml':
            'name: tom_webwork_workspace\n',
        'app_webwork/tom_webwork_workspace/lib/src/a.dart':
            'class WebworkTextSource {}\n'
            'class TomEnvFileEditor {}\n'
            'String webworkLineEndingsOf(String text) => text;\n',
      });
      final found = auditFileEditorHome(p.join(root, 'app_webwork'), root);
      expect(found.map((v) => v.seam).toSet(), {'EDITORS-HOME'});
      final text = found.map((v) => v.message).join('\n');
      expect(text, contains('declares WebworkTextSource;'));
      expect(text, contains('declares TomEnvFileEditor;'));
      expect(text, contains('declares webworkLineEndingsOf'));
      expect(found, hasLength(3));
    });

    test('WONECMPS23-S3: a host that implements the shared interface, and '
        'naming the editors, are the design', () {
      final root = fixture({
        ...homes,
        'app_webwork/tom_webwork_workspace/pubspec.yaml':
            'name: tom_webwork_workspace\n',
        'app_webwork/tom_webwork_workspace/lib/src/a.dart':
            'class WebworkFileEditorHost implements TomFileEditorHost {}\n'
            'Object open() => TomMarkdownFileEditor();\n',
      });
      expect(auditFileEditorHome(p.join(root, 'app_webwork'), root), isEmpty);
    });

    test('WONECMPS23-S4: a tree whose homes declare no editors fails rather '
        'than passing empty', () {
      final root = fixture({
        '$ui/file_editor/x.dart': 'class Unrelated {}\n',
        'app_webwork/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'app_webwork/tom_webwork_core/lib/a.dart': 'class A {}\n',
      });
      expect(
        auditFileEditorHome(p.join(root, 'app_webwork'), root).single.message,
        contains('prove nothing'),
      );
    });
  });
}
