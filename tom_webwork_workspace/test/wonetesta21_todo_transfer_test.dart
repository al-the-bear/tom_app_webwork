/// wonetesta21 — D36 §10: todos move and copy between a C3 section and a
/// todo file, by the clipboard and by drag, in both directions, with the id
/// rules, the reference back, the links left behind, and one undo entry on
/// each side.
///
/// The section and the file are open side by side in the real shell, the
/// section through the real D8 checklist.
@Timeout(Duration(seconds: 180))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import 'package:tom_todo_ui/tom_todo_ui.dart';

import 'support/todo_fixtures.dart';

late Directory _root;
const _todoPath = 'quest/todos.garden.todo.yaml';
const _locator = 'mem:/handbook.webwork';
const _docRoot = '00000000-0000-4000-8000-0000000021c1';
const _list = '00000000-0000-4000-8000-0000000021c2';
const _a = '0a000000-0000-4000-8000-0000000021d1';
const _b = '0b000000-0000-4000-8000-0000000021d2';

File _file(String path) => File(p.join(_root.path, path));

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

WebworkDocument _handbook() {
  final document = WebworkDocument.of(rootId: _docRoot, sections: [
    WebworkSection(
      id: _docRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: _list))],
    ),
    WebworkSection(
      id: _list,
      headline: 'Tasks',
      type: WebworkSectionType.todo,
      content: const WebworkTodoCodec().contentFromList(WebworkTodoList(items: [
        TomItem(id: _a, headline: 'Sharpen the hoe', dependencies: [_b]),
        TomItem(id: _b, headline: 'Buy seeds', tags: ['shop'],
            due: DateTime.utc(2026, 11, 2)),
        // Collides with the file's second todo on a move into the section.
        TomItem(id: 'gx2_ajka-water', headline: 'Water (section)'),
      ])),
    ),
  ]);
  document.markClean();
  return document;
}

/// The clipboard, as the platform channel sees it.
String? _clipboard;

void _mockClipboard(WidgetTester tester) {
  _clipboard = null;
  WebworkTodoClipboard.instance.reset();
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      switch (call.method) {
        case 'Clipboard.setData':
          _clipboard = (call.arguments as Map)['text'] as String?;
          return null;
        case 'Clipboard.getData':
          return _clipboard == null ? null : {'text': _clipboard};
      }
      return null;
    },
  );
  addTearDown(() => tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));
}

