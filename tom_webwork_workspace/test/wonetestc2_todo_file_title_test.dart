/// wonetestc2 — D36 §7 / D8 §4: a todo-file row's title is written however
/// its field is left, as one entry in the file's history.
@Timeout(Duration(seconds: 120))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

import 'support/todo_fixtures.dart';

late Directory _root;
const _todoPath = 'quest/todos.garden.todo.yaml';

File _file(String path) => File(p.join(_root.path, path));

/// Lets real file work finish. A save is a check of the disk, a read, a
/// validation and a write — each completes only across one of these cycles.
Future<void> _real(WidgetTester tester, [Future<void> Function()? work]) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump();
    await tester.runAsync(() async {
      if (i == 0) await work?.call();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
  }
  await tester.pump();
}

Future<(WebworkAppState, WebworkLocalWorkspaceHost)> _open(
  WidgetTester tester, {
  String path = _todoPath,
}) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
  );
  final browser = WebworkWorkspaceBrowser();
  final host = registerWebworkWorkspace(
    state,
    browser: browser,
    clock: () => DateTime(2026, 10, 11, 19),
    readSchema: (path) async {
      final f = File(path);
      return f.existsSync() ? f.readAsString() : null;
    },
  );
  addTearDown(() {
    host.dispose();
    browser.dispose();
    state.dispose();
  });
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: const Scaffold(body: WebworkShell()),
    ),
  ));
  await _real(tester, () => browser.addRoot(_root.path));
  state.workspace.openFile(root: _root.path, path: path);
  await _real(tester);
  return (state, host);
}

Finder _row(String id) =>
    find.byWidgetPredicate((w) =>
        w is TomTodoRow && w.item.id == id);

Finder _title(String id) => find.descendant(
    of: _row(id), matching: find.byType(TextField));

String? _titleIn(String text, String id) => TomTodoFile.parse(text)
    .todos
    .firstWhere((t) => t.id == id)
    .title;

void main() {
  setUp(() {
    _root = Directory.systemTemp.createTempSync('wonetesta11_editor_');
    _file(_todoPath)
      ..createSync(recursive: true)
      ..writeAsStringSync(questTodoFile);
    _file('schemas/todo.schema.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(todoSchema);
    _file('other/session-todo.mbp.garden.todo.yaml')
      ..createSync(recursive: true)
      ..writeAsStringSync('quest: garden\ntodos:\n'
          '  - id: sx1_ajka-ask\n    title: Ask about seeds\n'
          '    description: d\n    status: decision-needed\n');
  });
  tearDown(() => _root.deleteSync(recursive: true));

  testWidgets('WONETESTC2-F1: Tab out of an edited row writes the title as '
      'one history entry [1019]', (tester) async {
    final (state, host) = await _open(tester);
    final tab = state.workspace.activeItem! as WebworkFileTab;
    final session = host.openSessionFor(tab)!;

    await tester.tap(_title('gx1_ajka-plant'));
    await tester.pump();
    await tester.enterText(_title('gx1_ajka-plant'), 'Plant the raised beds');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await _real(tester);

    expect(_titleIn(session.text, 'gx1_ajka-plant'), 'Plant the raised beds');
    expect(session.history, hasLength(1));
  });

  testWidgets('WONETESTC2-F2: Enter then Tab is still one entry [1019]',
      (tester) async {
    final (state, host) = await _open(tester);
    final tab = state.workspace.activeItem! as WebworkFileTab;
    final session = host.openSessionFor(tab)!;

    await tester.tap(_title('gx1_ajka-plant'));
    await tester.pump();
    await tester.enterText(_title('gx1_ajka-plant'), 'Plant the east beds');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await _real(tester);

    expect(_titleIn(session.text, 'gx1_ajka-plant'), 'Plant the east beds');
    expect(session.history, hasLength(1));
  });
}
