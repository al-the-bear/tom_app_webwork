/// woneprpc8 — the D2 §7 history, reached the way a user reaches it.
///
/// The five in-place editors used to *hand out* the inverse of every write
/// through an `onEdit` sink, and no production host bound one. So "this edit is
/// undoable" was asserted by calling `undo()` on a value the test had collected
/// itself — which proves the inverse exists, not that a user can get to it.
/// Those tests are migrated; this file is the one that states the requirement
/// directly, and the one place all four todo/board scenarios of woneprpc8's
/// DONE WHEN clause are checked side by side.
///
/// **The headline is the condition-directed drop.** It writes two bodies — the
/// item's section and the board's — and must arrive as ONE entry. Before this
/// todo it arrived as two: both writes went through the §2.3 API and reached
/// the recorder independently, while the widget assembled a group only a
/// caller-supplied sink could have seen. Undoing once left the card unpinned
/// with its facets restored, which is a state the gesture never produced.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idTodos = '11111111-1111-4111-8111-111111111111';
const idBoard = '22222222-2222-4222-8222-222222222222';
const idText = '33333333-3333-4333-8333-333333333333';

const todoCodec = WebworkTodoCodec();
const boardCodec = WebworkBoardCodec();

WebworkSection todoSection() => WebworkSection(
      id: idTodos,
      headline: 'Sprint',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'i1', 'title': 'Write the spec', 'status': 'not-started'},
          {'id': 'i2', 'title': 'Ship it', 'status': 'not-started'},
          {'id': 'i3', 'title': 'Celebrate', 'status': 'completed'},
        ],
      },
    );

/// A board with one condition column per status, plus a manual column the drop
/// has to un-pin from — which is what makes the gesture two bodies rather than
/// one.
WebworkSection boardSection() => WebworkSection(
      id: idBoard,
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
          {
            'name': 'Focus',
            'manual': true,
            'order': ['#$idTodos!i1'],
          },
        ],
      },
    );

WebworkDocument documentWith(List<WebworkSection> sections) {
  final document = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
  ]);
  // Slotted under the root: a board projects what the tree reaches (§6.1).
  for (final section in sections) {
    document
      ..attachSection(section)
      ..insertChild(idRoot, null, WebworkRef(sectionId: section.id));
  }
  return document;
}

Widget host(Widget child) => MaterialApp(
      home: Scaffold(body: SizedBox(width: 1200, height: 800, child: child)),
    );

List<TomItem> itemsOf(WebworkSection s) =>
    todoCodec.listFromSection(s).items;

WebworkBoard boardOf(WebworkSection s) => boardCodec.boardFromSection(s);

