/// woneprpb19 — the D11 §8 annotation panel's todo slot is the D8 §4 row.
///
/// The panel does not grow a second todo form. `tom_webwork_ui` cannot name the
/// checklist (seam S26), so the shell declares
/// [WebworkAnnotationTodoBuilder] and this package supplies the row that
/// satisfies it. These tests pin the two halves of that contract that a shared
/// widget can get wrong:
///
/// * the row **reports an edited copy** rather than mutating the todo it was
///   given — a D11 todo is stored in an envelope and written back through
///   `WebworkAnnotationStore.updateTodo`, so an in-place mutation would already
///   have "happened" before the store ever saw it, and the store's own
///   dirty-tracking would never fire;
/// * `readOnly` removes the controls rather than greying them, which is what
///   the D5 §5 merge view renders three of these with.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  Future<WebworkTodo?> pumpRow(
    WidgetTester tester,
    WebworkTodo todo, {
    bool readOnly = false,
    Future<void> Function(WidgetTester tester)? act,
  }) async {
    WebworkTodo? reported;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WebworkAnnotationTodoRow(
          data: WebworkAnnotationTodoContext(
            todo: todo,
            readOnly: readOnly,
            onChanged: (edited) => reported = edited,
          ),
        ),
      ),
    ));
    if (act != null) await act(tester);
    return reported;
  }

  testWidgets('the row renders the todo title and its facets', (tester) async {
    await pumpRow(
      tester,
      WebworkTodo(
        id: 'a',
        title: 'Check the merge',
        priority: WebworkTodoPriority.high,
      ),
    );

    expect(find.text('Check the merge'), findsOneWidget);
    expect(find.byType(WebworkTodoBadges), findsOneWidget);
  });

  testWidgets('completing reports an edited copy, leaving the original alone',
      (tester) async {
    final todo = WebworkTodo(id: 'a', title: 'Check the merge');

    final reported = await pumpRow(tester, todo, act: (tester) async {
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
    });

    expect(reported, isNotNull);
    expect(reported!.status, WebworkTodoStatus.completed);
    expect(identical(reported, todo), isFalse);
    expect(todo.status, WebworkTodoStatus.notStarted,
        reason: 'the store, not the row, decides when the edit lands');
  });

  testWidgets('a priority changed in the details editor is reported',
      (tester) async {
    final todo = WebworkTodo(id: 'a', title: 'Check the merge');

    final reported = await pumpRow(tester, todo, act: (tester) async {
      await tester.tap(find.byIcon(Icons.more_horiz));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-todo-details')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-todo-details-priority')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('critical').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-todo-details-save')));
      await tester.pumpAndSettle();
    });

    expect(reported?.priority, WebworkTodoPriority.critical);
    expect(todo.priority, isNull);
  });

  testWidgets('an edited title is reported on commit', (tester) async {
    final todo = WebworkTodo(id: 'a', title: 'Check the merge');

    final reported = await pumpRow(tester, todo, act: (tester) async {
      await tester.enterText(find.byType(TextField), 'Check the rebase');
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
    });

    expect(reported?.title, 'Check the rebase');
    expect(todo.title, 'Check the merge');
  });

  testWidgets('read-only shows the title without any control', (tester) async {
    await pumpRow(
      tester,
      WebworkTodo(id: 'a', title: 'Check the merge'),
      readOnly: true,
    );

    expect(find.text('Check the merge'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.byIcon(Icons.more_horiz), findsNothing);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).onChanged, isNull);
  });
}
