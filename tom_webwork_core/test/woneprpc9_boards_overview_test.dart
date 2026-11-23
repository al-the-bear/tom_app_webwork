/// woneprpc9 — the D8 §9 Boards aggregation, without a widget.
///
/// The panel's arithmetic is three things a rendering pass would get wrong
/// quietly: which document a row belongs to (so selecting it opens the right
/// section in the right pane), how a folder's collaboration store is visited
/// when two of its documents are open (once, not twice), and what happens to an
/// anchored todo whose section is in no open document. All three are settled
/// here; the widget test asserts only what a widget adds.
library;

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRootA = 'a0000000-0000-4000-8000-00000000000a';
const idRootB = 'b0000000-0000-4000-8000-00000000000b';
const idBoardA = 'a1111111-1111-4111-8111-111111111111';
const idBoardB = 'b1111111-1111-4111-8111-111111111111';
const idTodosA = 'a2222222-2222-4222-8222-222222222222';
const idTodosB = 'b2222222-2222-4222-8222-222222222222';
const idTextA = 'a3333333-3333-4333-8333-333333333333';
const idAbsent = 'c3333333-3333-4333-8333-333333333333';

const locatorA = '/folder/a.webwork';
const locatorB = '/folder/b.webwork';

WebworkDocument documentA() {
  final d = WebworkDocument(rootId: idRootA)
    ..attachSection(WebworkSection(
      id: idRootA,
      headline: 'A',
      type: WebworkSectionType.container,
    ))
    ..attachSection(WebworkSection(
      id: idBoardA,
      headline: 'Sprint board',
      type: WebworkSectionType.kanban,
      content: {
        'columns': [
          {
            'name': 'Open',
            'match': {'status': 'not-started'},
          },
          {'name': 'Focus', 'manual': true},
        ],
      },
    ))
    ..attachSection(WebworkSection(
      id: idTodosA,
      headline: 'Sprint tasks',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'a-1', 'title': 'Write the spec', 'status': 'not-started'},
          {'id': 'a-2', 'title': 'Ship it', 'status': 'completed'},
        ],
      },
    ))
    ..attachSection(WebworkSection(
      id: idTextA,
      headline: 'Chapter 1',
      type: WebworkSectionType.text,
    ));
  return d;
}

WebworkDocument documentB() {
  final d = WebworkDocument(rootId: idRootB)
    ..attachSection(WebworkSection(
      id: idRootB,
      headline: 'B',
      type: WebworkSectionType.container,
    ))
    ..attachSection(WebworkSection(
      id: idBoardB,
      headline: 'Ops board',
      type: WebworkSectionType.kanban,
      content: {
        'columns': [
          {
            'name': 'Triage',
            'match': {'status': 'not-started'},
          },
        ],
      },
    ))
    ..attachSection(WebworkSection(
      id: idTodosB,
      headline: 'Ops tasks',
      type: WebworkSectionType.todo,
      content: {
        'items': [
          {'id': 'b-1', 'title': 'Rotate the key', 'status': 'blocked'},
        ],
      },
    ));
  return d;
}

/// One folder store shared by both documents — which is what a D11 store is.
Future<WebworkAnnotationStore> folderStore({
  bool onAbsentSection = false,
}) async {
  final store = WebworkSidecarAnnotationStore(
    medium: TomMemoryBundleMedium(),
    scope: const WebworkAnnotationScope('/folder'),
  );
  await store.load();
  await store.addTodo(
    idTextA,
    WebworkAnnotatedTodo(
      todo: TomItem(id: 'anchored-1', headline: 'Review the draft'),
      envelope: WebworkAnnotationEnvelope(
        created: DateTime.utc(2026, 7, 1),
        author: 'alexis',
      ),
    ),
  );
  if (onAbsentSection) {
    await store.addTodo(
      idAbsent,
      WebworkAnnotatedTodo(
        todo: TomItem(id: 'anchored-2', headline: 'Elsewhere'),
        envelope: WebworkAnnotationEnvelope(
          created: DateTime.utc(2026, 7, 1),
          author: 'alexis',
        ),
      ),
    );
  }
  await store.flush();
  return store;
}

