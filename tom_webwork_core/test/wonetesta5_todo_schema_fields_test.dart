/// wonetesta5 — the Webwork todo model carries every field of the workspace
/// `*.todo.yaml` schema.
///
/// The user's decision of 2026-10-11: a Webwork todo has every feature a
/// workspace todo has — blockers, decisions, notes, scope, references, the
/// authorship and the dates beside the nine fields D8 §2.2 started with. The
/// schema forbids any other field, so the codec's closed set is now exactly
/// the schema's (`_bin/check_todo_model.py` holds the two to each other).
library;

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

const idRoot = 'b1c2d3e4-0000-4a5b-8c6d-0000000000f1';
const idTasks = 'b1c2d3e4-1111-4a5b-8c6d-0000000000f2';

final t0 = DateTime.utc(2026, 10, 11, 9);

const codec = WebworkTodoCodec();

/// An item carrying every one of the schema's 22 fields.
WebworkTodo everyField() => WebworkTodo(
      id: 'launch-plan',
      title: 'Plan the launch',
      description: 'Venue, budget and the guest list.',
      status: WebworkTodoStatus.decisionNeeded,
      priority: WebworkTodoPriority.high,
      due: DateTime.utc(2026, 11, 1),
      estimate: 'PT6H',
      tags: ['launch', 'q4'],
      scope: WebworkTodoScope(
        project: 'tom_webwork_app',
        projects: ['tom_webwork_ui'],
        module: 'shell',
        area: 'ui',
        files: ['lib/main.dart'],
        path: 'app_webwork',
      ),
      decisions: [
        WebworkTodoDecision(
          summary: 'Which venue?',
          decisionNeeded: 'Hall A seats 80, Hall B 120.',
        ),
        WebworkTodoDecision(
          summary: 'Catering?',
          decisionNeeded: 'In-house or external.',
          decision: 'External.',
        ),
      ],
      references: const [
        WebworkTodoReference(path: 'doc/launch.md', lines: '1-20'),
        WebworkTodoReference(url: 'https://example.com', type: 'url'),
        WebworkTodoReference(description: 'The board minutes'),
      ],
      dependencies: ['budget'],
      blockedBy: ['legal-review', 'other_quest/its-todo'],
      blockedUntil: ['tom_webwork_core >= 1.2.0'],
      notes: 'Ask Ada first.',
      created: DateTime.utc(2026, 10, 1),
      updated: DateTime.utc(2026, 10, 11),
      completedDate: DateTime.utc(2026, 10, 12),
      author: 'alexis',
      completedBy: 'ada',
      archived: DateTime.utc(2026, 10, 13),
      deleted: DateTime.utc(2026, 10, 14),
    );

WebworkDocument documentWith(WebworkTodo todo) {
  final doc = WebworkDocument(rootId: idRoot)
    ..attachSection(WebworkSection(
      id: idRoot,
      headline: 'Plan',
      type: WebworkSectionType.container,
      created: t0,
      modified: t0,
      children: const [WebworkChild(ref: WebworkRef(sectionId: idTasks))],
    ));
  final section = WebworkSection(
    id: idTasks,
    headline: 'Tasks',
    type: WebworkSectionType.todo,
    created: t0,
    modified: t0,
  );
  doc.attachSection(section);
  codec.storeListInSection(section, WebworkTodoList(items: [todo]));
  return doc;
}

WebworkTodo onlyItem(WebworkDocument doc) =>
    codec.listFromSection(doc.sections[idTasks]!).items.single;

