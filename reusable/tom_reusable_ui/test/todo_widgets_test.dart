/// The todo row, its badges and the details editor, driven on their own:
/// the row reports every change and owns none, the badges show the facets
/// the checkbox cannot, and the editor returns an edited copy.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: SizedBox(width: 800, child: child)),
);

void main() {
  group('the row', () {
    testWidgets('the checkbox reports a toggle and the title a commit, and '
        'the row changes nothing itself', (tester) async {
      final item = TomTodo(id: 't1', title: 'Plan');
      var toggled = 0;
      final committed = <String>[];
      final controller = TextEditingController(text: item.title);
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        _host(
          TomTodoRow(
            item: item,
            readOnly: false,
            controller: controller,
            focusNode: focus,
            onToggleDone: () => toggled++,
            onCommitTitle: committed.add,
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('todo-done-t1')));
      expect(toggled, 1);
      expect(item.status, TomTodoStatus.notStarted);

      await tester.enterText(find.byType(TextField), 'Plan the launch');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(committed, ['Plan the launch']);
      expect(item.title, 'Plan');
    });

    testWidgets('read-only shows the title and offers no control', (
      tester,
    ) async {
      final controller = TextEditingController(text: 'Plan');
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        _host(
          TomTodoRow(
            item: TomTodo(id: 't1', title: 'Plan'),
            readOnly: true,
            controller: controller,
            focusNode: focus,
            onToggleDone: () {},
            onCommitTitle: (_) {},
            onDelete: () {},
          ),
        ),
      );
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).onChanged, isNull);
      expect(find.byType(PopupMenuButton<void>), findsNothing);
    });
  });

  group('the badges', () {
    testWidgets('a status the checkbox cannot express, blockers, open '
        'decisions and dependencies each wear a badge', (tester) async {
      final item = TomTodo(
        id: 'p1',
        title: 'Plan',
        status: TomTodoStatus.blocked,
        priority: TomTodoPriority.high,
        blockedBy: ['legal'],
        dependencies: ['budget'],
        decisions: [
          TomTodoDecision(summary: 'Venue?', decisionNeeded: 'A or B'),
        ],
      );
      expect(TomTodoBadges.hasAny(item), isTrue);
      await tester.pumpWidget(_host(TomTodoBadges(item: item)));
      expect(find.byKey(const Key('tom-todo-has-blockers-p1')), findsOneWidget);
      expect(
        find.byKey(const Key('tom-todo-has-open-decisions-p1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('tom-todo-has-dependencies-p1')),
        findsOneWidget,
      );
    });

    test('a plain not-started todo wears none', () {
      expect(TomTodoBadges.hasAny(TomTodo(id: 'x', title: 'x')), isFalse);
    });
  });

  group('the details editor', () {
    testWidgets('saving returns an edited copy and leaves the original', (
      tester,
    ) async {
      final todo = TomTodo(id: 'd1', title: 'Draft');
      TomTodo? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await showTomTodoDetails(
                context,
                todo: todo,
                candidates: const [],
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tom-todo-details-title')),
        'Final',
      );
      await tester.tap(find.byKey(const Key('tom-todo-details-save')));
      await tester.pumpAndSettle();
      expect(result?.title, 'Final');
      expect(result, isNot(same(todo)));
      expect(todo.title, 'Draft');
    });
  });

  group('readable colours', () {
    test('a tinted chip\'s foreground is readable on its background', () {
      final chip = tomTintedChip(Colors.orange, Colors.white);
      expect(
        tomContrastRatio(chip.foreground, chip.background),
        greaterThanOrEqualTo(4.5),
      );
    });
  });
}
