/// wonetestb6 — the checklist, the details editor, the board and the
/// annotation row record who made and who completed a todo (D8 §2.1), each as
/// part of the one undo entry its edit already is.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import 'package:tom_todo_ui/tom_todo_ui.dart';

const idRoot = 'b6100000-0000-4000-8000-000000000001';
const idTodos = 'b6100000-0000-4000-8000-000000000002';
const idBoard = 'b6100000-0000-4000-8000-000000000003';

const todoCodec = WebworkTodoCodec();

DateTime get today {
  final now = DateTime.now();
  return DateTime.utc(now.year, now.month, now.day);
}

WebworkSection todoSection() => WebworkSection(
      id: idTodos,
      headline: 'Sprint',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'i1', 'title': 'Write the spec', 'status': 'not-started'},
          {
            'id': 'i2',
            'title': 'Ship it',
            'status': 'completed',
            'completed_date': '2026-10-01',
            'completed_by': 'kim',
          },
        ],
      },
    );

WebworkSection boardSection() => WebworkSection(
      id: idBoard,
      headline: 'Board',
      type: WebworkSectionType.kanban,
      content: {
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
    );

WebworkDocument documentWith(List<WebworkSection> sections) {
  final document = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
  ]);
  for (final section in sections) {
    document
      ..attachSection(section)
      ..insertChild(idRoot, null, WebworkRef(sectionId: section.id));
  }
  return document;
}

TomItem itemOf(WebworkSection s, String id) =>
    todoCodec.listFromSection(s).byId(id)!;

List<TomItem> itemsOf(WebworkSection s) =>
    todoCodec.listFromSection(s).items;

Widget host(Widget child) => MaterialApp(
      home: Scaffold(body: SizedBox(width: 1200, height: 800, child: child)),
    );

void main() {
  group('the checklist', () {
    testWidgets('WONETESTB6-W1: ticking a row completes it as the author, in '
        'one undo entry [1013]', (t) async {
      final section = todoSection();
      final stack = WebworkUndoStack(documentWith([section]));
      addTearDown(stack.dispose);
      await t.pumpWidget(
          host(WebworkTodoChecklist(section: section, author: 'alexis')));

      await t.tap(find.byType(Checkbox).first);
      await t.pump();

      final done = itemOf(section, 'i1');
      expect(done.status, TomTodoStatus.completed);
      expect(done.completedBy, 'alexis');
      expect(done.completedDate, today);
      expect(stack.undoCount, 1);

      await stack.undo();
      expect(itemOf(section, 'i1').completedBy, isNull);
      expect(itemOf(section, 'i1').completedDate, isNull);
    });

    testWidgets('WONETESTB6-W2: unticking reopens and clears the completion '
        '[1013]', (t) async {
      final section = todoSection();
      documentWith([section]);
      await t.pumpWidget(
          host(WebworkTodoChecklist(section: section, author: 'alexis')));
      await t.tap(find.byType(Checkbox).last);
      await t.pump();

      final reopened = itemOf(section, 'i2');
      expect(reopened.status, TomTodoStatus.notStarted);
      expect(reopened.completedBy, isNull);
      expect(reopened.completedDate, isNull);
    });

    testWidgets('WONETESTB6-W3: a row added with the + button is created '
        'today by the author [1013]', (t) async {
      final section = todoSection();
      documentWith([section]);
      await t.pumpWidget(
          host(WebworkTodoChecklist(section: section, author: 'alexis')));

      await t.tap(find.byTooltip('Add todo'));
      await t.pump();
      // The open row is written once it has a title (wonetestb9).
      await t.enterText(find.byType(TextField).last, 'Added');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();

      final added = itemsOf(section).last;
      expect(added.headline, 'Added');
      expect(added.author, 'alexis');
      expect(added.created, today);
    });

    testWidgets('WONETESTB6-W4: a row inserted with Enter is created today by '
        'the author [1013]', (t) async {
      final section = todoSection();
      documentWith([section]);
      await t.pumpWidget(
          host(WebworkTodoChecklist(section: section, author: 'alexis')));

      await t.tap(find.widgetWithText(TextField, 'Write the spec'));
      await t.pump();
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      await t.enterText(find.byType(TextField).at(1), 'Inserted');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();

      final items = itemsOf(section);
      expect(items, hasLength(3));
      expect(items[1].headline, 'Inserted');
      final inserted = items[1];
      expect(inserted.id, isNot('i2'));
      expect(inserted.author, 'alexis');
      expect(inserted.created, today);
    });

    testWidgets('WONETESTB6-W5: with no identity nothing is attributed '
        '[1013]', (t) async {
      final section = todoSection();
      documentWith([section]);
      await t.pumpWidget(host(WebworkTodoChecklist(section: section)));

      await t.tap(find.byType(Checkbox).first);
      await t.pump();
      await t.tap(find.byTooltip('Add todo'));
      await t.pump();
      await t.enterText(find.byType(TextField).last, 'Added');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();

      expect(itemOf(section, 'i1').completedBy, isNull);
      expect(itemOf(section, 'i1').completedDate, today);
      expect(itemsOf(section).last.author, isNull);
      expect(itemsOf(section).last.created, today);
    });
  });

  testWidgets('WONETESTB6-W6: completing in the details editor records the '
      'completer [1013]', (t) async {
    TomItem? saved;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => saved = await showTomTodoDetails(
            context,
            todo: TomItem(id: 'i1', headline: 'Write the spec'),
            candidates: const [],
            author: 'alexis',
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tom-todo-details-status')));
    await t.pumpAndSettle();
    await t.tap(find.text('completed').last);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('tom-todo-details-save')));
    await t.tap(find.byKey(const Key('tom-todo-details-save')));
    await t.pumpAndSettle();

    expect(saved!.status, TomTodoStatus.completed);
    expect(saved!.completedBy, 'alexis');
    expect(saved!.completedDate, today);
  });

  testWidgets('WONETESTB6-W7: a drop into the Done column completes the todo '
      'as the board\'s author, in one entry [1013]', (t) async {
    final todos = todoSection();
    final board = boardSection();
    final document = documentWith([todos, board]);
    final stack = WebworkUndoStack(document);
    addTearDown(stack.dispose);

    await t.pumpWidget(host(WebworkBoardView(
      document: document,
      section: board,
      author: 'kim',
      scope: WebworkRenderScope(
        document: document,
        registry: WebworkContentViewRegistry(),
        resolver: document.resolveRef,
      ),
    )));
    final gesture =
        await t.startGesture(t.getCenter(find.text('Write the spec')));
    await t.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(t.getCenter(find.text('Ship it')));
    await t.pump();
    await gesture.up();
    await t.pumpAndSettle();

    expect(itemOf(todos, 'i1').status, TomTodoStatus.completed);
    expect(itemOf(todos, 'i1').completedBy, 'kim');
    expect(stack.undoCount, 1);
  });

  testWidgets('WONETESTB6-W8: the annotation row completes as the panel\'s '
      'author [1013]', (t) async {
    TomItem? reported;
    await t.pumpWidget(host(WebworkAnnotationTodoRow(
      data: WebworkAnnotationTodoContext(
        todo: TomItem(id: 'a1', headline: 'Anchored'),
        readOnly: false,
        author: 'alexis',
        onChanged: (edited) => reported = edited,
      ),
    )));
    await t.tap(find.byType(Checkbox));
    await t.pump();

    expect(reported!.status, TomTodoStatus.completed);
    expect(reported!.completedBy, 'alexis');
    expect(reported!.completedDate, today);
  });
}
