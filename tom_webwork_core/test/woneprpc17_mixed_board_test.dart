/// woneprpc17 — a board over both todo origins (D8 §6.2, §5.4).
///
/// §6.2 describes the board over the **todo index**, not over the document
/// tree, and the two halves of that index are a C3 section item and a D11
/// todo anchored on a section. On the board they are deliberately
/// indistinguishable: same card, same anchor grammar, same write-through. That
/// is the point — the index exists to join them, and a board that showed only
/// one would split the model exactly where it was joined.
///
/// Indistinguishable **on the board** is not indistinguishable everywhere, and
/// this file holds both halves of that: the sameness (a mixed condition column,
/// a pin that round-trips either way) and the two places the origin decides
/// something (D8 §3.4 promotion moves an item out of `content.items`, which an
/// anchored todo was never in; and the undo history is the document's, which a
/// store write does not reach).
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _idRoot = '00000000-0000-4000-8000-000000000001';
const _idTodos = '11111111-1111-4111-8111-111111111111';
const _idBoard = '22222222-2222-4222-8222-222222222222';
const _idText = '33333333-3333-4333-8333-333333333333';

const _todoCodec = WebworkTodoCodec();

final class _MemoryStore extends WebworkAnnotationStoreBase {
  _MemoryStore(this.scope);

