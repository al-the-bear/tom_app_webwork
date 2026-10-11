/// wonetesta10 — D36 §3, §5: the Workspace area inside the real shell — the
/// activity bar entry, the tree, opening a file as a tab, the fallback view,
/// the quest-view entry and the header's hidden count.
library;

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/src/area/workspace_area.dart'
    show webworkShortPath;
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

import 'support/fixture_tree.dart';

WebworkAppState _state() {
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: WebworkInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [WebworkLocalFileSystemStorage()],
    ),
    keys: keys,
  );
}

Future<WebworkAppState> _pump(
  WidgetTester tester, {
  WebworkWorkspaceBrowser? browser,
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = _state();
  addTearDown(state.dispose);
  if (browser != null) registerWebworkWorkspace(state, browser: browser);
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: const Scaffold(body: WebworkShell()),
    ),
  ));
  await tester.pump();
  return state;
}

/// Lets real file work finish, then the frames it schedules.
Future<void> _real(WidgetTester tester, [Future<void> Function()? work]) async {
  // A file read started by a widget is a chain of real operations, each of
  // which completes only across one of these cycles.
  for (var i = 0; i < 12; i++) {
    await tester.pump();
    await tester.runAsync(() async {
      if (i == 0) await work?.call();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
  }
  await tester.pump();
}

void main() {
  late Directory root;
  setUp(() => root = webworkWriteFixtureTree());
  tearDown(() => root.deleteSync(recursive: true));

  testWidgets('WONETESTA10-A1: no registered browser, no Workspace in the '
      'activity bar (D36 §12) [1011]', (tester) async {
    await _pump(tester);
    expect(find.byKey(const Key('webwork-activity-workspace')), findsNothing);
    expect(find.byKey(const Key('webwork-activity-explorer')), findsOneWidget);
  });

  testWidgets('WONETESTA10-A2: a registered browser puts Workspace below '
      'Explorer; with no root the area offers nothing to add without a '
      'picker [1011]', (tester) async {
    final browser = WebworkWorkspaceBrowser();
    addTearDown(browser.dispose);
    final state = await _pump(tester, browser: browser);
    final explorer =
        tester.getTopLeft(find.byKey(const Key('webwork-activity-explorer')));
    final workspace =
        tester.getTopLeft(find.byKey(const Key('webwork-activity-workspace')));
    expect(workspace.dy, greaterThan(explorer.dy));
    await tester.tap(find.byKey(const Key('webwork-activity-workspace')));
    await tester.pump();
    expect(state.workspace.activityArea, WebworkActivityArea.workspace);
    expect(find.byKey(const Key('webwork-workspace-area')), findsOneWidget);
    expect(find.textContaining('No folder registered'), findsOneWidget);
    expect(find.byKey(const Key('webwork-workspace-add-first')), findsNothing);
  });

  testWidgets('WONETESTA10-A3: the tree, a folder opened, a file opened as a '
      'tab titled by its name and shown read-only with the §5.3 sentence '
      '[1011]', (tester) async {
    final browser = WebworkWorkspaceBrowser();
    addTearDown(browser.dispose);
    final state = await _pump(tester, browser: browser);
    await _real(tester, () => browser.addRoot(root.path, name: 'Fixture'));
    state.workspace.setActivityArea(WebworkActivityArea.workspace);
    await tester.pump();

    expect(find.byKey(const Key('webwork-workspace-row-alpha')), findsOneWidget);
    expect(find.text('Fixture'), findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-workspace-row-alpha')));
    await tester.pump();
    await tester.tap(
        find.byKey(const Key('webwork-workspace-row-alpha/notes.txt')));
    await _real(tester);

    final item = state.workspace.activeItem;
    expect(item, isA<WebworkFileTab>());
    expect((item! as WebworkFileTab).path, 'alpha/notes.txt');
    expect(state.workspace.activeTab, isNull,
        reason: 'a file tab is not a section tab');
    expect(find.text('notes.txt'), findsWidgets);
    expect(find.text(webworkNoEditorSentence), findsOneWidget);
    expect(find.byKey(const Key('webwork-file-text')), findsOneWidget);
  });

  testWidgets('WONETESTA10-A4: a click on a shown file reveals its tab; a '
      'middle-click opens a fresh one [1011]', (tester) async {
    final browser = WebworkWorkspaceBrowser();
    addTearDown(browser.dispose);
    final state = await _pump(tester, browser: browser);
    await _real(tester, () => browser.addRoot(root.path));
    state.workspace.setActivityArea(WebworkActivityArea.workspace);
    await tester.pump();
    final readme = find.byKey(const Key('webwork-workspace-row-README.md'));
    await tester.tap(readme);
    await tester.pump();
    await tester.tap(readme);
    await tester.pump();
    expect(state.workspace.activePane.tabs, hasLength(1));
    final gesture = await tester.startGesture(
      tester.getCenter(readme),
      buttons: kMiddleMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await gesture.up();
    await tester.pump();
    expect(state.workspace.activePane.tabs, hasLength(2));
  });

  testWidgets('WONETESTA10-A5: a binary file is refused with its reason '
      '[1011]', (tester) async {
    final browser = WebworkWorkspaceBrowser();
    addTearDown(browser.dispose);
    final state = await _pump(tester, browser: browser);
    await _real(tester, () => browser.addRoot(root.path));
    state.workspace.openFile(root: browser.current!.path, path: 'alpha/image.png');
    await _real(tester);
    expect(find.textContaining('not a text file'), findsOneWidget);
  });

  testWidgets('WONETESTA10-A6: Open quest view is offered on a quest-shaped '
      'folder only when a quest view is registered [1011]', (tester) async {
    final browser = WebworkWorkspaceBrowser();
    addTearDown(browser.dispose);
    final state = await _pump(tester, browser: browser);
    await _real(tester, () => browser.addRoot(root.path));
    state.workspace.setActivityArea(WebworkActivityArea.workspace);
    await tester.pump();
    final alpha = find.byKey(const Key('webwork-workspace-row-alpha'));

    await tester.tap(alpha, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Open quest view'), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    state.paneViews.register(WebworkPaneView(
      id: webworkQuestViewId,
      title: (tab) => 'Quest ${tab.path}',
      build: (context, tab) => Text('quest view of ${tab.path}'),
    ));
    await tester.tap(alpha, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open quest view'));
    await tester.pumpAndSettle();
    expect(state.workspace.activeItem, isA<WebworkViewTab>());
    expect(find.text('quest view of alpha'), findsOneWidget);
    expect(find.text('Quest alpha'), findsOneWidget);

    // The fixture's root holds no overview of its own name: not quest-shaped.
    expect(webworkIsQuestShaped(browser.tree!, ''), isFalse);
    expect(webworkIsQuestShaped(browser.tree!, 'beta'), isTrue);
  });

  testWidgets('WONETESTA10-A7: the header names the preset and counts what '
      'the filter hides [1011]', (tester) async {
    final browser = WebworkWorkspaceBrowser();
    addTearDown(browser.dispose);
    final state = await _pump(tester, browser: browser);
    await _real(tester, () => browser.addRoot(root.path));
    state.workspace.setActivityArea(WebworkActivityArea.workspace);
    await tester.pump();
    expect(find.text('All files'), findsOneWidget);
    final hidden = browser.model!.hiddenTotal;
    expect(find.text('$hidden hidden'), findsOneWidget);
    await _real(
      tester,
      () => browser.selectPreset(WebworkBuiltInPresets.questFolderName),
    );
    expect(find.text('Tom quest folder'), findsOneWidget);
    expect(browser.model!.hiddenTotal, greaterThan(hidden));
  });

  testWidgets('WONETESTA10-A8: a remembered file tab is restored when its '
      'file exists and dropped when it does not [1011]', (tester) async {
    final browser = WebworkWorkspaceBrowser();
    addTearDown(browser.dispose);
    final state = await _pump(tester, browser: browser);
    final path = p.normalize(root.path);
    state.workspace.restoreLayout(
      const [],
      WebworkWorkspaceLayout(panes: [
        WebworkPaneLayout(weight: 1, activeIndex: 0, tabs: [
          WebworkFileTabLayout(root: path, path: 'README.md'),
          WebworkFileTabLayout(root: path, path: 'gone.md'),
        ]),
      ]),
      fileExists: state.workspaceHost!.exists,
    );
    final tabs = state.workspace.activePane.tabs;
    expect(tabs, hasLength(1));
    expect((tabs.single as WebworkFileTab).path, 'README.md');
  });

  test('WONETESTA10-A9: the footer path keeps the folder\'s own name and '
      'shows the home folder as ~ [1011]', () {
    expect(webworkShortPath('/Users/me/notes', home: '/Users/me'), '~/notes');
    expect(webworkShortPath('/Users/me', home: '/Users/me'), '~');
    expect(
      webworkShortPath('/Users/me/a/b/c/d/notes', home: '/Users/me'),
      '~/a/…/d/notes',
    );
    expect(webworkShortPath('/srv/repos/al/x/y/z', home: '/home/alexis'),
        '/srv/…/y/z');
    expect(webworkShortPath(r'C:\Code\al\x\y\z'), r'C:\…\y\z');
    expect(webworkShortPath('/srv/a', home: '/srv/ab'), '/srv/a',
        reason: 'a sibling that shares the prefix is not home');
  });
}