Future<void> dragCardOnto(WidgetTester tester, Finder card, Finder onto) async {
  final gesture = await tester.startGesture(tester.getCenter(card));
  await tester.pump(const Duration(milliseconds: 100));
  await gesture.moveTo(tester.getCenter(onto));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  group('§4 checklist — one gesture, one entry', () {
    testWidgets('WONEPRPC8-1: a checklist edit is undone by the stack',
        (t) async {
      final section = todoSection();
      final document = documentWith([section]);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);
      final before = Map<String, Object?>.of(section.content);

      await t.pumpWidget(host(WebworkTodoChecklist(section: section)));
      await t.tap(find.byType(Checkbox).first);
      await t.pump();

      expect(itemsOf(section).first.status, TomTodoStatus.completed);
      expect(stack.undoCount, 1);

      await stack.undo();
      expect(section.content, before,
          reason: 'the entry restores the body exactly, not approximately');
      expect(stack.canRedo, isTrue);

      await stack.redo();
      expect(itemsOf(section).first.status, TomTodoStatus.completed,
          reason: 'an entry that only goes one way is an escape hatch, not '
              'history');
    });

    testWidgets('WONEPRPC8-2: a reorder is undone by the stack', (t) async {
      final section = todoSection();
      final document = documentWith([section]);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);
      final before = itemsOf(section).map((i) => i.id).toList();

      await t.pumpWidget(host(WebworkTodoChecklist(section: section)));
      final handles = find.byIcon(Icons.drag_handle);
      expect(handles, findsWidgets);
      final gesture = await t.startGesture(t.getCenter(handles.at(0)));
      await t.pump(const Duration(milliseconds: 200));
      await gesture.moveBy(const Offset(0, 80));
      await t.pump();
      await gesture.up();
      await t.pumpAndSettle();

      final after = itemsOf(section).map((i) => i.id).toList();
      expect(after, isNot(before), reason: 'the drag has to have moved a row');
      expect(stack.undoCount, 1);

      await stack.undo();
      expect(itemsOf(section).map((i) => i.id), before);
    });
  });

  group('§7 board — one gesture, one entry', () {
    testWidgets('WONEPRPC8-3: a column rename is undone by the stack',
        (t) async {
      final board = boardSection();
      final document = documentWith([todoSection(), board]);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);

      await t.pumpWidget(host(WebworkBoardView(
        document: document,
        section: board,
        scope: testScope((ref) => document.resolveRef(ref)),
      )));
      await t.tap(find.byIcon(Icons.more_vert).first);
      await t.pumpAndSettle();
      await t.tap(find.text('Rename…'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Backlog');
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();

      expect(boardOf(board).columns.first.name, 'Backlog');
      expect(stack.undoCount, 1);

      await stack.undo();
      expect(boardOf(board).columns.first.name, 'Open');
    });

    testWidgets(
        'WONEPRPC8-4: a condition-directed drop is ONE entry across two bodies',
        (t) async {
      final todos = todoSection();
      final board = boardSection();
      final document = documentWith([todos, board]);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);

      final statusBefore = itemsOf(todos).first.status;
      final pinnedBefore =
          boardOf(board).columns.last.order.map((a) => a.encode()).toList();
      expect(pinnedBefore, ['#$idTodos!i1'],
          reason: 'the card starts pinned, so the drop has a second body to '
              'write — without it this test would pass on a one-body gesture');

      await t.pumpWidget(host(WebworkBoardView(
        document: document,
        section: board,
        scope: testScope((ref) => document.resolveRef(ref)),
      )));
      await dragCardOnto(
        t,
        find.text('Write the spec'),
        find.text('Celebrate'),
      );

      // Both bodies changed.
      expect(itemsOf(todos).first.status, TomTodoStatus.completed);
      expect(boardOf(board).columns.last.order, isEmpty);

      expect(stack.undoCount, 1,
          reason: 'ONE gesture is ONE entry. Two would let a user undo the '
              'facet edit and keep the un-pin — a state the drop never '
              'produced');

      await stack.undo();
      expect(itemsOf(todos).first.status, statusBefore,
          reason: 'the single entry reverses the item half…');
      expect(boardOf(board).columns.last.order.map((a) => a.encode()),
          pinnedBefore,
          reason: '…and the board half, in one keypress');
      expect(stack.undoCount, 0);
    });

    testWidgets('WONEPRPC8-5: and the drop redoes as one step too', (t) async {
      final todos = todoSection();
      final board = boardSection();
      final document = documentWith([todos, board]);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);

      await t.pumpWidget(host(WebworkBoardView(
        document: document,
        section: board,
        scope: testScope((ref) => document.resolveRef(ref)),
      )));
      await dragCardOnto(
          t, find.text('Write the spec'), find.text('Celebrate'));
      await stack.undo();

      expect(stack.redoCount, 1);
      await stack.redo();

      expect(itemsOf(todos).first.status, TomTodoStatus.completed);
      expect(boardOf(board).columns.last.order, isEmpty,
          reason: 'a redo that restored only one body would mean the group is '
              'assembled on the way down and not on the way back');
    });

    testWidgets('WONEPRPC8-6: a refused drop leaves no entry at all', (t) async {
      final todos = todoSection();
      // `category` is a precondition rather than a derivable facet, so the
      // drop is refused before anything is written (§7.1). A refusal that left
      // an entry would put a keypress on the stack that undoes nothing.
      final board = WebworkSection(
        id: idBoard,
        headline: 'Sprint board',
        type: WebworkSectionType.kanban,
        content: {
          'columns': [
            {
              'name': 'Open',
              'match': {'status': 'not-started'},
            },
            {
              'name': 'Ops done',
              'match': {'status': 'completed', 'category': 'ops'},
            },
          ],
        },
      );
      final document = documentWith([todos, board]);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);

      await t.pumpWidget(host(WebworkBoardView(
        document: document,
        section: board,
        scope: testScope((ref) => document.resolveRef(ref)),
      )));
      // The target column is empty, so the drop lands on the column's own body
      // — the third ListView in the tree, the first being the column strip.
      await dragCardOnto(
          t, find.text('Write the spec'), find.byType(ListView).at(2));

      expect(find.byType(SnackBar), findsOneWidget);
      expect(stack.undoCount, 0,
          reason: 'the refusal is decided before any write, so there is '
              'nothing on the history to discover');
    });
  });

  group('§7 board — an anchored card is one entry too (woneprpd8)', () {
    Future<({_Store store, WebworkUndoStack stack})> anchoredBoard(
        WidgetTester t) async {
      final store = _Store(const WebworkAnnotationScope('/folder'));
      await store.load();
      await store.addTodo(
        idText,
        WebworkAnnotatedTodo(
          todo: TomItem(id: 'anchored-1', headline: 'Review the draft'),
          envelope: WebworkAnnotationEnvelope(
            created: DateTime.utc(2026, 7, 1),
            author: 'alexis',
          ),
        ),
      );
      await store.flush();

      final board = boardSection();
      final text = WebworkSection(
        id: idText,
        headline: 'Chapter 1',
        type: WebworkSectionType.text,
      );
      final document = documentWith([todoSection(), board, text]);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);

      await t.pumpWidget(host(WebworkBoardView(
        document: document,
        section: board,
        scope: testScope((ref) => document.resolveRef(ref)),
        annotations: store,
        author: 'grace',
      )));
      expect(find.text('Review the draft'), findsOneWidget,
          reason: 'the anchored todo has to reach the board, or the drop below '
              'is not the case being described');
      return (store: store, stack: stack);
    }

    WebworkAnnotatedTodo anchored(_Store store) =>
        store.annotationsFor(idText).todos.single;

    testWidgets(
        'WONEPRPC8-7: a drop on an ANCHORED card is one entry, and Undo '
        'restores the annotation — payload and envelope', (t) async {
      // A D11 annotation is not a document mutation, so it cannot join the
      // document group. It joins the history: both kinds of write are
      // recorded on the one stack, and a group opened there commits them as
      // one entry.
      final b = await anchoredBoard(t);
      final before = anchored(b.store);

      await dragCardOnto(
          t, find.text('Review the draft'), find.text('Celebrate'));

      expect(anchored(b.store).todo.status, TomTodoStatus.completed);
      // D11 §8.1 rule 7: the board's author is the editor; the author stays.
      expect(anchored(b.store).envelope.editedBy, 'grace');
      expect(anchored(b.store).envelope.author, 'alexis');
      expect(b.stack.undoCount, 1);

      await t.runAsync(b.stack.undo);
      await t.pumpAndSettle();

      expect(anchored(b.store), before,
          reason: 'the envelope too: an undone edit that kept a newer stamp '
              'would win a later merge against the value it was undone to');
      expect(b.stack.undoCount, 0);
      expect(b.stack.redoCount, 1);

      await t.runAsync(b.stack.redo);
      await t.pumpAndSettle();

      expect(anchored(b.store).todo.status, TomTodoStatus.completed);
    });

    testWidgets(
        'WONEPRPC8-8: a move that could not be delivered says why and what '
        'it affects, and stays in the history', (t) async {
      final b = await anchoredBoard(t);
      b.store.refusal = StateError('the backend is unreachable');

      await dragCardOnto(
          t, find.text('Review the draft'), find.text('Celebrate'));

      final dialog = find.byKey(const Key('webwork-board-failure'));
      expect(dialog, findsOneWidget);
      String shown() => t
          .widgetList<Text>(
              find.descendant(of: dialog, matching: find.byType(Text)))
          .map((w) => w.data ?? '')
          .join('\n');
      expect(shown(), contains('Review the draft'), reason: 'what');
      expect(shown(), contains('the backend is unreachable'), reason: 'why');
      expect(shown(), contains('/folder'), reason: 'where');
      expect(shown(), contains('Other people will not see the move'),
          reason: 'what it affects');

      expect(anchored(b.store).todo.status, TomTodoStatus.completed,
          reason: 'applied here, which is what the message says');
      expect(b.stack.undoCount, 1,
          reason: 'a failed send must not cost the act its place in the '
              'history');
    });
  });
}

/// A store whose backend can be made to refuse, which a medium-backed one
/// cannot: the question is what the board says when delivery fails.
final class _Store extends WebworkAnnotationStoreBase {
  _Store(this.scope);

  @override
  final WebworkAnnotationScope scope;

  /// Thrown by the next delivery, and by every one after it, while set.
  Object? refusal;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {
    final refused = refusal;
    if (refused != null) throw refused;
  }

  @override
  Future<void> retireSource() async {}
}

/// A scope whose registry carries a stub body for the one type these tests
/// embed — seam ARC5-CT forbids one content-type package depending on another,
/// so this package cannot reach the D6 text body even in a test.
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
                Text(item.headline),
            ],
          ),
        )
        ..fallback = (context, data) =>
            Text('[body: ${data.section.type.name} @${data.depth}]'),
      resolver: resolver,
    );
