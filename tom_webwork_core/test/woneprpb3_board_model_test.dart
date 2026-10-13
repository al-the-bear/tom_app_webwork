/// C4 kanban body model, the S6 property evaluator, and the §6 projection.
///
/// The board's model layer lives in **core**, not in the Flutter package, for
/// the same reason the C3 todo model does (D8 §3.3, D-WONEPRP2-1): core's own
/// codecs need it, and the D25/D31 consumers named by seam S6 are not widgets.
///
/// The load-bearing invariants:
///
/// * the §5.1 re-encode order is deterministic and order-insensitive on input
///   — `name, match, manual, sort, order`, `match` keys `type, category,
///   status, priority, due`. History snapshots and per-UUID merge compare
///   bytes, so a scrambled input must canonicalize;
/// * the exactly-one-of `match`/`manual` gate, `sort`-not-on-manual, and
///   unknown-key rejection all fire;
/// * the evaluator is **facet-agnostic** (S6): it knows `WebworkPropertyQuery`
///   terms and a lookup function, never `status` or `due` by name. The board
///   vocabulary reaches it only by *lowering* — derived, never persisted;
/// * determinism ships in the first release: unset sorts last **regardless of
///   direction**, ties break by UUID (then item UUID) ascending.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'd1000000-0000-4a5b-8c6d-000000000001';
const idBoard = 'd1000000-0000-4a5b-8c6d-000000000002';
const idTasks = 'd1000000-0000-4a5b-8c6d-000000000003';
const idNotes = 'd1000000-0000-4a5b-8c6d-000000000004';
const idOther = 'd1000000-0000-4a5b-8c6d-000000000005';

const idItemA = 'e2000000-0000-4a5b-8c6d-00000000000a';
const idItemB = 'e2000000-0000-4a5b-8c6d-00000000000b';
const idItemC = 'e2000000-0000-4a5b-8c6d-00000000000c';

const boardCodec = WebworkBoardCodec();
const todoCodec = WebworkTodoCodec();

/// A fixed "today" so relative `due` windows are testable. A Wednesday, so the
/// ISO week (Monday-start) has days on both sides of it.
final today = DateTime.utc(2026, 8, 5);