  @override
  final WebworkAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

WebworkSection _todoSection() => WebworkSection(
      id: _idTodos,
      headline: 'Sprint items',
      type: WebworkSectionType.todo,
      content: const {
        'items': [
          {'id': 'body-1', 'title': 'From the body', 'status': 'not-started'},
        ],
      },
    );

/// A plain text section, so an anchored todo has somewhere to live that is not
/// a todo list — the case §6.2's "a non-todo section has no items" is *not*
/// about.
WebworkSection _textSection() => WebworkSection(
      id: _idText,
      headline: 'Chapter 1',
      type: WebworkSectionType.text,
    );

WebworkSection _boardSection({List<String> pinned = const []}) =>
    WebworkSection(
      id: _idBoard,
      headline: 'Sprint board',
      type: WebworkSectionType.kanban,
      content: {
        'columns': [
          {
            'name': 'Open',
            'match': {'status': 'not-started'},
          },
          {'name': 'Focus', 'manual': true, 'order': pinned},
        ],
      },
    );

WebworkDocument _document(List<WebworkSection> sections) {
  final d = WebworkDocument(rootId: _idRoot)
    ..attachSection(WebworkSection(
      id: _idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ));
  // Each section hangs off the root: a board projects over what the tree
  // reaches (D8 §6.1), so an attached-but-unslotted section is not in scope.
  for (final s in sections) {
    d
      ..attachSection(s)
      ..insertChild(_idRoot, null, WebworkRef(sectionId: s.id));
  }
  return d;
}

WebworkAnnotatedTodo _anchored(String id, String title) => WebworkAnnotatedTodo(
      todo: TomItem(id: id, headline: title),
      envelope: WebworkAnnotationEnvelope(
        author: 'tester',
        created: DateTime.utc(2026, 9, 18),
      ),
    );

Future<_MemoryStore> _storeWith(
  Map<String, List<WebworkAnnotatedTodo>> todos,
) async {
  final store = _MemoryStore(const WebworkAnnotationScope('/docs'));
  await store.load();
  for (final entry in todos.entries) {
    for (final todo in entry.value) {
      await store.addTodo(entry.key, todo);
    }
  }
  return store;
}

WebworkBoardProjection _project(
  WebworkDocument document,
  WebworkSection board, {
  WebworkAnnotationStore? annotations,
}) =>
    WebworkBoardProjection.build(
      document: document,
      boardSection: board,
      annotations: annotations,
      today: DateTime.utc(2026, 9, 18),
    );

final DateTime _today = DateTime.utc(2026, 10, 13);

void main() {
  group('woneprpc17 both origins are cards, and they say which they are', () {
    test('WONEPRPC17-1: a condition column mixes body items and anchored '
        'todos [0918]', () async {
      final board = _boardSection();
      final document = _document([_todoSection(), _textSection(), board]);
      final store = await _storeWith({
        _idText: [_anchored('anch-1', 'Anchored on prose')],
        _idTodos: [_anchored('anch-2', 'Anchored on the list')],
      });

      final open = _project(document, board, annotations: store).columns.first;

      expect(
        open.cards.map((c) => c.title).toSet(),
        {'From the body', 'Anchored on prose', 'Anchored on the list'},
        reason: 'an anchored todo hangs off any section type — applying the '
            'body rule to it would hide every one on a non-todo section',
      );
      expect(
        {
          for (final card in open.cards) card.title: card.source,
        },
        {
          'From the body': WebworkIndexSource.section,
          'Anchored on prose': WebworkIndexSource.collaboration,
          'Anchored on the list': WebworkIndexSource.collaboration,
        },
      );
    });

    test('WONEPRPC17-2: without a store the anchored half simply is not there '
        '[0918]', () {
      final board = _boardSection();
      final document = _document([_todoSection(), _textSection(), board]);

      final open = _project(document, board).columns.first;
      expect(open.cards.map((c) => c.title), ['From the body']);
      expect(open.cards.single.source, WebworkIndexSource.section);
    });

    test('WONEPRPC17-3: a section card and a placeholder carry no source '
        '[0918]', () {
      final board = _boardSection(pinned: ['#$_idText', '#missing!nope']);
      final document = _document([_todoSection(), _textSection(), board]);

      final focus = _project(document, board).columns.last;
      expect(focus.cards.map((c) => c.kind), [
        WebworkCardKind.section,
        WebworkCardKind.placeholder,
      ]);
      expect(focus.cards.every((c) => c.source == null), isTrue,
          reason: 'neither stands for a todo, so neither has an origin');
    });
  });

  group('woneprpc17 the §5.4 anchor is one grammar for both', () {
    test('WONEPRPC17-4: a pin round-trips for a body item and for an anchored '
        'todo [0918]', () async {
      final board = _boardSection(
        pinned: ['#$_idTodos!body-1', '#$_idText!anch-1'],
      );
      final document = _document([_todoSection(), _textSection(), board]);
      final store = await _storeWith({
        _idText: [_anchored('anch-1', 'Anchored on prose')],
      });

      final projection = _project(document, board, annotations: store);
      final focus = projection.columns.last;

      // Both resolve to real cards — an unresolved pin degrades to a
      // placeholder, which reads as "this card is gone".
      expect(focus.cards.map((c) => c.title),
          ['From the body', 'Anchored on prose']);
      expect(focus.cards.map((c) => c.source), [
        WebworkIndexSource.section,
        WebworkIndexSource.collaboration,
      ]);

      // And the anchor each card reports is the one that pinned it: the
      // grammar has no marker for the store, and needs none.
      expect(focus.cards.map((c) => c.anchor.encode()),
          ['#$_idTodos!body-1', '#$_idText!anch-1']);

      // §6.4: a pinned card leaves the condition columns.
      expect(projection.columns.first.cards, isEmpty);
    });

    test('WONEPRPC17-5: when both stores hold the same id, the BODY wins '
        '[0918]', () async {
      // Nothing forbids it — the two ids are minted by different subsystems —
      // and the anchor cannot say which was meant, so the rule is the order of
      // the lookup and is asserted here rather than left to be discovered.
      final board = _boardSection(pinned: ['#$_idTodos!body-1']);
      final document = _document([_todoSection(), board]);
      final store = await _storeWith({
        _idTodos: [_anchored('body-1', 'Impostor')],
      });

      final focus =
          _project(document, board, annotations: store).columns.last;
      expect(focus.cards.single.title, 'From the body');
      expect(focus.cards.single.source, WebworkIndexSource.section);
    });
  });

  group('woneprpc17 the origin decides where a write lands', () {
    test('WONEPRPC17-6: the write-through routes each card to its own store, '
        'and the inverse restores it there [0918]', () async {
      final todos = _todoSection();
      final text = _textSection();
      final board = _boardSection();
      final document = _document([todos, text, board]);
      final store = await _storeWith({
        _idText: [_anchored('anch-1', 'Anchored on prose')],
      });

      final index = WebworkTodoIndex.build(
        sections: document.sections.values.toList(),
        annotations: store,
      );

      // Non-null by assertion, not by type: both of these are real changes, so
      // a null here would mean the write-through silently did nothing — which
      // is exactly what the nullable return exists to make visible.
      final bodyEdit =
          (await index.setStatus('body-1', TomTodoStatus.completed, on: _today))!;
      final anchoredEdit =
          (await index.setStatus('anch-1', TomTodoStatus.completed, on: _today))!;

      expect(bodyEdit.source, WebworkIndexSource.section);
      expect(bodyEdit.contentEdit, isNotNull,
          reason: 'a body write is a section write, so the document records it');
      expect(anchoredEdit.source, WebworkIndexSource.collaboration);
      expect(anchoredEdit.contentEdit, isNull,
          reason: 'a store write touches no section body — which is why the '
              "document's recorder never sees it (woneprpd21)");

      expect(
        _todoCodec.listFromSection(document.sections[_idTodos]!).byId('body-1')!
            .status,
        TomTodoStatus.completed,
      );
      expect(store.annotationsFor(_idText).todos.single.todo.status,
          TomTodoStatus.completed);

      // "Undoes through its own store", both of them.
      await bodyEdit.undo();
      await anchoredEdit.undo();

      expect(
        _todoCodec.listFromSection(document.sections[_idTodos]!).byId('body-1')!
            .status,
        TomTodoStatus.notStarted,
      );
      final restored = store.annotationsFor(_idText).todos.single;
      expect(restored.todo.status, TomTodoStatus.notStarted);
      // Envelope **and** payload: §7.2 merges on `editedAt`, so restoring the
      // payload under a newer stamp would let an undone edit win a later merge
      // against the value it was undone back to.
      expect(restored.envelope.updated, isNull);
    });

    test('WONEPRPC17-7: the projection is recomputed, never patched [0918]',
        () async {
      final board = _boardSection();
      final document = _document([_todoSection(), board]);
      final store = await _storeWith({
        _idTodos: [_anchored('anch-1', 'Anchored')],
      });

      expect(_project(document, board, annotations: store).columns.first.cards,
          hasLength(2));

      await store.removeTodo(_idTodos, 'anch-1');

      // No invalidation call anywhere: a fresh build over the same inputs is
      // the only way a card appears or disappears.
      expect(_project(document, board, annotations: store).columns.first.cards,
          hasLength(1));
    });
  });
}
