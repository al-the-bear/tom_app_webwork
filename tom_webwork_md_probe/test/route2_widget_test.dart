// Route 2's view driven as a user drives it: a mark decided from its menu,
// a selected passage commented from the selection's menu, a paragraph edited
// as a tracked change, a question answered.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_md_probe/src/route2/md_browser_view.dart';
import 'package:tom_webwork_md_probe/src/route2/md_review_engine.dart';

const _doc = '''# Title

The store answers {++quickly++} within the bound.

A plain paragraph about the store.

> **❓ WQ-1 — the bound:** Which bound?
> - (a) **one second**
> - (b) two seconds
>
> **Answer:**
''';

Future<MdBrowserController> _pump(WidgetTester tester) async {
  final c = MdBrowserController(author: 'alice')..load(_doc);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: MdBrowserView(controller: c)),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

void main() {
  testWidgets('ROUTE2-W1 a mark accepted from its menu', (tester) async {
    final c = await _pump(tester);
    await tester.tap(find.textContaining('quickly'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(c.text, contains('The store answers quickly within the bound.'));
    expect(mdRuntimeMarks(c.text), isEmpty);
  });

  testWidgets('ROUTE2-W2 a selected passage commented from the menu', (
    tester,
  ) async {
    final c = await _pump(tester);
    final editable = tester
        .stateList<EditableTextState>(find.byType(EditableText))
        .firstWhere(
          (s) => s.textEditingValue.text.startsWith('A plain paragraph'),
        );
    const passage = 'plain paragraph';
    final start = editable.textEditingValue.text.indexOf(passage);
    editable.userUpdateTextEditingValue(
      editable.textEditingValue.copyWith(
        selection: TextSelection(
          baseOffset: start,
          extentOffset: start + passage.length,
        ),
      ),
      SelectionChangedCause.drag,
    );
    editable.showToolbar();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Comment'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Too vague.');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(c.text, contains('A {==plain paragraph==}{>>Too vague.<<}{@alice '));
    final m = mdRuntimeMarks(
      c.blocks.firstWhere((b) => b.text.contains('{==')).text,
    ).single;
    expect(m.comment, 'Too vague.');
    expect(m.authors, ['alice']);
  });

  testWidgets('ROUTE2-W3 a paragraph edited as a tracked change', (
    tester,
  ) async {
    final c = await _pump(tester);
    await tester.tap(find.byTooltip('Edit (tracked)').at(1));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).first,
      'A plain paragraph about the cache.',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    final block = c.blocks.firstWhere((b) => b.text.startsWith('A plain'));
    final marks = mdRuntimeMarks(block.text);
    expect(marks, isNotEmpty);
    expect(marks.every((m) => m.authors.contains('alice')), isTrue);
  });

  testWidgets('ROUTE2-W4 a question answered with an option', (tester) async {
    final c = await _pump(tester);
    expect(find.textContaining('WQ-1'), findsOneWidget);
    await tester.tap(find.textContaining('(a) one second'));
    await tester.pump();
    await tester.enterText(find.byKey(c.firstAnswerField), 'it is the SLA');
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    expect(c.text, contains('(a) it is the SLA'));
  });
}
