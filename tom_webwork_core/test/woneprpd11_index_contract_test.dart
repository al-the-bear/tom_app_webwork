/// woneprpd11 — seam S5: one cross-cutting index contract, two instances.
///
/// The arc requires the todo and event aggregations to be instances of one
/// `build` / `query` / `valueOf` contract. They were two classes with
/// independently chosen surfaces and nothing in common to migrate through.
library;

import 'dart:io';

import 'package:tom_core_calendar/tom_core_calendar.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';
import 'package:tom_core_query/tom_core_query.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../tool/package_seams.dart';
import 'support/memory_annotation_store.dart';
import 'package:tom_test_support/roots.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = 'a0000000-0000-4000-8000-000000000001';
const idCalendar = 'c0000000-0000-4000-8000-000000000001';
const idTodos = 'd0000000-0000-4000-8000-000000000001';
const idText = 'f0000000-0000-4000-8000-000000000001';

final today = DateTime.utc(2026, 9, 29);

WebworkDocument document() {
  final doc = WebworkDocument(rootId: idRoot)
    ..createSection(
      id: idRoot,
      headline: 'Root',
      type: WebworkSectionType.container,
      categories: const ['project-alpha'],
    );
  for (final (id, type, categories) in [
    (idCalendar, WebworkSectionType.calendar, <String>[]),
    (idTodos, WebworkSectionType.todo, <String>['+docs']),
    (idText, WebworkSectionType.text, <String>['project-beta']),
  ]) {
    doc.createSection(
        id: id,
        headline: id,
        type: type,
        parentId: idRoot,
        categories: categories);
  }
  const WebworkTodoCodec().storeListInSection(
    doc.sections[idTodos]!,
    WebworkTodoList(items: [
      TomTodo(
        id: 'one',
        title: 'Write the report',
        status: TomTodoStatus.inProgress,
        priority: TomTodoPriority.high,
        due: DateTime.utc(2026, 9, 20),
        tags: const ['release'],
        // The workspace-schema fields the index also answers (wonetesta5).
        blockedBy: const ['two'],
        blockedUntil: const ['tom_webwork_core >= 1.0.0'],
        notes: 'Ask first.',
        author: 'alexis',
        completedBy: 'ada',
        created: DateTime.utc(2026, 9, 1),
        updated: DateTime.utc(2026, 9, 2),
        completedDate: DateTime.utc(2026, 9, 3),
      ),
      TomTodo(id: 'two', title: 'Book the room'),
      TomTodo(
          id: 'three', title: 'Done', status: TomTodoStatus.completed),
    ]),
  );
  const WebworkCalendarCodec().storeAppointmentsInSection(
    doc.sections[idCalendar]!,
    [
      CalendarAppointment(
        id: 'standup',
        title: 'Standup',
        start: DateTime.utc(2026, 10, 1, 9),
        end: DateTime.utc(2026, 10, 1, 10),
        location: 'Room 2',
      ),
    ],
  );
  return doc;
}

