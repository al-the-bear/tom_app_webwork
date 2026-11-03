/// woneqrb13 — D12 §3.3 / §4.1: the tree-node, cell and card context menus
/// of a hosted document are Forge's, drawn from the action table.
///
/// The document is hosted in a real `ForgeShellScaffold` with the module
/// registered and its Explorer view docked. A right-click on a grid cell, on
/// a board card and on an Explorer row reaches Forge's context menu through
/// the state's `contextMenuHost`: the table's entries applicable at that
/// focus appear, each enabled exactly when the table offers it there and
/// carrying the table's reason as a tooltip otherwise, the surface's own
/// commands follow, and a chosen entry runs as one entry on the document's
/// undo stack.
library;

import 'package:tom_formula/tom_formula.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_forge_core/tom_forge_core.dart'
    show ForgeContextTarget;
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';

const _locator = 'mem:/vault/menus.webwork.zip';
const _idRoot = 'e0b13000-0000-4000-8000-000000000001';
const _idText = 'e0b13000-0000-4000-8000-000000000002';
const _idSheet = 'e0b13000-0000-4000-8000-000000000003';
const _idTodos = 'e0b13000-0000-4000-8000-000000000004';
const _idBoard = 'e0b13000-0000-4000-8000-000000000005';

WebworkDocument _doc() => WebworkDocument.of(
  rootId: _idRoot,
  sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Plan',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: _idText)),
        WebworkChild(ref: WebworkRef(sectionId: _idSheet)),
        WebworkChild(ref: WebworkRef(sectionId: _idTodos)),
        WebworkChild(ref: WebworkRef(sectionId: _idBoard)),
      ],
    ),
    WebworkSection(
      id: _idText,
      headline: 'Notes',
      type: WebworkSectionType.text,
      content: const {
        'blocks': [
          {
            'type': 'paragraph',
            'data': {
              'delta': [
                {'insert': 'Hello world'},
              ],
            },
          },
        ],
      },
    ),
    WebworkSection(
      id: _idSheet,
      headline: 'Numbers',
      type: WebworkSectionType.spreadsheet,
      content: const {
        'columns': [
          {'key': 'A'},
          {'key': 'B'},
        ],
        'cells': {
          'A1': {'value': 'forty-two'},
        },
      },
    ),
    WebworkSection(
      id: _idTodos,
      headline: 'Tasks',
      type: WebworkSectionType.todo,
      content: const {
        'items': [
          {'id': 'i1', 'title': 'Write it', 'status': 'not-started'},
        ],
      },
    ),
    WebworkSection(
      id: _idBoard,
      headline: 'Board',
      type: WebworkSectionType.kanban,
      content: const {
        'columns': [
          {
            'name': 'Open',
            'match': {'status': 'not-started'},
          },
          {
            'name': 'Done',
            'match': {'status': 'completed'},
          },
        ],
      },
    ),
  ],
);

WebworkAppState _state() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );
  registerWebworkContentViews(app);
  app.workspace.openDocument(
    WebworkOpenDocument(locator: _locator, document: _doc()),
  );
  return app;
}

/// A hosted document inside a real Forge shell: the module registered and
/// active, its Explorer docked, the document's editor open in the middle.
class _Hosted {
  _Hosted._(
    this.shell,
    this.module,
    this.app,
    this.editor,
    this.application,
    this.navigatorKey,
  );

  final GlobalKey<NavigatorState> navigatorKey;
  final DefaultShellApi shell;
  final WebworkForgeModule module;
  final WebworkAppState app;
  final ForgeWebworkEditor editor;
  final ForgeApplication application;