void main() {
  group('WONEPRPC12 — the workspace-level calendar view (D9 §5)', () {
    const idCalA = 'a4444444-4444-4444-8444-444444444444';
    const idCalB = 'b4444444-4444-4444-8444-444444444444';

    WebworkDocument withCalendar(String rootId, String calId, String title) {
      final d = WebworkDocument(rootId: rootId)
        ..attachSection(WebworkSection(
          id: rootId,
          headline: 'Root',
          type: WebworkSectionType.container,
          children: [WebworkChild(ref: WebworkRef(sectionId: calId))],
        ))
        ..attachSection(WebworkSection(
          id: calId,
          headline: 'Calendar',
          type: WebworkSectionType.calendar,
          content: {
            'appointments': [
              {
                'id': title,
                'title': title,
                'start': '2026-07-22T09:00:00Z',
                'end': '2026-07-22T10:00:00Z',
              },
            ],
          },
        ));
      return d;
    }

    test('WONEPRPC12-7: it shows appointments from EVERY open document', () {
      final index = WebworkBoardsOverview.build(documents: {
        locatorA: withCalendar(idRootA, idCalA, 'Standup'),
        locatorB: withCalendar(idRootB, idCalB, 'Retro'),
      });

      expect(index.events.map((e) => e.event.payload.title),
          ['Retro', 'Standup'],
          reason: 'ordered by (start, id) across documents — both start at '
              '09:00Z, so the id breaks the tie');
      expect(
        {for (final e in index.events) e.event.payload.id: e.documentLocator},
        {'Standup': locatorA, 'Retro': locatorB},
        reason: 'D9 §5 gives the workspace view the full index; the locator is '
            'what lets a row open the right document',
      );
    });

    test('WONEPRPC12-8: and the folder\'s §6.1 sidecar appointments beside '
        'them', () async {
      final store = await folderStore();
      await store.addAppointment(
        idTextA,
        CalendarAppointment(
          id: 'anchored',
          title: 'Chapter review',
          start: DateTime.utc(2026, 7, 22, 14),
          end: DateTime.utc(2026, 7, 22, 15),
        ),
      );

      final index = WebworkBoardsOverview.build(
        documents: {locatorA: documentA(), locatorB: documentB()},
        annotationsFor: (_) => store,
      );

      final anchored =
          index.events.where((e) => e.event.payload.id == 'anchored');
      expect(anchored, hasLength(1),
          reason: 'one folder store serving two open documents is claimed once');
      expect(anchored.single.documentLocator, locatorA);
      expect(anchored.single.sectionId, idTextA,
          reason: 'a sidecar event opens the section it is anchored on — the '
              '§5 open-section pattern');
      expect(anchored.single.source, WebworkIndexSource.collaboration);
    });

    test('WONEPRPC12-9: a recurring appointment appears ONCE, as its series',
        () {
      final document = WebworkDocument(rootId: idRootA)
        ..attachSection(WebworkSection(
          id: idRootA,
          headline: 'Root',
          type: WebworkSectionType.container,
        ))
        ..attachSection(WebworkSection(
          id: idCalA,
          headline: 'Calendar',
          type: WebworkSectionType.calendar,
          content: {
            'appointments': [
              {
                'id': 'weekly',
                'title': 'Weekly sync',
                'start': '2026-07-22T09:00:00Z',
                'end': '2026-07-22T10:00:00Z',
                'recurrence': 'FREQ=WEEKLY;COUNT=4',
              },
            ],
          },
        ));

      final index =
          WebworkBoardsOverview.build(documents: {locatorA: document});
      expect(index.events, hasLength(1),
          reason: 'expansion is a grid\'s business; a list that expanded would '
              'be unbounded for a rule with no COUNT');
    });
  });

  group('WONEPRPC9 — boards and todos across the open set', () {
    test('WONEPRPC9-1: lists every open document\'s boards, not the active '
        'one\'s', () {
      final index = WebworkBoardsOverview.build(documents: {
        locatorA: documentA(),
        locatorB: documentB(),
      });

      expect(index.boards.map((b) => b.headline), ['Sprint board', 'Ops board'],
          reason: 'ordered by (locator, headline) — /folder/a before /folder/b');
      expect(index.boards.map((b) => b.documentLocator), [locatorA, locatorB],
          reason: 'the locator is the whole point: without it the panel cannot '
              'open the row it just drew');
      expect(index.boards.first.columnCount, 2);
    });

    test('WONEPRPC9-2: a board with no headline is listed under its id', () {
      final document = WebworkDocument(rootId: idRootA)
        ..attachSection(WebworkSection(
          id: idRootA,
          headline: 'A',
          type: WebworkSectionType.container,
        ))
        ..attachSection(WebworkSection(
          id: idBoardA,
          headline: '   ',
          type: WebworkSectionType.kanban,
        ));

      final index =
          WebworkBoardsOverview.build(documents: {locatorA: document});
      expect(index.boards.single.headline, idBoardA,
          reason: 'a blank row is not a row a user can pick');
    });

    test('WONEPRPC9-3: section todos carry the document they live in', () {
      final index = WebworkBoardsOverview.build(documents: {
        locatorA: documentA(),
        locatorB: documentB(),
      });

      final byId = {for (final t in index.todos) t.entry.payload.id: t};
      expect(byId.keys, containsAll(['a-1', 'a-2', 'b-1']));
      expect(byId['a-1']!.documentLocator, locatorA);
      expect(byId['b-1']!.documentLocator, locatorB);
      expect(byId['b-1']!.source, WebworkIndexSource.section);
    });

    test('WONEPRPC9-4: an anchored todo is claimed by the document holding its '
        'section, once', () async {
      // Built under BOTH iteration orders. With A first, "the locator we are
      // iterating" and "the locator that contains the section" are the same
      // value, so the wrong rule passes; B-first is the case that separates
      // them, and it is the ordinary one — the open set is a map in whatever
      // order documents were opened.
      for (final documents in [
        {locatorA: documentA(), locatorB: documentB()},
        {locatorB: documentB(), locatorA: documentA()},
      ]) {
        final store = await folderStore();
        final index = WebworkBoardsOverview.build(
          documents: documents,
          // Both documents are in one folder, so both resolve to one store —
          // exactly the arrangement that double-counts if the walk is per
          // document rather than per store.
          annotationsFor: (_) => store,
        );

        final anchored =
            index.todos.where((t) => t.entry.payload.id == 'anchored-1').toList();
        expect(anchored, hasLength(1),
            reason: 'a folder store serving two open documents is walked once');
        expect(anchored.single.documentLocator, locatorA,
            reason: 'attribution is by containment — the anchored section is '
                'in document A, whichever document brought the store in '
                '(order: ${documents.keys.join(', ')})');
        expect(anchored.single.sectionId, idTextA,
            reason: 'an anchored todo opens the section it is *about*, which '
                'is not a todo section');
        expect(anchored.single.source, WebworkIndexSource.collaboration);
      }
    });

    test('WONEPRPC9-5: an anchored todo on no open section is counted, not '
        'listed', () async {
      final store = await folderStore(onAbsentSection: true);
      final index = WebworkBoardsOverview.build(
        documents: {locatorA: documentA()},
        annotationsFor: (_) => store,
      );

      expect(index.todos.map((t) => t.entry.payload.id), isNot(contains('anchored-2')),
          reason: 'its only action — open that section — is the one thing it '
              'cannot do');
      expect(index.unreachableAnchoredTodos, 1,
          reason: 'and dropping it in silence is the other failure');
    });

    test('WONEPRPC9-6: no store means no anchored half and no complaint',
        () {
      final index = WebworkBoardsOverview.build(
        documents: {locatorA: documentA()},
      );

      expect(index.todos.every((t) => t.source == WebworkIndexSource.section),
          isTrue);
      expect(index.unreachableAnchoredTodos, 0,
          reason: 'a local-only workspace has no sidecar, which is not a '
              'folder whose annotations are unreachable');
    });

    test('WONEPRPC9-7: an empty open set is empty rather than a zero-row list',
        () {
      final index = WebworkBoardsOverview.build(documents: const {});

      expect(index.isEmpty, isTrue);
      expect(index.boards, isEmpty);
      expect(index.todos, isEmpty);
    });

    test('WONEPRPC9-8a: the §5.2 facet vocabulary filters the todo list', () {
      final index = WebworkBoardsOverview.build(documents: {
        locatorA: documentA(),
        locatorB: documentB(),
      });

      expect(
        index
            .todosMatching(const WebworkMatchCondition(
              statuses: [TomTodoStatus.completed],
            ))
            .map((t) => t.entry.payload.id),
        ['a-2'],
      );
      expect(
        index
            .todosMatching(const WebworkMatchCondition(
              statuses: [TomTodoStatus.blocked],
            ))
            .map((t) => t.entry.payload.id),
        ['b-1'],
        reason: 'the filter spans documents like the list it filters',
      );
      expect(
        index.todosMatching(const WebworkMatchCondition()),
        same(index.todos),
        reason: 'an empty condition is not a filter that accepts everything — '
            'it is the unfiltered list, so "no filter" and "some filter" are '
            'one code path',
      );
    });

    test('WONEPRPC9-8b: the filter reads the §5.2 grammar, not the fields',
        () {
      // `due: this-week` is the case a hand-rolled filter gets subtly wrong,
      // because "this week" is a *lowering* against a reference day rather than
      // a comparison. Evaluated through `WebworkMatchCondition.lower`, so there
      // is one answer to it in the product.
      final document = WebworkDocument(rootId: idRootA)
        ..attachSection(WebworkSection(
          id: idRootA,
          headline: 'A',
          type: WebworkSectionType.container,
          children: [const WebworkChild(ref: WebworkRef(sectionId: idTodosA))],
        ))
        ..attachSection(WebworkSection(
          id: idTodosA,
          headline: 'Tasks',
          type: WebworkSectionType.todo,
          content: {
            'items': [
              {'id': 'soon', 'title': 'Soon', 'due': '2026-07-03'},
              {'id': 'later', 'title': 'Later', 'due': '2026-09-30'},
              {'id': 'undated', 'title': 'Undated'},
            ],
          },
        ));

      final index =
          WebworkBoardsOverview.build(documents: {locatorA: document});
      final thisWeek = index.todosMatching(
        const WebworkMatchCondition(dueKeyword: WebworkDueKeyword.thisWeek),
        today: DateTime.utc(2026, 7, 1),
      );

      expect(thisWeek.map((t) => t.entry.payload.id), ['soon']);
    });

    test('WONEPRPC9-8c: grouping by document preserves the list order', () {
      final index = WebworkBoardsOverview.build(documents: {
        locatorB: documentB(),
        locatorA: documentA(),
      });
      final grouped = index.groupTodos(index.todos);

      expect(grouped.keys, [locatorA, locatorB],
          reason: 'groups appear in the order the sorted list reaches them, '
              'not in the order the documents were opened');
      expect(grouped[locatorA]!.map((t) => t.entry.payload.id), ['a-1', 'a-2']);
    });

    test('WONEPRPC9-8d: a todo carries its section\'s effective categories',
        () {
      // The §5.2 `category` facet is a *section* fact resolved along the
      // primary path (D2 §3), so a todo in a section under a categorized
      // parent is matched by the inherited name — which a lookup built from the
      // section's own verbatim list would miss.
      final document = WebworkDocument(rootId: idRootA)
        ..attachSection(WebworkSection(
          id: idRootA,
          headline: 'A',
          type: WebworkSectionType.container,
          categories: ['project-alpha'],
          children: [const WebworkChild(ref: WebworkRef(sectionId: idTodosA))],
        ))
        ..attachSection(WebworkSection(
          id: idTodosA,
          headline: 'Tasks',
          type: WebworkSectionType.todo,
          content: {
            'items': [
              {'id': 'x', 'title': 'Inherited'},
            ],
          },
        ));

      final index =
          WebworkBoardsOverview.build(documents: {locatorA: document});
      expect(index.todos.single.categories, contains('project-alpha'));
      expect(
        index
            .todosMatching(
                const WebworkMatchCondition(categories: ['project-alpha']))
            .map((t) => t.entry.payload.id),
        ['x'],
      );
    });

    test('WONEPRPC9-8: the order is total, so the panel does not reshuffle',
        () {
      final first = WebworkBoardsOverview.build(documents: {
        locatorB: documentB(),
        locatorA: documentA(),
      });
      final second = WebworkBoardsOverview.build(documents: {
        locatorA: documentA(),
        locatorB: documentB(),
      });

      expect(first.boards, second.boards,
          reason: 'iteration order of the open set is not display order; a '
              'panel that reordered on every rebuild would move rows under '
              'the pointer');
      expect(first.todos.map((t) => t.entry.payload.id),
          second.todos.map((t) => t.entry.payload.id));
    });
  });
}
