/// wonetesta5 — every field of the workspace `*.todo.yaml` schema survives
/// both serializations of a C3 section and is answered by the todo index.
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
import 'package:tom_todo_model/tom_todo_model.dart';

const idRoot = 'b1c2d3e4-0000-4a5b-8c6d-0000000000f1';
const idTasks = 'b1c2d3e4-1111-4a5b-8c6d-0000000000f2';

final t0 = DateTime.utc(2026, 10, 11, 9);

const codec = WebworkTodoCodec();

/// An item carrying every one of the schema's 22 fields.
TomItem everyField() => TomItem(
  id: 'launch-plan',
  headline: 'Plan the launch',
  description: 'Venue, budget and the guest list.',
  status: TomTodoStatus.decisionNeeded,
  priority: TomTodoPriority.high,
  due: DateTime.utc(2026, 11, 1),
  estimate: 'PT6H',
  tags: ['launch', 'q4'],
  dependencies: ['budget'],
  blockedBy: ['legal-review', 'other_quest/its-todo'],
  blockedUntil: ['tom_webwork_core >= 1.2.0'],
  notes: 'Ask Ada first.',
  created: DateTime.utc(2026, 10, 1),
  updated: DateTime.utc(2026, 10, 11),
  completedDate: DateTime.utc(2026, 10, 12),
  author: 'alexis',
  completedBy: 'ada',
  links: TomItemLinks(
    external: const [
      TomTodoReference(path: 'doc/launch.md', lines: '1-20'),
      TomTodoReference(url: 'https://example.com', type: 'url'),
      TomTodoReference(description: 'The board minutes'),
    ],
  ),
  workflow: TomItemWorkflow(
    scope: TomTodoScope(
      project: 'tom_webwork_app',
      projects: ['tom_webwork_ui'],
      module: 'shell',
      area: 'ui',
      files: ['lib/main.dart'],
      path: 'app_webwork',
    ),
    decisions: [
      TomTodoDecision(
        summary: 'Which venue?',
        decisionNeeded: 'Hall A seats 80, Hall B 120.',
      ),
      TomTodoDecision(
        summary: 'Catering?',
        decisionNeeded: 'In-house or external.',
        decision: 'External.',
      ),
    ],
    archived: DateTime.utc(2026, 10, 13),
    deleted: DateTime.utc(2026, 10, 14),
  ),
);

WebworkDocument documentWith(TomItem todo) {
  final doc = WebworkDocument(rootId: idRoot)
    ..attachSection(
      WebworkSection(
        id: idRoot,
        headline: 'Plan',
        type: WebworkSectionType.container,
        created: t0,
        modified: t0,
        children: const [WebworkChild(ref: WebworkRef(sectionId: idTasks))],
      ),
    );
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

TomItem onlyItem(WebworkDocument doc) =>
    codec.listFromSection(doc.sections[idTasks]!).items.single;

void main() {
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
      expect(read.status, TomTodoStatus.notStarted);
      expect(
        (read..status = TomTodoStatus.decisionNeeded).toMap(),
        everyField().toMap(),
      );
    });

    test('WONETESTA5-08: an unreadable X-WEBWORK-FIELDS is reported and the '
        'todo still imports [1011]', () {
      const ical = WebworkICalendarCodec();
      final ics = ical
          .encode(todos: [WebworkICalTodo(todo: everyField())])
          .replaceFirst(
            RegExp(r'X-WEBWORK-FIELDS:[^\r\n]*'),
            'X-WEBWORK-FIELDS:not json',
          );
      final import = ical.decode(ics);
      expect(import.todos.single.todo.headline, 'Plan the launch');
      expect(import.todos.single.todo.workflow?.decisions ?? const [], isEmpty);
      expect(
        import.warnings.map((w) => w.message).join('\n'),
        contains('X-WEBWORK-FIELDS'),
      );
    });
  });

  test('WONETESTA5-12: the index answers the new fields by their schema '
      'names [1011]', () {
    final doc = documentWith(everyField());
    final index = WebworkTodoIndex.build(
      sections: doc.sections.values.toList(),
    );
    final entry = index.byId('launch-plan')!;
    expect(index.valueOf(entry, 'blocked_by'), [
      'legal-review',
      'other_quest/its-todo',
    ]);
    expect(index.valueOf(entry, 'notes'), 'Ask Ada first.');
    expect(index.valueOf(entry, 'author'), 'alexis');
  });
}
