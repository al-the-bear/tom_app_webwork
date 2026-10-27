/// wonetestb6 — the todo-file editor records who completed a todo and who
/// added one (D8 §2.1), through the controller every row and form uses.
@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_file_system/io.dart';
import 'package:tom_file_session/tom_file_session.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import 'support/todo_fixtures.dart';

late Directory _root;
const _todoPath = 'quest/todos.garden.todo.yaml';

Future<WebworkTodoFileController> _controller({String? author}) async {
  final session = ForgeFileSession(
    fileSystem: TomLocalFileSystem(_root.path),
    path: _todoPath,
  );
  await session.load();
  final controller = WebworkTodoFileController(
    session: session,
    absolutePath: p.join(_root.path, _todoPath),
    validator: WebworkTodoFileValidator(
      schemas: TomSchemaCache(read: (_) async => null),
    ),
    relocator: WebworkTodoRelocator(),
    clock: () => DateTime(2026, 10, 13, 10),
    author: () => author,
  );
  addTearDown(controller.dispose);
  return controller;
}

TomTodo _todo(WebworkTodoFileController c, String id) =>
    c.file!.todos.firstWhere((t) => t.id == id);

void main() {
  setUp(() {
    _root = Directory.systemTemp.createTempSync('wonetestb6_file_');
    File(p.join(_root.path, _todoPath))
      ..createSync(recursive: true)
      ..writeAsStringSync(questTodoFile);
  });
  tearDown(() => _root.deleteSync(recursive: true));

  test('WONETESTB6-F1: ticking a todo records the completer and the date; '
      'unticking clears both [1013]', () async {
    final c = await _controller(author: 'alexis');
    final index =
        c.file!.entries.indexWhere((e) => e.todo?.id == 'gx1_ajka-plant');

    c.toggleDone(index);
    final done = _todo(c, 'gx1_ajka-plant');
    expect(done.status, TomTodoStatus.completed);
    expect(done.completedBy, 'alexis');
    expect(done.completedDate, DateTime.utc(2026, 10, 13));
    expect(c.session.text, contains('completed_by: alexis'));

    c.toggleDone(index);
    final reopened = _todo(c, 'gx1_ajka-plant');
    expect(reopened.completedBy, isNull);
    expect(reopened.completedDate, isNull);
    expect(c.session.text, isNot(contains('completed_by')));
  });

  test('WONETESTB6-F2: an added todo is created today by the author; one '
      'that says otherwise keeps it [1013]', () async {
    final c = await _controller(author: 'alexis');
    c.add(TomTodo(id: 'gx9_ajkn-new', title: 'New', description: 'd'));
    expect(_todo(c, 'gx9_ajkn-new').author, 'alexis');
    expect(_todo(c, 'gx9_ajkn-new').created, DateTime.utc(2026, 10, 13));

    c.add(TomTodo(
      id: 'gx8_ajkn-moved',
      title: 'Moved',
      description: 'd',
      author: 'kim',
      created: DateTime.utc(2026, 9, 1),
    ));
    expect(_todo(c, 'gx8_ajkn-moved').author, 'kim');
    expect(_todo(c, 'gx8_ajkn-moved').created, DateTime.utc(2026, 9, 1));
  });

  test('WONETESTB6-F3: with no identity nothing is attributed [1013]',
      () async {
    final c = await _controller();
    final index =
        c.file!.entries.indexWhere((e) => e.todo?.id == 'gx1_ajka-plant');
    c.toggleDone(index);
    expect(_todo(c, 'gx1_ajka-plant').completedBy, isNull);
    expect(_todo(c, 'gx1_ajka-plant').completedDate,
        DateTime.utc(2026, 10, 13));
  });
}