  static _Hosted create(WidgetTester tester, {required String section}) {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final navigatorKey = GlobalKey<NavigatorState>();
    final shell = DefaultShellApi.withDefaults(
      fileSystemSeed: const {},
      appName: 'woneqrb13',
      navigatorKey: navigatorKey,
    );
    final module = WebworkForgeModule(navigatorKey: navigatorKey);
    module.activate(shell);
    (shell.modules as DefaultModuleRegistry).register(module);
    addTearDown(module.deactivate);

    final app = _state();
    app.workspace.openSection(locator: _locator, sectionId: section);
    final editor = ForgeWebworkEditor(app: app, documentLocator: _locator);
    addTearDown(editor.dispose);
    addTearDown(app.dispose);
    // What `openDocument` binds to every state it opens; this state is
    // assembled by the test, so it is bound here.
    app.contextMenuHost = module.showContextMenu;

    final explorer = module.views.firstWhere(
      (v) => v.title.value == 'Webwork Explorer',
    );
    final application = ForgeApplication(
      id: 'woneqrb13',
      title: 'woneqrb13',
      layout: PanelLayout(
        leftPanel: PanelConfig(
          initialSize: 320,
          tabs: [
            PanelTabConfig(
              title: 'Explorer',
              icon: Icons.account_tree_outlined,
              sections: [explorer],
            ),
          ],
        ),
        rightPanel: const PanelConfig(initialSize: 200, tabs: []),
        bottomPanel: const PanelConfig(initialSize: 160, tabs: []),
        middlePanels: const [MiddlePanelConfig()],
      ),
    );
    shell.applications.add(application);
    (shell.layout as DefaultLayoutController).openEditor(editor, editor.uri);
    return _Hosted._(shell, module, app, editor, application, navigatorKey);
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
}

/// The shared entries Forge drew, by action id, with their enablement and
/// tooltip.
Map<String, ({bool enabled, String? reason})> _drawnShared(
  WidgetTester tester,
) {
  final shared = {for (final a in webworkActions) a.id};
  final drawn = <String, ({bool enabled, String? reason})>{};
  for (final item in tester.widgetList<PopupMenuItem<ForgeContextMenuEntry>>(
    find.byType(PopupMenuItem<ForgeContextMenuEntry>),
  )) {
    final key = item.key;
    if (key is! ValueKey<String>) continue;
    const prefix = 'forge-context-menu:';
    final id = key.value.substring(prefix.length);
    if (!shared.contains(id)) continue;
    final child = item.child;
    drawn[id] = (
      enabled: item.enabled,
      reason: child is Tooltip ? child.message : null,
    );
  }
  return drawn;
}

/// Every shared entry is drawn exactly where the table applies it, enabled
/// exactly when the table offers it, and disabled with the table's reason.
void _expectTableMenu(
  WidgetTester tester,
  WebworkAppState app,
  WebworkActionFocus focus,
) {
  final drawn = _drawnShared(tester);
  expect(
    drawn.keys.toSet(),
    {for (final a in webworkActionsAt(focus)) a.id},
    reason: 'the entries are the table\'s, applicable at $focus',
  );
  for (final action in webworkActionsAt(focus)) {
    final reason = action.unavailable(app, focus);
    final entry = drawn[action.id]!;
    expect(entry.enabled, reason == null, reason: action.id);
    expect(entry.reason, reason, reason: action.id);
  }
}

Future<void> _close(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'WONEQRB13-1: a right-click on a hosted sheet cell draws the table\'s '
    'entries, disabled ones with their reasons, then the grid\'s own '
    'commands [1005]',
    (tester) async {
      final hosted = _Hosted.create(tester, section: _idSheet);
      await tester.pumpWidget(hosted.widget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('forty-two'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();

      final focus = WebworkActionFocus.of(hosted.app);
      expect(focus.kind, WebworkFocusKind.cell);
      expect(focus.cell, const CellAddress(0, 1));
      _expectTableMenu(tester, hosted.app, focus);
      final drawn = _drawnShared(tester);
      expect(drawn[webworkSheetInsertRowAbove]!.enabled, isTrue);
      expect(drawn.keys, isNot(contains(webworkBoardMoveCardId)));
      // At least one entry is disabled, and carries why.
      final disabled = drawn.values.where((e) => !e.enabled);
      expect(disabled, isNotEmpty);
      for (final entry in disabled) {
        expect(entry.reason, isNotNull);
        expect(find.byTooltip(entry.reason!), findsWidgets);
      }
      // The grid's own commands, after the table's; its performance of a
      // table entry is not drawn twice.
      final own = find.byKey(const Key('forge-context-menu:clipboard.copy'));
      expect(own, findsOneWidget);
      expect(
        find.byKey(const Key('forge-context-menu:$webworkSheetInsertRowAbove')),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(own).dy,
        greaterThan(
          tester
              .getTopLeft(
                find.byKey(const Key('forge-context-menu:$webworkExtractId')),
              )
              .dy,
        ),
      );
      // Nothing of the grid's own menu, and nothing of Forge's generic one.
      expect(
        find.byKey(const Key('webwork-sheet-command-clipboard.copy')),
        findsNothing,
      );
      expect(find.text('Edit Action Bar...'), findsNothing);
      await _close(tester);
    },
  );

  testWidgets(
    'WONEQRB13-2: an entry chosen from the cell menu runs at the cell, as one '
    'entry on the document\'s undo stack [1005]',
    (tester) async {
      final hosted = _Hosted.create(tester, section: _idSheet);
      await tester.pumpWidget(hosted.widget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('forty-two'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('forge-context-menu:$webworkSheetInsertRowAbove')),
      );
      await tester.pumpAndSettle();

      final sheet =
          hosted.app.workspace.documents[_locator]!.sections[_idSheet]!;
      expect((sheet.content['cells'] as Map)['A2'], {'value': 'forty-two'});
      expect(hosted.app.undoFor(_locator)!.undoCount, 1);
      expect(find.text('forty-two'), findsWidgets);
    },
  );

  testWidgets(
    'WONEQRB13-3: a right-click on a hosted board card draws the table\'s '
    'card entries, and Move card runs through the board\'s own flow [1005]',
    (tester) async {
      final hosted = _Hosted.create(tester, section: _idBoard);
      await tester.pumpWidget(hosted.widget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Write it'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();

      final focus = WebworkActionFocus.of(hosted.app);
      expect(focus.kind, WebworkFocusKind.card);
      _expectTableMenu(tester, hosted.app, focus);
      final drawn = _drawnShared(tester);
      expect(drawn[webworkBoardMoveCardId]!.enabled, isTrue);
      expect(drawn.keys, isNot(contains(webworkSheetInsertRowAbove)));
      // The board's own menu is not drawn beside Forge's.
      expect(
        find.byKey(const Key('webwork-card-$webworkBoardMoveCardId')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(const Key('forge-context-menu:$webworkBoardMoveCardId')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-board-move-dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('webwork-board-move-to-1')));
      await tester.pumpAndSettle();
      expect(hosted.app.undoFor(_locator)!.undoCount, 1);
    },
  );

  testWidgets(
    'WONEQRB13-4: a right-click on a row of the hosted Explorer draws the '
    'table\'s tree-node entries and the row\'s own commands [1005]',
    (tester) async {
      final hosted = _Hosted.create(tester, section: _idText);
      await tester.pumpWidget(hosted.widget());
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('webwork-tree-row-$_idRoot')).first,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();

      final focus = WebworkActionFocus.of(hosted.app);
      expect(focus.kind, WebworkFocusKind.treeNode);
      _expectTableMenu(tester, hosted.app, focus);
      expect(_drawnShared(tester)[webworkNewSectionId]!.enabled, isTrue);
      expect(
        find.byKey(const Key('forge-context-menu:document-properties')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('forge-context-menu:close-document')),
        findsOneWidget,
      );
      // The standalone row menu is not drawn beside Forge's.
      expect(
        find.byKey(const Key('webwork-tree-document-properties')),
        findsNothing,
      );
      await _close(tester);
    },
  );

  testWidgets(
    'WONEQRB13-5: the editor answers a section target for a text body and '
    'none for a sheet, whose grid reports its cells itself [1005]',
    (tester) async {
      final hosted = _Hosted.create(tester, section: _idText);
      await tester.pumpWidget(hosted.widget());
      await tester.pumpAndSettle();

      final target = hosted.editor.contextTargetAt(Offset.zero);
      expect(target, isNotNull);
      expect(target!.kind, webworkForgeTargetKind(WebworkFocusKind.section));
      final webwork = WebworkForgeContextTarget.of(target)!;
      expect(webwork.focus.section?.id, _idText);
      expect(identical(webwork.editor, hosted.editor), isTrue);
      expect(target.data, isA<WebworkForgeContextTarget>());
      expect(
        hosted.shell.contextMenus.entriesFor(target).map((e) => e.id),
        containsAll([webworkExtractId, 'webwork.print']),
      );

      hosted.app.workspace.openSection(locator: _locator, sectionId: _idSheet);
      await tester.pumpAndSettle();
      expect(WebworkActionFocus.of(hosted.app).kind, WebworkFocusKind.cell);
      expect(hosted.editor.contextTargetAt(Offset.zero), isNull);
    },
  );

  test(
    'WONEQRB13-6: the module contributes every shared action at every kind of '
    'place the table offers it, and the host commands at the editor-reported '
    'kinds only [1005]',
    () {
      final module = WebworkForgeModule();
      for (final action in webworkActions) {
        final kinds = {
          for (final c in module.contextMenus)
            if (c.actionId == action.id) c.targetKind,
        };
        expect(
          kinds,
          {for (final k in action.focuses) webworkForgeTargetKind(k)},
          reason: action.id,
        );
      }
      final host = {
        for (final c in module.contextMenus)
          if (c.actionId == 'webwork.print') c.targetKind,
      };
      expect(host, {'webwork.section', 'webwork.cell', 'webwork.card'});
      expect(ForgeContextTarget.parameterKey, 'contextTarget');
    },
  );
}
