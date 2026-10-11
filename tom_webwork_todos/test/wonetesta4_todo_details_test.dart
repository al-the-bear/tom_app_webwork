/// wonetesta4 — a todo's details are edited in one place, from the checklist,
/// the board card and the annotation panel alike.
///
/// The user's report of 2026-10-11: "I don't see how I can add more details
/// to the todos". The model carried a description, tags, an estimate and
/// dependencies; nothing let a person edit them. The details editor (D8 §4) is
/// now the place for every facet — status, priority, due date, estimate, tags,
/// description, dependencies — and the row menu is short: Details, Promote,
/// Delete. Each save is one edit through the host's own write path, so it is
/// one undo entry.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-0000000000b1';
const idTodos = '11111111-1111-4111-8111-1111111111b1';
const idBoard = '22222222-2222-4222-8222-2222222222b1';

const codec = WebworkTodoCodec();

WebworkDocument documentWith({Map<String, Object?> firstItem = const {}}) {
  final document = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
  ]);
  final todos = WebworkSection(
    id: idTodos,
    headline: 'Sprint',
    type: WebworkSectionType.todo,
    content: {
      'items': [
        {
          'id': 'i1',
          'title': 'Write the spec',
          'status': 'not-started',
          ...firstItem,
        },
        {'id': 'i2', 'title': 'Review it', 'status': 'not-started'},
      ],
    },
  );
  final board = WebworkSection(
    id: idBoard,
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
  );
  for (final s in [todos, board]) {
    document
      ..attachSection(s)
      ..insertChild(idRoot, null, WebworkRef(sectionId: s.id));
  }
  return document;
}

WebworkTodo item(WebworkDocument document, String id) =>
    codec.listFromSection(document.sections[idTodos]!).byId(id)!;

