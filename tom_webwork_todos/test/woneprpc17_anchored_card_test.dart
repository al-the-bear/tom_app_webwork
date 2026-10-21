/// woneprpc17 — where a card's **origin** changes what the board offers.
///
/// On the board the two todo origins are deliberately indistinguishable: same
/// card, same anchor, same write-through. There are exactly two places that
/// stops being true, and both were wrong before this todo because the widget
/// guessed the origin from `section.type` instead of reading it off the card.
///
///  * **D8 §3.4 promotion** moves an item out of `content.items`. An anchored
///    todo was never in one — but an anchored todo hanging on a *todo* section
///    passes the section test, which is the ordinary case rather than an
///    exotic one.
///  * **The undo entry's label.** A collaboration facet edit lands in the
///    annotation store, which the document's recorder does not see, so the only
///    thing in the group is the un-pin. Calling that "Move card" puts an entry
///    in the history that claims to reverse a move and does not.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const _idRoot = '00000000-0000-4000-8000-000000000001';
const _idTodos = '11111111-1111-4111-8111-111111111111';
const _idBoard = '22222222-2222-4222-8222-222222222222';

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

/// A todo section holding one body item, so both origins sit on the **same**
/// section — the arrangement the old `section.type` guard got wrong.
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
          {
            'name': 'Done',
            'match': {'status': 'completed'},
          },
          {'name': 'Focus', 'manual': true, 'order': pinned},
        ],
      },
    );

WebworkDocument _document(List<WebworkSection> sections) {
  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
  ]);
  // Slotted under the root: a board projects what the tree reaches (§6.1).
  for (final s in sections) {
    d
      ..attachSection(s)
      ..insertChild(_idRoot, null, WebworkRef(sectionId: s.id));
  }
  return d;
}

Future<_MemoryStore> _storeWith(String title) async {
  final store = _MemoryStore(const WebworkAnnotationScope('/docs'));
  await store.load();
  await store.addTodo(
    _idTodos,
    WebworkAnnotatedTodo(
      todo: TomTodo(id: 'anch-1', title: title),
      envelope: WebworkAnnotationEnvelope(
        author: 'tester',
        created: DateTime.utc(2026, 9, 18),
      ),
    ),
  );
  return store;
}

Widget _host(Widget child) => MaterialApp(
      home: Scaffold(body: SizedBox(width: 1200, height: 900, child: child)),
    );

