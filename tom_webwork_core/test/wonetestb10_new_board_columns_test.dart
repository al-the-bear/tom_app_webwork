/// wonetestb10 — a board created with no content starts with the three
/// status columns (D8 §6), written as part of the create.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _root = 'b1000000-0000-4000-8000-0000000000a0';
const _board = 'b1000000-0000-4000-8000-0000000000a1';
const _todos = 'b1000000-0000-4000-8000-0000000000a2';

WebworkDocument _document() => WebworkDocument.of(rootId: _root, sections: [
      WebworkSection(
          id: _root, headline: 'Root', type: WebworkSectionType.container),
    ]);

void main() {
  test('WONETESTB10-1: a new board has To do, In progress and Done, one '
      'status each [1013]', () {
    final document = _document();
    final board = document.createSection(
        id: _board, type: WebworkSectionType.kanban, parentId: _root);
    final columns = const WebworkBoardCodec().boardFromSection(board).columns;
    expect(columns.map((c) => c.name), ['To do', 'In progress', 'Done']);
    expect(columns.map((c) => c.match!.statuses.single), [
      TomTodoStatus.notStarted,
      TomTodoStatus.inProgress,
      TomTodoStatus.completed,
    ]);
    expect(columns.every((c) => !c.manual), isTrue);
  });

  test('WONETESTB10-2: the columns are part of the create — one undo entry '
      'removes the board with them [1013]', () async {
    final document = _document();
    final stack = WebworkUndoStack(document);
    addTearDown(stack.dispose);
    document.createSection(
        id: _board, type: WebworkSectionType.kanban, parentId: _root);
    expect(stack.undoCount, 1);
    await stack.undo();
    expect(document.sections.containsKey(_board), isFalse);
  });

  test('WONETESTB10-3: the document\'s open todos project into the new '
      'board\'s columns [1013]', () {
    final document = _document();
    final todos = document.createSection(
      id: _todos,
      type: WebworkSectionType.todo,
      parentId: _root,
      content: {
        'items': [
          {'id': 'a', 'title': 'Plan', 'status': 'not-started'},
          {'id': 'b', 'title': 'Build', 'status': 'in-progress'},
          {'id': 'c', 'title': 'Ship', 'status': 'completed'},
        ],
      },
    );
    expect(todos.type, WebworkSectionType.todo);
    final board = document.createSection(
        id: _board, type: WebworkSectionType.kanban, parentId: _root);
    final projection =
        WebworkBoardProjection.build(document: document, boardSection: board);
    expect(
      [
        for (final column in projection.columns)
          [for (final card in column.cards) card.item!.headline],
      ],
      [
        ['Plan'],
        ['Build'],
        ['Ship'],
      ],
    );
  });

  test('WONETESTB10-4: stated content wins, and every other type starts '
      'empty [1013]', () {
    final document = _document();
    final board = document.createSection(
      id: _board,
      type: WebworkSectionType.kanban,
      parentId: _root,
      content: {'columns': <Object?>[]},
    );
    expect(const WebworkBoardCodec().boardFromSection(board).columns, isEmpty);
    for (final type in WebworkSectionType.values) {
      if (type == WebworkSectionType.kanban) continue;
      expect(webworkNewSectionContent(type), isNull, reason: '$type');
    }
  });
}
