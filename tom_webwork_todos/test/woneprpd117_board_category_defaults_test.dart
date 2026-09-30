/// woneprpd117 — a board's `category:` column resolves against the render
/// scope's root-context categories (D2 §3.3).
///
/// The shell puts the workspace's configured default categories on the scope
/// (`WebworkAppState.categoryDefaults`); this pins the other half — that the
/// board projects through them — without a shell, which this package may not
/// have. A todo list that states no categories has to be on the `team` column
/// exactly when `team` is a default.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const idRoot = '00000000-0000-4000-8000-00000000117a';
const idTodos = '00000000-0000-4000-8000-00000000117b';
const idBoard = '00000000-0000-4000-8000-00000000117c';

WebworkDocument document() => WebworkDocument(rootId: idRoot)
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
          {'id': 'task-1', 'title': 'Write it', 'status': 'not-started'},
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
            'name': 'Team work',
            // `status` makes it an item column (D8 §5.2): with section facets
            // alone the column would project sections, not tasks.
            'match': {'category': 'team', 'status': 'not-started'},
          },
        ],
      },
    ),
  );

Widget board(WebworkDocument doc, Set<String> defaults) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: 1200,
      height: 800,
      child: WebworkBoardView(
        document: doc,
        section: doc.sections[idBoard]!,
        scope: WebworkRenderScope(
          document: doc,
          registry: WebworkContentViewRegistry(),
          resolver: (ref) => doc.resolveRef(ref),
          categoryDefaults: defaults,
        ),
      ),
    ),
  ),
);

void main() {
  group('WONEPRPD117 a board resolves against the scope\'s defaults', () {
    testWidgets(
      'WONEPRPD117-B1: an uncategorised todo is on a default category\'s '
      'column [0930]',
      (tester) async {
        await tester.pumpWidget(board(document(), {'team'}));
        expect(
          find.text('Write it'),
          findsOneWidget,
          reason:
              'the task list states no categories, so it inherits the '
              'root context — which holds `team`',
        );
      },
    );

    testWidgets(
      'WONEPRPD117-B2: without the default the column is empty [0930]',
      (tester) async {
        await tester.pumpWidget(board(document(), const {}));
        expect(
          find.text('Write it'),
          findsNothing,
          reason:
              'the control: the card is there because of the default, '
              'not because the column matches everything',
        );
      },
    );
  });
}