void main() {
  group('WONETESTA5-A the codec', () {
    test('WONETESTA5-01: the closed field set is the schema\'s 22 fields, '
        'emitted in the schema\'s order [1011]', () {
      expect(WebworkTodo.fields, hasLength(22));
      expect(everyField().toMap().keys.toList(), [
        'id', 'title', 'description', 'status', 'priority', 'due',
        'estimate', 'tags', 'scope', 'decisions', 'references',
        'dependencies', 'blocked_by', 'blocked_until', 'notes', 'created',
        'updated', 'completed_date', 'author', 'completed_by', 'archived',
        'deleted',
      ]);
    });

    test('WONETESTA5-02: every field survives toMap → fromMap [1011]', () {
      final original = everyField();
      final read = WebworkTodo.fromMap(original.toMap());
      expect(read, original);
      expect(read.decisions.first.isOpen, isTrue);
      expect(read.decisions.last.decision, 'External.');
      expect(read.scope!.files, ['lib/main.dart']);
      expect(read.references[1].url, 'https://example.com');
    });

    test('WONETESTA5-03: copy() is detached and complete [1011]', () {
      final original = everyField();
      final copy = original.copy()
        ..decisions.first.decision = 'Hall B'
        ..scope!.area = 'api';
      expect(copy, isNot(original));
      expect(original.decisions.first.isOpen, isTrue);
      expect(original.scope!.area, 'ui');
    });

    test('WONETESTA5-04: what the schema refuses, the codec refuses [1011]',
        () {
      final base = everyField().toMap();
      expect(() => WebworkTodo.fromMap({...base, 'effort': 3}),
          throwsFormatException);
      expect(
          () => WebworkTodo.fromMap({
                ...base,
                'decisions': [
                  {'summary': 's', 'decision_needed': 'q', 'why': 'x'},
                ],
              }),
          throwsFormatException);
      expect(
          () => WebworkTodo.fromMap({
                ...base,
                'references': [
                  {'lines': '1-2'},
                ],
              }),
          throwsFormatException,
          reason: 'a reference needs a path, a url or a description');
      expect(() => WebworkTodo.fromMap({...base, 'created': '2026-10'}),
          throwsFormatException);
      expect(
          () => WebworkTodo(
                id: 'x',
                title: 'x',
                blockedUntil: ['tom_webwork_core soon'],
              ),
          throwsFormatException);
    });
  });

  group('WONETESTA5-B both serializations', () {
    test('WONETESTA5-05: every field survives a save and reopen as a bundle '
        '[1011]', () async {
      const store = WebworkBundleStore();
      final medium = TomMemoryBundleMedium();
      await store.save(documentWith(everyField()), medium, now: t0);
      final loaded = await store.load(medium);
      expect(onlyItem(loaded), everyField());
    });

    test('WONETESTA5-06: every field survives a save and reopen as KDBX '
        '[1011]', () async {
      final kdbx = WebworkKdbxStore();
      final creds = Credentials(ProtectedValue.fromString('todo-key'));
      final bytes = await kdbx.saveBytes(
        kdbx.create(documentWith(everyField()), creds),
      );
      final loaded = kdbx.read(await kdbx.load(bytes, creds));
      expect(onlyItem(loaded), everyField());
    });

    test('WONETESTA5-07: every field survives an iCalendar export and import '
        '[1011]', () {
      const ical = WebworkICalendarCodec();
      final ics = ical.encode(todos: [WebworkICalTodo(todo: everyField())]);
      expect(ics, contains('X-WEBWORK-FIELDS:'));
      final read = ical.decode(ics).todos.single.todo;
      // The status is the one field the VTODO projects (D16 §4.2: blocked and
      // decision-needed travel as NEEDS-ACTION); every other field returns.
      expect(read.status, WebworkTodoStatus.notStarted);
      expect(
        (read..status = WebworkTodoStatus.decisionNeeded).toMap(),
        everyField().toMap(),
      );
    });

    test('WONETESTA5-08: an unreadable X-WEBWORK-FIELDS is reported and the '
        'todo still imports [1011]', () {
      const ical = WebworkICalendarCodec();
      final ics = ical
          .encode(todos: [WebworkICalTodo(todo: everyField())])
          .replaceFirst(RegExp(r'X-WEBWORK-FIELDS:[^\r\n]*'),
              'X-WEBWORK-FIELDS:not json');
      final import = ical.decode(ics);
      expect(import.todos.single.todo.title, 'Plan the launch');
      expect(import.todos.single.todo.decisions, isEmpty);
      expect(
        import.warnings.map((w) => w.message).join('\n'),
        contains('X-WEBWORK-FIELDS'),
      );
    });
  });

  group('WONETESTA5-C the decision rule', () {
    WebworkTodo open() => WebworkTodo(id: 'x', title: 'x', decisions: [
          WebworkTodoDecision(summary: 's', decisionNeeded: 'q'),
        ]);

    test('WONETESTA5-09: an edit that opens a question makes the todo '
        'decision-needed [1011]', () {
      final before = WebworkTodo(id: 'x', title: 'x');
      final after = open();
      expect(webworkApplyDecisionRule(after, previous: before), isTrue);
      expect(after.status, WebworkTodoStatus.decisionNeeded);
    });

    test('WONETESTA5-10: answering the last open question moves it back to '
        'not-started [1011]', () {
      final before = open()..status = WebworkTodoStatus.decisionNeeded;
      final after = before.copy()..decisions.single.decision = 'Yes';
      expect(webworkApplyDecisionRule(after, previous: before), isTrue);
      expect(after.status, WebworkTodoStatus.notStarted);
    });

    test('WONETESTA5-11: a done todo keeps its status, and a hand-set '
        'decision-needed with no question change is left alone [1011]', () {
      final done = open()..status = WebworkTodoStatus.completed;
      expect(
        webworkApplyDecisionRule(done,
            previous: WebworkTodo(id: 'x', title: 'x')),
        isFalse,
      );
      expect(done.status, WebworkTodoStatus.completed);

      final byHand = WebworkTodo(
        id: 'x',
        title: 'x',
        status: WebworkTodoStatus.decisionNeeded,
      );
      expect(
        webworkApplyDecisionRule(byHand,
            previous: WebworkTodo(id: 'x', title: 'x')),
        isFalse,
      );
      expect(byHand.status, WebworkTodoStatus.decisionNeeded);
    });
  });

  test('WONETESTA5-12: the index answers the new fields by their schema '
      'names [1011]', () {
    final doc = documentWith(everyField());
    final index = WebworkTodoIndex.build(
      sections: doc.sections.values.toList(),
    );
    final entry = index.byId('launch-plan')!;
    expect(index.valueOf(entry, 'blocked_by'),
        ['legal-review', 'other_quest/its-todo']);
    expect(index.valueOf(entry, 'notes'), 'Ask Ada first.');
    expect(index.valueOf(entry, 'author'), 'alexis');
  });
}
