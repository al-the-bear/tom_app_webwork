/// wonetestb9 — adding one todo is one history entry (D8 §4): the row *Add*
/// or Enter opens is not written until it has a title, so neither opening it
/// nor leaving it empty writes anything.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _root = 'b9000000-0000-4000-8000-000000000001';
const _id = 'b9000000-0000-4000-8000-000000000002';

WebworkSection _section() => WebworkSection(
      id: _id,
      headline: 'Tasks',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'i1', 'title': 'Ship it', 'status': 'not-started'},
        ],
      },
    );

List<String> _titles(WebworkSection section) => const WebworkTodoCodec()
    .listFromSection(section)
    .items
    .map((t) => t.headline)
    .toList();

Future<(WebworkSection, WebworkUndoStack)> _pump(WidgetTester tester) async {
  final section = _section();
  final document = WebworkDocument.of(rootId: _root, sections: [
    WebworkSection(
        id: _root, headline: 'Root', type: WebworkSectionType.container),
    section,
  ]);
  final stack = WebworkUndoStack(document);
  addTearDown(stack.dispose);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 1200,
        height: 800,
        child: WebworkTodoChecklist(section: section),
      ),
    ),
  ));
  return (section, stack);
}

void main() {
  testWidgets('WONETESTB9-1: Add, type, Enter, click away is ONE entry, and '
      'one Undo removes the todo [1013]', (tester) async {
    final (section, stack) = await _pump(tester);

    await tester.tap(find.byTooltip('Add todo'));
    await tester.pumpAndSettle();
    expect(stack.undoCount, 0, reason: 'opening a row writes nothing');

    await tester.enterText(find.byType(TextField).last, 'Book the venue');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();

    expect(_titles(section), ['Ship it', 'Book the venue']);
    expect(stack.undoCount, 1);
    expect(find.byType(TextField), findsNWidgets(2),
        reason: 'the row Enter opened closed without a trace');

    await stack.undo();
    await tester.pumpAndSettle();
    expect(_titles(section), ['Ship it'],
        reason: 'one Undo removes the todo that was just added');
    expect(stack.undoCount, 0);
  });

  testWidgets('WONETESTB9-2: Enter on a row then a title in the new row is '
      'one entry for the new todo [1013]', (tester) async {
    final (section, stack) = await _pump(tester);

    await tester.tap(find.widgetWithText(TextField, 'Ship it'));
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(stack.undoCount, 0,
        reason: 'Enter on an unchanged row only opens the next one');

    await tester.enterText(find.byType(TextField).at(1), 'Send invites');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(_titles(section), ['Ship it', 'Send invites']);
    expect(stack.undoCount, 1);

    await stack.undo();
    expect(_titles(section), ['Ship it']);
  });

  testWidgets('WONETESTB9-3: a row typed into and left by clicking away is '
      'written as one entry [1013]', (tester) async {
    final (section, stack) = await _pump(tester);

    await tester.tap(find.byTooltip('Add todo'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Order seeds');
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();

    expect(_titles(section), ['Ship it', 'Order seeds']);
    expect(stack.undoCount, 1);
  });

  testWidgets('WONETESTB9-4: ticking the open row after typing writes it '
      'and completes it; ticking it empty closes it and writes nothing '
      '[1013]', (tester) async {
    final (section, stack) = await _pump(tester);

    await tester.tap(find.byTooltip('Add todo'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox).last);
    await tester.pumpAndSettle();
    expect(stack.undoCount, 0);
    expect(find.byType(TextField), findsOneWidget,
        reason: 'the tap left the empty row, which closes it');

    await tester.tap(find.byTooltip('Add todo'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Done already');
    await tester.tap(find.byType(Checkbox).last);
    await tester.pumpAndSettle();
    final items = const WebworkTodoCodec().listFromSection(section).items;
    expect(items.last.headline, 'Done already');
    expect(items.last.status, TomTodoStatus.completed);

    // Writing it and completing it are two acts; undoing the second leaves
    // the todo, undoing the first removes it.
    await stack.undo();
    expect(_titles(section), ['Ship it', 'Done already']);
    await stack.undo();
    expect(_titles(section), ['Ship it']);
  });
}
