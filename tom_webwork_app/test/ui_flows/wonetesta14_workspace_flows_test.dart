/// wonetesta14 — UI flow tests for the D36 Workspace browser and its file
/// editors, driving the real desktop root and keeping a screenshot of every
/// step.
///
/// Four flows over a synthetic, quest-shaped fixture tree written into each
/// flow's own temporary data directory — never the real workspace: browsing a
/// root and switching presets; working a todo file (a second file as a fresh
/// tab, add, tick, answer a decision, delete, archive, the aggregate); editing
/// Markdown, `.env` and YAML; and a file changed outside the app while open,
/// a save, a relaunch and the reopened tabs.
///
/// The root is registered through the browser rather than the native folder
/// picker, which a headless run cannot drive. The browser's refresh stands in
/// for what tells an open tab the disk changed — the watch event, or the
/// refresh the Workspace area runs on resume when no watch is running — so the
/// step does not depend on the watcher's timing. Every
/// step asserts on the widget tree and the files on disk, so a flow is green
/// or red by itself; the screenshots under `testlog/ui_flows/` are for
/// looking at afterwards (`support/ui_flow.dart`). The `.env` steps keep
/// **Show values** off throughout and assert that no value is on screen.
///
/// Run with `flutter test --tags ui-flow`.
@Tags(['ui-flow'])
@Timeout(Duration(minutes: 20))
library;

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_file_session/tom_file_session.dart' show ForgeBuiltInPresets;
import 'package:tom_todo_ui/tom_todo_ui.dart';
import 'package:tom_ui_testing/tom_ui_testing.dart';
import 'package:tom_rich_text_editor/tom_rich_text_editor.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

import 'support/ui_flow.dart';

const String _schema = '''{
  "\$schema": "http://json-schema.org/draft-07/schema#",
  "type": "object",
  "required": ["todos"],
  "properties": {
    "quest": {"type": ["string", "null"]},
    "updated": {"type": ["string", "null"]},
    "todos": {"type": "array", "items": {
      "type": "object",
      "required": ["id", "description", "status"]
    }}
  }
}''';

const String _questTodos = '''# Garden Quest - Todo List
# yaml-language-server: \$schema=../../schemas/todo.schema.json

quest: garden
updated: "2026-10-01"

todos:
  - id: gx1_ajka-plant
    title: Plant the spring beds
    description: Beans, peas and lettuce in the south bed.
    status: in-progress
    priority: high
  - id: gx2_ajka-water
    title: Water twice a week
    description: Mornings, before nine.
    status: not-started
  - id: gx3_ajka-compost
    title: Turn the compost
    description: One bin first.
    status: decision-needed
    decisions:
      - summary: Which bin
        decision_needed: Left or right first?
  - id: gx4_ajka-fence
    title: Mend the fence
    description: The north side.
    status: not-started
  - id: gx5_ajka-order
    title: Order seeds
    description: From the usual shop.
    status: completed
    completed_date: "2026-10-02"
''';

const String _sessionTodos = '''quest: garden
todos:
  - id: sx1_ajka-ask
    title: Ask the neighbour about the hedge
    description: Before the weekend.
    status: not-started
''';

const String _archived = '''quest: garden
todos:
  - id: gx0_ajka-dig
    title: Dig the beds
    description: Done in spring.
    status: completed
    completed_date: "2026-09-01"
    archived: "2026-09-02"
''';

const String _notes = '''# Notes

A plain note.

- Turn the compost
- Order seeds
''';

const String _env = '''# Garden service
HOST=garden.local
TOKEN="not-a-real-token"  # rotated monthly
# OLD_TOKEN=retired-value
''';

/// The values in [_env], none of which may ever be on screen.
const List<String> _envValues = [
  'garden.local',
  'not-a-real-token',
  'retired-value',
];

const String _yaml = '''name: garden
beds:
  - south
  - north
watering:
  minutes: 20
''';

