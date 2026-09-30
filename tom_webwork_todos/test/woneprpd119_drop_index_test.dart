/// woneprpd119 — a board drop routes through the index it is given.
///
/// The shell hands the board its converged `WebworkTodoIndex`, so a drop and
/// the Boards area read one index (D8 §3.3, seam S5). A board with no shell —
/// the headless branch — builds one per gesture and must still work; that is
/// the branch a straightforward implementation leaves untested, so it is the
/// first case here.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000001191';
const idTodos = '00000000-0000-4000-8000-000000001192';
const idBoard = '00000000-0000-4000-8000-000000001193';

WebworkDocument _document() => WebworkDocument(rootId: idRoot)
  ..adoptSection(
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idTodos)),
        WebworkChild(ref: WebworkRef(sectionId: idBoard)),
      ],
    ),
  )
  ..adoptSection(
    WebworkSection(
      id: idTodos,
      headline: 'Tasks',
      type: WebworkSectionType.todo,
      content: const {
        'items': [
          {'id': 'i1', 'title': 'Write it', 'status': 'not-started'},
          {'id': 'i2', 'title': 'Shipped', 'status': 'completed'},
        ],
      },
    ),
  )
  ..adoptSection(
    WebworkSection(
      id: idBoard,
      headline: 'Board',
      type: WebworkSectionType.kanban,
      content: const {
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
    ),
  );

WebworkTodoStatus _statusOf(WebworkDocument doc, String id) =>
    const WebworkTodoCodec()
        .listFromSection(doc.sections[idTodos]!)
        .items
        .firstWhere((i) => i.id == id)
        .status;

Widget _board(WebworkDocument doc, {WebworkTodoIndex? index}) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: 1200,
      height: 800,
      child: WebworkBoardView(
        document: doc,
        section: doc.sections[idBoard]!,
        todoIndex: index,
        scope: WebworkRenderScope(
          document: doc,
          registry: WebworkContentViewRegistry(),
          resolver: (ref) => doc.resolveRef(ref),
        ),
      ),
    ),
  ),
);

Future<void> _drag(WidgetTester tester, String card, String onto) async {
  final gesture = await tester.startGesture(tester.getCenter(find.text(card)));
  await tester.pump(const Duration(milliseconds: 100));
  await gesture.moveTo(tester.getCenter(find.text(onto)));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  group('WONEPRPD119 the drop routes through the given index', () {
    testWidgets(
      'WONEPRPD119-1: with no index (headless) the drop builds one and '
      'works [0930]',
      (tester) async {
        final doc = _document();
        await tester.pumpWidget(_board(doc));
        await _drag(tester, 'Write it', 'Shipped');
        expect(_statusOf(doc, 'i1'), WebworkTodoStatus.completed);
      },
    );

    testWidgets(
      'WONEPRPD119-2: a supplied index is the one consulted — one that does '
      'not know the item refuses [0930]',
      (tester) async {
        final doc = _document();
        // An index that has not seen the task list: the drop must ask it, and
        // must not quietly build its own and succeed.
        final blind = WebworkTodoIndex.build(sections: const []);
        await tester.pumpWidget(_board(doc, index: blind));
        await _drag(tester, 'Write it', 'Shipped');

        expect(find.textContaining('no longer in its section'), findsOneWidget);
        expect(
          _statusOf(doc, 'i1'),
          WebworkTodoStatus.notStarted,
          reason: 'a refused drop writes nothing',
        );
      },
    );

    testWidgets(
      'WONEPRPD119-3: a converged index routes the drop and answers the '
      'result [0930]',
      (tester) async {
        final doc = _document();
        final index = WebworkTodoIndex.build(
          sections: doc.sections.values.toList(),
        );
        final feed = doc.changes.listen((e) => index.applyEvent(e, doc));
        addTearDown(feed.cancel);
        await tester.pumpWidget(_board(doc, index: index));
        await _drag(tester, 'Write it', 'Shipped');

        expect(_statusOf(doc, 'i1'), WebworkTodoStatus.completed);
        expect(
          index.byId('i1')!.payload.status,
          WebworkTodoStatus.completed,
          reason: 'the index a Boards area reads already holds the new value',
        );
      },
    );
  });
}
