/// wonetesta10 — the shell's half of D36: file kinds by name (§5.1), and file
/// and view tabs beside section tabs (§5.4) — opened, persisted and restored.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// A host that draws its area and its file tabs as labels.
class _StubHost implements WebworkWorkspaceHost {
  @override
  Widget buildArea(BuildContext context) => const Text('stub area');

  @override
  Widget buildFileTab(BuildContext context, WebworkFileTab tab) =>
      Text('stub file ${tab.path}');

  @override
  bool exists(String root, String path) => true;

  @override
  bool isDirty(WebworkFileTab tab) => false;

  @override
  Future<bool> mayClose(BuildContext context, WebworkFileTab tab) async => true;

  @override
  Listenable get changes => const _Never();

  @override
  List<WebworkFileTab> get dirtyFiles => const [];

  @override
  Future<bool> save(BuildContext context, WebworkFileTab tab) async => true;

  @override
  Future<bool> settle(BuildContext context, WebworkFileTab tab) async => true;

  @override
  bool canUndo(WebworkFileTab tab) => false;

  @override
  bool canRedo(WebworkFileTab tab) => false;

  @override
  Future<void> undo(BuildContext context, WebworkFileTab tab) async {}

  @override
  Future<void> redo(BuildContext context, WebworkFileTab tab) async {}
}