/// Drops [card] into the body of the column headed [header].
///
/// The offset is not decoration: a column's `DragTarget` wraps the `Expanded`
/// **below** its header, so aiming at the header name hits nothing and the test
/// reports a drop that never happened. Every column here starts empty, so there
/// is no card to aim at instead.
Future<void> _dragOnto(WidgetTester tester, Finder card, Finder header) async {
  final gesture = await tester.startGesture(tester.getCenter(card));
  await tester.pump(const Duration(milliseconds: 100));
  await gesture.moveTo(tester.getCenter(header) + const Offset(0, 160));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('WONEPRPC17-8: promotion is offered for a body item and NOT for '
      'an anchored todo on the same section', (t) async {
    final board = _boardSection();
    final document = _document([_todoSection(), board]);
    final store = await _storeWith('Anchored on the list');

    await t.pumpWidget(_host(WebworkBoardView(
      document: document,
      section: board,
      annotations: store,
      scope: testScope((ref) => document.resolveRef(ref)),
    )));

    await t.tap(find.text('From the body'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('webwork-board-promote')), findsOneWidget);
    await t.tap(find.byIcon(Icons.close));
    await t.pumpAndSettle();

    await t.tap(find.text('Anchored on the list'));
    await t.pumpAndSettle();
    // Absent, not disabled: there is nothing to promote *out of*, and the
    // section it is anchored on is a todo list, so the old `section.type`
    // guard let this through and would have moved an item the body never held.
    expect(find.byKey(const Key('webwork-board-promote')), findsNothing);
  });

  testWidgets('WONEPRPC17-9: an UNPINNED anchored drop writes the store and '
      'is one undoable move', (t) async {
    final board = _boardSection();
    final document = _document([_todoSection(), board]);
    final stack = WebworkUndoStack(document);
    addTearDown(stack.dispose);
    final store = await _storeWith('Anchored on the list');

    await t.pumpWidget(_host(WebworkBoardView(
      document: document,
      section: board,
      annotations: store,
      scope: testScope((ref) => document.resolveRef(ref)),
    )));

    await _dragOnto(t, find.text('Anchored on the list'), find.text('Done'));

    expect(
      store.annotationsFor(_idTodos).todos.single.todo.status,
      TomTodoStatus.completed,
      reason: 'the write-through routes it to its own store',
    );
    // No document write happened — nothing was pinned — so the entry holds
    // the annotation edit alone, and it is still an entry (woneprpd8).
    expect(stack.undoCount, 1);

    await t.runAsync(stack.undo);
    await t.pumpAndSettle();

    expect(
      store.annotationsFor(_idTodos).todos.single.todo.status,
      TomTodoStatus.notStarted,
    );
  });

  testWidgets('WONEPRPC17-10: a PINNED anchored drop is one "Move card", and '
      'undoing it restores the pin AND the status', (t) async {
    final board = _boardSection(pinned: ['#$_idTodos!anch-1']);
    final document = _document([_todoSection(), board]);
    final stack = WebworkUndoStack(document);
    addTearDown(stack.dispose);
    // Every event the entry produces — the manager emits one when it is pushed
    // and one when it is reversed — because the claim is about the *name* the
    // history gives it, which must be the same at both ends. Collected rather
    // than filtered by type so the assertion does not depend on how many
    // events the manager chooses to emit.
    final labels = <String?>[];
    stack.manager.onUndoEvent.listen((e) => labels.add(e.label));
    final store = await _storeWith('Anchored on the list');

    await t.pumpWidget(_host(WebworkBoardView(
      document: document,
      section: board,
      annotations: store,
      scope: testScope((ref) => document.resolveRef(ref)),
    )));

    await _dragOnto(t, find.text('Anchored on the list'), find.text('Done'));
    expect(
      store.annotationsFor(_idTodos).todos.single.todo.status,
      TomTodoStatus.completed,
    );
    expect(stack.undoCount, 1);

    await t.runAsync(stack.undo);
    await t.pumpAndSettle();

    // The entry is the move, and now it is one: the annotation edit is on the
    // same history entry as the un-pin (woneprpd8), so the name is true at
    // both ends.
    expect(labels, isNotEmpty);
    expect(labels.every((l) => l == 'Move card'), isTrue);
    expect(
      store.annotationsFor(_idTodos).todos.single.todo.status,
      TomTodoStatus.notStarted,
      reason: 'one Undo reverses the whole gesture',
    );
    expect(
      const WebworkBoardCodec()
          .boardFromSection(board)
          .columns
          .expand((c) => c.order)
          .map((a) => '$a'),
      contains(contains('#$_idTodos!anch-1')),
      reason: 'and the pin is back',
    );
  });

  testWidgets('WONEPRPC17-11: a PINNED body drop is still one honest '
      '"Move card"', (t) async {
    final board = _boardSection(pinned: ['#$_idTodos!body-1']);
    final document = _document([_todoSection(), board]);
    final stack = WebworkUndoStack(document);
    addTearDown(stack.dispose);
    // Every event the entry produces — the manager emits one when it is pushed
    // and one when it is reversed — because the claim is about the *name* the
    // history gives it, which must be the same at both ends. Collected rather
    // than filtered by type so the assertion does not depend on how many
    // events the manager chooses to emit.
    final labels = <String?>[];
    stack.manager.onUndoEvent.listen((e) => labels.add(e.label));
    final store = await _storeWith('Anchored on the list');

    await t.pumpWidget(_host(WebworkBoardView(
      document: document,
      section: board,
      annotations: store,
      scope: testScope((ref) => document.resolveRef(ref)),
    )));

    await _dragOnto(t, find.text('From the body'), find.text('Done'));
    expect(stack.undoCount, 1);

    await stack.undo();
    await t.pumpAndSettle();

    expect(labels, isNotEmpty);
    expect(labels.every((l) => l == 'Move card'), isTrue);
    // Both halves came back: the facet edit and the un-pin are both the
    // document's, so one entry genuinely reverses the gesture.
    expect(
      _todoCodec.listFromSection(document.sections[_idTodos]!)
          .byId('body-1')!
          .status,
      TomTodoStatus.notStarted,
    );
  });

  testWidgets('WONEPRPC18-6: a drop on an anchored card names the board\'s '
      'author as the editor, and keeps the todo\'s author', (t) async {
    final board = _boardSection();
    final document = _document([_todoSection(), board]);
    final store = await _storeWith('Anchored on the list');

    await t.pumpWidget(_host(WebworkBoardView(
      document: document,
      section: board,
      annotations: store,
      author: 'alexis',
      scope: testScope((ref) => document.resolveRef(ref)),
    )));

    await _dragOnto(t, find.text('Anchored on the list'), find.text('Done'));

    final envelope = store.annotationsFor(_idTodos).todos.single.envelope;
    expect(envelope.editedBy, 'alexis',
        reason: 'the D11 §7.2 merge shows this as the answer to "who changed '
            'it"; without it the edit goes out under the previous editor');
    expect(envelope.author, 'tester',
        reason: 'D11 §8.1 rule 7: an edit never re-attributes the todo — the '
            'person who raised it stays its author');
    expect(envelope.updated, isNotNull);
  });

  testWidgets('WONEPRPC18-7: a board given no author writes the sentinel '
      'rather than a blank', (t) async {
    final board = _boardSection();
    final document = _document([_todoSection(), board]);
    final store = await _storeWith('Anchored on the list');

    await t.pumpWidget(_host(WebworkBoardView(
      document: document,
      section: board,
      annotations: store,
      scope: testScope((ref) => document.resolveRef(ref)),
    )));

    await _dragOnto(t, find.text('Anchored on the list'), find.text('Done'));

    // The default is the D3 §1.2 sentinel, so an unconfigured installation
    // still records an editor a merge can read — and does **not** silently
    // credit the edit to whoever touched the todo last. The author stays.
    final envelope = store.annotationsFor(_idTodos).todos.single.envelope;
    expect(envelope.editedBy, TomIdentity.unknownAuthorId);
    expect(envelope.author, 'tester');
  });
}

/// A scope whose registry carries a stub body for the one type these tests
/// embed.
///
/// Stubs rather than the real editors: seam ARC5-CT forbids one content-type
/// package depending on another, so this package cannot reach the D6 text body
/// or the C3 checklist even in a test. What the overlay owes is that it draws
/// the section **through the one registry**; what the body looks like is the
/// composition root's answer, asserted where the root is.
WebworkRenderScope testScope(WebworkSectionResolver resolver) =>
    WebworkRenderScope(
      document: WebworkDocument(rootId: 'host'),
      registry: WebworkContentViewRegistry()
        ..register(
          WebworkSectionType.todo,
          (context, data) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final item in const WebworkTodoCodec()
                  .listFromContent(data.section.content)
                  .items)
                Text(item.title),
            ],
          ),
        )
        ..fallback = (context, data) =>
            Text('[body: ${data.section.type.name} @${data.depth}]'),
      resolver: resolver,
    );
