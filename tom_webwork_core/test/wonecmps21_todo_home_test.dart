/// wonecmps21 — the TODO-HOME seam: the shared todo model and its file codec
/// live in `tom_worktracker_core`, the todo widgets in `tom_reusable_ui`, and
/// no Webwork library declares them again.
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
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps21'));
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

  const model = 'tom_worktracker/tom_worktracker_core/lib/src/todo/todo.dart';
  const widgets = 'app_webwork/reusable/tom_reusable_ui/lib/src/todo/row.dart';
  const modelSource =
      'class TomTodo {}\n'
      'enum TomTodoStatus { a }\n'
      'class TomTodoFile {}\n'
      'bool tomApplyDecisionRule(TomTodo t) => true;\n';
  const widgetSource = 'class TomTodoRow {}\n';

  group('TODO-HOME', () {
    test('WONECMPS21-S1: the real tree holds, and the names are read from '
        'both homes', () {
      expect(auditTodoModelHome(webworkRoot, workspaceRoot), isEmpty);
      final names = todoModelNames(workspaceRoot);
      expect(
        names.types,
        containsAll(['TomTodo', 'TomTodoFile', 'TomTodoRow', 'TomTodoBadges']),
      );
      expect(names.functions, contains('tomApplyDecisionRule'));
    });

    test('WONECMPS21-S2: a copy — bare, or with Webwork in place of Tom — '
        'and a function copy are reported', () {
      final root = fixture({
        model: modelSource,
        widgets: widgetSource,
        'app_webwork/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'app_webwork/tom_webwork_core/lib/src/a.dart':
            'class WebworkTodo {}\n'
            'bool webworkApplyDecisionRule(Object t) => true;\n',
        'app_webwork/tom_webwork_todos/pubspec.yaml':
            'name: tom_webwork_todos\n',
        'app_webwork/tom_webwork_todos/lib/b.dart': 'class WebworkTodoRow {}\n',
        'app_webwork/tom_webwork_ui/pubspec.yaml': 'name: tom_webwork_ui\n',
        'app_webwork/tom_webwork_ui/lib/c.dart': 'class TomTodoFile {}\n',
      });
      final found = auditTodoModelHome(p.join(root, 'app_webwork'), root);
      expect(found.map((v) => v.seam).toSet(), {'TODO-HOME'});
      final text = found.map((v) => v.message).join('\n');
      expect(text, contains('declares WebworkTodo;'));
      expect(text, contains('declares webworkApplyDecisionRule'));
      expect(text, contains('declares WebworkTodoRow'));
      expect(text, contains('declares TomTodoFile'));
      expect(found, hasLength(4));
    });

    test('WONECMPS21-S3: naming the model, and a type that delegates to the '
        'shared one, are the design', () {
      final root = fixture({
        model: modelSource,
        widgets: widgetSource,
        'app_webwork/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'app_webwork/tom_webwork_core/lib/src/a.dart':
            'class WebworkTodoList { final List<TomTodo> items = []; }\n'
            'class WebworkTodoFile {\n'
            '  final TomTodoFile file = TomTodoFile();\n'
            '}\n'
            'bool open(TomTodo t) => tomApplyDecisionRule(t);\n',
      });
      expect(auditTodoModelHome(p.join(root, 'app_webwork'), root), isEmpty);
    });

    test('WONECMPS21-S4: a tree whose homes declare no model fails rather '
        'than passing empty', () {
      final root = fixture({
        'tom_worktracker/tom_worktracker_core/lib/src/todo/x.dart':
            'class Unrelated {}\n',
        'app_webwork/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'app_webwork/tom_webwork_core/lib/a.dart': 'class A {}\n',
      });
      expect(
        auditTodoModelHome(p.join(root, 'app_webwork'), root).single.message,
        contains('prove nothing'),
      );
    });
  });
}
