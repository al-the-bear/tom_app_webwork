/// woneqr50 item 3 — D12 §3.3 / §4.1: one `webwork.*` action vocabulary, read
/// by both hosts.
///
/// The comparison is made through each host's **own surfaces**, not through
/// the table both read: the standalone side is what its icon bar, its frame
/// overflow menu, its Explorer row menu and the bodies' context menus draw
/// enabled; the Forge side is which of `WebworkForgeModule`'s generated
/// `ForgeAction`s report themselves enabled. Each host gets its own
/// `WebworkAppState` over its own copy of one document, and the focus is
/// given to both by the same gesture — a tap on the tree row, a tap on the
/// cell, a right-click on the card.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_views/tom_webwork_views.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _locator = 'mem:/vault/plan.webwork.zip';
const _idRoot = 'e0500000-0000-4000-8000-000000000001';
const _idText = 'e0500000-0000-4000-8000-000000000002';
const _idSheet = 'e0500000-0000-4000-8000-000000000003';
const _idTodos = 'e0500000-0000-4000-8000-000000000004';
const _idBoard = 'e0500000-0000-4000-8000-000000000005';
const _idCalendar = 'e0500000-0000-4000-8000-000000000006';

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
        WebworkChild(ref: WebworkRef(sectionId: _idCalendar)),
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
    WebworkSection(
      id: _idCalendar,
      headline: 'Dates',
      type: WebworkSectionType.calendar,
    ),
  ],
);

/// The state both hosts are given: the same assembly, over its own copy of
/// the document, with the production content views.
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

void _size(WidgetTester tester) {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// The gesture that puts the focus where a case wants it, on whichever host
/// is on screen.
typedef _Gesture = Future<void> Function(WidgetTester tester);

Future<void> _none(WidgetTester tester) async {}

Future<void> _tapTreeRow(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('webwork-tree-row-$_idRoot')).first);
  await tester.pumpAndSettle();
}

