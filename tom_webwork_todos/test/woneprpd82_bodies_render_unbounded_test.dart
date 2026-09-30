/// woneprpd82 — the checklist and the board render where nothing bounds
/// their height.
///
/// Both are reached unbounded in the running app: a todo or kanban section
/// embedded in a text host, and — for the checklist — the card's section in
/// the board's own §7.2 overlay, which draws it through the §3.7 frame. Both
/// used `Expanded` there and asserted during layout; every test each had put
/// it in a bounded `Scaffold` body. These are the two cases that would have
/// caught it, in the package that owns the bodies.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = 'd8200000-0000-4000-8000-000000000001';
const idTodo = 'd8200000-0000-4000-8000-000000000002';
const idBoard = 'd8200000-0000-4000-8000-000000000003';

WebworkDocument doc() {
  final d = WebworkDocument(rootId: idRoot)
    ..adoptSection(
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: idTodo,
        headline: 'Sprint',
        type: WebworkSectionType.todo,
        content: {
          'items': [
            for (var i = 1; i <= 30; i++)
              {'id': 'i$i', 'title': 'Item $i', 'status': 'not-started'},
          ],
        },
      ),
    )
    ..adoptSection(
      WebworkSection(
        id: idBoard,
        headline: 'Board',
        type: WebworkSectionType.kanban,
        content: {
          'columns': [
            {
              'name': 'Open',
              'match': {'status': 'not-started'},
            },
          ],
        },
      ),
    );
  d.insertChild(idRoot, null, const WebworkRef(sectionId: idTodo));
  d.insertChild(idRoot, null, const WebworkRef(sectionId: idBoard));
  return d;
}

Widget unbounded(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  testWidgets('D82-02: the checklist shows every item inside a scroll view '
      '[0930]', (tester) async {
    final d = doc();
    await tester.pumpWidget(
      unbounded(WebworkTodoChecklist(section: d.sections[idTodo]!)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Shrink-wrapped, not sliced: the items are the body, so all thirty are
    // laid out and the host scrolls to them.
    expect(find.text('Item 1'), findsOneWidget);
    // The host's scrollable, named: the shrink-wrapped list has one of its
    // own (with no physics), so "the" scrollable is ambiguous.
    await tester.scrollUntilVisible(
      find.text('Item 30'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Item 30'), findsOneWidget);
  });

  testWidgets('D82-03: the board takes a band inside a scroll view [0930]', (
    tester,
  ) async {
    final d = doc();
    await tester.pumpWidget(
      unbounded(
        WebworkBoardView(
          document: d,
          section: d.sections[idBoard]!,
          scope: WebworkRenderScope(
            document: d,
            registry: WebworkContentViewRegistry(),
            resolver: d.resolveRef,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Item 1'), findsOneWidget);
    // The columns take the band; the add-column row sits above it.
    final columns = find.descendant(
      of: find.byType(WebworkBoardView),
      matching: find.byType(ListView),
    );
    expect(tester.getSize(columns.first).height, WebworkBoardView.embeddedHeight);
    expect(
      tester.getSize(find.byType(WebworkBoardView)).height,
      greaterThan(WebworkBoardView.embeddedHeight),
    );
  });
}
