/// woneprpc10 — the D8 §3.4 "promote to section" gesture, in both surfaces.
///
/// The operation's arithmetic — what moves, what the new section holds, what a
/// calendar target refuses — is settled in `tom_webwork_core`'s
/// `woneprpc10_promote_todo_test.dart` without a Flutter binding. What is left
/// for a widget test is the gesture: that it is offered where it applies and
/// **absent** where it does not, that it reaches the D5 §2 path, and that one
/// tap is one undo entry.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_todos/tom_webwork_todos.dart';
import 'package:tom_todo_model/tom_todo_model.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idTodos = '11111111-1111-4111-8111-111111111111';
const idBoard = '22222222-2222-4222-8222-222222222222';
const idNew = '33333333-3333-4333-8333-333333333333';

const codec = WebworkTodoCodec();

WebworkDocument documentWith({bool board = false}) {
  final document = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      children: [
        const WebworkChild(ref: WebworkRef(sectionId: idTodos)),
        if (board) const WebworkChild(ref: WebworkRef(sectionId: idBoard)),
      ],
    ),
    WebworkSection(
      id: idTodos,
      headline: 'Sprint',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'i1', 'title': 'Write the spec', 'status': 'not-started'},
          {
            'id': 'i2',
            'title': 'Ship it',
            'status': 'not-started',
            'due': '2026-08-10',
          },
        ],
      },
    ),
  ]);
  if (board) {
    document.attachSection(WebworkSection(
      id: idBoard,
      headline: 'Sprint board',
      type: WebworkSectionType.kanban,
      content: {
        'columns': [
          {
            'name': 'Open',
            'match': {'status': 'not-started'},
          },
        ],
      },
    ));
  }
  return document;
}

List<TomTodo> itemsOf(WebworkSection s) => codec.listFromSection(s).items;

Widget wrap(Widget child) => MaterialApp(
      home: Scaffold(body: SizedBox(width: 1200, height: 800, child: child)),
    );

/// Opens the row menu for the first row and taps "Promote to section…".
Future<void> openPromote(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.more_horiz).first);
  await tester.pumpAndSettle();
  // The menu lists six statuses, four priorities and the due controls before
  // this entry, which is below the fold of an 800×600 test surface.
  await tester.ensureVisible(find.byKey(const Key('tom-todo-promote')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('tom-todo-promote')));
  await tester.pumpAndSettle();
}

Future<void> chooseTarget(
  WidgetTester tester,
  WebworkTodoExtractionTarget target,
) async {
  await tester.tap(find.byKey(Key('webwork-promote-target-${target.name}')));
  await tester.pumpAndSettle();
}

