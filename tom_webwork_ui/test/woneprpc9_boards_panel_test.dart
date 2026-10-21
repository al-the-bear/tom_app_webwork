/// woneprpc9 — the D8 §9 Boards activity area, through the running shell.
///
/// The aggregation is settled in `tom_webwork_core`'s
/// `woneprpc9_boards_index_test.dart` without a Flutter binding. What is left
/// for a widget test is what only a widget can show: that the area is reachable
/// from the activity bar, that it lists rows from **every** open document
/// rather than the active one's, and that selecting a row opens the right
/// section in the right pane — which is the claim a panel of correctly computed
/// rows can still fail.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRootA = 'a0000000-0000-4000-8000-00000000000a';
const idRootB = 'b0000000-0000-4000-8000-00000000000b';
const idBoardA = 'a1111111-1111-4111-8111-111111111111';
const idBoardB = 'b1111111-1111-4111-8111-111111111111';
const idCalA = 'a4444444-4444-4444-8444-444444444444';
const idCalB = 'b4444444-4444-4444-8444-444444444444';
const idTodosA = 'a2222222-2222-4222-8222-222222222222';
const idTextA = 'a3333333-3333-4333-8333-333333333333';

const locatorA = '/folder/a.webwork';
const locatorB = '/folder/b.webwork';

final class _MemoryStore extends WebworkAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

WebworkDocument _documentA() => WebworkDocument.of(rootId: idRootA, sections: [
  WebworkSection(
    id: idRootA,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    children: [
      const WebworkChild(ref: WebworkRef(sectionId: idBoardA)),
      const WebworkChild(ref: WebworkRef(sectionId: idTodosA)),
      const WebworkChild(ref: WebworkRef(sectionId: idTextA)),
      const WebworkChild(ref: WebworkRef(sectionId: idCalA)),
    ],
  ),
  WebworkSection(
    id: idCalA,
    headline: 'A calendar',
    type: WebworkSectionType.calendar,
    content: {
      'appointments': [
        {
          'id': 'standup',
          'title': 'Standup',
          'start': '2026-07-22T09:00:00Z',
          'end': '2026-07-22T10:00:00Z',
        },
      ],
    },
  ),
  WebworkSection(
    id: idBoardA,
    headline: 'Sprint board',
    type: WebworkSectionType.kanban,
    content: {
      'columns': [
        {
          'name': 'Open',
          'match': {'status': 'not-started'},
        },
      ],
    },
  ),
  WebworkSection(
    id: idTodosA,
    headline: 'Sprint tasks',
    type: WebworkSectionType.todo,
    content: {
      'items': [
        {'id': 'a-1', 'title': 'Write the spec', 'status': 'not-started'},
        {'id': 'a-2', 'title': 'Ship it', 'status': 'completed'},
      ],
    },
  ),
  WebworkSection(
    id: idTextA,
    headline: 'Chapter 1',
    type: WebworkSectionType.text,
  ),
]);

WebworkDocument _documentB() => WebworkDocument.of(rootId: idRootB, sections: [
  WebworkSection(
    id: idRootB,
    headline: 'Runbook',
    type: WebworkSectionType.container,
    children: [
      const WebworkChild(ref: WebworkRef(sectionId: idBoardB)),
      const WebworkChild(ref: WebworkRef(sectionId: idCalB)),
    ],
  ),
  WebworkSection(
    id: idBoardB,
    headline: 'Ops board',
    type: WebworkSectionType.kanban,
  ),
  WebworkSection(
    id: idCalB,
    headline: 'B calendar',
    type: WebworkSectionType.calendar,
    content: {
      'appointments': [
        {
          'id': 'retro',
          'title': 'Retro',
          'start': '2026-07-23T09:00:00Z',
          'end': '2026-07-23T10:00:00Z',
        },
      ],
    },
  ),
]);

({WebworkAppState app, _MemoryStore? store}) _buildState({
  bool annotations = false,
}) {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  _MemoryStore? store;
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    annotations: !annotations
        ? null
        : WebworkAnnotationController(
            settings: WebworkCollaborationSettings(),
            createStore: (scope, backend, form) =>
                WebworkAnnotationStoreResult(store ??= _MemoryStore(scope)),
          ),
  );
  return (app: app, store: store);
}

Widget _host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