void main() {
  late WebworkDocument doc;
  late InMemoryAnnotationStore store;
  late WebworkTodoIndex todos;
  late WebworkEventIndex events;

  setUp(() async {
    doc = document();
    store = InMemoryAnnotationStore(const WebworkAnnotationScope('/folder'));
    await store.load();
    await store.addTodo(
        idText,
        WebworkAnnotatedTodo(
          todo: TomTodo(
              id: 'note',
              title: 'Fix the wording',
              priority: TomTodoPriority.high),
          envelope: WebworkAnnotationEnvelope(created: today, author: 'ada'),
        ));
    await store.addAppointment(
        idText,
        CalendarAppointment(
          id: 'review',
          title: 'Review',
          start: DateTime.utc(2026, 10, 2, 9),
          end: DateTime.utc(2026, 10, 2, 10),
        ));
    final sections = doc.sections.values.toList();
    todos = WebworkTodoIndex.build(sections: sections, annotations: store);
    events = WebworkEventIndex.build(sections: sections, annotations: store);
  });

  group('one contract', () {
    test('WONEPRPD11-1: both aggregations are instances of it', () {
      expect(todos, isA<TomIndex<TomTodo>>());
      expect(events, isA<TomIndex<CalendarAppointment>>());
    });

    test('WONEPRPD11-2: a consumer written against the contract reads both',
        () {
      // The reason the seam exists: this function knows nothing about todos
      // or appointments.
      List<String> idsIn<T>(TomIndex<T> index, String sectionId) => [
            for (final entry in index.entries)
              if (entry.ownerId == sectionId) entry.id,
          ];

      expect(idsIn(todos, idTodos), ['one', 'two', 'three']);
      expect(idsIn(todos, idText), ['note']);
      expect(idsIn(events, idCalendar), ['standup']);
      expect(idsIn(events, idText), ['review']);
    });

    test('WONEPRPD11-3: an entry carries its payload, its id and where it '
        'came from', () {
      final body = todos.entries.first;
      expect(body.payload.title, 'Write the report');
      expect(body.id, 'one');
      expect(body.origin, WebworkIndexSource.section);

      final anchored = events.entries.singleWhere((e) => e.id == 'review');
      expect(anchored.origin, WebworkIndexSource.collaboration);
      expect(anchored.ownerId, idText);
    });
  });

  group('valueOf', () {
    test('WONEPRPD11-4: a todo answers its own fields and its section\'s '
        'facets', () {
      final one = todos.entries.first;
      expect(todos.valueOf(one, 'status'), 'in-progress');
      expect(todos.valueOf(one, 'priority'), 'high');
      expect(todos.valueOf(one, 'due'), DateTime.utc(2026, 9, 20));
      expect(todos.valueOf(one, 'tags'), ['release']);
      expect(todos.valueOf(one, 'type'), 'todo');
      expect(todos.valueOf(one, 'category'),
          containsAll(['project-alpha', 'docs']),
          reason: 'the EFFECTIVE categories, inherited ones included');
    });

    test('WONEPRPD11-5: an anchored entry takes its facets from the section '
        'it is anchored on', () {
      final note = todos.entries.singleWhere((e) => e.id == 'note');
      expect(todos.valueOf(note, 'type'), 'text');
      expect(todos.valueOf(note, 'category'), {'project-beta'});
    });

    test('WONEPRPD11-6: unset and unknown are both null, and `properties` '
        'says which keys an instance carries', () {
      final two = todos.entries[1];
      expect(todos.valueOf(two, 'due'), isNull, reason: 'unset');
      expect(todos.valueOf(two, 'no-such-key'), isNull, reason: 'unknown');
      expect(todos.properties, contains('due'));
      expect(todos.properties, isNot(contains('no-such-key')));

      final standup = events.entries.first;
      expect(events.valueOf(standup, 'location'), 'Room 2');
      expect(events.valueOf(standup, 'status'), isNull);
      expect(events.properties, isNot(contains('status')),
          reason: 'an appointment has none');
    });

    test('WONEPRPD11-7: every key an instance lists is one it answers', () {
      for (final key in todos.properties) {
        final answered = todos.entries.any((e) => todos.valueOf(e, key) != null);
        if (['description', 'estimate', 'dependencies'].contains(key)) continue;
        expect(answered, isTrue, reason: 'todo key $key');
      }
      for (final key in events.properties) {
        final answered =
            events.entries.any((e) => events.valueOf(e, key) != null);
        if (['description', 'recurrence'].contains(key)) continue;
        expect(answered, isTrue, reason: 'event key $key');
      }
    });
  });

  group('query', () {
    List<String> ids<T>(List<TomIndexEntry<T>> entries) =>
        [for (final e in entries) e.id];

    test('WONEPRPD11-8: it takes the D8 §5.2 condition, as written', () {
      final condition = WebworkMatchCondition.fromMap({'priority': 'high'});
      expect(ids(todos.query(condition.lower(today: today))), ['one', 'note']);
    });

    test('WONEPRPD11-9: facets conjoin, and a relative due is anchored on '
        'the day given', () {
      expect(
          ids(todos.query(WebworkMatchCondition.fromMap({'due': 'overdue'}).lower(today: today))),
          ['one']);
      expect(
          ids(todos.query(WebworkMatchCondition.fromMap({'due': 'overdue'}).lower(today: DateTime.utc(2026, 9, 1)))),
          isEmpty);
      expect(
          ids(todos.query(WebworkMatchCondition.fromMap(
                  {'type': 'text', 'priority': 'high'}).lower(today: today))),
          ['note']);
    });

    test('WONEPRPD11-10: the empty condition matches everything, in entries '
        'order', () {
      expect(ids(todos.query(const WebworkMatchCondition().lower(today: today))),
          ids(todos.entries));
      expect(ids(events.query(const WebworkMatchCondition().lower(today: today))),
          ids(events.entries));
    });

    test('WONEPRPD11-11: the same grammar queries the events, by the facets '
        'they have', () {
      expect(
          ids(events.query(WebworkMatchCondition.fromMap({'category': 'project-beta'}).lower(today: today))),
          ['review']);
      expect(
          ids(events.query(WebworkMatchCondition.fromMap({'status': 'completed'}).lower(today: today))),
          isEmpty,
          reason: 'a facet the instance does not carry matches nothing, and '
              'does not throw');
    });

    test('WONEPRPD11-12: the board and the index agree about a todo\'s '
        'properties', () {
      final one = todos.entries.first;
      final lookup = WebworkBoardProjection.itemLookup(
          doc.sections[idTodos]!, one.payload, const {'x'});
      for (final key in ['status', 'priority', 'due']) {
        expect(lookup(key), todos.valueOf(one, key), reason: key);
      }
    });
  });

  group('the static check', () {
    final webworkRoot = tomFindRepositoryRoot().path;

    test('WONEPRPD11-13: the repository holds the contract\'s instances and '
        'no bespoke index', () {
      expect(auditIndexContract(webworkRoot, resolveWorkspaceRoot(webworkRoot)).map((v) => v.message), isEmpty);
    });

    Directory fixture(Map<String, String> files) {
      final dir = Directory(
          p.join(tomWorkspaceZtmp().path, 'woneprpd11_${files.length}_'
              '${files.keys.first.hashCode}'))
        ..createSync(recursive: true);
      addTearDown(() => dir.deleteSync(recursive: true));
      for (final entry in files.entries) {
        File(p.join(dir.path, entry.key))
          ..createSync(recursive: true)
          ..writeAsStringSync(entry.value);
      }
      return dir;
    }

    const contract = 'abstract interface class TomIndex<T> {}\n'
        'mixin TomIndexQuery<T> implements TomIndex<T> {}\n';
    const good = 'class WebworkTodoIndex with TomIndexQuery<int> {\n'
        '  factory WebworkTodoIndex.build() => throw 0;\n}\n'
        'class WebworkEventIndex with TomIndexQuery<int> {\n'
        '  factory WebworkEventIndex.build() => throw 0;\n}\n'
        'class WebworkBacklinkIndex with TomIndexQuery<int> {\n'
        '  factory WebworkBacklinkIndex.build() => throw 0;\n}\n';

    test('WONEPRPD11-14: a further index class that is not an instance fails',
        () {
      final root = fixture({
        'tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'tom_ai/core/tom_core_query/lib/src/index.dart': contract,
        'tom_webwork_core/lib/src/model/indexes.dart': good,
        'tom_webwork_core/lib/src/model/milestone_index.dart':
            'class WebworkMilestoneIndex {\n  List<int> get entries => [];\n}\n',
      });

      final found = auditIndexContract(root.path, root.path);
      expect(found.single.seam, 'S5');
      expect(found.single.message, contains('WebworkMilestoneIndex'));
      expect(found.single.message, contains('TomIndex'));
    });

    test('WONEPRPD11-15: an instance with no `build` fails', () {
      final root = fixture({
        'tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'tom_ai/core/tom_core_query/lib/src/index.dart': contract,
        'tom_webwork_core/lib/src/model/indexes.dart': good.replaceFirst(
            '  factory WebworkEventIndex.build() => throw 0;\n', ''),
      });

      final found = auditIndexContract(root.path, root.path);
      expect(found.single.message, contains('WebworkEventIndex'));
      expect(found.single.message, contains('build'));
    });

    test('WONEPRPD11-16: a walk that found no contract, or not the named '
        'instances, fails rather than passing empty', () {
      final none = fixture({
        'tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'tom_webwork_core/lib/src/model/other.dart': 'class Thing {}\n',
      });
      expect(auditIndexContract(none.path, none.path).map((v) => v.message).join(),
          contains('no TomIndex contract'));

      final one = fixture({
        'tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'tom_ai/core/tom_core_query/lib/src/index.dart': contract,
        'tom_webwork_core/lib/src/model/indexes.dart':
            'class WebworkTodoIndex with TomIndexQuery<int> {\n'
                '  factory WebworkTodoIndex.build() => throw 0;\n}\n',
      });
      final missing = auditIndexContract(one.path, one.path).map((v) => v.message);
      expect(missing, hasLength(2));
      expect(missing.join(), contains('WebworkEventIndex'));
      expect(missing.join(), contains('WebworkBacklinkIndex'));
    });
  });
}
