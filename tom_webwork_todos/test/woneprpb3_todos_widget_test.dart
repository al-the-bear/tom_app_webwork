/// woneprpb3 — the C3 checklist editor (D8 §4) and the C4 board (D8 §7).
///
/// The model is tested in `tom_webwork_core`
/// (`woneprpb3_board_model_test.dart`); this file tests only what a widget
/// tree adds — that the editors *drive* that model correctly:
///
///  (1) the checkbox is the `not-started` ↔ `completed` control and nothing
///      else, so a blocked item's box is unchecked and one click completes it;
///  (2) Enter commits a row and inserts a fresh one below; an emptied row is
///      removed;
///  (3) drag reorder persists into the body, and the collapsed done group
///      cannot move rows it is not showing;
///  (4) `readOnly` removes the editing affordances rather than disabling them;
///  (5) a board projects the right cards, pinning removes a card from every
///      condition column, and a condition-directed drop applies the derived
///      edit **through the D8 §3.3 write-through** (so the drop is async, and
///      the gesture has to survive that) — while a **refused** drop leaves the
///      item byte-identical;
///  (6) manual `order` and pinning survive a save/load round-trip.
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

/// A todo section as authored YAML — **unowned**, because ownership is the
/// composer's job, not the builder's.
///
/// Since woneprpb27 a section is editable only through the D2 §2.3 mutation API
/// on its owning document, and a section may have exactly one owner. So a
/// fixture that adopted eagerly could never be handed to [documentWith]
/// afterwards. The two ways to obtain an owner are therefore explicit: [owned]
/// for a section under test on its own, [documentWith] for a set of sections
/// that have to see each other.
WebworkSection todoSection({List<Map<String, Object?>>? items}) {
  final section = WebworkSection(
    id: idTodos,
    headline: 'Sprint',
    type: WebworkSectionType.todo,
    content: {
      'items':
          items ??
          [
            {'id': 'i1', 'title': 'Write the spec', 'status': 'not-started'},
            {
              'id': 'i2',
              'title': 'Ship it',
              'status': 'blocked',
              'priority': 'high',
              'due': '2026-08-10',
            },
            {'id': 'i3', 'title': 'Celebrate', 'status': 'completed'},
          ],
    },
  );
  return section;
}

/// [section], owned by a throwaway document that holds only it — an editable
/// section with no neighbours, which is what a checklist test is describing.
WebworkSection owned(WebworkSection section) {
  WebworkDocument(rootId: section.id).attachSection(section);
  return section;
}

/// The D2 §7 history for [section]'s document — the **only** place an editor's
/// inverse now lands, since no editor hands one out (woneprpc8).
WebworkUndoStack stackFor(WebworkSection section) =>
    WebworkUndoStack(section.document!);

WebworkDocument documentWith(List<WebworkSection> sections) {
  final document = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
  ]);
  for (final section in sections) {
    document.attachSection(section);
    document.insertChild(idRoot, null, WebworkRef(sectionId: section.id));
  }
  return document;
}

Widget host(Widget child) => MaterialApp(
  home: Scaffold(body: SizedBox(width: 1200, height: 800, child: child)),
);

List<TomItem> itemsOf(WebworkSection section) =>
    todoCodec.listFromSection(section).items;

