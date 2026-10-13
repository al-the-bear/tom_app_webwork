/// wonetestb11 — on a narrow row the badges go on a line under the title, so
/// the title keeps the row; on a wide row they stay beside it.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';

WebworkTodo _busy() => WebworkTodo(
      id: 'busy',
      title: 'Draft the budget',
      status: WebworkTodoStatus.inProgress,
      priority: WebworkTodoPriority.high,
      due: DateTime.utc(2026, 3, 20),
      estimate: 'PT4H',
      tags: const ['finance'],
      notes: 'n',
    );

Future<void> _pumpRow(WidgetTester tester, double width, WebworkTodo item) async {
  final controller = TextEditingController(text: item.title);
  final focus = FocusNode();
  addTearDown(controller.dispose);
  addTearDown(focus.dispose);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: WebworkTodoRow(
            item: item,
            readOnly: false,
            controller: controller,
            focusNode: focus,
            onToggleDone: () {},
            onCommitTitle: (_) {},
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

/// The width the title needs on one line in the field's style.
double _titleWidth(WidgetTester tester, String title) {
  final field = tester.widget<EditableText>(find.byType(EditableText));
  final painter = TextPainter(
    text: TextSpan(text: title, style: field.style),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  return painter.width;
}

void main() {
  testWidgets('WONETESTB11-1: at phone width the badges are under the title '
      'and the title reads in full [1013]', (tester) async {
    await _pumpRow(tester, 390, _busy());
    final below = find.byKey(const Key('webwork-todo-badges-below-busy'));
    expect(below, findsOneWidget);
    final field = tester.getRect(find.byType(TextField));
    expect(tester.getRect(below).top, greaterThanOrEqualTo(field.bottom - 1),
        reason: 'the badges are on their own line');
    expect(field.width,
        greaterThanOrEqualTo(_titleWidth(tester, _busy().title)),
        reason: 'the field is wide enough for the whole title');
  });

  testWidgets('WONETESTB11-2: on a wide row the badges stay beside the title '
      '[1013]', (tester) async {
    await _pumpRow(tester, 1000, _busy());
    expect(find.byKey(const Key('webwork-todo-badges-below-busy')),
        findsNothing);
    expect(tester.getCenter(find.text('high')).dy,
        closeTo(tester.getCenter(find.byType(TextField)).dy, 12));
  });

  testWidgets('WONETESTB11-3: a narrow row with no badges is one line '
      '[1013]', (tester) async {
    await _pumpRow(tester, 390, WebworkTodo(id: 'plain', title: 'Plain'));
    expect(find.byKey(const Key('webwork-todo-badges-below-plain')),
        findsNothing);
    expect(WebworkTodoBadges.hasAny(WebworkTodo(id: 'p', title: 'p')),
        isFalse);
    expect(WebworkTodoBadges.hasAny(_busy()), isTrue);
  });

  testWidgets('WONETESTB11-4: the annotation row, in a 260 lp panel, puts its '
      'badges under the title too [1013]', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 260,
            child: WebworkAnnotationTodoRow(
              data: WebworkAnnotationTodoContext(
                todo: _busy(),
                readOnly: false,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-todo-badges-below-busy')),
        findsOneWidget);
  });
}