void main() {
  group('§4 checklist row', () {
    testWidgets('WONEPRPC10-16: promoting a row moves the item into a new '
        'section the host references', (t) async {
      final document = documentWith();
      final host = document.sections[idTodos]!;
      var changes = 0;
      await t.pumpWidget(wrap(WebworkTodoChecklist(
        section: host,
        onChanged: () => changes++,
        newSectionId: () => idNew,
      )));

      await openPromote(t);
      await chooseTarget(t, WebworkTodoExtractionTarget.todo);

      expect(itemsOf(host).map((i) => i.id), ['i2']);
      expect(document.sections[idNew], isNotNull);
      expect(host.children.single.ref.sectionId, idNew);
      expect(host.children.single.embedded, isTrue);
      expect(changes, 1,
          reason: 'the host marks the document dirty exactly once for the '
              'whole gesture');
    });

    testWidgets(
        'D107-P1: a promotion names the new section — outside the shell, '
        'with no Open action to offer (woneprpd107) [0930]', (t) async {
      final document = documentWith();
      final host = document.sections[idTodos]!;
      await t.pumpWidget(wrap(WebworkTodoChecklist(
        section: host,
        onChanged: () {},
        newSectionId: () => idNew,
      )));

      await openPromote(t);
      await chooseTarget(t, WebworkTodoExtractionTarget.todo);

      expect(find.byKey(const Key('webwork-created-section-notice')),
          findsOneWidget);
      expect(
          find.textContaining(
              'Moved 1 item to ${webworkQuotedHeadline(document.sections[idNew]!)}'),
          findsOneWidget);
      expect(find.byKey(const Key('webwork-created-section-open')),
          findsNothing,
          reason: 'Open needs the shell\'s tabs; the sentence does not');
    });

    testWidgets('WONEPRPC10-17: it is ONE undo entry, and undo restores both '
        'halves', (t) async {
      final document = documentWith();
      final host = document.sections[idTodos]!;
      final before = Map<String, Object?>.of(host.content);
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);
      await t.pumpWidget(wrap(WebworkTodoChecklist(
        section: host,
        newSectionId: () => idNew,
      )));

      await openPromote(t);
      await chooseTarget(t, WebworkTodoExtractionTarget.todo);

      expect(stack.undoCount, 1);
      await stack.undo();

      expect(host.content, before);
      expect(host.children, isEmpty);
      expect(document.sections.containsKey(idNew), isFalse);
    });

    testWidgets('WONEPRPC10-18: cancelling the target picker changes nothing',
        (t) async {
      final document = documentWith();
      final host = document.sections[idTodos]!;
      var changes = 0;
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);
      await t.pumpWidget(wrap(WebworkTodoChecklist(
        section: host,
        onChanged: () => changes++,
        newSectionId: () => idNew,
      )));

      await openPromote(t);
      await t.tap(find.byKey(const Key('webwork-promote-cancel')));
      await t.pumpAndSettle();

      expect(itemsOf(host), hasLength(2));
      expect(stack.undoCount, 0);
      expect(changes, 0, reason: 'a cancelled pick must not dirty the document');
    });

    testWidgets('WONEPRPC10-19: a calendar target refuses an undated item, and '
        'says which', (t) async {
      final document = documentWith();
      final host = document.sections[idTodos]!;
      final before = Map<String, Object?>.of(host.content);
      await t.pumpWidget(wrap(WebworkTodoChecklist(
        section: host,
        newSectionId: () => idNew,
      )));

      // Row one is 'Write the spec', which has no due date.
      await openPromote(t);
      await chooseTarget(t, WebworkTodoExtractionTarget.calendar);

      expect(find.byKey(const Key('webwork-promote-refused')), findsOneWidget);
      expect(find.textContaining('no due date'), findsOneWidget);
      expect(host.content, before,
          reason: 'D5 §2 forbids inventing the date, so nothing is written');
      expect(document.sections.containsKey(idNew), isFalse);
    });

    testWidgets('WONEPRPC10-20: readOnly offers no promotion at all', (t) async {
      final document = documentWith();
      await t.pumpWidget(wrap(WebworkTodoChecklist(
        section: document.sections[idTodos]!,
        readOnly: true,
      )));

      expect(find.byIcon(Icons.more_horiz), findsNothing,
          reason: 'readOnly removes the row menu entirely (§4), so there is '
              'nothing to hide the promotion inside');
    });
  });

  group('§7.2 board overlay', () {
    testWidgets('WONEPRPC10-21: an item card offers promotion and it works',
        (t) async {
      final document = documentWith(board: true);
      final board = document.sections[idBoard]!;
      final host = document.sections[idTodos]!;
      final stack = WebworkUndoStack(document);
      addTearDown(stack.dispose);
      await t.pumpWidget(wrap(WebworkBoardView(
        document: document,
        section: board,
        scope: testScope((ref) => document.resolveRef(ref)),
        newSectionId: () => idNew,
      )));

      await t.tap(find.text('Write the spec'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('webwork-board-promote')), findsOneWidget);

      await t.tap(find.byKey(const Key('webwork-board-promote')));
      await t.pumpAndSettle();
      await chooseTarget(t, WebworkTodoExtractionTarget.todo);

      expect(itemsOf(host).map((i) => i.id), ['i2']);
      expect(document.sections[idNew], isNotNull);
      expect(stack.undoCount, 1,
          reason: 'the same operation, so the same single entry');
    });

    testWidgets('WONEPRPC10-22: a read-only board offers none', (t) async {
      final document = documentWith(board: true);
      await t.pumpWidget(wrap(WebworkBoardView(
        document: document,
        section: document.sections[idBoard]!,
        scope: testScope((ref) => document.resolveRef(ref)),
        readOnly: true,
      )));

      await t.tap(find.text('Write the spec'));
      await t.pumpAndSettle();

      expect(find.byKey(const Key('webwork-board-promote')), findsNothing,
          reason: 'D5 §5 renders a merge side through this view; a side of a '
              'conflict is not a thing to extract from');
    });
  });

  group('the annotation panel is not a promotion surface', () {
    testWidgets('WONEPRPC10-23: an anchored todo row has no promote entry',
        (t) async {
      // The row is shared with the D11 §8 panel, which passes no `onPromote`.
      // Absent rather than disabled: an anchored todo lives in the folder's
      // store, so there is nothing in `content.items` for D5 §2 to move.
      final controller = TextEditingController(text: 'Anchored');
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      await t.pumpWidget(wrap(TomTodoRow(
        item: TomTodo(id: 'a1', title: 'Anchored'),
        readOnly: false,
        controller: controller,
        focusNode: focus,
        onToggleDone: () {},
        onCommitTitle: (_) {},
        onDetails: () {},
      )));

      await t.tap(find.byIcon(Icons.more_horiz));
      await t.pumpAndSettle();

      expect(find.byKey(const Key('tom-todo-promote')), findsNothing);
      expect(find.text('Details…'), findsOneWidget,
          reason: 'the rest of the menu is unchanged — the entry is omitted, '
              'not the menu');
    });
  });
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
                Text(item.title),
            ],
          ),
        )
        ..fallback = (context, data) =>
            Text('[body: ${data.section.type.name} @${data.depth}]'),
      resolver: resolver,
    );