void main() {
  group('§4 checklist editor', () {
    testWidgets('renders one row per item with its facet badges [0803]', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(WebworkTodoChecklist(section: owned(todoSection()))),
      );

      expect(find.byType(Checkbox), findsNWidgets(3));
      expect(find.text('Write the spec'), findsOneWidget);
      // The blocked status badges (§4) because the checkbox cannot express it.
      expect(find.text('blocked'), findsOneWidget);
      expect(find.text('high'), findsOneWidget);
      expect(find.text('2026-08-10'), findsOneWidget);
      expect(find.text('1 of 3 done'), findsOneWidget);
    });

    testWidgets(
      'the checkbox toggles not-started ↔ completed only, even from blocked '
      '[0803]',
      (tester) async {
        final section = owned(todoSection());
        var changes = 0;
        await tester.pumpWidget(
          host(
            WebworkTodoChecklist(section: section, onChanged: () => changes++),
          ),
        );

        // The blocked row's box is unchecked — status is not a two-state field.
        final blockedBox = tester.widget<Checkbox>(find.byType(Checkbox).at(1));
        expect(blockedBox.value, isFalse);

        await tester.tap(find.byType(Checkbox).at(1));
        await tester.pump();

        expect(itemsOf(section)[1].status, TomTodoStatus.completed);
        expect(changes, 1);

        // …and back out of the done group lands on `not-started`, not `blocked`:
        // the checkbox has two states and restoring a third would be a guess.
        await tester.tap(find.byType(Checkbox).at(1));
        await tester.pump();
        expect(itemsOf(section)[1].status, TomTodoStatus.notStarted);
      },
    );

    testWidgets('the details editor sets the statuses the checkbox cannot '
        '[0803]', (
      tester,
    ) async {
      final section = owned(todoSection());
      await tester.pumpWidget(host(WebworkTodoChecklist(section: section)));

      await tester.tap(find.byIcon(Icons.more_horiz).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-todo-details')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-todo-details-status')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('in-progress').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-todo-details-save')));
      await tester.pumpAndSettle();

      expect(itemsOf(section).first.status, TomTodoStatus.inProgress);
    });

    testWidgets('Enter commits the row and opens a new row below, written '
        'only when it gets a title [0803]', (tester) async {
      final section = owned(todoSection());
      await tester.pumpWidget(host(WebworkTodoChecklist(section: section)));

      await tester.enterText(find.byType(TextField).first, 'Write the plan');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      expect(itemsOf(section).map((i) => i.headline),
          ['Write the plan', 'Ship it', 'Celebrate'],
          reason: 'the open row is not in the body until it has a title');
      expect(find.byType(TextField), findsNWidgets(4),
          reason: 'but it is drawn, below the committed row');

      await tester.enterText(find.byType(TextField).at(1), 'Book it');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      final items = itemsOf(section);
      expect(items.map((i) => i.headline),
          ['Write the plan', 'Book it', 'Ship it', 'Celebrate']);
      expect(items[1].status, TomTodoStatus.notStarted);
      // A fresh UUID, not a reused or derived one.
      expect(items[1].id, isNot(items[0].id));
      expect(items[1].id.length, 36);
    });

    testWidgets('an emptied row is removed when it commits [0803]', (
      tester,
    ) async {
      final section = owned(todoSection());
      await tester.pumpWidget(host(WebworkTodoChecklist(section: section)));

      await tester.enterText(find.byType(TextField).first, '   ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      // The row went; the open row Enter promises is drawn in its place and
      // written by nothing yet.
      expect(itemsOf(section).map((i) => i.headline), ['Ship it', 'Celebrate']);
      expect(find.byType(TextField), findsNWidgets(3));
    });

    testWidgets('the done group collapses without touching the body [0803]', (
      tester,
    ) async {
      final section = owned(todoSection());
      final before = Map<String, Object?>.of(section.content);
      await tester.pumpWidget(host(WebworkTodoChecklist(section: section)));

      expect(find.text('Celebrate'), findsOneWidget);
      await tester.tap(find.text('Hide done'));
      await tester.pump();

      expect(find.text('Celebrate'), findsNothing);
      expect(find.text('Write the spec'), findsOneWidget);
      // Device-local view state (§4) — the body is untouched.
      expect(section.content, before);
    });

    testWidgets('reorder persists into the stored item order [0803]', (
      tester,
    ) async {
      final section = owned(todoSection());
      await tester.pumpWidget(host(WebworkTodoChecklist(section: section)));

      await tester.drag(
        find.byIcon(Icons.drag_handle).first,
        const Offset(0, 90),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();

      expect(
        itemsOf(section).map((i) => i.headline).first,
        isNot('Write the spec'),
        reason: 'the dragged row moved down the stored list',
      );
      expect(itemsOf(section).length, 3);
    });

    testWidgets('readOnly removes the editing affordances [0803]', (
      tester,
    ) async {
      final section = owned(todoSection());
      await tester.pumpWidget(
        host(
          WebworkTodoChecklist(
            section: section,
            readOnly: true,
            onChanged: () => fail('a read-only editor must not report changes'),
          ),
        ),
      );

      expect(find.byType(TextField), findsNothing);
      expect(find.byIcon(Icons.drag_handle), findsNothing);
      expect(find.byIcon(Icons.more_horiz), findsNothing);
      expect(find.text('Write the spec'), findsOneWidget);

      // The checkboxes render the state but do not accept a tap.
      final box = tester.widget<Checkbox>(find.byType(Checkbox).first);
      expect(box.onChanged, isNull);
    });

    testWidgets('each mutation is exactly one undo entry [0803]', (
      tester,
    ) async {
      final section = owned(todoSection());
      final stack = stackFor(section);
      addTearDown(stack.dispose);
      await tester.pumpWidget(host(WebworkTodoChecklist(section: section)));

      await tester.tap(find.byType(Checkbox).first);
      await tester.pump();

      expect(stack.undoCount, 1,
          reason: 'the write goes through the §2.3 API, so the document\'s '
              'recorder holds it — the editor hands nothing out');
      expect(itemsOf(section).first.status, TomTodoStatus.completed);

      await stack.undo();
      expect(itemsOf(section).first.status, TomTodoStatus.notStarted);
    });

    testWidgets('one keypress is one write, not two [0803]', (tester) async {
      // Regression guard. `onEditingComplete` and `onSubmitted` both fire on a
      // done action, so wiring a commit to each made a single Enter write the
      // body twice — which the undo stack replays as two steps for one user
      // action. Only `onSubmitted` commits here.
      final section = owned(todoSection());
      final stack = stackFor(section);
      addTearDown(stack.dispose);
      await tester.pumpWidget(host(WebworkTodoChecklist(section: section)));

      await tester.enterText(find.byType(TextField).first, 'Write the plan');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      expect(stack.undoCount, 1);
      // …and the one entry restores the whole action, insert included.
      await stack.undo();
      expect(itemsOf(section).map((i) => i.headline), [
        'Write the spec',
        'Ship it',
        'Celebrate',
      ]);
    });
  });

  group('§7 board', () {
    WebworkSection boardSection({List<Map<String, Object?>>? columns}) =>
        WebworkSection(
          id: idBoard,
          headline: 'Sprint board',
          type: WebworkSectionType.kanban,
          content: {
            'columns':
                columns ??
                [
                  {
                    'name': 'Open',
                    'match': {'status': 'not-started'},
                  },
                  {
                    'name': 'Done',
                    'match': {'status': 'completed'},
                  },
                  {'name': 'Focus', 'manual': true, 'order': <String>[]},
                ],
          },
        );

    Widget boardHost(WebworkDocument document, WebworkSection board) => host(
      WebworkBoardView(
        document: document,
        section: board,
        scope: testScope((ref) => document.resolveRef(ref)),
      ),
    );

    testWidgets('condition columns project the matching item cards [0803]', (
      tester,
    ) async {
      final todos = todoSection();
      final board = boardSection();
      await tester.pumpWidget(boardHost(documentWith([todos, board]), board));

      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Write the spec'), findsOneWidget);
      expect(find.text('Celebrate'), findsOneWidget);
      // `blocked` matches neither condition column, and no column claims it.
      expect(find.text('Ship it'), findsNothing);
    });

    testWidgets('an unresolvable anchor renders a placeholder card [0803]', (
      tester,
    ) async {
      final board = boardSection(
        columns: [
          {
            'name': 'Focus',
            'manual': true,
            'order': ['#$idText'],
          },
        ],
      );
      await tester.pumpWidget(boardHost(documentWith([board]), board));

      expect(find.text('Unresolved card'), findsOneWidget);
      expect(find.text('#$idText'), findsOneWidget);
    });

    testWidgets('a pinned card leaves every condition column [0803]', (
      tester,
    ) async {
      final todos = todoSection();
      final board = boardSection(
        columns: [
          {
            'name': 'Open',
            'match': {'status': 'not-started'},
          },
          {
            'name': 'Focus',
            'manual': true,
            'order': ['#$idTodos!i1'],
          },
        ],
      );
      await tester.pumpWidget(boardHost(documentWith([todos, board]), board));

      // Exactly one card, in the manual column — not one in each.
      expect(find.text('Write the spec'), findsOneWidget);
    });

    testWidgets('column rename round-trips through the body [0803]', (
      tester,
    ) async {
      final todos = todoSection();
      final board = boardSection();
      await tester.pumpWidget(boardHost(documentWith([todos, board]), board));

      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Backlog');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(boardCodec.boardFromSection(board).columns.first.name, 'Backlog');
      expect(find.text('Backlog'), findsOneWidget);
    });

    testWidgets('adding a column appends a manual one [0803]', (tester) async {
      final todos = todoSection();
      final board = boardSection();
      await tester.pumpWidget(boardHost(documentWith([todos, board]), board));

      await tester.tap(find.text('Add column'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Later');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      final columns = boardCodec.boardFromSection(board).columns;
      expect(columns.last.name, 'Later');
      expect(columns.last.manual, isTrue);
    });

    testWidgets('deleting a column asks first and then removes it [0803]', (
      tester,
    ) async {
      final todos = todoSection();
      final board = boardSection();
      await tester.pumpWidget(boardHost(documentWith([todos, board]), board));

      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete…'));
      await tester.pumpAndSettle();
      expect(find.text('Delete "Open"?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(boardCodec.boardFromSection(board).columns, hasLength(3));

      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      final columns = boardCodec.boardFromSection(board).columns;
      expect(columns, hasLength(2));
      expect(columns.map((c) => c.name), ['Done', 'Focus']);
    });

    testWidgets('tapping a card opens the §7.2 overlay on its section [0803]', (
      tester,
    ) async {
      final todos = todoSection();
      final board = boardSection();
      await tester.pumpWidget(boardHost(documentWith([todos, board]), board));

      await tester.tap(find.text('Write the spec'));
      await tester.pumpAndSettle();

      // The overlay opens on the *owning section*, headline and all.
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text('Sprint'), findsWidgets);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('readOnly hides every board editing control [0803]', (
      tester,
    ) async {
      final todos = todoSection();
      final board = boardSection();
      final document = documentWith([todos, board]);
      await tester.pumpWidget(
        host(
          WebworkBoardView(
            document: document,
            section: board,
            scope: testScope((ref) => document.resolveRef(ref)),
            readOnly: true,
          ),
        ),
      );

      // Matched by predicate rather than by `byType`, because the drag payload
      // types are private to the board — and a `byType` on a type the widget
      // never instantiates would pass without proving anything.
      final draggables = find.byWidgetPredicate((w) => w is Draggable);

      expect(find.text('Add column'), findsNothing);
      expect(find.byIcon(Icons.more_vert), findsNothing);
      expect(draggables, findsNothing);
      // The cards are still *there* — readOnly withdraws the affordances, not
      // the content.
      expect(find.text('Write the spec'), findsOneWidget);

      // The same board, editable, has them — without this the assertion above
      // would also hold for a board that never renders a drag handle at all.
      await tester.pumpWidget(boardHost(document, board));
      expect(draggables, findsWidgets);
    });

    // ── §7.1 condition-directed drop, over the §3.3 write-through ─────────
    //
    // The drop no longer writes the item's body itself: it routes through
    // `WebworkTodoIndex`, so the write is asynchronous. These drive the real
    // gesture rather than the planner, because the planner is already proved
    // in `woneprpb3_board_model_test.dart` and what a widget adds is precisely
    // the part that broke when the write became a future.

    /// Drags [card] onto [onto] and settles — the whole gesture, including the
    /// await the drop handler now performs.
    Future<void> dragCardOnto(
      WidgetTester tester,
      Finder card,
      Finder onto,
    ) async {
      final gesture = await tester.startGesture(tester.getCenter(card));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.moveTo(tester.getCenter(onto));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    testWidgets(
      'a condition-directed drop applies the derived edit through the §3.3 '
      'write-through [0803]',
      (tester) async {
        final todos = todoSection();
        final board = boardSection();
        var changes = 0;
        final document = documentWith([todos, board]);
        final stack = WebworkUndoStack(document);
        addTearDown(stack.dispose);
        await tester.pumpWidget(
          host(
            WebworkBoardView(
              document: document,
              section: board,
              scope: testScope((ref) => document.resolveRef(ref)),
              onChanged: () => changes++,
            ),
          ),
        );

        // 'Write the spec' is not-started (column "Open"); 'Celebrate' is
        // completed and therefore sits in "Done", which is the drop target.
        await dragCardOnto(
          tester,
          find.text('Write the spec'),
          find.text('Celebrate'),
        );

        expect(
          itemsOf(todos).first.status,
          TomTodoStatus.completed,
          reason: 'the derived facet edit reached the *item*, not the board',
        );
        expect(changes, greaterThan(0));

        // One gesture, one entry — and undoing it puts the card back where it
        // came from.
        expect(stack.undoCount, 1);
        await stack.undo();
        expect(itemsOf(todos).first.status, TomTodoStatus.notStarted);
      },
    );

    testWidgets(
      'a refused drop reports the reason and leaves the item untouched '
      '[0803]',
      (tester) async {
        final todos = todoSection();
        // The status facet is derivable; the category one is a precondition the
        // item cannot satisfy, so the column would still not match it.
        final board = boardSection(
          columns: [
            {
              'name': 'Open',
              'match': {'status': 'not-started'},
            },
            {
              'name': 'Ops done',
              'match': {'status': 'completed', 'category': 'ops'},
            },
          ],
        );
        final before = itemsOf(todos).map((i) => i.toMap()).toList();
        final document = documentWith([todos, board]);
        await tester.pumpWidget(
          host(
            WebworkBoardView(
              document: document,
              section: board,
              scope: testScope((ref) => document.resolveRef(ref)),
            ),
          ),
        );

        // The target column is *empty* — no card matches it — so the drop lands
        // on the column's own body. That is the second `ListView` in the tree:
        // the first is the board's horizontal column strip.
        await dragCardOnto(
          tester,
          find.text('Write the spec'),
          find.byType(ListView).at(2),
        );

        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.textContaining('Ops done'), findsWidgets);
        expect(
          itemsOf(todos).map((i) => i.toMap()),
          before,
          reason: 'a refusal is decided before any mutation (§7.1)',
        );
      },
    );

    testWidgets(
      'dropping into a manual column pins rather than editing the item '
      '[0803]',
      (tester) async {
        final todos = todoSection();
        final board = boardSection(
          columns: [
            {
              'name': 'Open',
              'match': {'status': 'not-started'},
            },
            {
              'name': 'Focus',
              'manual': true,
              'order': <String>['#$idTodos!i3'],
            },
          ],
        );
        final document = documentWith([todos, board]);
        await tester.pumpWidget(
          host(
            WebworkBoardView(
              document: document,
              section: board,
              scope: testScope((ref) => document.resolveRef(ref)),
            ),
          ),
        );

        await dragCardOnto(
          tester,
          find.text('Write the spec'),
          find.text('Celebrate'),
        );

        // The anchor is pinned; the item's facets are the user's to change, not
        // the column's.
        expect(
          boardCodec
              .boardFromSection(board)
              .columns[1]
              .order
              .map((a) => a.encode()),
          containsAll(<String>['#$idTodos!i1', '#$idTodos!i3']),
        );
        expect(itemsOf(todos).first.status, TomTodoStatus.notStarted);
      },
    );
  });

  group('round-trip', () {
    testWidgets('manual order and pinning survive a save/load cycle [0803]', (
      tester,
    ) async {
      final todos = todoSection();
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
              'name': 'Focus',
              'manual': true,
              'order': ['#$idTodos!i2', '#$idTodos!i1'],
            },
          ],
        },
      );
      final document = documentWith([todos, board]);

      // A save/load cycle is exactly "encode the body, decode it again" — the
      // bundle and KDBX stores both carry the same map.
      final encoded = boardCodec.contentFromBoard(
        boardCodec.boardFromSection(board),
      );
      final reloaded = WebworkSection(
        id: idBoard,
        headline: board.headline,
        type: WebworkSectionType.kanban,
        content: encoded,
      );

      final before = WebworkBoardProjection.build(
        document: document,
        boardSection: board,
      );
      final after = WebworkBoardProjection.build(
        document: documentWith([todoSection(), reloaded]),
        boardSection: reloaded,
      );

      expect(
        after.columns.map((c) => c.column.name),
        before.columns.map((c) => c.column.name),
      );
      // The pinned order is the stored order, verbatim and unsorted.
      expect(after.columns.last.cards.map((c) => c.title), [
        'Ship it',
        'Write the spec',
      ]);
      // …and the pinned cards still do not appear in the condition column.
      expect(after.columns.first.cards, isEmpty);
    });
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
                Text(item.headline),
            ],
          ),
        )
        ..fallback = (context, data) =>
            Text('[body: ${data.section.type.name} @${data.depth}]'),
      resolver: resolver,
    );