/// A quest-shaped folder: a quest's todo file with its archived and deleted
/// siblings and a session todo file, an overview and notes, a `.env`, a YAML
/// file, plain text, an image, build output the `.gitignore` excludes, a second quest,
/// and a schema the todo files name.
const Map<String, String> _fixture = {
  '.gitignore': 'build/\n',
  'schemas/todo.schema.json': _schema,
  'quests/garden/overview.garden.md':
      '# Garden Quest\n\nBeds, water and compost.\n',
  'quests/garden/todos.garden.todo.yaml': _questTodos,
  'quests/garden/todos-archived.garden.todo.yaml': _archived,
  'quests/garden/todos-deleted.garden.todo.yaml': 'quest: garden\ntodos: []\n',
  'quests/garden/session-todo.mbp.garden.todo.yaml': _sessionTodos,
  'quests/garden/notes.md': _notes,
  'quests/garden/service.env': _env,
  'quests/garden/beds.yaml': _yaml,
  'quests/garden/log.txt': 'first line\n',
  'quests/garden/photo.png': 'an image, by its name',
  'quests/garden/build/output.bin': 'built',
  'quests/kitchen/todos.kitchen.todo.yaml': '''quest: kitchen
todos:
  - id: kx1_ajka-shelf
    title: Fix the shelf
    description: The one over the sink.
    status: in-progress
''',
};

/// The fixture root inside [flow]'s data directory.
Directory _writeFixture(UiFlow flow) {
  final root = Directory('${flow.data.path}/notes');
  for (final e in _fixture.entries) {
    File('${root.path}/${e.key}')
      ..createSync(recursive: true)
      ..writeAsStringSync(e.value);
  }
  return root;
}

File _file(Directory root, String path) => File('${root.path}/$path');

WebworkLocalWorkspaceHost _host(WebworkAppState app) =>
    app.workspaceHost! as WebworkLocalWorkspaceHost;

Finder _row(String path) => find.byKey(Key('webwork-workspace-row-$path'));

Finder _todo(String id) =>
    find.byWidgetPredicate((w) => w is TomTodoRow && w.item.id == id);

/// Gives real time to the file system and the browser's walk, a frame each.
Future<void> _realTime(WidgetTester tester, [int rounds = 20]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 30));
  }
  await settle(tester);
}

/// Boots, registers [root] as the workspace root, shows the Workspace area
/// and expands the garden quest.
Future<WebworkAppState> _bootWithRoot(
  WidgetTester tester,
  UiFlow flow,
  Directory root,
) async {
  final app = await flow.boot(tester);
  await tapOn(tester, find.byKey(TomAreaLayout.leftTabKey(WebworkAreaIds.workspaceTab)));
  final browser = _host(app).browser;
  await flow.real(tester, () => browser.addRoot(root.path, name: 'Notes'));
  await _realTime(tester);
  browser
    ..toggle('quests')
    ..toggle('quests/garden');
  await _realTime(tester);
  return app;
}

Future<void> _openFromTree(WidgetTester tester, String path) async {
  await tapOn(tester, _row(path));
  await _realTime(tester);
}

/// Saves the active file tab and waits until the write has landed — the tab
/// no longer dirty — rather than for a fixed number of frames, which a run
/// sharing the machine with other suites outlasts.
Future<void> _save(WidgetTester tester, WebworkAppState app) async {
  final tab = app.workspace.activeItem! as WebworkFileTab;
  await tapOn(tester, find.byKey(const Key('webwork-action-save')));
  await waitFor(
    tester,
    () => !_host(app).isDirty(tab),
    timeout: const Duration(seconds: 30),
    what: 'the save of ${tab.path} to land',
  );
}

Future<void> _rowMenu(WidgetTester tester, String id, String item) async {
  await tapOn(
    tester,
    find.descendant(of: _todo(id), matching: find.byIcon(Icons.more_horiz)),
  );
  await tapOn(tester, find.byKey(Key(item)));
}

void _noEnvValueOnScreen(WidgetTester tester) {
  final shown = [
    for (final t in tester.widgetList<Text>(find.byType(Text)))
      t.data ?? t.textSpan?.toPlainText() ?? '',
    for (final e in tester.widgetList<EditableText>(find.byType(EditableText)))
      e.controller.text,
  ].join('\n');
  for (final value in _envValues) {
    expect(shown, isNot(contains(value)), reason: 'a value in clear: $value');
  }
}