class _Never implements Listenable {
  const _Never();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

WebworkAppState _state() {
  final keys = WebworkKeyController(
    provider: WebworkMemoryKeyRegistry(),
    store: WebworkInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );
}

Widget _shell(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

void main() {
  group('WONETESTA10-K file kinds', () {
    test('WONETESTA10-K1: the kind follows the name, first row winning '
        '[1011]', () {
      expect(webworkFileKindOf('a.webwork.zip'), WebworkFileKind.document);
      expect(webworkFileKindOf('a.webwork.kdbx'), WebworkFileKind.document);
      expect(webworkFileKindOf('a.webwork', isDirectory: true),
          WebworkFileKind.document);
      expect(webworkFileKindOf('notes', isDirectory: true), isNull);
      expect(webworkFileKindOf('todos.q.todo.yaml'), WebworkFileKind.todoFile);
      expect(webworkFileKindOf('README.MD'), WebworkFileKind.markdown);
      expect(webworkFileKindOf('.env'), WebworkFileKind.env);
      expect(webworkFileKindOf('.env.local'), WebworkFileKind.env);
      expect(webworkFileKindOf('test_secrets.env'), WebworkFileKind.env);
      expect(webworkFileKindOf('config.yml'), WebworkFileKind.yaml);
      expect(webworkFileKindOf('a.dart'), WebworkFileKind.text);
    });

    test('WONETESTA10-K2: text or binary is the one question the content '
        'answers [1011]', () {
      expect(webworkFileKindOf('a.bin', head: [0x41, 0x00, 0x42]),
          WebworkFileKind.binary);
      expect(webworkFileKindOf('a.txt', head: 'héllo'.codeUnits),
          WebworkFileKind.binary,
          reason: 'Latin-1 bytes are not UTF-8');
      expect(webworkFileKindOf('a.txt', head: [0xC3, 0xA9]),
          WebworkFileKind.text);
      expect(webworkFileKindOf('a.txt', head: [0xFF, 0xFE, 0x41, 0x00]),
          WebworkFileKind.text,
          reason: 'a UTF-16 byte-order mark');
      expect(webworkFileKindOf('a.txt', head: [0x41, 0xE2, 0x82]),
          WebworkFileKind.text,
          reason: 'a prefix may end inside a character');
      expect(webworkFileKindOf('x.md', head: [0x00]), WebworkFileKind.markdown,
          reason: 'a named kind is never second-guessed by content');
    });

    test('WONETESTA10-K3: todo file families and siblings, the suffix on the '
        'first dot-segment [1011]', () {
      final quest = WebworkTodoFileName.parse('todos.webwork.todo.yaml')!;
      expect(quest.family, WebworkTodoFileFamily.quest);
      expect(quest.sibling, WebworkTodoFileSibling.live);
      expect(quest.quest, 'webwork');
      final archived =
          WebworkTodoFileName.parse('todos-archived.webwork.todo.yaml')!;
      expect(archived.sibling, WebworkTodoFileSibling.archived);
      final session = WebworkTodoFileName.parse(
          'session-todo-deleted.mbp.webwork.todo.yaml')!;
      expect(session.family, WebworkTodoFileFamily.session);
      expect(session.sibling, WebworkTodoFileSibling.deleted);
      expect(session.host, 'mbp');
      expect(session.quest, 'webwork');
      expect(WebworkTodoFileName.parse('review.todo.yaml')!.family,
          WebworkTodoFileFamily.other);
      expect(WebworkTodoFileName.parse('todos.yaml'), isNull);
    });
  });

  group('WONETESTA10-L tabs', () {
    test('WONETESTA10-L1: a file opens in the active pane, a second open '
        'reveals it, newTab adds another [1011]', () {
      final ws = WebworkWorkspaceController();
      final a = ws.openFile(root: '/r', path: 'a.md');
      expect(ws.activeItem, same(a));
      expect(ws.activeTab, isNull);
      expect(ws.openFile(root: '/r', path: 'a.md'), same(a));
      expect(ws.activePane.tabs, hasLength(1));
      ws.openFile(root: '/r', path: 'a.md', newTab: true);
      expect(ws.activePane.tabs, hasLength(2));
      expect(a.name, 'a.md');
    });

    test('WONETESTA10-L2: section, file and view tabs survive the layout\'s '
        'stored form [1011]', () {
      final ws = WebworkWorkspaceController()
        ..openFile(root: '/r', path: 'x/a.md')
        ..openView(viewId: 'quest', root: '/r', path: 'x');
      ws.setViewMode(ws.activePane.tabs.first, WebworkViewMode.split);
      final layout = WebworkWorkspaceLayout.decode(ws.layout.encode());
      final tabs = layout.panes.single.tabs;
      expect(tabs[0], isA<WebworkFileTabLayout>());
      final file = tabs[0] as WebworkFileTabLayout;
      expect((file.root, file.path, file.viewMode),
          ('/r', 'x/a.md', WebworkViewMode.split));
      final view = tabs[1] as WebworkViewTabLayout;
      expect((view.viewId, view.root, view.path), ('quest', '/r', 'x'));
    });

    test('WONETESTA10-L3: with no browser to say they exist, remembered file '
        'and view tabs are dropped [1011]', () {
      final ws = WebworkWorkspaceController();
      ws.restoreLayout(
        const [],
        const WebworkWorkspaceLayout(panes: [
          WebworkPaneLayout(weight: 1, activeIndex: 0, tabs: [
            WebworkFileTabLayout(root: '/r', path: 'a.md'),
            WebworkViewTabLayout(viewId: 'quest', root: '/r', path: 'q'),
          ]),
        ]),
      );
      expect(ws.activePane.tabs, isEmpty);
      ws.restoreLayout(
        const [],
        const WebworkWorkspaceLayout(panes: [
          WebworkPaneLayout(weight: 1, activeIndex: 1, tabs: [
            WebworkFileTabLayout(root: '/r', path: 'a.md'),
            WebworkViewTabLayout(viewId: 'quest', root: '/r', path: 'q'),
          ]),
        ]),
        fileExists: (root, path) => true,
      );
      expect(ws.activePane.tabs, hasLength(2));
      expect(ws.activeItem, isA<WebworkViewTab>());
    });

    test('WONETESTA10-L4: Reset pane layout keeps one tab per file [1011]', () {
      final ws = WebworkWorkspaceController()..openFile(root: '/r', path: 'a');
      ws.splitRight();
      ws.openFile(root: '/r', path: 'a');
      expect(ws.panes, hasLength(2));
      ws.resetLayout();
      expect(ws.panes.single.tabs, hasLength(1));
    });
  });

  group('WONETESTA10-H the shell seam', () {
    testWidgets('WONETESTA10-H1: with no host — the browser root, Forge — '
        'there is no Workspace area [1011]', (tester) async {
      final state = _state();
      addTearDown(state.dispose);
      await tester.pumpWidget(_shell(state));
      expect(find.byKey(const Key('webwork-activity-workspace')), findsNothing);
      expect(find.byKey(const Key('webwork-activity-explorer')), findsOneWidget);
    });

    testWidgets('WONETESTA10-H2: a registered host adds the area and draws '
        'file tabs [1011]', (tester) async {
      final state = _state()..workspaceHost = _StubHost();
      addTearDown(state.dispose);
      await tester.pumpWidget(_shell(state));
      await tester.tap(find.byKey(const Key('webwork-activity-workspace')));
      await tester.pump();
      expect(find.text('stub area'), findsOneWidget);
      state.workspace.openFile(root: '/r', path: 'notes/a.md');
      await tester.pump();
      expect(find.text('stub file notes/a.md'), findsOneWidget);
      expect(find.text('a.md'), findsWidgets);
    });
  });
}
