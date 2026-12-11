/// woneqr46 — the D8 board and shared-model residuals, core half.
///
///  (1) The shared status enum follows the workspace: `decision-needed` is a
///      sixth status, open (not in the done group), accepted by the codec and
///      the board `status:` facet, and projected to NEEDS-ACTION in a VTODO.
///  (3) §5.4 — an anchor sits in at most one manual column: the codec refuses
///      a duplicate on read and on write, and a pin into column B leaves
///      column A in the same body write, so one undo entry.
///  (4) §5.2 — a nested object on a facet is refused, not stringified.
///  (5) §6.1 — the board projects what the tree reaches from the root,
///      transcluded external sections included, and nothing else.
///  (8) §5.2/§7.3 — an empty `match: {}` shows nothing, and a drop on such a
///      column is refused with the reason.
///
/// The widget halves (the checklist menu, the overlay focus, the condition
/// editor, the pin picker, the Boards category filter) are in
/// `tom_webwork_todos` and `tom_webwork_ui`. Item (2) is a workspace script,
/// `_bin/check_todo_model.py`, because the schema it compares against lives in
/// the AI-state layer, which no code in this repository may read.
library;

import 'package:test/test.dart';
import 'package:tom_query/tom_query.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _idRoot = '00000000-0000-4000-8000-000000000001';
const _idTodos = '11111111-1111-4111-8111-111111111111';
const _idBoard = '22222222-2222-4222-8222-222222222222';
const _idText = '33333333-3333-4333-8333-333333333333';
const _idOrphan = '44444444-4444-4444-8444-444444444444';
const _idChild = '55555555-5555-4555-8555-555555555555';

const _idExtRoot = 'e0000000-0000-4000-8000-000000000001';
const _idExtShared = 'e0000000-0000-4000-8000-000000000002';
const _idExtNested = 'e0000000-0000-4000-8000-000000000003';
const _idExtUnreached = 'e0000000-0000-4000-8000-000000000004';

const _todoCodec = WebworkTodoCodec();
const _boardCodec = WebworkBoardCodec();
final _today = DateTime.utc(2026, 10, 4);

WebworkSection _section(
  String id,
  String headline,
  WebworkSectionType type, {
  List<WebworkChild> children = const [],
  Map<String, Object?> content = const {},
}) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: type,
      children: children,
      content: content,
    );

WebworkSection _board(List<Map<String, Object?>> columns) =>
    _section(_idBoard, 'Board', WebworkSectionType.kanban,
        content: {'columns': columns});

/// root → [todos, text → child, board]; plus an orphan the map holds and no
/// slot reaches, and — when [external] is given — a transclusion of that
/// document's `shared` section under the text section.
WebworkDocument _document({
  required WebworkSection board,
  String? external,
}) {
  final document = WebworkDocument(rootId: _idRoot);
  for (final section in [
    _section(_idRoot, 'Root', WebworkSectionType.container, children: const [
      WebworkChild(ref: WebworkRef(sectionId: _idTodos)),
      WebworkChild(ref: WebworkRef(sectionId: _idText)),
      WebworkChild(ref: WebworkRef(sectionId: _idBoard)),
    ]),
    _section(_idTodos, 'Tasks', WebworkSectionType.todo, content: const {
      'items': [
        {'id': 'open', 'title': 'Open item', 'status': 'not-started'},
        {'id': 'ask', 'title': 'Ask the user', 'status': 'decision-needed'},
        {'id': 'done', 'title': 'Done item', 'status': 'completed'},
      ],
    }),
    _section(_idText, 'Chapter', WebworkSectionType.text, children: [
      const WebworkChild(ref: WebworkRef(sectionId: _idChild)),
      if (external != null)
        WebworkChild(
          ref: const WebworkRef.section(_idExtShared).toExternal(external),
        ),
    ]),
    _section(_idChild, 'Sub-chapter', WebworkSectionType.text),
    _section(_idOrphan, 'Orphan', WebworkSectionType.text),
    board,
  ]) {
    document.attachSection(section);
  }
  return document;
}

/// The external document: root → shared → nested, and one section its own
/// tree does not reach.
WebworkDocument _externalDocument() {
  final document = WebworkDocument(rootId: _idExtRoot);
  for (final section in [
    _section(_idExtRoot, 'Handbook', WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: _idExtShared))]),
    _section(_idExtShared, 'Shared chapter', WebworkSectionType.text,
        children: const [WebworkChild(ref: WebworkRef(sectionId: _idExtNested))]),
    _section(_idExtNested, 'Shared checklist', WebworkSectionType.todo,
        content: const {
          'items': [
            {'id': 'ext', 'title': 'External item', 'status': 'blocked'},
          ],
        }),
    _section(_idExtUnreached, 'Handbook appendix', WebworkSectionType.text),
  ]) {
    document.attachSection(section);
  }
  return document;
}

