/// woneqr46 — the D8 board and shared-model residuals, widget half.
///
///  (1) The checklist's row menu offers `decision-needed`, and the row badges
///      it — the checkbox cannot express it.
///  (3) §5.4 — dragging a card from manual column A into manual column B moves
///      it: A loses it in the same undo entry. The non-drag "Pin section…"
///      picker does the same and says beforehand that the pick moves it.
///  (6) §7.2 — the overlay for an item card opens with that item focused.
///  (8) §7.3 — a condition column's `match` is edited from its column menu as
///      facet chips; a converted column starts matching nothing; a drop
///      refused inside a condition column says why.
///
/// The model halves are in `tom_webwork_core`
/// (`woneqr46_board_and_shared_model_test.dart`).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idTodos = '11111111-1111-4111-8111-111111111111';
const idBoard = '22222222-2222-4222-8222-222222222222';
const idText = '33333333-3333-4333-8333-333333333333';
const idNotes = '44444444-4444-4444-8444-444444444444';

const todoCodec = WebworkTodoCodec();
const boardCodec = WebworkBoardCodec();

WebworkSection todoSection() => WebworkSection(
      id: idTodos,
      headline: 'Sprint',
      type: WebworkSectionType.todo,
      content: const {
        'items': [
          {'id': 'i1', 'title': 'Write the spec', 'status': 'not-started'},
          {
            'id': 'i2',
            'title': 'Ship it',
            'status': 'blocked',
            'tags': ['release'],
          },
          {'id': 'i3', 'title': 'Celebrate', 'status': 'completed'},
        ],
      },
    );

WebworkSection textSection(String id, String headline) =>
    WebworkSection(id: id, headline: headline, type: WebworkSectionType.text);

WebworkSection boardSection(List<Map<String, Object?>> columns) =>
    WebworkSection(
      id: idBoard,
      headline: 'Sprint board',
      type: WebworkSectionType.kanban,
      content: {'columns': columns},
    );

WebworkDocument documentWith(List<WebworkSection> sections) {
  final document = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
    ),
  ]);
  for (final section in sections) {
    document
      ..attachSection(section)
      ..insertChild(idRoot, null, WebworkRef(sectionId: section.id));
  }
  return document;
}

/// A scope whose todo body is a stub that shows what the overlay handed it —
/// the titles and the focused block. Stubs, because seam ARC5-CT keeps this
/// package from the real registrations; the real checklist is driven below on
/// its own.
WebworkRenderScope testScope(WebworkDocument document) => WebworkRenderScope(
      document: WebworkDocument(rootId: 'host'),
      registry: WebworkContentViewRegistry()
        ..register(
          WebworkSectionType.todo,
          (context, data) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('focus=${data.focusBlockId}'),
              for (final item
                  in todoCodec.listFromContent(data.section.content).items)
                Text('row ${item.headline}'),
            ],
          ),
        )
        ..fallback = (context, data) =>
            Text('[body ${data.section.type.name} focus=${data.focusBlockId}]'),
      resolver: (ref) => document.resolveRef(ref),
    );

Widget host(Widget child) => MaterialApp(
      home: Scaffold(body: SizedBox(width: 1400, height: 800, child: child)),
    );

Widget boardHost(WebworkDocument document, WebworkSection board) => host(
      WebworkBoardView(
        document: document,
        section: board,
        scope: testScope(document),
      ),
    );

List<String> orderOf(WebworkSection board, int column) => [
      for (final anchor in boardCodec.boardFromSection(board).columns[column].order)
        anchor.encode(),
    ];

