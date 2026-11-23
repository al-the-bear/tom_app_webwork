/// wonetesta5 — the details editor edits every field of the workspace todo
/// schema: blockers, decisions, notes, scope, references, and shows who wrote
/// and completed the todo.
///
/// The decision rule is the one behaviour beyond plain fields: a todo with an
/// open decision is `decision-needed`, and answering the last one moves it
/// back to `not-started` — in the same save, so the answer and the status are
/// one undo entry.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = '00000000-0000-4000-8000-0000000000c1';
const idTodos = '11111111-1111-4111-8111-1111111111c1';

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
    headline: 'Launch',
    type: WebworkSectionType.todo,
    content: {
      'items': [
        {
          'id': 'plan',
          'title': 'Plan the launch',
          'status': 'not-started',
          ...firstItem,
        },
        {'id': 'legal', 'title': 'Legal review', 'status': 'not-started'},
      ],
    },
  );
  document
    ..attachSection(todos)
    ..insertChild(idRoot, null, const WebworkRef(sectionId: idTodos));
  return document;
}

TomItem item(WebworkDocument document, String id) =>
    codec.listFromSection(document.sections[idTodos]!).byId(id)!;

Future<void> pump(WidgetTester tester, WebworkDocument document) async {
  tester.view.physicalSize = const Size(1000, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: WebworkTodoChecklist(section: document.sections[idTodos]!),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> openDetails(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Todo options').first);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('tom-todo-details')));
  await tester.pumpAndSettle();
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> save(WidgetTester tester) =>
    tapVisible(tester, find.byKey(const Key('tom-todo-details-save')));

void main() {
  testWidgets('WONETESTA5-E1: an open decision makes the todo '
      'decision-needed; answering it makes it not-started; each is one undo '
      'entry [1011]', (tester) async {
    final document = documentWith();
    final stack = WebworkUndoStack(document);
    await pump(tester, document);

    await openDetails(tester);
    await tapVisible(
        tester, find.byKey(const Key('tom-todo-details-add-decision')));
    await tester.enterText(
      find.byKey(const Key('tom-todo-details-decision-0-summary')),
      'Which venue?',
    );
    await tester.enterText(
      find.byKey(const Key('tom-todo-details-decision-0-question')),
      'Hall A or Hall B.',
    );
    await tester.pumpAndSettle();
    await save(tester);

    expect(item(document, 'plan').status, TomTodoStatus.decisionNeeded);
    expect(item(document, 'plan').workflow!.decisions.single.isOpen, isTrue);
    expect(stack.undoCount, 1);
    expect(find.byKey(const Key('tom-todo-has-open-decisions-plan')),
        findsOneWidget);

    await openDetails(tester);
    await tester.enterText(
      find.byKey(const Key('tom-todo-details-decision-0-answer')),
      'Hall B.',
    );
    await tester.pumpAndSettle();
    await save(tester);

    final answered = item(document, 'plan');
    expect(answered.status, TomTodoStatus.notStarted);
    expect(answered.workflow!.decisions.single.decision, 'Hall B.');
    expect(stack.undoCount, 2, reason: 'the answer and the status are one');

    await stack.undo();
    await tester.pumpAndSettle();
    expect(item(document, 'plan').status, TomTodoStatus.decisionNeeded);
    expect(item(document, 'plan').workflow!.decisions.single.isOpen, isTrue);
  });

  testWidgets('WONETESTA5-E2: blockers — a todo picked by title and a release '
      'condition — are saved and badged [1011]', (tester) async {
    final document = documentWith();
    await pump(tester, document);

    await openDetails(tester);
    await tapVisible(
        tester, find.byKey(const Key('tom-todo-details-add-blocker')));
    await tester.tap(find.text('Legal review — Launch').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tom-todo-details-blocked-until')),
      'tom_webwork_core >= 1.2.0',
    );
    await tester.pumpAndSettle();
    await save(tester);

    final saved = item(document, 'plan');
    expect(saved.blockedBy, ['legal']);
    expect(saved.blockedUntil, ['tom_webwork_core >= 1.2.0']);
    expect(find.byKey(const Key('tom-todo-has-blockers-plan')),
        findsOneWidget);
  });

  testWidgets('WONETESTA5-E3: a release condition in the wrong form is named '
      'and blocks the save [1011]', (tester) async {
    await pump(tester, documentWith());
    await openDetails(tester);
    await tester.enterText(
      find.byKey(const Key('tom-todo-details-blocked-until')),
      'when legal says so',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('one condition per line'), findsOneWidget);
    final save = tester.widget<FilledButton>(
      find.byKey(const Key('tom-todo-details-save')),
    );
    expect(save.onPressed, isNull);
  });

  testWidgets('WONETESTA5-E4: notes, scope and a reference are saved; the '
      'record is shown and `updated` is stamped [1011]', (tester) async {
    final document = documentWith(firstItem: {
      'author': 'alexis',
      'created': '2026-10-01',
    });
    await pump(tester, document);
    await openDetails(tester);

    expect(find.text('Author: alexis'), findsOneWidget);
    expect(find.text('Created: 2026-10-01'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('tom-todo-details-notes')),
      'Ask Ada first.',
    );
    await tapVisible(tester, find.byKey(const Key('tom-todo-details-scope')));
    await tester.enterText(
      find.widgetWithText(TextField, 'Project'),
      'tom_webwork_app',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Files (one per line)'),
      'lib/main.dart\nlib/src/app.dart',
    );
    await tapVisible(
        tester, find.byKey(const Key('tom-todo-details-references')));
    await tapVisible(
        tester, find.byKey(const Key('tom-todo-details-add-reference')));
    await tester.enterText(
      find.byKey(const Key('tom-todo-details-reference-0-path')),
      'doc/launch.md',
    );
    await tester.pumpAndSettle();
    await save(tester);

    final saved = item(document, 'plan');
    expect(saved.notes, 'Ask Ada first.');
    expect(saved.workflow!.scope!.project, 'tom_webwork_app');
    expect(saved.workflow!.scope!.files, ['lib/main.dart', 'lib/src/app.dart']);
    expect(saved.links.external.single.path, 'doc/launch.md');
    expect(saved.author, 'alexis', reason: 'the record is not edited');
    expect(saved.updated, isNotNull);
  });
}
