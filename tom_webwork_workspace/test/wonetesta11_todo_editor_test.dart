/// wonetesta11 — D36 §7 in the real shell: a todo file opened as a tab, its
/// rows the D8 row, a save through the shell's Save, the file's own undo,
/// an added todo, an archive, the board, the aggregate, the close prompt and
/// the save refused while invalid.
@Timeout(Duration(seconds: 120))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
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

  testWidgets('WONETESTA11-W1: a todo file opens as rows of the D8 row, its '
      'header and its validity [1011]', (tester) async {
    await _open(tester);
    expect(find.byKey(const Key('webwork-todo-file-editor')), findsOneWidget);
    expect(_row('gx1_ajka-plant'), findsOneWidget);
    expect(_row('gx3_ajka-harvest'), findsOneWidget);
    expect(find.text('Valid'), findsOneWidget);
    final quest = tester.widget<TextField>(find.descendant(
        of: find.byKey(const Key('webwork-todo-file-header-quest')),
        matching: find.byType(TextField)));
    expect(quest.controller!.text, 'garden');
  });

  testWidgets('WONETESTA11-W2: a checkbox edits the tab, Save writes one '
      'todo\'s lines, Undo reverts in the file\'s history [1011]',
      (tester) async {
    final (state, host) = await _open(tester);
    await tester.tap(find.byKey(const Key('todo-done-gx1_ajka-plant')));
    await tester.pump();
    final tab = state.workspace.activeItem! as WebworkFileTab;
    expect(host.isDirty(tab), isTrue);
    expect(_file(_todoPath).readAsStringSync(), questTodoFile);

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await _real(tester);
    final saved = _file(_todoPath).readAsStringSync();
    expect(host.isDirty(tab), isFalse);
    final file = TomTodoFile.parse(saved);
    expect(file.entries[0].todo!.status, TomTodoStatus.completed);
    expect(file.entries[0].todo!.completedDate, DateTime.utc(2026, 10, 11));
    expect(file.blockOf(1), TomTodoFile.parse(questTodoFile).blockOf(1));

    await tester.tap(find.byKey(const Key('webwork-action-undo')));
    await _real(tester);
    expect(host.openSessionFor(tab)!.text, questTodoFile);
    expect(host.isDirty(tab), isTrue);
  });

  testWidgets('WONETESTA11-W3: Add todo mints the id by the date code and '
      'warns about a reused stem [1011]', (tester) async {
    final (state, host) = await _open(tester);
    await tester.tap(find.byKey(const Key('webwork-todo-file-add')));
    await _real(tester);
    final base = find.byKey(const Key('webwork-todo-file-add-base'));
    expect(tester.widget<TextField>(base).controller!.text, 'gx4');
    await tester.enterText(base, 'gx2');
    await tester.enterText(
        find.byKey(const Key('webwork-todo-file-add-title')), 'Weed');
    await tester.enterText(
        find.byKey(const Key('webwork-todo-file-add-description')),
        'Pull the weeds.');
    await tester.pump();
    expect(find.text('Id: gx2_ajkt-weed'), findsOneWidget);
    expect(find.byKey(const Key('webwork-todo-file-add-warning')),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-todo-file-add-confirm')));
    await _real(tester);
    expect(_row('gx2_ajkt-weed'), findsOneWidget);
    final tab = state.workspace.activeItem! as WebworkFileTab;
    final text = host.openSessionFor(tab)!.text;
    expect(text, startsWith(questTodoFile));
    expect(text, contains('  - id: gx2_ajkt-weed\n    title: Weed\n'));
  });

  testWidgets('WONETESTA11-W4: Archive moves a completed todo to the sibling '
      'after confirming [1011]', (tester) async {
    await _open(tester);
    await tester.tap(find.descendant(
        of: _row('gx3_ajka-harvest'), matching: find.byIcon(Icons.more_horiz)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tom-todo-archive')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-todo-file-relocate')));
    await _real(tester);
    expect(_row('gx3_ajka-harvest'), findsNothing);
    expect(
      _file('quest/todos-archived.garden.todo.yaml').readAsStringSync(),
      contains('archived: "2026-10-11"'),
    );
    expect(_file('quest/decisions.garden.md').existsSync(), isTrue);
  });

  testWidgets('WONETESTA11-W5: the board shows the file by status, and a '
      'board write becomes one edit of the file [1011]', (tester) async {
    final (state, host) = await _open(tester);
    await tester.tap(find.text('Board'));
    await _real(tester);
    expect(find.text('To do'), findsOneWidget);
    expect(find.text('In progress'), findsWidgets);
    final board = tester.widget<WebworkBoardView>(find.byType(WebworkBoardView));
    final todos = board.document.sections.values
        .firstWhere((s) => s.type == WebworkSectionType.todo);
    final list = const WebworkTodoCodec().listFromSection(todos);
    list.byId('gx1_ajka-plant')!.status = TomTodoStatus.inProgress;
    board.document.updateContent(
        todos.id, const WebworkTodoCodec().contentFromList(list));
    await _real(tester);
    final tab = state.workspace.activeItem! as WebworkFileTab;
    final session = host.openSessionFor(tab)!;
    expect(session.history.last.label,
        'Move `gx1_ajka-plant` to in-progress');
    final file = TomTodoFile.parse(session.text);
    expect(file.entries[0].todo!.status, TomTodoStatus.inProgress);
    expect(file.blockOf(2), TomTodoFile.parse(questTodoFile).blockOf(2));
  });

  testWidgets('WONETESTA11-W6: the aggregate lists every todo file under the '
      'root, filters, and opens a row with its todo selected [1011]',
      (tester) async {
    final (state, _) = await _open(tester);
    await tester.tap(find.text('All files'));
    await _real(tester);
    expect(
        find.byKey(const Key('webwork-todo-aggregate-row-sx1_ajka-ask')),
        findsOneWidget);
    expect(
        find.byKey(const Key('webwork-todo-aggregate-row-gx1_ajka-plant')),
        findsOneWidget);
    await tester.tap(find.text('Decision needed'));
    await tester.pump();
    expect(
        find.byKey(const Key('webwork-todo-aggregate-row-gx1_ajka-plant')),
        findsNothing);
    await tester.tap(
        find.byKey(const Key('webwork-todo-aggregate-row-sx1_ajka-ask')));
    await _real(tester);
    final tab = state.workspace.activeItem! as WebworkFileTab;
    expect(tab.path, 'other/session-todo.mbp.garden.todo.yaml');
    expect(_row('sx1_ajka-ask'), findsOneWidget);
  });

  testWidgets('WONETESTA11-W7: closing a dirty file tab asks; discard closes '
      'and writes nothing [1011]', (tester) async {
    final (state, _) = await _open(tester);
    await tester.tap(find.byKey(const Key('todo-done-gx1_ajka-plant')));
    await tester.pump();
    unawaited(runWebworkCloseTab(
        tester.element(find.byType(WebworkShell)), 0, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-dirty-file')), findsOneWidget);
    expect(find.textContaining('Set status of `gx1_ajka-plant`'),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-dirty-discard')));
    await _real(tester);
    expect(state.workspace.activeItem, isNull);
    expect(_file(_todoPath).readAsStringSync(), questTodoFile);
  });

  testWidgets('WONETESTA11-W8: a save is refused while the file is invalid, '
      'unless the user insists [1011]', (tester) async {
    _file(_todoPath).writeAsStringSync(questTodoFile.replaceFirst(
        '    description: Plant the spring beds.\n', ''));
    final (state, host) = await _open(tester);
    expect(find.byKey(const Key('webwork-todo-file-issue-0')), findsWidgets);
    await tester.tap(find.byKey(const Key('todo-done-gx2_ajka-water')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await _real(tester);
    expect(find.byKey(const Key('webwork-todo-file-invalid')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await _real(tester);
    final tab = state.workspace.activeItem! as WebworkFileTab;
    expect(host.isDirty(tab), isTrue);
    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await _real(tester);
    await tester.tap(
        find.byKey(const Key('webwork-todo-file-save-anyway')));
    await _real(tester);
    expect(host.isDirty(tab), isFalse);
  });
}
