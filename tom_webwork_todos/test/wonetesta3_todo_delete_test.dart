/// wonetesta3 — a todo item can be deleted, and the delete is one undo entry.
///
/// The user's report of 2026-10-11: a todo section had an add button and no
/// way to remove an item; the row menu offered status, priority, due date and
/// promotion. Three paths now delete (D8 §4): the row menu's "Delete todo",
/// Backspace in an emptied title, and Cmd/Ctrl+Shift+Backspace on any row. All
/// three write through the checklist's one §2.3 path, so each is one entry in
/// the document's history; and an item something else names — another todo's
/// dependency, a board's pin — is deleted only after the user has been told.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import 'package:tom_todo_ui/tom_todo_ui.dart';

const idRoot = '00000000-0000-4000-8000-0000000000a1';
const idTodos = '11111111-1111-4111-8111-1111111111a1';
const idBoard = '22222222-2222-4222-8222-2222222222a1';

const codec = WebworkTodoCodec();

WebworkDocument documentWith({bool referenced = false}) {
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
        {'id': 'i1', 'title': 'Write the spec', 'status': 'not-started'},
        {
          'id': 'i2',
          'title': 'Ship it',
          'status': 'not-started',
          if (referenced) 'dependencies': ['i1'],
        },
        {'id': 'i3', 'title': 'Celebrate', 'status': 'not-started'},
      ],
    },
  );
  document
    ..attachSection(todos)
    ..insertChild(idRoot, null, const WebworkRef(sectionId: idTodos));
  if (referenced) {
    final board = WebworkSection(
      id: idBoard,
      headline: 'Sprint board',
      type: WebworkSectionType.kanban,
      content: {
        'columns': [
          {
            'name': 'Focus',
            'manual': true,
            'order': ['#$idTodos!i1'],
          },
        ],
      },
    );
    document
      ..attachSection(board)
      ..insertChild(idRoot, null, const WebworkRef(sectionId: idBoard));
  }
  return document;
}

List<String> titles(WebworkDocument document) => [
      for (final todo in codec
          .listFromSection(document.sections[idTodos]!)
          .items)
        todo.headline,
    ];

Future<void> pump(WidgetTester tester, WebworkDocument document) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 900,
        height: 600,
        child: WebworkTodoChecklist(section: document.sections[idTodos]!),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> openMenuOf(WidgetTester tester, String title) async {
  final row = find.ancestor(
    of: find.widgetWithText(TextField, title),
    matching: find.byType(TomTodoRow),
  );
  await tester.tap(find.descendant(
    of: row,
    matching: find.byTooltip('Todo options'),
  ));
  await tester.pumpAndSettle();
}

/// The row menu is long (statuses, priorities, dates, promotion, delete), so
/// the last entry can sit below a short window's edge until scrolled to.
Future<void> tapDelete(WidgetTester tester) async {
  final delete = find.byKey(const Key('tom-todo-delete'));
  await tester.ensureVisible(delete);
  await tester.pumpAndSettle();
  await tester.tap(delete);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONETESTA3-1: the row menu deletes the item, and one undo puts '
      'it back where it was [1011]', (tester) async {
    final document = documentWith();
    final stack = WebworkUndoStack(document);
    await pump(tester, document);

    await openMenuOf(tester, 'Ship it');
    await tapDelete(tester);

    expect(titles(document), ['Write the spec', 'Celebrate']);
    expect(stack.undoCount, 1, reason: 'a delete is one history entry');
    expect(find.widgetWithText(TextField, 'Ship it'), findsNothing);

    await stack.undo();
    await tester.pumpAndSettle();
    expect(titles(document), ['Write the spec', 'Ship it', 'Celebrate'],
        reason: 'undo restores the item at its position');
  });

  testWidgets('WONETESTA3-2: Backspace in an emptied title deletes the row and '
      'moves to the row above [1011]', (tester) async {
    final document = documentWith();
    final stack = WebworkUndoStack(document);
    await pump(tester, document);

    await tester.tap(find.byTooltip('Add todo'));
    await tester.pumpAndSettle();
    // The open row is drawn and not written (wonetestb9).
    expect(titles(document), hasLength(3));
    expect(find.byType(TextField), findsNWidgets(4));
    final before = stack.undoCount;

    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();

    expect(titles(document), ['Write the spec', 'Ship it', 'Celebrate']);
    expect(find.byType(TextField), findsNWidgets(3));
    expect(stack.undoCount, before,
        reason: 'closing a row that was never written writes nothing');
    final focused = FocusManager.instance.primaryFocus;
    final field = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Celebrate'),
    );
    expect(identical(focused, field.focusNode), isTrue,
        reason: 'the cursor moves to the row above');
  });

  testWidgets('WONETESTA3-3: Backspace in a title with text deletes a '
      'character, not the row [1011]', (tester) async {
    final document = documentWith();
    await pump(tester, document);

    await tester.tap(find.widgetWithText(TextField, 'Ship it'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();

    expect(titles(document), hasLength(3));
  });

  for (final modifier in [
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.controlLeft,
  ]) {
    testWidgets('WONETESTA3-4/${modifier.keyLabel}: Shift+Backspace with '
        '${modifier.keyLabel} deletes a row that has a title [1011]',
        (tester) async {
      final document = documentWith();
      await pump(tester, document);

      await tester.tap(find.widgetWithText(TextField, 'Ship it'));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();

      expect(titles(document), ['Write the spec', 'Celebrate']);
    });
  }

  testWidgets('WONETESTA3-5: an item another todo depends on and a board pins '
      'is deleted only after the user is told; the references stay [1011]',
      (tester) async {
    final document = documentWith(referenced: true);
    await pump(tester, document);

    await openMenuOf(tester, 'Write the spec');
    await tapDelete(tester);

    expect(find.text('Delete todo?'), findsOneWidget);
    expect(find.textContaining('"Ship it" in "Sprint" depends on it'),
        findsOneWidget);
    expect(find.textContaining('the board "Sprint board" pins it in "Focus"'),
        findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(titles(document), hasLength(3), reason: 'Cancel deletes nothing');

    await openMenuOf(tester, 'Write the spec');
    await tapDelete(tester);
    await tester.tap(find.byKey(const Key('webwork-todo-delete-confirm')));
    await tester.pumpAndSettle();

    expect(titles(document), ['Ship it', 'Celebrate']);
    final remaining = codec.listFromSection(document.sections[idTodos]!);
    expect(remaining.byId('i2')!.dependencies, ['i1'],
        reason: 'another todo\'s content is not rewritten by a delete');
    expect(
      (document.sections[idBoard]!.content['columns'] as List).first,
      containsPair('order', ['#$idTodos!i1']),
    );
  });

  testWidgets('WONETESTA3-6: a row without a delete callback offers none — the '
      'D11 panel\'s anchored todo, deleted by the panel itself [1011]',
      (tester) async {
    final item = TomItem(id: 'a1', headline: 'Anchored');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TomTodoRow(
          item: item,
          readOnly: false,
          controller: TextEditingController(text: item.headline),
          focusNode: FocusNode(),
          onToggleDone: () {},
          onCommitTitle: (_) {},
        ),
      ),
    ));
    await tester.tap(find.byTooltip('Todo options'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tom-todo-delete')), findsNothing);
  });
}
