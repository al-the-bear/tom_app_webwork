/// wonetestc2 — D8 §4: a todo title is written however its field is left.
/// Tab, Shift+Tab and focus taken by another control commit it as Enter and a
/// tap outside do, and each leave is at most one history entry.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _root = 'c2000000-0000-4000-8000-000000000001';
const _id = 'c2000000-0000-4000-8000-000000000002';

WebworkSection _section() => WebworkSection(
      id: _id,
      headline: 'Tasks',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'i1', 'title': 'Ship it', 'status': 'not-started'},
          {'id': 'i2', 'title': 'Test it', 'status': 'not-started'},
        ],
      },
    );

List<String> _titles(WebworkSection section) => const WebworkTodoCodec()
    .listFromSection(section)
    .items
    .map((t) => t.headline)
    .toList();

late FocusNode _elsewhere;

/// The checklist beside a plain field that can take the focus away.
Future<(WebworkSection, WebworkUndoStack)> _pump(WidgetTester tester) async {
  _elsewhere = FocusNode();
  addTearDown(_elsewhere.dispose);
  final section = _section();
  final document = WebworkDocument.of(rootId: _root, sections: [
    WebworkSection(
        id: _root, headline: 'Root', type: WebworkSectionType.container),
    section,
  ]);
  final stack = WebworkUndoStack(document);
  addTearDown(stack.dispose);
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Column(children: [
        TextField(key: const Key('elsewhere'), focusNode: _elsewhere),
        SizedBox(
          width: 1200,
          height: 700,
          child: WebworkTodoChecklist(section: section),
        ),
      ]),
    ),
  ));
  return (section, stack);
}

Finder _field(String text) => find.widgetWithText(TextField, text);

void main() {
  group('WONETESTC2-C the checklist', () {
    testWidgets('WONETESTC2-C1: Tab out of an edited stored row writes it '
        'once [1019]', (tester) async {
      final (section, stack) = await _pump(tester);
      await tester.tap(_field('Ship it'));
      await tester.pumpAndSettle();
      await tester.enterText(_field('Ship it'), 'Ship it today');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();

      expect(_titles(section), ['Ship it today', 'Test it']);
      expect(stack.undoCount, 1);
      await stack.undo();
      expect(_titles(section), ['Ship it', 'Test it']);
    });

    testWidgets('WONETESTC2-C2: Shift+Tab out of an edited row writes it once '
        '[1019]', (tester) async {
      final (section, stack) = await _pump(tester);
      await tester.tap(_field('Test it'));
      await tester.pumpAndSettle();
      await tester.enterText(_field('Test it'), 'Test it twice');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();

      expect(_titles(section), ['Ship it', 'Test it twice']);
      expect(stack.undoCount, 1);
    });

    testWidgets('WONETESTC2-C3: focus taken by another control writes the '
        'edit once [1019]', (tester) async {
      final (section, stack) = await _pump(tester);
      await tester.tap(_field('Ship it'));
      await tester.pumpAndSettle();
      await tester.enterText(_field('Ship it'), 'Ship it now');
      // Not a tap: the other field takes the focus programmatically, as a
      // dialog, a shortcut or another pane does.
      _elsewhere.requestFocus();
      await tester.pumpAndSettle();

      expect(_titles(section), ['Ship it now', 'Test it']);
      expect(stack.undoCount, 1);
    });

    testWidgets('WONETESTC2-C4: Tab out of a typed open row writes it once '
        '[1019]', (tester) async {
      final (section, stack) = await _pump(tester);
      await tester.tap(find.byTooltip('Add todo'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Book the venue');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();

      expect(_titles(section), ['Ship it', 'Test it', 'Book the venue']);
      expect(stack.undoCount, 1);
      await stack.undo();
      expect(_titles(section), ['Ship it', 'Test it']);
    });

    testWidgets('WONETESTC2-C5: Enter still writes once, and leaving the row '
        'Enter opened adds nothing [1019]', (tester) async {
      final (section, stack) = await _pump(tester);
      await tester.tap(_field('Ship it'));
      await tester.pumpAndSettle();
      await tester.enterText(_field('Ship it'), 'Ship it soon');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(700, 600));
      await tester.pumpAndSettle();

      expect(_titles(section), ['Ship it soon', 'Test it']);
      expect(stack.undoCount, 1);
    });

    testWidgets('WONETESTC2-C6: a tap outside is one write, not one for the '
        'tap and one for the blur [1019]', (tester) async {
      final (section, stack) = await _pump(tester);
      await tester.tap(_field('Ship it'));
      await tester.pumpAndSettle();
      await tester.enterText(_field('Ship it'), 'Ship it later');
      await tester.tapAt(const Offset(700, 600));
      await tester.pumpAndSettle();

      expect(_titles(section), ['Ship it later', 'Test it']);
      expect(stack.undoCount, 1);
    });

    testWidgets('WONETESTC2-C7: a row left unchanged writes nothing [1019]',
        (tester) async {
      final (_, stack) = await _pump(tester);
      await tester.tap(_field('Ship it'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(stack.undoCount, 0);
    });
  });

  group('WONETESTC2-A the annotation row', () {
    testWidgets('WONETESTC2-A1: Tab out of an edited annotated todo reports '
        'it once [1019]', (tester) async {
      final reported = <TomItem>[];
      final todo = TomItem(id: 'a', headline: 'Check the merge');
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(children: [
            WebworkAnnotationTodoRow(
              data: WebworkAnnotationTodoContext(
                todo: todo,
                readOnly: false,
                onChanged: reported.add,
              ),
            ),
            const TextField(key: Key('elsewhere')),
          ]),
        ),
      ));
      await tester.tap(_field('Check the merge'));
      await tester.pumpAndSettle();
      await tester.enterText(_field('Check the merge'), 'Check both merges');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();

      expect(reported.map((t) => t.headline), ['Check both merges']);

      // Enter reports once too; the blur it causes does not report again.
      reported.clear();
      await tester.tap(_field('Check both merges'));
      await tester.pumpAndSettle();
      await tester.enterText(_field('Check both merges'), 'Check all merges');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(reported.map((t) => t.headline), ['Check all merges']);
    });
  });
}
