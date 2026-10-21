/// wonetestb16 — D36 §7.5: a todo file's board keeps the columns the user
/// makes. A todo file has no place for a board, so its board is kept beside
/// it in the device settings (`workspaceBoards`, by the file's absolute path):
/// a column added on the board is still there after the file is edited, after
/// the tab is closed and reopened, after a restart and after a rename.
@Timeout(Duration(seconds: 120))
library;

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

import 'support/todo_fixtures.dart';

late Directory _root;
const _todoPath = 'quest/todos.garden.todo.yaml';

File _file(String path) => File(p.join(_root.path, path));

/// Lets real file work finish across a few event-loop turns.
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

/// The shell with the Workspace area, over [settings] as a device file would
/// hand them; every write the browser makes lands in [written].
Future<(WebworkAppState, WebworkLocalWorkspaceHost, WebworkWorkspaceBrowser)>
    _boot(
  WidgetTester tester, {
  WebworkWorkspaceSettings settings = const WebworkWorkspaceSettings(),
  List<WebworkWorkspaceSettings>? written,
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
  final browser = WebworkWorkspaceBrowser(
    write: (s) async {
      written?.add(s);
      return true;
    },
  );
  final host = registerWebworkWorkspace(
    state,
    browser: browser,
    clock: () => DateTime(2026, 10, 13, 9),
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
  await _real(tester, () => browser.adopt(settings));
  await _real(tester, () => browser.addRoot(_root.path));
  return (state, host, browser);
}

Future<void> _openBoard(WidgetTester tester, WebworkAppState state) async {
  state.workspace.openFile(root: _root.path, path: _todoPath);
  await _real(tester);
  await tester.tap(find.text('Board'));
  await _real(tester);
}

WebworkBoardView _board(WidgetTester tester) =>
    tester.widget<WebworkBoardView>(find.byType(WebworkBoardView));

/// Adds a column the way the board's own "Add column" does: one write of the
/// kanban body through the D2 mutation API.
Future<void> _addColumn(WidgetTester tester, String name) async {
  final board = _board(tester);
  final content = Map<String, Object?>.from(board.section.content);
  content['columns'] = [
    ...(content['columns']! as List),
    {
      'name': name,
      'match': {'priority': 'high'},
    },
  ];
  board.document.updateContent(board.section.id, content);
  await _real(tester);
}

List<String> _columnNames(WidgetTester tester) => [
      for (final c in (_board(tester).section.content['columns']! as List))
        (c as Map)['name']! as String,
    ];

void main() {
  setUp(() {
    _root = Directory.systemTemp.createTempSync('wonetestb16_');
    _file(_todoPath)
      ..createSync(recursive: true)
      ..writeAsStringSync(questTodoFile);
    _file('schemas/todo.schema.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(todoSchema);
  });
  tearDown(() => _root.deleteSync(recursive: true));

  testWidgets('WONETESTB16-1: a column added on a file\'s board is kept '
      'beside the file, not in it, and survives an edit of the file [1013]',
      (tester) async {
    final written = <WebworkWorkspaceSettings>[];
    final (state, host, browser) = await _boot(tester, written: written);
    await _openBoard(tester, state);
    expect(_columnNames(tester), hasLength(6));

    await _addColumn(tester, 'Urgent');
    final absolute = p.join(_root.path, _todoPath);
    final kept = browser.boardFor(absolute)!;
    expect([for (final c in kept['columns']! as List) (c as Map)['name']],
        contains('Urgent'));
    expect(written.last.encodeBoards().keys, [p.normalize(absolute)]);
    final tab = state.workspace.activeItem! as WebworkFileTab;
    final session = host.openSessionFor(tab)!;
    expect(session.text, questTodoFile,
        reason: 'the file itself is not touched by a column');

    // An edit of the file rebuilds the board — from the kept columns.
    final todos = _board(tester)
        .document
        .sections
        .values
        .firstWhere((s) => s.type == WebworkSectionType.todo);
    final list = const WebworkTodoCodec().listFromSection(todos);
    list.byId('gx1_ajka-plant')!.status = TomTodoStatus.inProgress;
    _board(tester).document.updateContent(
        todos.id, const WebworkTodoCodec().contentFromList(list));
    await _real(tester);
    expect(session.text, isNot(questTodoFile));
    expect(_columnNames(tester), contains('Urgent'));
  });

  testWidgets('WONETESTB16-2: the column is there after the tab is closed '
      'and reopened, and after a restart from the device file [1013]',
      (tester) async {
    final written = <WebworkWorkspaceSettings>[];
    final (state, _, _) = await _boot(tester, written: written);
    await _openBoard(tester, state);
    await _addColumn(tester, 'Urgent');

    state.workspace.closeTab(
        state.workspace.activePaneIndex, state.workspace.activePane.activeIndex);
    await _real(tester);
    expect(find.byType(WebworkBoardView), findsNothing);
    await _openBoard(tester, state);
    expect(_columnNames(tester), contains('Urgent'));

    // A restart: a new shell over what the device file was last given.
    final stored = written.last;
    final reread = WebworkWorkspaceSettings.decode(
      roots: stored.encodeRoots(),
      lastRoot: stored.lastRoot,
      filters: stored.encodeFilters(),
      presets: stored.encodePresets(),
      boards: stored.encodeBoards(),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    final (restarted, _, _) = await _boot(tester, settings: reread);
    await _openBoard(tester, restarted);
    expect(_columnNames(tester), contains('Urgent'));
  });

  testWidgets('WONETESTB16-3: a renamed file, or a renamed folder above it, '
      'keeps its board [1013]', (tester) async {
    final (_, _, browser) = await _boot(tester);
    final absolute = p.join(_root.path, _todoPath);
    await _real(tester, () => browser.setBoard(absolute, {
          'columns': [
            {'name': 'Mine', 'match': {'status': 'blocked'}},
          ],
        }));
    final renamed = p.join(_root.path, 'quest/todos.patch.todo.yaml');
    await _real(tester, () => browser.moveBoards(absolute, renamed));
    expect(browser.boardFor(absolute), isNull);
    expect(browser.boardFor(renamed), isNotNull);

    final moved = p.join(_root.path, 'garden/todos.patch.todo.yaml');
    await _real(tester, () => browser.moveBoards(
        p.join(_root.path, 'quest'), p.join(_root.path, 'garden')));
    expect(browser.boardFor(renamed), isNull);
    expect(browser.boardFor(moved), isNotNull);

    await _real(tester, () => browser.setBoard(moved, null));
    expect(browser.settings.encodeBoards(), isEmpty);
  });
}