Future<(WebworkAppState, WebworkDocument, WebworkLocalWorkspaceHost)> _open(
    WidgetTester tester) async {
  tester.view.physicalSize = const Size(1800, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  _mockClipboard(tester);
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
  state.registry.register(
    WebworkSectionType.todo,
    (context, data) => WebworkTodoChecklist(
      key: ValueKey(data.section.id),
      section: data.section,
      onChanged: data.onChanged,
    ),
  );
  final browser = WebworkWorkspaceBrowser();
  final host = registerWebworkWorkspace(
    state,
    browser: browser,
    clock: () => DateTime(2026, 10, 12, 21),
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
  final document = _handbook();
  state.workspace
    ..openDocument(WebworkOpenDocument(locator: _locator, document: document))
    ..openFile(root: _root.path, path: _todoPath)
    ..openSection(locator: _locator, sectionId: _list, split: true);
  await _real(tester);
  return (state, document, host);
}

List<TomItem> _sectionItems(WebworkDocument d) =>
    const WebworkTodoCodec().listFromSection(d.sections[_list]!).items;

TomTodoFile _fileNow(WebworkLocalWorkspaceHost host) =>
    TomTodoFile.parse(host
        .openSessionFor(WebworkFileTab(root: _root.path, path: _todoPath))!
        .text);

Finder _sectionRow(String id) =>
    find.byWidgetPredicate((w) => w is TomTodoRow && w.item.id == id);

Future<void> _rowMenu(WidgetTester tester, String id, String item) async {
  await tester.tap(find.descendant(
      of: _sectionRow(id), matching: find.byTooltip('Todo options')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key(item)));
  await _real(tester);
}

Future<void> _confirm(WidgetTester tester) async {
  expect(find.byKey(const Key('webwork-todo-transfer-dialog')), findsOneWidget);
  await tester.tap(find.byKey(const Key('webwork-todo-transfer-ok')));
  await _real(tester);
}

/// Drags [from] to the centre of [to], with [copy] holding the copy key.
Future<void> _drag(WidgetTester tester, Finder from, Finder to,
    {bool copy = false}) async {
  final gesture = await tester.startGesture(tester.getCenter(from));
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.moveBy(const Offset(20, 0));
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.moveTo(tester.getCenter(to));
  await tester.pump(const Duration(milliseconds: 50));
  if (copy) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await gesture.up();
  if (copy) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  await _real(tester);
}

void main() {
  setUp(() {
    _root = Directory.systemTemp.createTempSync('wonetesta21_transfer_');
    _file(_todoPath)
      ..createSync(recursive: true)
      ..writeAsStringSync(questTodoFile);
    _file('schemas/todo.schema.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(todoSchema);
  });
  tearDown(() => _root.deleteSync(recursive: true));

  test('WONETESTA21-F1: into a file every todo gets a date-code id from the '
      'base series, a reference back and a description [1012]', () {
    final transfer = WebworkTodoTransfer(
      todos: [
        TomItem(id: _a, headline: 'Sharpen the hoe', dependencies: [_b]),
        TomItem(id: _b, headline: 'Buy seeds', description: 'Beans.'),
      ],
      source: const WebworkTodoTransferSource(
          kind: WebworkTodoTransferSourceKind.section,
          label: 'Handbook § Tasks'),
    ).asMove();
    final landed = webworkTodosIntoFile(transfer,
        base: 'gx4',
        existingIds: {'gx1_ajka-plant', 'gx5_ajlv-old'},
        when: DateTime(2026, 10, 12, 21));
    expect([for (final t in landed) t.id],
        ['gx4_ajlv-sharpen-the-hoe', 'gx6_ajlv-buy-seeds']);
    expect(landed.first.description, 'Sharpen the hoe');
    expect(landed.last.description, 'Beans.');
    expect(landed.first.dependencies, [_b]);
    expect(landed.first.links.external.single.description,
        'moved from Handbook § Tasks, item $_a');
  });

  testWidgets('WONETESTA21-W1: a section todo copied and pasted into the file '
      'gets a file id and a reference; the file stays valid [1012]',
      (tester) async {
    final (_, document, host) = await _open(tester);
    await _rowMenu(tester, _b, 'tom-todo-row-copy');
    expect(webworkParseTodoTransferText(_clipboard!)!.single.id, _b);

    await tester.tap(find.byKey(const Key('webwork-todo-paste')).first);
    await _real(tester);
    // The base is the file's next one; the ids follow from it.
    expect(
        tester
            .widget<TextField>(
                find.byKey(const Key('webwork-todo-transfer-base')))
            .controller!
            .text,
        'gx4');
    await _confirm(tester);

    final pasted = _fileNow(host).entryFor('gx4_ajlv-buy-seeds');
    expect(pasted, isNotNull);
    final todo = pasted!.item!;
    expect(todo.tags, ['shop']);
    expect(todo.due, DateTime.utc(2026, 11, 2));
    expect(todo.description, 'Buy seeds');
    expect(todo.links.external.single.description,
        'copied from Handbook § Tasks, item $_b');
    // The section kept its todo.
    expect([for (final t in _sectionItems(document)) t.id], contains(_b));
    await _real(tester);
    expect(find.text('Valid'), findsOneWidget);
  });

  testWidgets('WONETESTA21-W2: a file todo cut and pasted into the section '
      'keeps its id when free, takes a fresh one on a collision; one undo '
      'entry on each side [1012]', (tester) async {
    final (state, document, host) = await _open(tester);
    final tab = WebworkFileTab(root: _root.path, path: _todoPath);
    final fileHistory = host.openSessionFor(tab)!.history.length;

    // Select two file todos, cut them.
    await tester.tap(find.byKey(const Key('webwork-todo-select-mode')).first);
    await tester.pump();
    await tester.tap(find.byKey(const Key('todo-select-gx1_ajka-plant')));
    await tester.tap(find.byKey(const Key('todo-select-gx2_ajka-water')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('webwork-todo-cut')).first);
    await _real(tester);
    expect(_fileNow(host).entryFor('gx1_ajka-plant'), isNull);
    expect(_fileNow(host).entryFor('gx2_ajka-water'), isNull);
    expect(host.openSessionFor(tab)!.history.length, fileHistory + 1);

    // Paste into the section (its paste is the last bar's).
    final undoBefore = state.undoFor(_locator)!.undoCount;
    await tester.tap(find.byKey(const Key('webwork-todo-paste')).last);
    await _real(tester);
    await _confirm(tester);
    final items = _sectionItems(document);
    final plant = items.firstWhere((t) => t.headline == 'Plant the beds');
    final water = items.firstWhere((t) => t.headline == 'Water');
    expect(plant.id, 'gx1_ajka-plant');
    expect(water.id, isNot('gx2_ajka-water'));
    expect(plant.links.external.single.description,
        'moved from $_todoPath, item gx1_ajka-plant');
    expect(state.undoFor(_locator)!.undoCount, undoBefore + 1);

    // A second paste of the same cut is a copy: fresh ids.
    await tester.tap(find.byKey(const Key('webwork-todo-paste')).last);
    await _real(tester);
    await _confirm(tester);
    expect(_sectionItems(document).where((t) => t.headline == 'Plant the beds'),
        hasLength(2));
  });

  testWidgets('WONETESTA21-W3: dragging a section todo onto the file moves '
      'it, says which links now point across, and is one undo entry on each '
      'side [1012]', (tester) async {
    final (state, document, host) = await _open(tester);
    final undoBefore = state.undoFor(_locator)!.undoCount;
    await _drag(tester, find.byKey(const Key('webwork-todo-drag-$_b')),
        find.byKey(const Key('tom-todo-file-list')));
    expect(find.byKey(const Key('webwork-todo-transfer-links')), findsOneWidget);
    expect(find.textContaining('$_a (dependencies) names $_b'), findsOneWidget);
    await _confirm(tester);

    expect([for (final t in _sectionItems(document)) t.id], isNot(contains(_b)));
    expect(_fileNow(host).entryFor('gx4_ajlv-buy-seeds'), isNotNull);
    // The link is kept, not rewritten.
    expect(_sectionItems(document).first.dependencies, [_b]);
    expect(state.undoFor(_locator)!.undoCount, undoBefore + 1);
  });

  testWidgets('WONETESTA21-W4: dragging a file todo onto the section with the '
      'copy key copies it; a plain drag moves it [1012]', (tester) async {
    final (_, document, host) = await _open(tester);
    await _drag(
      tester,
      find.byKey(const Key('webwork-todo-file-drag-gx3_ajka-harvest')),
      find.byKey(const Key('webwork-todo-drop-$_list')),
      copy: true,
    );
    await _confirm(tester);
    expect(_fileNow(host).entryFor('gx3_ajka-harvest'), isNotNull);
    final copied =
        _sectionItems(document).firstWhere((t) => t.headline == 'Harvest');
    expect(copied.id, isNot('gx3_ajka-harvest'));
    expect(copied.workflow!.decisions.single.decision, 'Mornings.');

    await _drag(
      tester,
      find.byKey(const Key('webwork-todo-file-drag-gx1_ajka-plant')),
      find.byKey(const Key('webwork-todo-drop-$_list')),
    );
    await _confirm(tester);
    expect(_fileNow(host).entryFor('gx1_ajka-plant'), isNull);
    expect(_sectionItems(document).map((t) => t.id),
        contains('gx1_ajka-plant'));
  });

  testWidgets('WONETESTA21-W5: todo YAML copied from a text editor pastes as '
      'todos; other text is refused with a sentence [1012]', (tester) async {
    final (_, document, _) = await _open(tester);
    _clipboard = '- id: tx1_ajlv-from-text\n  title: From a text editor\n'
        '  description: d\n  status: not-started\n';
    await tester.tap(find.byKey(const Key('webwork-todo-paste')).last);
    await _real(tester);
    expect(find.textContaining('From the clipboard.'), findsOneWidget);
    await _confirm(tester);
    // Text is a copy: a fresh id, and the id it came with in its reference.
    final pasted = _sectionItems(document)
        .firstWhere((t) => t.headline == 'From a text editor');
    expect(pasted.id, isNot('tx1_ajlv-from-text'));
    expect(pasted.links.external.single.description,
        'copied from the clipboard, item tx1_ajlv-from-text');

    _clipboard = 'just words';
    await tester.tap(find.byKey(const Key('webwork-todo-paste')).last);
    await _real(tester);
    expect(find.text('The clipboard holds no todos.'), findsOneWidget);
  });

  testWidgets('WONETESTA21-W6: a card dragged from the file\'s board onto the '
      'section moves the todo out of the file, named by its file [1012]',
      (tester) async {
    final (_, document, host) = await _open(tester);
    await tester.tap(find.text('Board').first);
    await _real(tester);
    final card = find
        .ancestor(of: find.text('Plant the beds'), matching: find.byType(Card))
        .first;
    await _drag(tester, card, find.byKey(const Key('webwork-todo-drop-$_list')));
    await _confirm(tester);
    expect(_fileNow(host).entryFor('gx1_ajka-plant'), isNull);
    final moved =
        _sectionItems(document).firstWhere((t) => t.headline == 'Plant the beds');
    expect(moved.id, 'gx1_ajka-plant');
    expect(moved.links.external.single.description,
        'moved from $_todoPath, item gx1_ajka-plant');
  });
}