Future<void> _tapCell(WidgetTester tester) async {
  await tester.tap(
    find.byWidgetPredicate(
      (widget) => widget is Text && widget.data == 'forty-two',
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _rightClickCard(WidgetTester tester) async {
  await tester.tap(find.text('Write it'), buttons: kSecondaryButton);
  await tester.pumpAndSettle();
}

/// What the standalone shell offers enabled now, read off its surfaces.
Future<Set<String>> _standaloneOffers(
  WidgetTester tester, {
  required bool tree,
}) async {
  final offered = <String>{};
  final shared = {for (final a in webworkActions) a.id};

  void readMenu(String prefix) {
    for (final item in tester.widgetList<PopupMenuItem<Object?>>(
      find.byWidgetPredicate((w) => w is PopupMenuItem),
    )) {
      final key = item.key;
      if (key is! ValueKey<String> || !key.value.startsWith(prefix)) continue;
      final id = key.value.substring(prefix.length);
      if (shared.contains(id) && item.enabled) offered.add(id);
    }
  }

  Future<void> close() async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  }

  // A body's own context menu, when the gesture opened one.
  readMenu('webwork-sheet-command-');
  readMenu('webwork-card-');
  if (find.byType(PopupMenuItem<String>).evaluate().isNotEmpty ||
      find.byType(PopupMenuItem<WebworkFrameCommand>).evaluate().isNotEmpty) {
    await close();
  }

  // The icon bar's Structure group.
  for (final action in webworkActionsIn(WebworkActionGroup.structure)) {
    final button = tester.widget<IconButton>(
      find.byKey(Key('webwork-action-${action.id}')),
    );
    if (button.onPressed != null) offered.add(action.id);
  }

  if (tree) {
    // The Explorer row's menu, on the row the focus is on.
    await tester.tap(
      find.byKey(const Key('webwork-tree-row-$_idRoot')).first,
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    readMenu('webwork-tree-');
    await close();
  } else {
    // The section frame's overflow menu.
    await tester.tap(find.byKey(const Key('webwork-frame-overflow')));
    await tester.pumpAndSettle();
    readMenu('webwork-frame-command-');
    await close();
  }
  return offered;
}

/// What the Forge module enables now: its generated actions.
Set<String> _forgeOffers(WebworkForgeModule module) => {
  for (final action in module.sharedActions)
    if (action.isEnabled()) action.id,
};

/// Pumps [section] in the standalone shell, gives the focus by [gesture], and
/// reads what is offered.
Future<Set<String>> _standalone(
  WidgetTester tester,
  String section,
  _Gesture gesture, {
  bool tree = false,
}) async {
  _size(tester);
  final app = _state();
  addTearDown(app.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ),
  );
  app.workspace.openSection(locator: _locator, sectionId: section);
  await tester.pumpAndSettle();
  await gesture(tester);
  return _standaloneOffers(tester, tree: tree);
}

/// Pumps [section] as a Forge editor beside the module's Explorer view, gives
/// the focus by the same [gesture], and reads what the module enables.
Future<Set<String>> _forge(
  WidgetTester tester,
  String section,
  _Gesture gesture,
) async {
  _size(tester);
  // The Forge side is the module's own session state, as `openDocument`
  // gives every document once it is read; the document is built here.
  final shell = DefaultShellApi.withDefaults(
    fileSystemSeed: const {},
    appName: 'woneqr50',
    navigatorKey: GlobalKey<NavigatorState>(),
  );
  final module = WebworkForgeModule()..activate(shell);
  final editor = module.hostOpened(
    WebworkOpenDocument(locator: _locator, document: _doc()),
  )!;
  module.app!.workspace.openSection(locator: _locator, sectionId: section);
  module.activeEditor.value = editor;
  final explorer = module.views.firstWhere(
    (v) => v.title.value == 'Webwork Explorer',
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Row(
          children: [
            SizedBox(width: 320, child: Builder(builder: explorer.buildMain)),
            Expanded(child: Builder(builder: editor.buildMain)),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await gesture(tester);
  if (find.byType(PopupMenuItem<String>).evaluate().isNotEmpty) {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  }
  final offers = _forgeOffers(module);
  // Released inside the body: the session's sync loop holds a timer, which
  // the test binding checks for before any tear-down runs.
  await tester.pumpWidget(const SizedBox());
  module.deactivate();
  await tester.pump(const Duration(seconds: 1));
  return offers;
}

void main() {
  group('WONEQR50-3 one action table', () {
    test('WONEQR50-3a: every entry is a unique webwork.* id with a label, an '
        'icon and a place it applies; host-scoped actions are named, not '
        'missing [1005]', () {
      final ids = [for (final a in webworkActions) a.id];
      expect(ids.toSet(), hasLength(ids.length));
      for (final action in webworkActions) {
        expect(action.id, startsWith('webwork.'));
        expect(action.label, isNotEmpty);
        expect(action.focuses, isNotEmpty, reason: action.id);
      }
      final groups = {for (final a in webworkActions) a.group};
      expect(
        groups,
        WebworkActionGroup.values.toSet(),
        reason:
            'structure, create, annotation, fold and the three '
            'per-type groups are all in the vocabulary',
      );

      final hosted = [for (final h in webworkHostActions) h.id];
      expect(hosted.toSet(), hasLength(hosted.length));
      expect(
        hosted.toSet().intersection(ids.toSet()),
        isEmpty,
        reason: 'an action is shared or host-scoped, never both',
      );
      for (final host in webworkHostActions) {
        expect(host.id, startsWith('webwork.'));
        expect(host.hosts, isNotEmpty);
        expect(host.why, isNotEmpty, reason: host.id);
      }
      for (final id in [
        'webwork.print',
        'webwork.copyFormatted',
        'webwork.exportICalendar',
        'webwork.openDocument',
        'webwork.save',
      ]) {
        expect(hosted, contains(id));
      }
    });

    test('WONEQR50-3b: the Forge module contributes exactly the shared '
        'vocabulary plus its named host actions, each shared one in a '
        'context menu [1005]', () {
      final module = WebworkForgeModule();
      final shared = [for (final a in webworkActions) a.id];
      expect(module.sharedActions.map((a) => a.id), shared);
      final forgeHost = {
        for (final h in webworkHostActions)
          if (h.hosts.contains(WebworkActionHost.forge)) h.id,
      };
      expect(module.hostActions.map((a) => a.id).toSet(), forgeHost);
      expect(module.actions.map((a) => a.id).toSet(), {
        ...shared,
        ...forgeHost,
        // D6 §4's formatting group, from its own table (wonecmpc31).
        for (final f in webworkFormattingActions) f.id,
      });
      expect(module.contextMenus.map((c) => c.actionId), containsAll(shared));
      final shortcuts = {for (final s in module.shortcuts) s.action.id};
      for (final action in webworkActions) {
        if (action.shortcut != null) {
          expect(shortcuts, contains(action.id));
        }
      }
      expect(
        module.sharedAction('webwork.toggleFold').menu,
        ForgeMenuLocation.view,
      );
    });
  });

  group('WONEQR50-3 both hosts offer the same set at the same focus', () {
    Future<void> compare(
      WidgetTester tester,
      String section,
      _Gesture gesture, {
      bool tree = false,
      required Set<String> includes,
      Set<String> excludes = const {},
    }) async {
      final standalone = await _standalone(
        tester,
        section,
        gesture,
        tree: tree,
      );
      final forge = await _forge(tester, section, gesture);
      expect(forge, standalone);
      expect(forge, containsAll(includes));
      for (final id in excludes) {
        expect(forge, isNot(contains(id)));
      }
    }

    testWidgets('WONEQR50-3c: a text section [1005]', (tester) async {
      await compare(
        tester,
        _idText,
        _none,
        includes: {webworkExtractId, webworkInsertReferenceId},
        excludes: {
          webworkInlineId,
          webworkNewSectionId,
          webworkSheetInsertRowAbove,
          webworkBoardMoveCardId,
          webworkCalendarAddAppointmentId,
        },
      );
    });

    testWidgets('WONEQR50-3d: a sheet cell [1005]', (tester) async {
      await compare(
        tester,
        _idSheet,
        _tapCell,
        includes: {
          for (final a in webworkActionsIn(WebworkActionGroup.sheet)) a.id,
          webworkInsertReferenceId,
        },
        excludes: {webworkBoardMoveCardId, webworkToggleFoldId},
      );
    });

    testWidgets('WONEQR50-3e: a board card [1005]', (tester) async {
      await compare(
        tester,
        _idBoard,
        _rightClickCard,
        includes: {webworkBoardMoveCardId},
        excludes: {webworkExtractId, webworkSheetInsertRowAbove},
      );
    });

    testWidgets('WONEQR50-3f: a calendar [1005]', (tester) async {
      await compare(
        tester,
        _idCalendar,
        _none,
        includes: {webworkCalendarAddAppointmentId},
        excludes: {webworkBoardMoveCardId, webworkSheetDeleteRow},
      );
    });

    testWidgets('WONEQR50-3g: an Explorer tree node [1005]', (tester) async {
      await compare(
        tester,
        _idRoot,
        _tapTreeRow,
        tree: true,
        includes: {
          webworkInsertReferenceId,
          webworkNewSectionId,
          webworkToggleFoldId,
        },
        excludes: {webworkSheetInsertRowAbove, webworkCalendarAddAppointmentId},
      );
    });
  });

  group('WONEQR50-3 the actions run', () {
    testWidgets('WONEQR50-3h: a sheet action generated for Forge inserts the '
        'row at the focused cell, as one undo entry [1005]', (tester) async {
      _size(tester);
      final app = _state();
      app.workspace.openSection(locator: _locator, sectionId: _idSheet);
      final editor = ForgeWebworkEditor(app: app, documentLocator: _locator);
      addTearDown(editor.dispose);
      addTearDown(app.dispose);
      final module = WebworkForgeModule()..activeEditor.value = editor;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Builder(builder: editor.buildMain)),
        ),
      );
      await tester.pumpAndSettle();
      await _tapCell(tester);

      final insert = module.sharedAction(webworkSheetInsertRowAbove);
      expect(insert.isEnabled(), isTrue);
      await insert.execute(const {});
      await tester.pumpAndSettle();
      final sheet = app.workspace.documents[_locator]!.sections[_idSheet]!;
      expect((sheet.content['cells'] as Map)['A2'], {'value': 'forty-two'});
      expect(app.undoFor(_locator)!.undoCount, 1);
    });

    testWidgets('WONEQR50-3i: the card menu moves a card through the board\'s '
        'own drop, as one undo entry [1005]', (tester) async {
      _size(tester);
      final app = _state();
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: app,
            child: const Scaffold(body: SafeArea(child: WebworkShell())),
          ),
        ),
      );
      app.workspace.openSection(locator: _locator, sectionId: _idBoard);
      await tester.pumpAndSettle();
      await _rightClickCard(tester);
      await tester.tap(find.byKey(Key('webwork-card-$webworkBoardMoveCardId')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('webwork-board-move-dialog')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('webwork-board-move-to-1')));
      await tester.pumpAndSettle();
      final todos = app.workspace.documents[_locator]!.sections[_idTodos]!;
      final item = const WebworkTodoCodec().listFromSection(todos).items.single;
      expect(item.status, TomTodoStatus.completed);
      expect(app.undoFor(_locator)!.undoCount, 1);
    });

    testWidgets('WONEQR50-3j: Add appointment runs the calendar\'s own editor '
        'from the frame menu [1005]', (tester) async {
      _size(tester);
      final app = _state();
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: app,
            child: const Scaffold(body: SafeArea(child: WebworkShell())),
          ),
        ),
      );
      app.workspace.openSection(locator: _locator, sectionId: _idCalendar);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-frame-overflow')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const Key('webwork-frame-command-$webworkCalendarAddAppointmentId'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('New appointment'),
        findsOneWidget,
        reason: "the calendar's appointment editor, headed for a new one",
      );
      expect(
        tester
            .widget<IconButton>(find.byKey(const ValueKey('calendar-add')))
            .tooltip,
        webworkAction(webworkCalendarAddAppointmentId).label,
        reason: "the calendar's own button is drawn from the same entry",
      );
    });

    testWidgets('WONEQR50-3k: New section appends a section of the chosen '
        'type to a container, one undo entry; password needs KDBX [1005]', (
      tester,
    ) async {
      _size(tester);
      final app = _state();
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: app,
            child: const Scaffold(body: SafeArea(child: WebworkShell())),
          ),
        ),
      );
      app.workspace.openSection(locator: _locator, sectionId: _idRoot);
      await tester.pumpAndSettle();
      final text = WebworkActionFocus.treeNode(
        app,
        _locator,
        app.treeBuilder
            .build(app.workspace.documents[_locator]!, resolver: app.resolver)!
            .children
            .first,
      );
      expect(webworkAction(webworkNewSectionId).appliesTo(text), isTrue);
      expect(
        webworkAction(webworkNewSectionId).unavailable(app, text),
        contains('inside a container'),
      );

      await tester.tap(find.byKey(const Key('webwork-frame-overflow')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('webwork-frame-command-$webworkNewSectionId')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-new-section-type')));
      await tester.pumpAndSettle();
      final password = tester.widget<DropdownMenuItem<WebworkSectionType>>(
        find
            .byWidgetPredicate(
              (w) =>
                  w is DropdownMenuItem<WebworkSectionType> &&
                  w.value == WebworkSectionType.password,
            )
            .last,
      );
      expect(password.enabled, isFalse, reason: 'D10 §3: a .zip is plaintext');
      await tester.tap(find.text('Spreadsheet').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('webwork-new-section-headline')),
        'Budget',
      );
      await tester.tap(find.byKey(const Key('webwork-new-section-create')));
      await tester.pumpAndSettle();

      final document = app.workspace.documents[_locator]!;
      final created = document.resolveRef(
        document.sections[_idRoot]!.children.last.ref,
      )!;
      expect(created.headline, 'Budget');
      expect(created.type, WebworkSectionType.spreadsheet);
      expect(app.undoFor(_locator)!.undoCount, 1);
      expect(
        find.byKey(const Key('webwork-created-section-notice')),
        findsOneWidget,
      );
    });

    testWidgets('WONEQR50-3l: Fold from the Explorer row menu folds that row; '
        'Annotations says why it is unavailable without collaboration [1005]', (
      tester,
    ) async {
      _size(tester);
      final app = _state();
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: app,
            child: const Scaffold(body: SafeArea(child: WebworkShell())),
          ),
        ),
      );
      app.workspace.openSection(locator: _locator, sectionId: _idText);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-tree-row-$_idText')), findsWidgets);
      await tester.tap(
        find.byKey(const Key('webwork-tree-row-$_idRoot')).first,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      final annotate = tester.widget<PopupMenuItem<String>>(
        find.byKey(const Key('webwork-tree-$webworkAnnotateId')),
      );
      expect(annotate.enabled, isFalse);
      expect(
        webworkAction(
          webworkAnnotateId,
        ).unavailable(app, WebworkActionFocus.of(app)),
        'Collaboration is not configured for this folder.',
      );
      await tester.tap(
        find.byKey(const Key('webwork-tree-$webworkToggleFoldId')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('webwork-tree-row-$_idText')),
        findsNothing,
        reason: 'the root is folded',
      );
    });

    testWidgets('WONEQR50-3m: a pointer back in the editor ends the Explorer '
        'focus, so the icon bar judges the tab again [1005]', (tester) async {
      _size(tester);
      final app = _state();
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: WebworkAppScope(
            state: app,
            child: const Scaffold(body: SafeArea(child: WebworkShell())),
          ),
        ),
      );
      app.workspace.openSection(locator: _locator, sectionId: _idText);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('webwork-tree-row-$_idRoot')).first,
      );
      await tester.pumpAndSettle();
      expect(WebworkActionFocus.of(app).kind, WebworkFocusKind.treeNode);
      await _tapAnywhereInEditor(tester);
      expect(WebworkActionFocus.of(app).kind, isNot(WebworkFocusKind.treeNode));
    });
  });
}

Future<void> _tapAnywhereInEditor(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('webwork-frame-overflow')));
  await tester.pumpAndSettle();
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}