Future<void> pumpChecklist(
  WidgetTester tester,
  WebworkDocument document, {
  Size size = const Size(1000, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: WebworkTodoChecklist(section: document.sections[idTodos]!),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> openDetailsOf(WidgetTester tester, String title) async {
  final row = find.ancestor(
    of: find.widgetWithText(TextField, title),
    matching: find.byType(WebworkTodoRow),
  );
  await tester.tap(find.descendant(
    of: row,
    matching: find.byTooltip('Todo options'),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('webwork-todo-details')));
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, Key menu, String entry) async {
  await tester.tap(find.byKey(menu));
  await tester.pumpAndSettle();
  await tester.tap(find.text(entry).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONETESTA4-1: the row menu is Details, Promote, Delete — the '
      'facets moved to the details editor [1011]', (tester) async {
    await pumpChecklist(tester, documentWith());
    final row = find.ancestor(
      of: find.widgetWithText(TextField, 'Write the spec'),
      matching: find.byType(WebworkTodoRow),
    );
    await tester.tap(find.descendant(
      of: row,
      matching: find.byTooltip('Todo options'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Details…'), findsOneWidget);
    expect(find.text('Promote to section…'), findsOneWidget);
    expect(find.text('Delete todo'), findsOneWidget);
    expect(find.text('blocked'), findsNothing);
    expect(find.text('Set due date…'), findsNothing);
  });

  testWidgets('WONETESTA4-2: every field is edited in the dialog and saved as '
      'one undo entry [1011]', (tester) async {
    final document = documentWith();
    final stack = WebworkUndoStack(document);
    await pumpChecklist(tester, document);
    await openDetailsOf(tester, 'Write the spec');

    await tester.enterText(
      find.byKey(const Key('webwork-todo-details-title')),
      'Write the spec draft',
    );
    await choose(tester, const Key('webwork-todo-details-status'), 'blocked');
    await choose(tester, const Key('webwork-todo-details-priority'), 'high');
    await tester.enterText(
      find.byKey(const Key('webwork-todo-details-estimate')),
      'PT2H',
    );
    await tester.enterText(
      find.byKey(const Key('webwork-todo-details-tag-input')),
      'release',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('webwork-todo-details-description')),
      'Two paragraphs.\nThe second one.',
    );
    await tester.ensureVisible(
      find.byKey(const Key('webwork-todo-details-add-dependency')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('webwork-todo-details-add-dependency')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review it — Sprint'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-todo-details-save')));
    await tester.pumpAndSettle();

    final saved = item(document, 'i1');
    expect(saved.title, 'Write the spec draft');
    expect(saved.status, WebworkTodoStatus.blocked);
    expect(saved.priority, WebworkTodoPriority.high);
    expect(saved.estimate, 'PT2H');
    expect(saved.tags, ['release']);
    expect(saved.description, 'Two paragraphs.\nThe second one.');
    expect(saved.dependencies, ['i2']);
    expect(stack.undoCount, 1, reason: 'one save is one history entry');

    await stack.undo();
    await tester.pumpAndSettle();
    final restored = item(document, 'i1');
    expect(restored.title, 'Write the spec');
    expect(restored.status, WebworkTodoStatus.notStarted);
    expect(restored.dependencies, isEmpty);
  });

  testWidgets('WONETESTA4-3: an estimate that is not an ISO-8601 duration is '
      'named and cannot be saved [1011]', (tester) async {
    await pumpChecklist(tester, documentWith());
    await openDetailsOf(tester, 'Write the spec');
    await tester.enterText(
      find.byKey(const Key('webwork-todo-details-estimate')),
      'two hours',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('ISO-8601 duration'), findsOneWidget);
    final save = tester.widget<FilledButton>(
      find.byKey(const Key('webwork-todo-details-save')),
    );
    expect(save.onPressed, isNull);
  });

  testWidgets('WONETESTA4-4: Cancel changes nothing [1011]', (tester) async {
    final document = documentWith();
    final stack = WebworkUndoStack(document);
    await pumpChecklist(tester, document);
    await openDetailsOf(tester, 'Write the spec');
    await tester.enterText(
      find.byKey(const Key('webwork-todo-details-title')),
      'Something else',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(item(document, 'i1').title, 'Write the spec');
    expect(stack.undoCount, 0);
  });

  testWidgets('WONETESTA4-5: a dependency whose target is not found is named '
      'and kept [1011]', (tester) async {
    final document = documentWith(firstItem: {
      'dependencies': ['gone'],
    });
    await pumpChecklist(tester, document);
    await openDetailsOf(tester, 'Write the spec');
    expect(find.text('Missing: gone'), findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-todo-details-save')));
    await tester.pumpAndSettle();
    expect(item(document, 'i1').dependencies, ['gone']);
  });

  testWidgets('WONETESTA4-6: the row shows that a todo has a description and '
      'dependencies [1011]', (tester) async {
    await pumpChecklist(
      tester,
      documentWith(firstItem: {
        'description': 'More to read',
        'dependencies': ['i2'],
      }),
    );
    expect(find.byKey(const Key('webwork-todo-has-description-i1')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-todo-has-dependencies-i1')),
        findsOneWidget);
    expect(find.byKey(const Key('webwork-todo-has-description-i2')),
        findsNothing);
  });

  testWidgets('WONETESTA4-7: on a phone the editor takes the whole screen '
      '[1011]', (tester) async {
    await pumpChecklist(tester, documentWith(), size: const Size(390, 844));
    await openDetailsOf(tester, 'Write the spec');
    expect(
      find.byWidgetPredicate((w) => w is Dialog && w.insetPadding == EdgeInsets.zero),
      findsOneWidget,
    );
  });

  testWidgets('WONETESTA4-8: a board card opens the same editor and saves '
      'through the index as one undo entry [1011]', (tester) async {
    final document = documentWith();
    final stack = WebworkUndoStack(document);
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final scope = WebworkRenderScope(
      document: document,
      registry: WebworkContentViewRegistry()
        ..register(
          WebworkSectionType.todo,
          (context, data) => WebworkTodoChecklist(section: data.section),
        ),
      resolver: (ref) => document.resolveRef(ref),
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WebworkBoardView(
          document: document,
          section: document.sections[idBoard]!,
          scope: scope,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
      of: find.byType(WebworkBoardView),
      matching: find.text('Write the spec'),
    ).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-board-details')));
    await tester.pumpAndSettle();
    await choose(tester, const Key('webwork-todo-details-priority'), 'critical');
    await tester.tap(find.byKey(const Key('webwork-todo-details-save')));
    await tester.pumpAndSettle();

    expect(item(document, 'i1').priority, WebworkTodoPriority.critical);
    expect(stack.undoCount, 1);
  });

  testWidgets('WONETESTA4-9: an anchored todo in the annotation panel reports '
      'the edited details as one change [1011]', (tester) async {
    final document = documentWith();
    WebworkTodo? reported;
    var reports = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WebworkAnnotationTodoRow(
          data: WebworkAnnotationTodoContext(
            todo: WebworkTodo(id: 'a1', title: 'Anchored'),
            readOnly: false,
            section: document.sections[idTodos],
            onChanged: (edited) {
              reported = edited;
              reports++;
            },
          ),
        ),
      ),
    ));
    await tester.tap(find.byTooltip('Todo options'));
    await tester.pumpAndSettle();
    expect(find.text('Delete todo'), findsNothing,
        reason: 'the panel owns deleting an anchored todo');
    await tester.tap(find.byKey(const Key('webwork-todo-details')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('webwork-todo-details-add-dependency')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('webwork-todo-details-add-dependency')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Write the spec — Sprint'), findsOneWidget,
        reason: 'candidates come from the anchoring section\'s document');
    await tester.tap(find.text('Write the spec — Sprint'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-todo-details-save')));
    await tester.pumpAndSettle();
    expect(reports, 1);
    expect(reported!.dependencies, ['i1']);
  });
}