/// The [T] at or below [finder]: a key on a Tom component names the
/// component, the Flutter widget it draws is below it.
T _under<T extends Widget>(WidgetTester tester, Finder finder) =>
    tester.widget<T>(
      find
          .descendant(
            of: finder,
            matching: find.byWidgetPredicate((w) => w is T),
            matchRoot: true,
          )
          .first,
    );

void main() {
  setUpAll(loadTomGoldenFonts);

  testWidgets('WONETESTA14-1: a root registered, its tree, and the three '
      'presets with what each hides [1012]', (tester) async {
    final flow = UiFlow('14_1_browse_and_presets');
    final root = _writeFixture(flow);
    final app = await flow.boot(tester);
    await tapOn(tester, find.byKey(TomAreaLayout.leftTabKey(WebworkAreaIds.workspaceTab)));
    expect(
      find.byKey(const Key('webwork-workspace-add-first')),
      findsOneWidget,
    );
    await flow.shot(tester, 'no_root_yet');

    final browser = _host(app).browser;
    await flow.real(tester, () => browser.addRoot(root.path, name: 'Notes'));
    await _realTime(tester);
    expect(_row('quests'), findsOneWidget);
    expect(_row('schemas'), findsOneWidget);
    await flow.shot(tester, 'root_registered');

    browser
      ..toggle('quests')
      ..toggle('quests/garden');
    await _realTime(tester);
    expect(_row('quests/garden/todos.garden.todo.yaml'), findsOneWidget);
    expect(
      _row('quests/garden/todos-archived.garden.todo.yaml'),
      findsOneWidget,
    );
    expect(_row('quests/garden/service.env'), findsOneWidget);
    expect(_row('quests/garden/photo.png'), findsOneWidget);
    expect(
      _row('quests/garden/build'),
      findsNothing,
      reason: 'gitignored output is hidden, and counted',
    );
    expect(find.byKey(const Key('webwork-workspace-hidden')), findsOneWidget);
    await flow.shot(tester, 'all_files');

    await tapOn(tester, find.byKey(const Key('webwork-workspace-preset-menu')));
    await tapOn(
      tester,
      find.byKey(const Key('webwork-workspace-preset-textFiles')).last,
    );
    await _realTime(tester);
    expect(browser.preset.id, ForgeBuiltInPresets.textFilesId);
    await waitFor(
      tester,
      () => !tester.any(_row('quests/garden/photo.png')),
      timeout: const Duration(seconds: 15),
      what: 'Text files to hide the image',
    );
    expect(_row('quests/garden/notes.md'), findsOneWidget);
    expect(_row('quests/garden/beds.yaml'), findsOneWidget);
    await flow.shot(tester, 'text_files');

    await tapOn(tester, find.byKey(const Key('webwork-workspace-preset-menu')));
    await tapOn(
      tester,
      find.byKey(const Key('webwork-workspace-preset-questFolder')).last,
    );
    await _realTime(tester);
    expect(browser.preset.id, ForgeBuiltInPresets.questFolderId);
    await waitFor(
      tester,
      () => !tester.any(_row('quests/garden/log.txt')),
      timeout: const Duration(seconds: 15),
      what: 'the quest preset to hide log.txt',
    );
    expect(_row('quests/garden/todos.garden.todo.yaml'), findsOneWidget);
    expect(_row('quests/garden/notes.md'), findsOneWidget);
    expect(
      _row('quests/garden/todos-archived.garden.todo.yaml'),
      findsNothing,
      reason: 'the quest preset hides archived and deleted siblings',
    );
    await flow.shot(tester, 'quest_folder');

    await tapOn(tester, find.byKey(const Key('webwork-workspace-hidden')));
    expect(
      find.byKey(const Key('webwork-workspace-hidden-list')),
      findsOneWidget,
    );
    await flow.shot(tester, 'hidden_list');
  });

  testWidgets('WONETESTA14-2: a todo file worked from the tree — a second '
      'file as a fresh tab, add, tick, answer, delete, archive, save, and the '
      'aggregate [1012]', (tester) async {
    final flow = UiFlow('14_2_todo_files');
    final root = _writeFixture(flow);
    final app = await _bootWithRoot(tester, flow, root);
    const quest = 'quests/garden/todos.garden.todo.yaml';
    const session = 'quests/garden/session-todo.mbp.garden.todo.yaml';

    await _openFromTree(tester, quest);
    expect(find.byKey(const Key('tom-todo-file-editor')), findsOneWidget);
    expect(_todo('gx1_ajka-plant'), findsOneWidget);
    await flow.shot(tester, 'quest_todo_file');

    // A middle click opens a fresh tab rather than revealing one.
    final gesture = await tester.startGesture(
      tester.getCenter(_row(session)),
      buttons: kMiddleMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await gesture.up();
    await _realTime(tester);
    expect(app.workspace.activePane.tabs, hasLength(2));
    expect(_todo('sx1_ajka-ask'), findsOneWidget);
    await flow.shot(tester, 'session_file_fresh_tab');

    app.workspace.setActiveTab(app.workspace.activePaneIndex, 0);
    await _realTime(tester);
    expect(_todo('gx1_ajka-plant'), findsOneWidget);

    // Add.
    await tapOn(tester, find.byKey(const Key('tom-todo-file-add')));
    // The dialog opens once the folder's ids are read, a file at a time.
    await waitFor(
      tester,
      () => tester.any(find.byKey(const Key('tom-todo-file-add-dialog'))),
      timeout: const Duration(seconds: 20),
      what: 'the add dialog',
    );
    await tester.enterText(
      find.byKey(const Key('tom-todo-file-add-base')),
      'gx6',
    );
    await tester.enterText(
      find.byKey(const Key('tom-todo-file-add-title')),
      'Weed the paths',
    );
    await tester.enterText(
      find.byKey(const Key('tom-todo-file-add-description')),
      'Between the beds.',
    );
    await settle(tester);
    await flow.shot(tester, 'add_dialog');
    await tapOn(tester, find.byKey(const Key('tom-todo-file-add-confirm')));
    await _realTime(tester);
    expect(find.text('Weed the paths'), findsOneWidget);
    await flow.shot(tester, 'added');

    // Tick.
    await tapOn(tester, find.byKey(const Key('todo-done-gx2_ajka-water')));
    await flow.shot(tester, 'ticked');

    // Answer the open decision: the todo moves back to not-started.
    await _rowMenu(tester, 'gx3_ajka-compost', 'tom-todo-details');
    await tester.enterText(
      find.byKey(const Key('tom-todo-details-decision-0-answer')),
      'Left first.',
    );
    await settle(tester);
    await flow.shot(tester, 'decision_answered');
    await tapOn(tester, find.byKey(const Key('tom-todo-details-save')));
    await _realTime(tester);
    await flow.shot(tester, 'details_saved');

    // Save before relocating, so the moves start from the file on disk.
    await _save(tester, app);
    var text = _file(root, quest).readAsStringSync();
    expect(text, contains('title: Weed the paths'));
    expect(text, contains('decision: Left first.'));
    expect(text, startsWith('# Garden Quest - Todo List\n'));

    // Delete.
    await _rowMenu(tester, 'gx4_ajka-fence', 'tom-todo-delete');
    if (tester.any(find.byKey(const Key('tom-todo-delete-confirm')))) {
      await tapOn(tester, find.byKey(const Key('tom-todo-delete-confirm')));
    }
    await tapOn(tester, find.byKey(const Key('tom-todo-file-relocate')));
    await waitFor(
      tester,
      () => !tester.any(_todo('gx4_ajka-fence')),
      timeout: const Duration(seconds: 20),
      what: 'gx4_ajka-fence to leave the file',
    );
    await flow.shot(tester, 'deleted');

    // Archive the completed one.
    await _rowMenu(tester, 'gx5_ajka-order', 'tom-todo-archive');
    await tapOn(tester, find.byKey(const Key('tom-todo-file-relocate')));
    await waitFor(
      tester,
      () => !tester.any(_todo('gx5_ajka-order')),
      timeout: const Duration(seconds: 20),
      what: 'gx5_ajka-order to leave the file',
    );
    await flow.shot(tester, 'archived');

    await _save(tester, app);
    text = _file(root, quest).readAsStringSync();
    expect(text, isNot(contains('gx4_ajka-fence')));
    expect(text, isNot(contains('gx5_ajka-order')));
    expect(
      _file(
        root,
        'quests/garden/todos-deleted.garden.todo.yaml',
      ).readAsStringSync(),
      contains('gx4_ajka-fence'),
    );
    final archived = _file(
      root,
      'quests/garden/todos-archived.garden.todo.yaml',
    ).readAsStringSync();
    expect(archived, contains('gx0_ajka-dig'));
    expect(archived, contains('gx5_ajka-order'));
    await flow.shot(tester, 'saved');

    // The aggregate over every todo file under the root.
    await tapOn(tester, find.text('All files').last);
    await waitFor(
      tester,
      () =>
          tester.any(
            find.byKey(const Key('tom-todo-aggregate-row-kx1_ajka-shelf')),
          ) &&
          !tester.any(find.textContaining('Scanning')),
      timeout: const Duration(seconds: 20),
      what: 'the aggregate to read every todo file',
    );
    await flow.shot(tester, 'aggregate');
    await tapOn(
      tester,
      find.byKey(const Key('tom-todo-aggregate-row-kx1_ajka-shelf')),
    );
    await _realTime(tester);
    expect(
      (app.workspace.activeItem! as WebworkFileTab).path,
      'quests/kitchen/todos.kitchen.todo.yaml',
    );
    await flow.shot(tester, 'aggregate_opened_kitchen');
  });

  testWidgets('WONETESTA14-3: a Markdown file and a .env entry edited and '
      'saved, and a YAML file opened in Forge\'s YAML editor [1012]', (
    tester,
  ) async {
    final flow = UiFlow('14_3_markdown_env_yaml');
    final root = _writeFixture(flow);
    final app = await _bootWithRoot(tester, flow, root);

    await _openFromTree(tester, 'quests/garden/notes.md');
    expect(find.byKey(const Key('webwork-markdown-file')), findsOneWidget);
    expect(find.byType(TomMarkdownWysiwyg), findsOneWidget);
    await flow.shot(tester, 'markdown_rendered');
    await tapOn(tester, find.text('Markdown editor'));
    expect(find.byKey(const Key('webwork-markdown-editor')), findsOneWidget);
    final tab = app.workspace.activeItem! as WebworkFileTab;
    final edited = _notes.replaceFirst(
      'A plain note.',
      'A plain note, edited.',
    );
    // The edit as Forge's editor makes it: through the file's controller.
    _host(app).markdownFileFor(tab).controller.applyEdit(edited);
    await _realTime(tester);
    await flow.shot(tester, 'markdown_editor_edited');
    await _save(tester, app);
    expect(_file(root, 'quests/garden/notes.md').readAsStringSync(), edited);
    await flow.shot(tester, 'markdown_saved');

    await _openFromTree(tester, 'quests/garden/service.env');
    expect(find.byKey(const Key('tom-env-table')), findsOneWidget);
    expect(
      _under<Switch>(
        tester,
        find.byKey(const Key('tom-env-show-values')),
      ).value,
      isFalse,
    );
    _noEnvValueOnScreen(tester);
    await flow.shot(tester, 'env_table');
    await tapOn(tester, find.byKey(const Key('tom-env-active-OLD_TOKEN')));
    await tapOn(tester, find.byKey(const Key('tom-env-add')));
    await tester.enterText(find.byKey(const Key('tom-env-add-key')), 'PORT');
    await tester.enterText(find.byKey(const Key('tom-env-add-value')), '8080');
    await settle(tester);
    await tapOn(tester, find.byKey(const Key('tom-env-add-confirm')));
    _noEnvValueOnScreen(tester);
    await flow.shot(tester, 'env_edited');
    await tapOn(tester, find.text('Raw'));
    _noEnvValueOnScreen(tester);
    await flow.shot(tester, 'env_raw_masked');
    await _save(tester, app);
    expect(
      _file(root, 'quests/garden/service.env').readAsStringSync(),
      '# Garden service\n'
      'HOST=garden.local\n'
      'TOKEN="not-a-real-token"  # rotated monthly\n'
      'OLD_TOKEN=retired-value\n'
      'PORT=8080\n',
    );

    await _openFromTree(tester, 'quests/garden/beds.yaml');
    expect(find.byKey(const Key('webwork-yaml-editor')), findsOneWidget);
    await flow.shot(tester, 'yaml_editor');
  });

  testWidgets('WONETESTA14-4: files changed outside the app while open — a '
      'clean tab reloads, a dirty one asks — then save, relaunch and the tabs '
      'reopened [1012]', (tester) async {
    final flow = UiFlow('14_4_outside_change_and_relaunch');
    final root = _writeFixture(flow);
    var app = await _bootWithRoot(tester, flow, root);
    final browser = _host(app).browser;

    // A clean tab reloads when the browser learns the disk changed.
    await _openFromTree(tester, 'quests/garden/log.txt');
    expect(find.byKey(const Key('tom-text-editor')), findsOneWidget);
    await flow.shot(tester, 'text_open');
    _file(
      root,
      'quests/garden/log.txt',
    ).writeAsStringSync('first line\nwritten outside\n');
    await flow.real(tester, browser.refresh);
    await waitFor(
      tester,
      () => _under<TextField>(
        tester,
        find.byKey(const Key('tom-text-source')),
      ).controller!.text.contains('written outside'),
      what: 'the clean tab to reload',
    );
    await flow.shot(tester, 'clean_tab_reloaded');

    // A dirty tab is not touched: a save finds the change and asks.
    await _openFromTree(tester, 'quests/garden/notes.md');
    final notesTab = app.workspace.activeItem! as WebworkFileTab;
    app.workspace.setViewMode(notesTab, WebworkViewMode.source);
    await _realTime(tester);
    expect(find.byKey(const Key('webwork-markdown-editor')), findsOneWidget);
    final mine = _notes.replaceFirst('A plain note.', 'Mine.');
    _host(app).markdownFileFor(notesTab).controller.applyEdit(mine);
    await _realTime(tester);
    expect(
      _host(app).markdownFileFor(notesTab).session.dirty,
      isTrue,
      reason: 'the edit reached the file',
    );
    _file(
      root,
      'quests/garden/notes.md',
    ).writeAsStringSync(_notes.replaceFirst('A plain note.', 'Theirs.'));
    await tapOn(tester, find.byKey(const Key('webwork-action-save')));
    await waitFor(
      tester,
      () => tester.any(find.byKey(const Key('webwork-file-external'))),
      timeout: const Duration(seconds: 30),
      what: 'the save to find the change on disk',
    );
    expect(
      _file(root, 'quests/garden/notes.md').readAsStringSync(),
      contains('Theirs.'),
      reason: 'the save wrote nothing over it',
    );
    await flow.shot(tester, 'dirty_tab_asks');
    await tapOn(tester, find.byKey(const Key('webwork-file-keep-mine')));
    expect(find.text('Keep your version?'), findsOneWidget);
    await flow.shot(tester, 'keep_mine_confirm');
    await tapOn(tester, find.byKey(const Key('webwork-file-confirm')));
    await _save(tester, app);
    expect(_file(root, 'quests/garden/notes.md').readAsStringSync(), mine);
    await flow.shot(tester, 'kept_mine_and_saved');

    // Relaunch: the root, the area and the file tabs come back.
    await flow.quit(tester);
    app = await flow.boot(tester);
    await _realTime(tester, 40);
    // The side panel opens on its default area; the root and the tabs are
    // what a relaunch restores (D36 §1.2, D4 §3.1).
    await tapOn(tester, find.byKey(TomAreaLayout.leftTabKey(WebworkAreaIds.workspaceTab)));
    await _realTime(tester);
    expect(_host(app).browser.current?.path, root.path);
    expect(_row('quests'), findsOneWidget);
    final reopened = [
      for (final pane in app.workspace.panes)
        for (final tab in pane.tabs)
          if (tab is WebworkFileTab) tab.path,
    ];
    expect(
      reopened,
      containsAll(['quests/garden/log.txt', 'quests/garden/notes.md']),
    );
    await waitFor(
      tester,
      () =>
          tester.any(find.byKey(const Key('tom-text-source'))) ||
          tester.any(find.byKey(const Key('webwork-markdown-file'))),
      what: 'the reopened tab to draw',
    );
    await flow.shot(tester, 'relaunched');
  });
}