/// Opens both documents, then reveals the Boards area.
Future<WebworkAppState> openBoth(
  WidgetTester tester, {
  bool annotations = false,
}) async {
  final built = _buildState(annotations: annotations);
  addTearDown(built.app.dispose);
  await tester.pumpWidget(_host(built.app));
  built.app.workspace
      .openDocument(WebworkOpenDocument(locator: locatorA, document: _documentA()));
  built.app.workspace
      .openDocument(WebworkOpenDocument(locator: locatorB, document: _documentB()));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-activity-boards')));
  await tester.pumpAndSettle();
  return built.app;
}

/// Scrolls the lazy Boards list until [key] is built: the filters take their
/// height first, and how much depends on the font.
Future<void> _scrollTo(WidgetTester t, String key) => t.scrollUntilVisible(
      find.byKey(Key(key)),
      48,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('webwork-boards-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );

void main() {
  testWidgets('WONEPRPC9-9: the Boards area is reachable and renders a list',
      (t) async {
    await openBoth(t);

    expect(find.byKey(const Key('webwork-boards-list')), findsOneWidget,
        reason: 'the area was a placeholder before woneprpc9; the activity bar '
            'button has always been there');
  });

  testWidgets('WONEPRPC9-10: it lists boards from EVERY open document',
      (t) async {
    final app = await openBoth(t);
    // The active tab is document B's root — document A is open and not showing.
    expect(app.workspace.activeTab!.documentLocator, locatorB);

    expect(find.byKey(const Key('webwork-boards-board-$idBoardA')),
        findsOneWidget,
        reason: 'a board in a document that is open but not active is the '
            'whole reason this panel exists');
    expect(find.byKey(const Key('webwork-boards-board-$idBoardB')),
        findsOneWidget);
    expect(find.text('Sprint board'), findsOneWidget);
    expect(find.text('Ops board'), findsOneWidget);
  });

  testWidgets('WONEPRPC9-11: selecting a board opens its section in the active '
      'pane', (t) async {
    final app = await openBoth(t);

    await t.tap(find.byKey(const Key('webwork-boards-board-$idBoardA')));
    await t.pumpAndSettle();

    final tab = app.workspace.activeTab!;
    expect(tab.documentLocator, locatorA,
        reason: 'the right section *of the right document* — a panel that kept '
            'only the section id would open whichever document happened to be '
            'active');
    expect(tab.sectionId, idBoardA);
  });

  testWidgets('WONEPRPC9-12: it lists todos across documents, and selecting '
      'one opens its section', (t) async {
    final app = await openBoth(t);

    expect(find.byKey(const Key('webwork-boards-todo-a-1')), findsOneWidget);
    expect(find.text('Write the spec'), findsOneWidget);

    await t.tap(find.byKey(const Key('webwork-boards-todo-a-1')));
    await t.pumpAndSettle();

    final tab = app.workspace.activeTab!;
    expect(tab.documentLocator, locatorA);
    expect(tab.sectionId, idTodosA,
        reason: 'a section todo opens the C3 section that holds it');
  });

  testWidgets('WONEPRPD10-1: a todo row is a way to the todo, not a way to '
      'change it (D8 §9.2)', (t) async {
    final app = await openBoth(t, annotations: true);
    final panel = find.byType(WebworkBoardsPanel);
    final before = {
      for (final locator in [locatorA, locatorB])
        locator: {
          for (final section
              in app.workspace.documents[locator]!.sections.values)
            section.id: '${section.content}',
        },
    };

    // No row carries a control that edits its todo: a checkbox that is
    // present and inert is worse than none. The panel's own filter controls
    // are not rows and change nothing but what is listed.
    final rows = find.descendant(
      of: panel,
      matching: find.byWidgetPredicate((w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>)
              .value
              .startsWith('webwork-boards-todo-')),
    );
    expect(rows, findsWidgets, reason: 'anti-vacuity: there are rows to check');
    for (final control in [Checkbox, CheckboxListTile, TextField, Switch]) {
      expect(find.descendant(of: rows, matching: find.byType(control)),
          findsNothing,
          reason: '$control inside a todo row');
    }

    await t.tap(find.byKey(const Key('webwork-boards-todo-a-1')));
    await t.pumpAndSettle();

    for (final locator in [locatorA, locatorB]) {
      final document = app.workspace.documents[locator]!;
      expect(
        {
          for (final section in document.sections.values)
            section.id: '${section.content}',
        },
        before[locator],
        reason: 'selecting a row navigates; $locator is as it was',
      );
      expect(app.workspace.isDirty(locator), isFalse);
      expect(app.undoFor(locator)!.undoCount, 0,
          reason: 'navigation is not an edit and leaves no history entry');
    }
  });

  testWidgets('WONEPRPC9-13: the done group is shown by default and hideable',
      (t) async {
    await openBoth(t);

    expect(find.byKey(const Key('webwork-boards-todo-a-2')), findsOneWidget,
        reason: 'D8 §2.2 makes the done group part of what a board shows; a '
            'panel that opened already filtered would under-report itself');

    await t.tap(find.byKey(const Key('webwork-boards-open-only')));
    await t.pumpAndSettle();

    expect(find.byKey(const Key('webwork-boards-todo-a-2')), findsNothing);
    expect(find.byKey(const Key('webwork-boards-todo-a-1')), findsOneWidget);
  });

  testWidgets('WONEPRPC9-14: an anchored todo is listed and opens the section '
      'it is about', (t) async {
    final app = await openBoth(t, annotations: true);
    final store = app.annotationsFor(locatorA)!;
    await store.addTodo(
      idTextA,
      WebworkAnnotatedTodo(
        todo: TomTodo(id: 'anchored-1', title: 'Review the draft'),
        envelope: WebworkAnnotationEnvelope(
          created: DateTime.utc(2026, 7, 1),
          author: 'alexis',
        ),
      ),
    );
    await t.pumpAndSettle();

    await _scrollTo(t, 'webwork-boards-todo-anchored-1');
    expect(find.byKey(const Key('webwork-boards-todo-anchored-1')),
        findsOneWidget);

    await t.tap(find.byKey(const Key('webwork-boards-todo-anchored-1')));
    await t.pumpAndSettle();

    final tab = app.workspace.activeTab!;
    expect(tab.sectionId, idTextA,
        reason: 'an anchored todo opens the section it annotates, which is not '
            'a todo section — which is why the row names its origin');
  });

  testWidgets('WONEPRPC9-14a: the §5.2 status filter narrows the list',
      (t) async {
    await openBoth(t);
    expect(find.byKey(const Key('webwork-boards-todo-a-1')), findsOneWidget);

    await t.tap(find.byKey(const Key('webwork-boards-status')));
    await t.pumpAndSettle();
    await t.tap(find.text(TomTodoStatus.completed.wire).last);
    await t.pumpAndSettle();

    expect(find.byKey(const Key('webwork-boards-todo-a-2')), findsOneWidget);
    expect(find.byKey(const Key('webwork-boards-todo-a-1')), findsNothing,
        reason: 'the panel says what it wants in the §5.2 vocabulary and the '
            'index answers — there is no second evaluator here');
  });

  testWidgets('WONEPRPC9-14b: todos are grouped under their document',
      (t) async {
    await openBoth(t);

    // The locator is the group heading; a row under it names its *section*,
    // so the document is not repeated on every line.
    expect(find.text(locatorA), findsOneWidget);
    expect(find.textContaining('Sprint tasks'), findsWidgets,
        reason: 'the row subtitle names the section the todo lives in');
  });

  testWidgets('WONEPRPC12-10: the Events group lists appointments from every '
      'open document, and a row opens its section', (t) async {
    final app = await openBoth(t);

    await _scrollTo(t, 'webwork-boards-event-standup');
    expect(find.byKey(const Key('webwork-boards-event-standup')), findsOneWidget,
        reason: 'document A\'s calendar section');
    // The list is lazy, so the last event is scrolled to, not assumed.
    await _scrollTo(t, 'webwork-boards-event-retro');
    expect(find.byKey(const Key('webwork-boards-event-retro')), findsOneWidget,
        reason: 'and document B\'s — D9 §5 gives the workspace view the full '
            'index, which the section editor deliberately does not have');

    await t.ensureVisible(find.byKey(const Key('webwork-boards-event-retro')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webwork-boards-event-retro')));
    await t.pumpAndSettle();

    final tab = app.workspace.activeTab!;
    expect(tab.documentLocator, locatorB);
    expect(tab.sectionId, idCalB);
  });

  testWidgets('WONEPRPC9-15: an empty open set says so rather than drawing '
      'nothing', (t) async {
    final built = _buildState();
    addTearDown(built.app.dispose);
    await t.pumpWidget(_host(built.app));
    await t.tap(find.byKey(const Key('webwork-activity-boards')));
    await t.pumpAndSettle();

    expect(find.byKey(const Key('webwork-boards-empty')), findsOneWidget);
  });
}
