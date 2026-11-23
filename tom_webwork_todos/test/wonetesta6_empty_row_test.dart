/// wonetesta6 — an empty checklist row that loses focus is removed (D8 §4).
///
/// Found by the UI flow tests: Enter commits a row and inserts an empty one
/// below it, focused. Leaving that row untouched — clicking elsewhere, or
/// pressing Add — kept it as a blank item, because the commit compared the
/// typed text with the stored title, both empty, and saw nothing to do.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';

const _id = '11111111-1111-4111-8111-1111111111a6';

WebworkSection _section() {
  final section = WebworkSection(
    id: _id,
    headline: 'Tasks',
    type: WebworkSectionType.todo,
    content: {
      'items': [
        {'id': 'i1', 'title': 'Ship it', 'status': 'not-started'},
      ],
    },
  );
  WebworkDocument(rootId: _id).attachSection(section);
  return section;
}

List<String> _titles(WebworkSection section) => const WebworkTodoCodec()
    .listFromSection(section)
    .items
    .map((t) => t.headline)
    .toList();

void main() {
  testWidgets('WONETESTA6-T1: the row Enter inserts is removed when focus '
      'leaves it untouched', (tester) async {
    final section = _section();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 1200,
          height: 800,
          child: WebworkTodoChecklist(section: section),
        ),
      ),
    ));

    await tester.enterText(find.byType(TextField).first, 'Ship it now');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    // The open row Enter inserted is drawn, and never written (wonetestb9).
    expect(_titles(section), ['Ship it now']);
    expect(find.byType(TextField), findsNWidgets(2));

    await tester.tapAt(const Offset(700, 500));
    await tester.pump();
    expect(_titles(section), ['Ship it now']);
    expect(find.byType(TextField), findsOneWidget,
        reason: 'and it closes when focus leaves it untouched');
  });
}