Future<void> dragCardOnto(WidgetTester tester, Finder card, Finder onto) async {
  final gesture = await tester.startGesture(tester.getCenter(card));
  await tester.pump(const Duration(milliseconds: 100));
  await gesture.moveTo(tester.getCenter(onto));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

Future<void> openColumnMenu(WidgetTester tester, int column) async {
  await tester.tap(find.byIcon(Icons.more_vert).at(column));
  await tester.pumpAndSettle();
}

void main() {
  group('(1) decision-needed in the checklist', () {
    testWidgets('WONEQR46-1g: the details editor offers it, and the row '
        'badges it [1004]', (tester) async {
      final section = todoSection();
      final document = documentWith([section]);
      final history = WebworkUndoStack(document);
      addTearDown(history.dispose);
      await tester.pumpWidget(host(WebworkTodoChecklist(section: section)));

      await tester.tap(find.byIcon(Icons.more_horiz).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-todo-details')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-todo-details-status')));
      await tester.pumpAndSettle();
      expect(find.text('decision-needed'), findsWidgets);
      await tester.tap(find.text('decision-needed').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tom-todo-details-save')));
      await tester.pumpAndSettle();

      expect(todoCodec.listFromSection(section).items.first.status,
          TomTodoStatus.decisionNeeded);
      // The row's checkbox is unchecked, so the status is said by a badge.
      expect(find.text('decision-needed'), findsOneWidget);
      expect(history.undoCount, 1);
    });
  });

  group('(3) §5.4 one manual column per anchor', () {
    List<Map<String, Object?>> twoManual() => [
          {
            'name': 'A',
            'manual': true,
            'order': ['#$idText', '#$idTodos!i1'],
          },
          {
            'name': 'B',
            'manual': true,
            'order': ['#$idNotes'],
          },
        ];

    testWidgets('WONEQR46-3g: dragging a pinned card into another manual column '
        'moves it, as one undo entry [1004]', (tester) async {
      final board = boardSection(twoManual());
      final document = documentWith([
        todoSection(),
        textSection(idText, 'Chapter'),
        textSection(idNotes, 'Notes'),
        board,
      ]);
      final history = WebworkUndoStack(document);
      addTearDown(history.dispose);
      await tester.pumpWidget(boardHost(document, board));

      await dragCardOnto(tester, find.text('Chapter'), find.text('Notes'));

      expect(orderOf(board, 0), ['#$idTodos!i1']);
      expect(orderOf(board, 1), ['#$idText', '#$idNotes']);
      expect(history.undoCount, 1);

      await history.undo();
      expect(orderOf(board, 0), ['#$idText', '#$idTodos!i1']);
      expect(orderOf(board, 1), ['#$idNotes']);
    });

    testWidgets('WONEQR46-3h: "Pin section…" lists the board scope, says a pick '
        'moves a pinned section, and moves it [1004]', (tester) async {
      final board = boardSection(twoManual());
      final document = documentWith([
        todoSection(),
        textSection(idText, 'Chapter'),
        textSection(idNotes, 'Notes'),
        board,
      ]);
      final history = WebworkUndoStack(document);
      addTearDown(history.dispose);
      await tester.pumpWidget(boardHost(document, board));

      await openColumnMenu(tester, 1);
      expect(find.byKey(const Key('webwork-board-edit-condition')), findsNothing);
      await tester.tap(find.byKey(const Key('webwork-board-pin-section')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-board-pin-picker')), findsOneWidget);
      // The scope, the board itself excluded.
      expect(find.byKey(const Key('webwork-board-pin-$idBoard')), findsNothing);
      expect(find.byKey(const Key('webwork-board-pin-$idRoot')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-board-pin-$idText')),
          matching: find.textContaining('pinned in “A” — moves here'),
        ),
        findsOneWidget,
      );

      await tester.enterText(
          find.byKey(const Key('webwork-board-pin-filter')), 'chap');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-board-pin-$idNotes')), findsNothing);

      await tester.tap(find.byKey(const Key('webwork-board-pin-$idText')));
      await tester.pumpAndSettle();

      expect(orderOf(board, 0), ['#$idTodos!i1']);
      expect(orderOf(board, 1), ['#$idNotes', '#$idText']);
      expect(history.undoCount, 1);
    });
  });

  group('(6) §7.2 the overlay focuses the item', () {
    testWidgets('WONEQR46-6a: an item card opens its section on that item; a '
        'section card on none [1004]', (tester) async {
      final board = boardSection([
        {
          'name': 'Blocked',
          'match': {'status': 'blocked'},
        },
        {
          'name': 'Pinned',
          'manual': true,
          'order': ['#$idTodos'],
        },
      ]);
      final document = documentWith([todoSection(), board]);
      await tester.pumpWidget(boardHost(document, board));

      await tester.tap(find.text('Ship it'));
      await tester.pumpAndSettle();
      expect(find.text('focus=i2'), findsOneWidget);
      expect(find.text('row Ship it'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      // The section card for the same section: no item to focus.
      await tester.tap(find.text('Sprint').last);
      await tester.pumpAndSettle();
      expect(find.text('focus=null'), findsOneWidget);
    });

    testWidgets('WONEQR46-6b: the checklist marks the focused row and puts the '
        'cursor in its title [1004]', (tester) async {
      final section = todoSection();
      documentWith([section]);
      await tester.pumpWidget(
          host(WebworkTodoChecklist(section: section, focusItemId: 'i2')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-todo-focused-i2')), findsOneWidget);
      expect(find.byKey(const Key('webwork-todo-focused-i1')), findsNothing);
      final field = tester.widget<TextField>(find.descendant(
        of: find.byKey(const Key('webwork-todo-focused-i2')),
        matching: find.byType(TextField),
      ));
      expect(field.focusNode!.hasFocus, isTrue);
    });

    testWidgets('WONEQR46-6c: read-only, the row is marked and nothing takes '
        'focus; an id the list lacks marks nothing [1004]', (tester) async {
      final section = todoSection();
      documentWith([section]);
      await tester.pumpWidget(host(WebworkTodoChecklist(
          section: section, readOnly: true, focusItemId: 'i3')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-todo-focused-i3')), findsOneWidget);

      await tester.pumpWidget(host(WebworkTodoChecklist(
          key: const ValueKey('other'),
          section: section,
          focusItemId: 'gone')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-todo-focused-gone')), findsNothing);
    });
  });

  group('(8) §7.3 condition columns', () {
    testWidgets('WONEQR46-8d: "Edit condition…" edits match as facet chips, as '
        'one undo entry [1004]', (tester) async {
      final board = boardSection([
        {
          'name': 'Open',
          'match': {'status': 'not-started'},
        },
      ]);
      final document = documentWith([todoSection(), board]);
      final history = WebworkUndoStack(document);
      addTearDown(history.dispose);
      await tester.pumpWidget(boardHost(document, board));
      expect(find.text('Ship it'), findsNothing);

      await openColumnMenu(tester, 0);
      expect(find.byKey(const Key('webwork-board-pin-section')), findsNothing);
      await tester.tap(find.byKey(const Key('webwork-board-edit-condition')));
      await tester.pumpAndSettle();

      final editor = find.byKey(const Key('webwork-condition-editor'));
      expect(editor, findsOneWidget);
      // The six statuses, decision-needed among them, and the item's tag.
      for (final status in TomTodoStatus.values) {
        expect(find.byKey(Key('webwork-condition-status-${status.wire}')),
            findsOneWidget);
      }
      expect(find.byKey(const Key('webwork-condition-tag-release')),
          findsOneWidget);

      await tester.tap(find.byKey(const Key('webwork-condition-status-blocked')));
      await tester.pump();
      await tester.ensureVisible(
          find.byKey(const Key('webwork-condition-category-field')));
      await tester.enterText(
          find.byKey(const Key('webwork-condition-category-field')), 'ops');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.tap(find.byKey(const Key('webwork-condition-save')));
      await tester.pumpAndSettle();

      final match = boardCodec.boardFromSection(board).columns.single.match!;
      expect(match.toMap(), {
        'category': 'ops',
        'status': ['not-started', 'blocked'],
      });
      expect(history.undoCount, 1);

      // And a chip taken away again: the category goes, both statuses stay.
      await openColumnMenu(tester, 0);
      await tester.tap(find.byKey(const Key('webwork-board-edit-condition')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-condition-category-ops')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('webwork-condition-save')));
      await tester.pumpAndSettle();
      expect(find.text('Write the spec'), findsOneWidget);
      expect(find.text('Ship it'), findsOneWidget);
    });

    testWidgets('WONEQR46-8e: a column converted to a condition starts '
        'matching nothing, as its dialog says, and the editor warns of it '
        '[1004]', (tester) async {
      final board = boardSection([
        {'name': 'Mine', 'manual': true, 'order': <String>[]},
      ]);
      final document = documentWith([todoSection(), board]);
      await tester.pumpWidget(boardHost(document, board));

      await openColumnMenu(tester, 0);
      await tester.tap(find.text('Make condition-driven…'));
      await tester.pumpAndSettle();
      expect(find.textContaining('matches nothing until you edit it'),
          findsOneWidget);
      await tester.tap(find.text('Convert'));
      await tester.pumpAndSettle();

      final column = boardCodec.boardFromSection(board).columns.single;
      expect(column.manual, isFalse);
      expect(column.match!.isEmpty, isTrue);
      // No card at all — the empty condition used to show every section.
      expect(find.text('Sprint'), findsNothing);
      expect(find.text('Root'), findsNothing);
      expect(find.text('0'), findsOneWidget);

      await openColumnMenu(tester, 0);
      await tester.tap(find.byKey(const Key('webwork-board-edit-condition')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-condition-empty')), findsOneWidget);
    });

    testWidgets('WONEQR46-8f: a drop inside a condition column is refused, '
        'with the reason [1004]', (tester) async {
      final board = boardSection([
        {
          'name': 'Open',
          'match': {
            'status': ['not-started', 'blocked'],
          },
          'sort': 'headline',
        },
      ]);
      final document = documentWith([todoSection(), board]);
      final before = Map.of(board.content);
      await tester.pumpWidget(boardHost(document, board));

      await dragCardOnto(tester, find.text('Write the spec'), find.text('Ship it'));

      expect(find.textContaining('cannot be reordered by hand'), findsOneWidget);
      expect(find.textContaining('by headline'), findsOneWidget);
      expect(board.content, before);
    });

    testWidgets('WONEQR46-8g: a drop onto a column with no condition yet is '
        'refused, naming the remedy [1004]', (tester) async {
      final board = boardSection([
        {
          'name': 'Open',
          'match': {'status': 'not-started'},
        },
        {'name': 'New', 'match': <String, Object?>{}},
        {'name': 'Mine', 'manual': true, 'order': ['#$idTodos!i2']},
      ]);
      final todos = todoSection();
      final document = documentWith([todos, board]);
      await tester.pumpWidget(boardHost(document, board));

      // Onto the empty column's body: the header's count is in the column.
      final emptyColumn = find.ancestor(
        of: find.text('New'),
        matching: find.byType(Container),
      ).first;
      await dragCardOnto(tester, find.text('Write the spec'),
          find.descendant(of: emptyColumn, matching: find.byType(ListView)));

      expect(find.textContaining('has no condition yet'), findsOneWidget);
      expect(todoCodec.listFromSection(todos).items.first.status,
          TomTodoStatus.notStarted);
    });
  });
}