void main() {
  group('§5.1 board body codec', () {
    test('re-encodes in the fixed key order regardless of input order', () {
      final decoded = boardCodec.boardFromContent({
        'columns': [
          {
            // Deliberately scrambled.
            'sort': 'due',
            'match': {
              'due': 'today',
              'priority': ['high', 'critical'],
              'type': 'todo',
              'status': 'not-started',
              'category': 'docs',
            },
            'name': 'Urgent',
          },
          {
            'order': ['#$idNotes', '#$idTasks!$idItemA'],
            'manual': true,
            'name': 'Waiting',
          },
        ],
        'sort': 'priority',
      });

      final encoded = boardCodec.contentFromBoard(decoded);

      expect(encoded.keys.toList(), ['sort', 'columns']);

      final columns = encoded['columns'] as List;
      expect((columns[0] as Map).keys.toList(), ['name', 'match', 'sort']);
      expect(
        ((columns[0] as Map)['match'] as Map).keys.toList(),
        ['type', 'category', 'status', 'priority', 'due'],
      );
      expect((columns[1] as Map).keys.toList(), ['name', 'manual', 'order']);
    });

    test('encode(decode(x)) is idempotent', () {
      const content = {
        'sort': 'priority',
        'columns': [
          {
            'name': 'Open',
            'match': {
              'type': 'todo',
              'status': ['not-started', 'in-progress'],
            },
            'sort': 'due',
          },
          {
            'name': 'Waiting',
            'manual': true,
            'order': ['#$idTasks!$idItemA'],
          },
        ],
      };

      final once = boardCodec.contentFromBoard(
        boardCodec.boardFromContent(content),
      );
      final twice = boardCodec.contentFromBoard(
        boardCodec.boardFromContent(once),
      );

      expect(twice, once);
    });

    test('rejects a column with neither match nor manual', () {
      expect(
        () => boardCodec.boardFromContent({
          'columns': [
            {'name': 'Broken'},
          ],
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects a column with both match and manual', () {
      expect(
        () => boardCodec.boardFromContent({
          'columns': [
            {
              'name': 'Broken',
              'manual': true,
              'match': {'type': 'todo'},
            },
          ],
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects sort on a manual column', () {
      expect(
        () => boardCodec.boardFromContent({
          'columns': [
            {'name': 'Waiting', 'manual': true, 'sort': 'due'},
          ],
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects an unknown column key', () {
      expect(
        () => boardCodec.boardFromContent({
          'columns': [
            {
              'name': 'Open',
              'match': {'type': 'todo'},
              'wipLimit': 3,
            },
          ],
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects an unknown match facet', () {
      expect(
        () => boardCodec.boardFromContent({
          'columns': [
            {
              'name': 'Open',
              'match': {'assignee': 'alexis'},
            },
          ],
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('reads the D19 tag facet, and still refuses a facet outside the '
        'grammar', () {
      // Seam S1: D19's positions are read and written in wave 1 (woneqr10);
      // a key outside the grammar is still refused rather than dropped, since
      // a body this reader cannot round-trip must not be saved as if it could.
      final board = boardCodec.boardFromContent({
        'columns': [
          {
            'name': 'Open',
            'match': {'tag': 'milestone-1'},
          },
        ],
      });
      expect(board.columns.single.match!.tags, ['milestone-1']);
      expect(
        () => boardCodec.boardFromContent({
          'columns': [
            {
              'name': 'Open',
              'match': {'label': 'milestone-1'},
            },
          ],
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('omits an absent board sort rather than writing a default', () {
      final encoded = boardCodec.contentFromBoard(
        boardCodec.boardFromContent({
          'columns': [
            {
              'name': 'All',
              'match': {'type': 'todo'},
            },
          ],
        }),
      );
      expect(encoded.containsKey('sort'), isFalse);
      expect((encoded['columns'] as List).first, {
        'name': 'All',
        'match': {'type': 'todo'},
      });
    });

    test('storeBoardInSection refuses a non-kanban section', () {
      final section = WebworkSection(
        id: idTasks,
        headline: 'Tasks',
        type: WebworkSectionType.todo,
      );
      expect(
        () => boardCodec.boardFromSection(section),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('§5.4 anchor references', () {
    test('parses and re-encodes both forms', () {
      final section = WebworkCardAnchor.parse('#$idNotes');
      expect(section.sectionId, idNotes);
      expect(section.itemId, isNull);
      expect(section.isItem, isFalse);
      expect(section.encode(), '#$idNotes');

      final item = WebworkCardAnchor.parse('#$idTasks!$idItemA');
      expect(item.sectionId, idTasks);
      expect(item.itemId, idItemA);
      expect(item.isItem, isTrue);
      expect(item.encode(), '#$idTasks!$idItemA');
    });

    test('rejects a document locator — entries are fragment-only', () {
      expect(
        () => WebworkCardAnchor.parse('../other.webwork#$idNotes'),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects a missing leading #', () {
      expect(
        () => WebworkCardAnchor.parse(idNotes),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('S6 — the evaluator is facet-agnostic', () {
    test('conjunction over terms, disjunction within a term', () {
      const query = WebworkPropertyQuery([
        WebworkQueryTerm('colour', WebworkAnyOf(['red', 'blue'])),
        WebworkQueryTerm('size', WebworkAnyOf(['large'])),
      ]);

      Object? lookup(Map<String, Object?> row) => null;
      expect(
        query.matches((k) => {'colour': 'red', 'size': 'large'}[k]),
        isTrue,
      );
      expect(
        query.matches((k) => {'colour': 'blue', 'size': 'large'}[k]),
        isTrue,
      );
      expect(
        query.matches((k) => {'colour': 'green', 'size': 'large'}[k]),
        isFalse,
      );
      expect(
        query.matches((k) => {'colour': 'red', 'size': 'small'}[k]),
        isFalse,
      );
      expect(lookup, isNotNull);
    });

    test('an empty query matches everything', () {
      const query = WebworkPropertyQuery([]);
      expect(query.matches((_) => null), isTrue);
    });

    test('a set-valued property matches when any member is listed', () {
      const query = WebworkPropertyQuery([
        WebworkQueryTerm('category', WebworkAnyOf(['docs'])),
      ]);
      expect(query.matches((_) => {'code', 'docs'}), isTrue);
      expect(query.matches((_) => {'code'}), isFalse);
    });

    test('hierarchical membership expands to descendants', () {
      const query = WebworkPropertyQuery([
        WebworkQueryTerm(
          'category',
          WebworkAnyOf(['docs'], hierarchical: true),
        ),
      ]);
      expect(query.matches((_) => {'docs/api'}), isTrue);
      expect(query.matches((_) => {'docs'}), isTrue);
      // A prefix that is not a path segment boundary must not match.
      expect(query.matches((_) => {'docsets'}), isFalse);
    });

    test('WebworkUnset matches only a null property', () {
      const query = WebworkPropertyQuery([
        WebworkQueryTerm('due', WebworkUnset()),
      ]);
      expect(query.matches((_) => null), isTrue);
      expect(query.matches((_) => DateTime.utc(2026, 1, 1)), isFalse);
    });

    test('a date window is inclusive on both bounds', () {
      final query = WebworkPropertyQuery([
        WebworkQueryTerm(
          'due',
          WebworkDateWindow(
            from: DateTime.utc(2026, 8, 3),
            to: DateTime.utc(2026, 8, 9),
          ),
        ),
      ]);
      expect(query.matches((_) => DateTime.utc(2026, 8, 3)), isTrue);
      expect(query.matches((_) => DateTime.utc(2026, 8, 9)), isTrue);
      expect(query.matches((_) => DateTime.utc(2026, 8, 2)), isFalse);
      expect(query.matches((_) => DateTime.utc(2026, 8, 10)), isFalse);
      // An unset date is never in a window.
      expect(query.matches((_) => null), isFalse);
    });
  });

  group('§5.2 lowering — derived, never persisted', () {
    test('overdue lowers to a past window AND the open-status set', () {
      final condition = WebworkMatchCondition.fromMap({'due': 'overdue'});
      final query = condition.lower(today: today);

      // The done group is excluded by a *positive* term over the open
      // statuses — the grammar has no negation and the lowered form needs none.
      expect(query.terms.length, 2);
      expect(query.terms.map((t) => t.key).toSet(), {'due', 'status'});

      bool run(DateTime? due, WebworkTodoStatus status) => query.matches(
            (k) => switch (k) {
              'due' => due,
              'status' => status.wire,
              _ => null,
            },
          );

      expect(run(DateTime.utc(2026, 8, 4), WebworkTodoStatus.notStarted), isTrue);
      expect(run(DateTime.utc(2026, 8, 5), WebworkTodoStatus.notStarted), isFalse);
      expect(run(DateTime.utc(2026, 8, 4), WebworkTodoStatus.completed), isFalse);
      expect(run(DateTime.utc(2026, 8, 4), WebworkTodoStatus.cancelled), isFalse);
      expect(run(null, WebworkTodoStatus.notStarted), isFalse);

      // ...and the *stored* form is still the keyword.
      expect(condition.toMap(), {'due': 'overdue'});
    });

    test('today lowers to a single-day window', () {
      final query =
          WebworkMatchCondition.fromMap({'due': 'today'}).lower(today: today);
      bool run(DateTime d) => query.matches((k) => k == 'due' ? d : null);
      expect(run(DateTime.utc(2026, 8, 5)), isTrue);
      expect(run(DateTime.utc(2026, 8, 4)), isFalse);
      expect(run(DateTime.utc(2026, 8, 6)), isFalse);
    });

    test('this-week is the ISO week, Monday-start', () {
      final query = WebworkMatchCondition.fromMap({'due': 'this-week'})
          .lower(today: today);
      bool run(DateTime d) => query.matches((k) => k == 'due' ? d : null);
      // 2026-08-05 is a Wednesday → Mon 2026-08-03 .. Sun 2026-08-09.
      expect(DateTime.utc(2026, 8, 5).weekday, DateTime.wednesday);
      expect(run(DateTime.utc(2026, 8, 3)), isTrue);
      expect(run(DateTime.utc(2026, 8, 9)), isTrue);
      expect(run(DateTime.utc(2026, 8, 2)), isFalse);
      expect(run(DateTime.utc(2026, 8, 10)), isFalse);
    });

    test('this-month spans the whole calendar month', () {
      final query = WebworkMatchCondition.fromMap({'due': 'this-month'})
          .lower(today: today);
      bool run(DateTime d) => query.matches((k) => k == 'due' ? d : null);
      expect(run(DateTime.utc(2026, 8, 1)), isTrue);
      expect(run(DateTime.utc(2026, 8, 31)), isTrue);
      expect(run(DateTime.utc(2026, 7, 31)), isFalse);
      expect(run(DateTime.utc(2026, 9, 1)), isFalse);
    });

    test('none matches only an unset due date', () {
      final query =
          WebworkMatchCondition.fromMap({'due': 'none'}).lower(today: today);
      expect(query.matches((_) => null), isTrue);
      expect(
        query.matches((k) => k == 'due' ? DateTime.utc(2026, 8, 5) : null),
        isFalse,
      );
    });

    test('an explicit {from,to} window round-trips verbatim', () {
      final condition = WebworkMatchCondition.fromMap({
        'due': {'from': '2026-08-01', 'to': '2026-08-31'},
      });
      expect(condition.toMap(), {
        'due': {'from': '2026-08-01', 'to': '2026-08-31'},
      });
      final query = condition.lower(today: today);
      expect(
        query.matches((k) => k == 'due' ? DateTime.utc(2026, 8, 15) : null),
        isTrue,
      );
      expect(
        query.matches((k) => k == 'due' ? DateTime.utc(2026, 9, 15) : null),
        isFalse,
      );
    });

    test('an unknown due keyword is rejected', () {
      expect(
        () => WebworkMatchCondition.fromMap({'due': 'next-week'}),
        throwsA(isA<FormatException>()),
      );
    });

    test('hasItemFacets distinguishes item columns from section columns', () {
      expect(
        WebworkMatchCondition.fromMap({'type': 'todo'}).hasItemFacets,
        isFalse,
      );
      expect(
        WebworkMatchCondition.fromMap({'category': 'docs'}).hasItemFacets,
        isFalse,
      );
      for (final facet in ['status', 'priority', 'due']) {
        final value = switch (facet) {
          'status' => 'not-started',
          'priority' => 'high',
          _ => 'today',
        };
        expect(
          WebworkMatchCondition.fromMap({facet: value}).hasItemFacets,
          isTrue,
          reason: '$facet is an item facet',
        );
      }
    });
  });

  group('§5.3 sort determinism', () {
    test('unset sorts last regardless of direction', () {
      final ascending = WebworkPropertySorter<String>(
        value: (id) => {'a': 2, 'b': null, 'c': 1}[id],
        tieBreak: (id) => [id],
      );
      expect(ascending.sorted(['a', 'b', 'c']), ['c', 'a', 'b']);

      final descending = WebworkPropertySorter<String>(
        value: (id) => {'a': 2, 'b': null, 'c': 1}[id],
        tieBreak: (id) => [id],
        descending: true,
      );
      expect(descending.sorted(['a', 'b', 'c']), ['a', 'c', 'b']);
    });

    test('ties break by the tie-break key ascending, in both directions', () {
      final ascending = WebworkPropertySorter<String>(
        value: (_) => 1,
        tieBreak: (id) => [id],
      );
      expect(ascending.sorted(['c', 'a', 'b']), ['a', 'b', 'c']);

      final descending = WebworkPropertySorter<String>(
        value: (_) => 1,
        tieBreak: (id) => [id],
        descending: true,
      );
      // Direction reverses the *values*, never the tie-break.
      expect(descending.sorted(['c', 'a', 'b']), ['a', 'b', 'c']);
    });

    test('the tie-break is a list — section UUID then item UUID', () {
      final sorter = WebworkPropertySorter<List<String>>(
        value: (_) => 1,
        tieBreak: (pair) => pair,
      );
      expect(
        sorter.sorted([
          ['s2', 'i1'],
          ['s1', 'i2'],
          ['s1', 'i1'],
        ]),
        [
          ['s1', 'i1'],
          ['s1', 'i2'],
          ['s2', 'i1'],
        ],
      );
    });

    test('headline sort is case-insensitive', () {
      final sorter = WebworkPropertySorter<String>(
        value: (s) => s,
        tieBreak: (s) => [s],
        caseInsensitive: true,
      );
      expect(sorter.sorted(['beta', 'Alpha', 'gamma']),
          ['Alpha', 'beta', 'gamma']);
    });

    test('the board sort keys carry their spec directions', () {
      expect(WebworkBoardSortKey.headline.descending, isFalse);
      expect(WebworkBoardSortKey.due.descending, isFalse);
      // critical > high > medium > low, newest first.
      expect(WebworkBoardSortKey.priority.descending, isTrue);
      expect(WebworkBoardSortKey.created.descending, isTrue);
      expect(WebworkBoardSortKey.modified.descending, isTrue);
    });
  });

  group('§6 board projection', () {
    WebworkDocument buildDocument() {
      final root = WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        categories: ['project'],
        children: [
          WebworkChild(ref: WebworkRef(sectionId: idBoard)),
          WebworkChild(ref: WebworkRef(sectionId: idTasks)),
          WebworkChild(ref: WebworkRef(sectionId: idNotes)),
          WebworkChild(ref: WebworkRef(sectionId: idOther)),
        ],
      );
      final board = WebworkSection(
        id: idBoard,
        headline: 'Board',
        type: WebworkSectionType.kanban,
      );
      final tasks = WebworkSection(
        id: idTasks,
        headline: 'Tasks',
        type: WebworkSectionType.todo,
        categories: ['+docs'],
        created: DateTime.utc(2026, 8, 1),
        modified: DateTime.utc(2026, 8, 1),
      );
      todoCodec.storeListInSection(
        tasks,
        WebworkTodoList(items: [
          WebworkTodo(
            id: idItemA,
            title: 'Beta task',
            status: WebworkTodoStatus.notStarted,
            priority: WebworkTodoPriority.high,
            due: DateTime.utc(2026, 8, 5),
          ),
          WebworkTodo(
            id: idItemB,
            title: 'Alpha task',
            status: WebworkTodoStatus.inProgress,
            priority: WebworkTodoPriority.critical,
          ),
          WebworkTodo(
            id: idItemC,
            title: 'Done task',
            status: WebworkTodoStatus.completed,
          ),
        ]),
      );
      final notes = WebworkSection(
        id: idNotes,
        headline: 'Notes',
        type: WebworkSectionType.text,
        created: DateTime.utc(2026, 8, 2),
        modified: DateTime.utc(2026, 8, 3),
      );
      final other = WebworkSection(
        id: idOther,
        headline: 'Archive',
        type: WebworkSectionType.text,
        created: DateTime.utc(2026, 8, 4),
        modified: DateTime.utc(2026, 8, 4),
      );
      return WebworkDocument(rootId: idRoot, sections: {
        idRoot: root,
        idBoard: board,
        idTasks: tasks,
        idNotes: notes,
        idOther: other,
      });
    }

    WebworkBoardProjection project(Map<String, Object?> content) {
      final document = buildDocument();
      final section = document.sections[idBoard]!;
      boardCodec.storeBoardInSection(
        section,
        boardCodec.boardFromContent(content),
      );
      return WebworkBoardProjection.build(
        document: document,
        boardSection: section,
        today: today,
      );
    }

    test('a section column yields section cards and excludes the board itself',
        () {
      final projection = project({
        'columns': [
          {
            'name': 'All',
            'match': {'type': 'text'},
          },
        ],
      });
      final cards = projection.columns.single.cards;
      expect(cards.map((c) => c.sectionId), [idNotes, idOther]);
      expect(cards.every((c) => c.kind == WebworkCardKind.section), isTrue);
      expect(cards.map((c) => c.title), ['Notes', 'Archive']);
    });

    test('the board section never projects itself', () {
      final projection = project({
        'columns': [
          {
            // Every type, the kanban one included: an empty `match: {}`
            // selects nothing on a board (D8 §5.2), so "everything" has to be
            // said.
            'name': 'Everything',
            'match': {
              'type': [
                for (final t in WebworkSectionType.authorable) t.name,
              ],
            },
          },
        ],
      });
      expect(
        projection.columns.single.cards.map((c) => c.sectionId),
        isNot(contains(idBoard)),
      );
    });

    test('an item facet turns the column into one card per matching item', () {
      final projection = project({
        'columns': [
          {
            'name': 'Open',
            'match': {
              'type': 'todo',
              'status': ['not-started', 'in-progress'],
            },
          },
        ],
      });
      final cards = projection.columns.single.cards;
      expect(cards.map((c) => c.itemId), [idItemA, idItemB]);
      expect(cards.every((c) => c.kind == WebworkCardKind.item), isTrue);
      expect(cards.first.title, 'Beta task');
      expect(cards.first.originHeadline, 'Tasks');
    });

    test('item facets on a non-todo section facet match nothing', () {
      final projection = project({
        'columns': [
          {
            'name': 'Impossible',
            'match': {'type': 'text', 'status': 'not-started'},
          },
        ],
      });
      expect(projection.columns.single.cards, isEmpty);
    });

    test('the category facet uses effective categories and expands', () {
      final projection = project({
        'columns': [
          {
            'name': 'Project',
            'match': {'type': 'todo', 'category': 'project'},
          },
        ],
      });
      // `tasks` declares `+docs` in modify mode → inherits `project` too.
      expect(projection.columns.single.cards.single.sectionId, idTasks);
    });

    test('per-column sort overrides the board default', () {
      final projection = project({
        'sort': 'priority',
        'columns': [
          {
            'name': 'By headline',
            'match': {'type': 'todo', 'status': ['not-started', 'in-progress']},
            'sort': 'headline',
          },
          {
            'name': 'By board default',
            'match': {'type': 'todo', 'status': ['not-started', 'in-progress']},
          },
        ],
      });
      expect(projection.columns[0].cards.map((c) => c.title),
          ['Alpha task', 'Beta task']);
      // priority descending: critical (Alpha) before high (Beta).
      expect(projection.columns[1].cards.map((c) => c.title),
          ['Alpha task', 'Beta task']);
    });

    test('absent sort is source order', () {
      final projection = project({
        'columns': [
          {
            'name': 'Source',
            'match': {'type': 'todo', 'status': ['not-started', 'in-progress']},
          },
        ],
      });
      expect(projection.columns.single.cards.map((c) => c.itemId),
          [idItemA, idItemB]);
    });

    test('a manual column projects its order verbatim', () {
      final projection = project({
        'columns': [
          {
            'name': 'Waiting',
            'manual': true,
            'order': ['#$idOther', '#$idTasks!$idItemA', '#$idNotes'],
          },
        ],
      });
      final cards = projection.columns.single.cards;
      expect(cards.map((c) => c.title), ['Archive', 'Beta task', 'Notes']);
      expect(cards[1].kind, WebworkCardKind.item);
    });

    test('an unresolvable anchor renders a placeholder, never a removal', () {
      const missing = 'ffffffff-0000-4a5b-8c6d-00000000ffff';
      final projection = project({
        'columns': [
          {
            'name': 'Waiting',
            'manual': true,
            'order': ['#$missing', '#$idTasks!$missing'],
          },
        ],
      });
      final cards = projection.columns.single.cards;
      expect(cards.length, 2);
      expect(cards.every((c) => c.kind == WebworkCardKind.placeholder), isTrue);
      expect(cards[0].rawReference, '#$missing');
      expect(cards[1].rawReference, '#$idTasks!$missing');
    });

    test('a pinned card leaves every condition column of the same board', () {
      final projection = project({
        'columns': [
          {
            'name': 'Open',
            'match': {'type': 'todo', 'status': ['not-started', 'in-progress']},
          },
          {
            'name': 'Waiting',
            'manual': true,
            'order': ['#$idTasks!$idItemA'],
          },
        ],
      });
      expect(projection.columns[0].cards.map((c) => c.itemId), [idItemB]);
      expect(projection.columns[1].cards.map((c) => c.itemId), [idItemA]);
    });

    test('a card may appear in several condition columns', () {
      final projection = project({
        'columns': [
          {
            'name': 'High',
            'match': {'type': 'todo', 'priority': 'high'},
          },
          {
            'name': 'Due today',
            'match': {'type': 'todo', 'due': 'today'},
          },
        ],
      });
      expect(projection.columns[0].cards.single.itemId, idItemA);
      expect(projection.columns[1].cards.single.itemId, idItemA);
    });
  });

  group('§7.1 condition-directed drag', () {
    final tasks = WebworkSection(
      id: idTasks,
      headline: 'Tasks',
      type: WebworkSectionType.todo,
    );

    WebworkBoardColumn column(Map<String, Object?> match) =>
        WebworkBoardColumn.condition(
          name: 'Target',
          match: WebworkMatchCondition.fromMap(match),
        );

    test('a single-valued status is applied as an edit', () {
      final item = WebworkTodo(id: idItemA, title: 'A');
      final plan = WebworkBoardDrop.plan(
        column: column({'type': 'todo', 'status': 'in-progress'}),
        item: item,
        section: tasks,
        categories: const {},
        today: today,
      );
      expect(plan.accepted, isTrue);
      expect(plan.status, WebworkTodoStatus.inProgress);
      expect(plan.priority, isNull);
    });

    test('single-valued status and priority are both applied', () {
      final item = WebworkTodo(id: idItemA, title: 'A');
      final plan = WebworkBoardDrop.plan(
        column: column({'status': 'blocked', 'priority': 'critical'}),
        item: item,
        section: tasks,
        categories: const {},
        today: today,
      );
      expect(plan.accepted, isTrue);
      expect(plan.status, WebworkTodoStatus.blocked);
      expect(plan.priority, WebworkTodoPriority.critical);
    });

    test('a multi-valued status yields no edit — refused before mutating', () {
      // §7.1 refuses when "the condition would still not match after those
      // edits", and a multi-valued facet derives no edit. The item is left
      // untouched: the plan is computed, not applied-and-rolled-back.
      final item = WebworkTodo(id: idItemA, title: 'A');
      final plan = WebworkBoardDrop.plan(
        column: column({
          'status': ['blocked', 'in-progress'],
        }),
        item: item,
        section: tasks,
        categories: const {},
        today: today,
      );
      expect(plan.accepted, isFalse);
      expect(plan.reason, isNotNull);
      expect(item.status, WebworkTodoStatus.notStarted);
    });

    test('a multi-valued status the item already satisfies is accepted', () {
      // The refusal rule is "would still not match", not "is multi-valued":
      // an item that already belongs in the column belongs in it.
      final item = WebworkTodo(
        id: idItemA,
        title: 'A',
        status: WebworkTodoStatus.blocked,
      );
      final plan = WebworkBoardDrop.plan(
        column: column({
          'status': ['blocked', 'in-progress'],
        }),
        item: item,
        section: tasks,
        categories: const {},
        today: today,
      );
      expect(plan.accepted, isTrue);
      expect(plan.status, isNull, reason: 'no edit is derivable');
      expect(plan.changes(item), isFalse);
    });

    test('an accepted plan applies exactly the derived edits', () {
      final item = WebworkTodo(id: idItemA, title: 'A');
      final plan = WebworkBoardDrop.plan(
        column: column({'status': 'in-progress'}),
        item: item,
        section: tasks,
        categories: const {},
        today: today,
      );
      expect(plan.changes(item), isTrue);
      plan.applyTo(item, on: today);
      expect(item.status, WebworkTodoStatus.inProgress);
      expect(item.priority, isNull, reason: 'untouched facets stay untouched');
    });

    test('a refused plan cannot be applied', () {
      final plan = WebworkBoardDrop.plan(
        column: WebworkBoardColumn.manual(name: 'Waiting'),
        item: WebworkTodo(id: idItemA, title: 'A'),
        section: tasks,
        categories: const {},
        today: today,
      );
      expect(
        () => plan.applyTo(WebworkTodo(id: idItemA, title: 'A'), on: today),
        throwsA(isA<StateError>()),
      );
    });

    test('a due window the item does not satisfy refuses the drop', () {
      final item = WebworkTodo(id: idItemA, title: 'A');
      final plan = WebworkBoardDrop.plan(
        column: column({'status': 'in-progress', 'due': 'today'}),
        item: item,
        section: tasks,
        categories: const {},
        today: today,
      );
      expect(plan.accepted, isFalse);
    });

    test('a due window the item already satisfies is accepted', () {
      final item = WebworkTodo(id: idItemA, title: 'A', due: today);
      final plan = WebworkBoardDrop.plan(
        column: column({'status': 'in-progress', 'due': 'today'}),
        item: item,
        section: tasks,
        categories: const {},
        today: today,
      );
      expect(plan.accepted, isTrue);
      expect(plan.status, WebworkTodoStatus.inProgress);
    });

    test('a section facet the item does not satisfy refuses the drop', () {
      final item = WebworkTodo(id: idItemA, title: 'A');
      final plan = WebworkBoardDrop.plan(
        column: column({'category': 'docs', 'status': 'in-progress'}),
        item: item,
        section: tasks,
        categories: const {'code'},
        today: today,
      );
      expect(plan.accepted, isFalse);
    });

    test('a manual column has no derivable mutation', () {
      final plan = WebworkBoardDrop.plan(
        column: WebworkBoardColumn.manual(name: 'Waiting'),
        item: WebworkTodo(id: idItemA, title: 'A'),
        section: tasks,
        categories: const {},
        today: today,
      );
      expect(plan.accepted, isFalse);
    });
  });

  group('§8.1 board print projection', () {
    test('one heading per column, card titles as a list, cards do not expand',
        () {
      final document = WebworkDocument(rootId: idRoot, sections: {});
      final root = WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: [
          WebworkChild(ref: WebworkRef(sectionId: idBoard)),
          WebworkChild(ref: WebworkRef(sectionId: idTasks)),
        ],
      );
      final board = WebworkSection(
        id: idBoard,
        headline: 'Board',
        type: WebworkSectionType.kanban,
      );
      final tasks = WebworkSection(
        id: idTasks,
        headline: 'Tasks',
        type: WebworkSectionType.todo,
      );
      todoCodec.storeListInSection(
        tasks,
        WebworkTodoList(items: [
          WebworkTodo(id: idItemA, title: 'Open one'),
          WebworkTodo(
            id: idItemB,
            title: 'Closed one',
            status: WebworkTodoStatus.completed,
          ),
        ]),
      );
      document.attachSection(root);
      document.attachSection(board);
      document.attachSection(tasks);

      boardCodec.storeBoardInSection(
        board,
        boardCodec.boardFromContent({
          'columns': [
            {
              'name': 'Open',
              'match': {'type': 'todo', 'status': 'not-started'},
            },
            {
              'name': 'Done',
              'match': {'type': 'todo', 'status': 'completed'},
            },
          ],
        }),
      );

      final lines = WebworkBoardProjection.build(
        document: document,
        boardSection: board,
        today: today,
      ).plainTextLines();

      // §7: "kanban → one heading per column with card lists". The column name
      // is a *heading*, not a bare line — so the plain-text flavor is Markdown
      // `##`, exactly as the §7 visitor renders it. Both come from the one
      // projection, so they cannot disagree.
      expect(lines, [
        '## Open',
        '- [ ] Open one',
        '## Done',
        '- [x] Closed one',
      ]);
    });
  });
}
