/// wonecmpc29 — D12 §4.2: one session state, every open document in it.
///
/// Two documents are hosted in a real `ForgeShellScaffold` with the module's
/// Explorer, Search and Boards views docked. Both documents live in the
/// module's one session `WebworkAppState`, so each view lists both — as the
/// standalone shell's areas do — while each Forge editor shows its own
/// document. The two fronts follow each other: activating a Forge tab puts
/// its document in front of the session, and opening a section of the other
/// document from the session brings that document's Forge tab forward.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _locatorA = 'mem:/vault/alpha.webwork.zip';
const _locatorB = 'mem:/vault/beta.webwork.zip';

/// A document with a root, a text section and a board, its ids derived from
/// [n] so the two documents share none.
({WebworkDocument document, String root, String text, String board}) _doc(
  int n,
  String name,
) {
  final root = 'c2900000-0000-4000-8000-00000000${n}001';
  final text = 'c2900000-0000-4000-8000-00000000${n}002';
  final board = 'c2900000-0000-4000-8000-00000000${n}003';
  final document = WebworkDocument.of(
    rootId: root,
    sections: [
      WebworkSection(
        id: root,
        headline: '$name root',
        type: WebworkSectionType.container,
        children: [
          WebworkChild(ref: WebworkRef(sectionId: text)),
          WebworkChild(ref: WebworkRef(sectionId: board)),
        ],
      ),
      WebworkSection(
        id: text,
        headline: 'Harbour $name',
        type: WebworkSectionType.text,
        content: const {
          'blocks': [
            {
              'type': 'paragraph',
              'data': {
                'delta': [
                  {'insert': 'Ships come in'},
                ],
              },
            },
          ],
        },
      ),
      WebworkSection(
        id: board,
        headline: '$name board',
        type: WebworkSectionType.kanban,
        content: const {
          'columns': [
            {
              'name': 'Open',
              'match': {'status': 'not-started'},
            },
          ],
        },
      ),
    ],
  );
  return (document: document, root: root, text: text, board: board);
}

class _Hosted {
  _Hosted(this.shell, this.module, this.navigatorKey);

  final DefaultShellApi shell;
  final WebworkForgeModule module;
  final GlobalKey<NavigatorState> navigatorKey;