const _everyType = {
  'type': ['text', 'todo', 'kanban', 'container', 'calendar', 'spreadsheet'],
};

void main() {
  group('(1) decision-needed joins the shared status enum', () {
    test('WONEQR46-1a: the enum lists the workspace statuses, wire '
        '"decision-needed" [1004]', () {
      // tom_todo_model 2.0 added `waiting-for-repeat` (applock1), 3.0 the
      // todo group `group` (tdmgroups2), 4.0 `none` (an item not treated as
      // a todo), 7.0 `failed` (open, needs attention, not terminal).
      expect(TomTodoStatus.values.map((s) => s.wire), [
        'not-started',
        'in-progress',
        'blocked',
        'decision-needed',
        'failed',
        'waiting-for-repeat',
        'group',
        'none',
        'completed',
        'cancelled',
      ]);
      expect(TomTodoStatus.fromWire('decision-needed'),
          TomTodoStatus.decisionNeeded);
    });

    test('WONEQR46-1b: the codec round-trips it, and it is an open status '
        '[1004]', () {
      final item = TomItem.fromMap(
          {'id': 'q', 'title': 'Which library?', 'status': 'decision-needed'});
      expect(item.status, TomTodoStatus.decisionNeeded);
      expect(item.isDone, isFalse);
      expect(item.toMap()['status'], 'decision-needed');

      final list = WebworkTodoList(items: [item]);
      final again = _todoCodec.listFromContent(_todoCodec.contentFromList(list));
      expect(again.items.single.status, TomTodoStatus.decisionNeeded);
    });

    test('WONEQR46-1c: the board status facet accepts it and projects it '
        '[1004]', () {
      final board = _board([
        {
          'name': 'Waiting on you',
          'match': {'status': 'decision-needed'},
        },
        {
          'name': 'Overdue-able',
          'match': {
            'status': ['not-started', 'decision-needed'],
          },
        },
      ]);
      final document = _document(board: board);
      final projection = WebworkBoardProjection.build(
        document: document,
        boardSection: board,
        today: _today,
      );
      expect(projection.columns[0].cards.map((c) => c.itemId), ['ask']);
      expect(projection.columns[1].cards.map((c) => c.itemId), ['open', 'ask']);
      // And it re-encodes under its wire name.
      expect(
        _boardCodec.contentFromBoard(_boardCodec.boardFromSection(board)),
        board.content,
      );
    });

    test('WONEQR46-1d: overdue counts it as open — it is not in the done '
        'group [1004]', () {
      final query = const WebworkMatchCondition(
        dueKeyword: WebworkDueKeyword.overdue,
      ).lower(today: _today);
      final statusTerm = query.terms.singleWhere((t) =>
          t.key == WebworkMatchCondition.keyStatus);
      expect((statusTerm.predicate as TomAnyOf).values,
          contains('decision-needed'));
    });

    test('WONEQR46-1e: a VTODO carries it as NEEDS-ACTION, which imports back '
        'as not-started [1004]', () {
      // The recorded mapping (D8 §2.1, D16 §4.2): RFC 5545 has no form for an
      // open question, and "work has not started" is the truthful projection
      // — the same one `blocked` takes. The exact level comes back only
      // through a connector's correspondence facet.
      const codec = WebworkICalendarCodec();
      final ics = codec.encode(todos: [
        WebworkICalTodo(
          todo: TomItem(
            id: 'q',
            headline: 'Which library?',
            status: TomTodoStatus.decisionNeeded,
          ),
        ),
      ]);
      expect(ics, contains('STATUS:NEEDS-ACTION'));
      expect(codec.decode(ics).todos.single.todo.status,
          TomTodoStatus.notStarted);
    });

    test('WONEQR46-1f: a condition-directed drop onto a decision-needed column '
        'sets it [1004]', () {
      final board = _board([
        {
          'name': 'Waiting on you',
          'match': {'status': 'decision-needed'},
        },
      ]);
      final document = _document(board: board);
      final plan = WebworkBoardDrop.plan(
        column: _boardCodec.boardFromSection(board).columns.single,
        item: TomItem(id: 'open', headline: 'Open item'),
        section: document.sections[_idTodos]!,
        categories: const {},
        today: _today,
      );
      expect(plan.accepted, isTrue);
      expect(plan.status, TomTodoStatus.decisionNeeded);
    });
  });

  group('(3) §5.4 — an anchor in at most one manual column', () {
    Map<String, Object?> twoColumns(List<String> a, List<String> b) => {
          'columns': [
            {'name': 'A', 'manual': true, 'order': a},
            {'name': 'B', 'manual': true, 'order': b},
          ],
        };

    test('WONEQR46-3a: the codec refuses an anchor pinned in two columns '
        '[1004]', () {
      expect(
        () => _boardCodec.boardFromContent(
            twoColumns(['#$_idText'], ['#$_idText'])),
        throwsA(isA<FormatException>().having((e) => e.message, 'message',
            allOf(contains('"A"'), contains('"B"'), contains('§5.4')))),
      );
    });

    test('WONEQR46-3b: …and one pinned twice in the same column [1004]', () {
      expect(
        () => _boardCodec.boardFromContent(
            twoColumns(['#$_idText', '#$_idText'], [])),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('twice'))),
      );
    });

    test('WONEQR46-3c: an item anchor and its section anchor are different '
        'references, and may sit in different columns [1004]', () {
      final board = _boardCodec.boardFromContent(
          twoColumns(['#$_idTodos'], ['#$_idTodos!open']));
      expect(board.columns[1].order.single.itemId, 'open');
    });

    test('WONEQR46-3d: the write refuses it too — a model mutated into a '
        'duplicate cannot be stored [1004]', () {
      final board = _boardCodec.boardFromContent(twoColumns(['#$_idText'], []));
      board.columns[1].order
          .add(const WebworkCardAnchor(sectionId: _idText));
      expect(() => _boardCodec.contentFromBoard(board),
          throwsA(isA<FormatException>()));
    });

    test('WONEQR46-3e: pinning into B removes the anchor from A, in one body '
        'write — one undo entry that restores A [1004]', () async {
      final section = _board([
        {'name': 'A', 'manual': true, 'order': ['#$_idText', '#$_idChild']},
        {'name': 'B', 'manual': true, 'order': ['#$_idTodos']},
      ]);
      final document = _document(board: section);
      final history = WebworkUndoStack(document);

      final board = _boardCodec.boardFromSection(section);
      board.pin(const WebworkCardAnchor(sectionId: _idText), column: 1, at: 0);
      _boardCodec.storeBoardInSection(section, board, label: 'Pin card');

      final after = _boardCodec.boardFromSection(section);
      expect(after.columns[0].order.map((a) => a.sectionId), [_idChild]);
      expect(after.columns[1].order.map((a) => a.sectionId),
          [_idText, _idTodos]);
      expect(after.manualColumnOf(const WebworkCardAnchor(sectionId: _idText)),
          1);
      expect(history.undoCount, 1);

      await history.undo();
      final restored = _boardCodec.boardFromSection(section);
      expect(restored.columns[0].order.map((a) => a.sectionId),
          [_idText, _idChild]);
      expect(restored.columns[1].order.map((a) => a.sectionId), [_idTodos]);
    });

    test('WONEQR46-3f: pinning within one column moves rather than duplicates, '
        'and a condition column refuses a pin [1004]', () {
      final board = _boardCodec.boardFromContent({
        'columns': [
          {'name': 'A', 'manual': true, 'order': ['#$_idText', '#$_idChild']},
          {
            'name': 'Open',
            'match': {'type': 'todo'},
          },
        ],
      });
      board.pin(const WebworkCardAnchor(sectionId: _idText), column: 0);
      expect(board.columns[0].order.map((a) => a.sectionId),
          [_idChild, _idText]);
      expect(
        () => board.pin(const WebworkCardAnchor(sectionId: _idText), column: 1),
        throwsArgumentError,
      );
    });
  });

  group('(4) §5.2 — no nested conditions', () {
    for (final (facet, value) in [
      ('category', {'not': 'draft'}),
      ('category', {'any': ['a', 'b']}),
      ('tag', {'not': 'release'}),
      ('tag', ['release', {'any': ['x']}]),
      ('category', [['nested']]),
    ]) {
      test('WONEQR46-4: $facet: $value is refused, not stringified [1004]',
          () {
        expect(
          () => WebworkMatchCondition.fromMap({facet: value}),
          throwsA(isA<FormatException>().having((e) => e.message, 'message',
              allOf(contains('"$facet"'), contains('nested condition')))),
        );
      });
    }

    test('WONEQR46-4b: scalars and flat lists still read [1004]', () {
      final condition = WebworkMatchCondition.fromMap({
        'category': ['docs', 'ops'],
        'tag': 'release',
      });
      expect(condition.categories, ['docs', 'ops']);
      expect(condition.tags, ['release']);
    });
  });

  group('(5) §6.1 — the scope is the resolved tree', () {
    test('WONEQR46-5a: reachable sections in tree order; the orphan and the '
        'board are out [1004]', () {
      final board = _board([
        {'name': 'All', 'match': _everyType},
      ]);
      final document = _document(board: board);
      final scope = WebworkBoardProjection.scopeOf(
          document: document, boardSection: board);
      expect(scope.keys, [_idRoot, _idTodos, _idText, _idChild]);

      final projection = WebworkBoardProjection.build(
        document: document,
        boardSection: board,
        today: _today,
      );
      expect(projection.columns.single.cards.map((c) => c.sectionId),
          [_idRoot, _idTodos, _idText, _idChild]);
    });

    test('WONEQR46-5b: a transcluded external section and its subtree are in '
        'scope; the rest of that document is not [1004]', () {
      final board = _board([
        {'name': 'All', 'match': _everyType},
        {
          'name': 'Blocked',
          'match': {'status': 'blocked'},
        },
      ]);
      final document = _document(board: board, external: 'handbook.webwork');
      final documents = WebworkOpenDocuments({
        'host.webwork': document,
        'handbook.webwork': _externalDocument(),
      });
      final projection = WebworkBoardProjection.build(
        document: document,
        boardSection: board,
        today: _today,
        documents: documents,
      );
      expect(projection.columns[0].cards.map((c) => c.sectionId), [
        _idRoot,
        _idTodos,
        _idText,
        _idChild,
        _idExtShared,
        _idExtNested,
      ]);
      // The external checklist's items are cards like any other.
      final item = projection.columns[1].cards.single;
      expect(item.itemId, 'ext');
      expect(item.originHeadline, 'Shared checklist');
      expect(item.section!.document, isNot(same(document)));
    });

    test('WONEQR46-5c: without a resolver the walk stops at the document edge '
        '[1004]', () {
      final board = _board([
        {'name': 'All', 'match': _everyType},
      ]);
      final document = _document(board: board, external: 'handbook.webwork');
      final scope = WebworkBoardProjection.scopeOf(
          document: document, boardSection: board);
      expect(scope.keys, isNot(contains(_idExtShared)));
    });

    test('WONEQR46-5d: a pin resolves over the scope — on a transcluded '
        'section it is a card, on an orphan it is a placeholder [1004]', () {
      final board = _board([
        {
          'name': 'Pinned',
          'manual': true,
          'order': ['#$_idExtNested!ext', '#$_idOrphan'],
        },
      ]);
      final document = _document(board: board, external: 'handbook.webwork');
      final projection = WebworkBoardProjection.build(
        document: document,
        boardSection: board,
        today: _today,
        documents: WebworkOpenDocuments({
          'host.webwork': document,
          'handbook.webwork': _externalDocument(),
        }),
      );
      expect(projection.columns.single.cards.map((c) => c.kind),
          [WebworkCardKind.item, WebworkCardKind.placeholder]);
    });

    test('WONEQR46-5e: a reference cycle ends the walk rather than looping '
        '[1004]', () {
      final board = _board([
        {'name': 'All', 'match': _everyType},
      ]);
      final document = _document(board: board)
        // The sub-chapter embeds the chapter that holds it.
        ..insertChild(_idChild, null, const WebworkRef(sectionId: _idText));
      final scope = WebworkBoardProjection.scopeOf(
          document: document, boardSection: board);
      expect(scope.keys, [_idRoot, _idTodos, _idText, _idChild]);
    });
  });

  group('(8) §5.2/§7.3 — an empty condition shows nothing', () {
    test('WONEQR46-8a: a column with match: {} projects no card [1004]', () {
      final board = _board([
        {'name': 'New', 'match': <String, Object?>{}},
      ]);
      final projection = WebworkBoardProjection.build(
        document: _document(board: board),
        boardSection: board,
        today: _today,
      );
      expect(projection.columns.single.cards, isEmpty);
    });

    test('WONEQR46-8b: a drop on it is refused, naming the column and the '
        'remedy [1004]', () {
      final board = _board([
        {'name': 'New', 'match': <String, Object?>{}},
      ]);
      final document = _document(board: board);
      final plan = WebworkBoardDrop.plan(
        column: _boardCodec.boardFromSection(board).columns.single,
        item: TomItem(id: 'open', headline: 'Open item'),
        section: document.sections[_idTodos]!,
        categories: const {},
        today: _today,
      );
      expect(plan.accepted, isFalse);
      expect(plan.reason, allOf(contains('"New"'), contains('no condition')));
    });

    test('WONEQR46-8c: the index query is a filter, and its empty condition '
        'still filters nothing [1004]', () {
      // The board rule is the board's: the Boards panel's todo list with no
      // control set lists every todo (WONEPRPD11-10).
      final board = _board([]);
      final document = _document(board: board);
      final index = WebworkTodoIndex.build(
          sections: document.sections.values.toList());
      expect(index.query(const WebworkMatchCondition().lower(today: _today)),
          hasLength(3));
    });
  });
}