  static _Hosted create(WidgetTester tester) {
    tester.view.physicalSize = const Size(1800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final navigatorKey = GlobalKey<NavigatorState>();
    final shell = DefaultShellApi.withDefaults(
      fileSystemSeed: const {},
      appName: 'wonecmpc29',
      navigatorKey: navigatorKey,
    );
    final module = WebworkForgeModule(navigatorKey: navigatorKey);
    module.activate(shell);
    (shell.modules as DefaultModuleRegistry).register(module);
    ForgeView view(String title) =>
        module.views.firstWhere((v) => v.title.value == title);
    shell.applications.add(
      ForgeApplication(
        id: 'wonecmpc29',
        title: 'wonecmpc29',
        layout: PanelLayout(
          leftPanel: PanelConfig(
            initialSize: 360,
            tabs: [
              PanelTabConfig(
                title: 'Webwork',
                icon: Icons.account_tree_outlined,
                sections: [
                  view('Webwork Explorer'),
                  view('Webwork Search'),
                  view('Webwork Boards'),
                ],
              ),
            ],
          ),
          rightPanel: const PanelConfig(initialSize: 200, tabs: []),
          bottomPanel: const PanelConfig(initialSize: 160, tabs: []),
          middlePanels: const [MiddlePanelConfig()],
        ),
      ),
      // The module's Webwork full-screen application was added first; the
      // Forge tabs live in this panel application.
      activate: true,
    );
    return _Hosted(shell, module, navigatorKey);
  }

  Widget widget() => MaterialApp(
    navigatorKey: navigatorKey,
    home: ForgeShellScaffold(
      shell: shell,
      layoutController: shell.layout as DefaultLayoutController,
      systemState: shell.systemState as DefaultSystemState,
      statusBarController: shell.statusBar,
      notificationManager: shell.notifications as DefaultNotificationManager,
    ),
  );

  /// Releases the module inside the test body: its sync loop holds a timer,
  /// which the binding checks for before any tear-down runs.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    module.deactivate();
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  testWidgets(
    'WONECMPC29-1: both documents are in the one session state, and the '
    'Explorer, Search and Boards views list both [1104]',
    (tester) async {
      final hosted = _Hosted.create(tester);
      final a = _doc(1, 'Alpha');
      final b = _doc(2, 'Beta');
      final editorA = hosted.module.hostOpened(
        WebworkOpenDocument(locator: _locatorA, document: a.document),
      )!;
      final editorB = hosted.module.hostOpened(
        WebworkOpenDocument(locator: _locatorB, document: b.document),
      )!;
      final app = hosted.module.app!;
      expect(identical(editorA.app, app), isTrue);
      expect(identical(editorB.app, app), isTrue);
      expect(app.workspace.documents.keys, [_locatorA, _locatorB]);
      // B is the active editor; A is open behind it.
      expect(hosted.module.activeEditor.value, same(editorB));

      // Each view as Forge renders it, one at a time so none is scrolled out.
      Future<void> show(String title) async {
        final view = hosted.module.views.firstWhere(
          (v) => v.title.value == title,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: Builder(builder: view.buildMain)),
          ),
        );
        await tester.pumpAndSettle();
      }

      // Explorer: both documents' roots.
      await show('Webwork Explorer');
      expect(find.text('Alpha root'), findsWidgets);
      expect(find.text('Beta root'), findsWidgets);

      // Boards: both documents' boards.
      await show('Webwork Boards');
      expect(
        find.byKey(Key('webwork-boards-board-${a.board}')),
        findsOneWidget,
      );
      expect(
        find.byKey(Key('webwork-boards-board-${b.board}')),
        findsOneWidget,
      );

      // Search: a hit in each document.
      await show('Webwork Search');
      await tester.enterText(
        find.byKey(const Key('webwork-search-field')),
        'Harbour',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(Key('webwork-search-hit-${a.text}')), findsOneWidget);
      expect(find.byKey(Key('webwork-search-hit-${b.text}')), findsOneWidget);

      await hosted.close(tester);
    },
  );

  testWidgets(
    'WONECMPC29-2: the Forge tab in front and the session front follow each '
    'other, and each editor shows only its own document\'s tabs [1104]',
    (tester) async {
      final hosted = _Hosted.create(tester);
      final a = _doc(1, 'Alpha');
      final b = _doc(2, 'Beta');
      final editorA = hosted.module.hostOpened(
        WebworkOpenDocument(locator: _locatorA, document: a.document),
      )!;
      final editorB = hosted.module.hostOpened(
        WebworkOpenDocument(locator: _locatorB, document: b.document),
      )!;
      await tester.pumpWidget(hosted.widget());
      await tester.pumpAndSettle();
      final app = hosted.module.app!;
      final layout = hosted.shell.layout as DefaultLayoutController;

      // B was opened last: its Forge tab and its section are in front.
      expect(hosted.shell.systemState.activeEditor, same(editorB));
      expect(app.workspace.activeTab?.documentLocator, _locatorB);

      // Activating A's Forge tab puts A's latest section in front.
      layout.openEditor(editorA, editorA.uri);
      await tester.pumpAndSettle();
      expect(hosted.module.activeEditor.value, same(editorA));
      expect(
        app.workspace.activeTab?.target,
        WebworkSectionTarget(_locatorA, a.root),
      );

      // A's editor shows A's tabs only, never B's.
      app.workspace.openSection(locator: _locatorA, sectionId: a.text);
      await tester.pumpAndSettle();
      expect(find.text('Harbour Alpha'), findsWidgets);
      final row = find.byKey(const Key('webwork-tab-row'));
      expect(
        find.descendant(of: row, matching: find.text('Beta root')),
        findsNothing,
      );

      // Opening B's section from the session — an Explorer row, a search hit
      // — brings B's Forge tab forward, showing that section.
      app.workspace.openSection(locator: _locatorB, sectionId: b.text);
      await tester.pumpAndSettle();
      expect(hosted.shell.systemState.activeEditor, same(editorB));
      expect(app.workspace.latestTabFor(_locatorB)?.sectionId, b.text);
      expect(app.workspace.latestTabFor(_locatorA)?.sectionId, a.text);

      // Closing B's Forge tab closes B in the session; A stays.
      layout.closeEditor(editorB);
      await tester.pumpAndSettle();
      expect(app.workspace.documents.keys, [_locatorA]);
      expect(hosted.module.openEditors.keys, [_locatorA]);

      await hosted.close(tester);
    },
  );
}
