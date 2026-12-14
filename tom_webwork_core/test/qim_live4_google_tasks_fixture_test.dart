/// qim_live-4 — Google Tasks' real field vocabulary, and the D16 §4.2
/// `google-tasks` mapping asserted against it.
///
/// The connector that consumes this mapping is D16, wave 3; it does not exist
/// in wave 1. What exists now is the vocabulary: `fixtures/provider_json/
/// google_tasks.json` is a `tasks.list` answer saved byte for byte, so the
/// assertions below are about what Google actually sends rather than about a
/// reading of its documentation. The mapping itself is written here as two
/// small functions, [_inbound] and [_outboundStatus], which state the §4.2
/// table and nothing more; the wave-3 connector takes them over.
///
/// Provenance and the capture rules: `fixtures/provider_json/README.md`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

/// The capture, decoded once. Never re-serialized.
final List<Map<String, Object?>> _tasks = () {
  final file = File('test/fixtures/provider_json/google_tasks.json');
  final root = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  return (root['items']! as List).cast<Map<String, Object?>>();
}();

Map<String, Object?> _task(String title) =>
    _tasks.singleWhere((t) => t['title'] == title);

/// D16 §4.2, Google Task → Webwork todo (D8). The remote `id` is the key of
/// the §4.3 correspondence table, which assigns the Webwork UUID; here the
/// remote id stands in for it.
TomItem _inbound(Map<String, Object?> task) {
  final status = switch (task['status']) {
    'needsAction' => TomTodoStatus.notStarted,
    'completed' => TomTodoStatus.completed,
    final other => throw FormatException('unknown Google status $other'),
  };
  DateTime? datePart(Object? value) {
    if (value == null) return null;
    final instant = DateTime.parse(value as String).toUtc();
    return DateTime.utc(instant.year, instant.month, instant.day);
  }

  return TomItem(
    id: task['id']! as String,
    headline: task['title']! as String,
    description: task['notes'] as String?,
    status: status,
    due: datePart(task['due']),
    completedDate: datePart(task['completed']),
  );
}

/// D16 §4.2, Webwork status → Google `status`; `null` means "not pushed":
/// Google Tasks has no cancel state, so a cancelled todo stays local and is
/// reported as a content-filter note.
///
/// §4.2 names six statuses. The shared model has four more (`failed`,
/// `waiting-for-repeat`, `group`, `none`) that the table does not place; they
/// throw here rather than take a guessed value, and D16 §14 records them.
String? _outboundStatus(TomTodoStatus status) => switch (status) {
  TomTodoStatus.completed => 'completed',
  TomTodoStatus.cancelled => null,
  TomTodoStatus.notStarted ||
  TomTodoStatus.inProgress ||
  TomTodoStatus.blocked ||
  TomTodoStatus.decisionNeeded => 'needsAction',
  _ => throw UnsupportedError('D16 §4.2 does not place $status'),
};

/// The six statuses D16 §4.2 names.
const _d16Statuses = [
  TomTodoStatus.notStarted,
  TomTodoStatus.inProgress,
  TomTodoStatus.blocked,
  TomTodoStatus.decisionNeeded,
  TomTodoStatus.completed,
  TomTodoStatus.cancelled,
];

/// D16 §4.2, Webwork `due` (date-only) → Google `due`.
String _outboundDue(DateTime due) =>
    DateTime.utc(due.year, due.month, due.day).toIso8601String();

void main() {
  group('the capture is what it claims to be', () {
    test('a tasks#tasks answer of seven tasks#task items', () {
      expect(_tasks, hasLength(7));
      for (final t in _tasks) {
        expect(t['kind'], 'tasks#task');
      }
    });

    test('it holds a dated, an undated, a completed, a child task and one '
        'with multi-line notes', () {
      expect(_tasks.where((t) => t.containsKey('due')), isNotEmpty);
      expect(_tasks.where((t) => !t.containsKey('due')), isNotEmpty);
      expect(_tasks.where((t) => t['status'] == 'completed'), isNotEmpty);
      expect(_tasks.where((t) => t.containsKey('parent')), isNotEmpty);
      expect(
        _tasks.where((t) => (t['notes'] as String? ?? '').contains('\n')),
        isNotEmpty,
      );
    });

    test('Google sends these fifteen keys and no others', () {
      final keys = {for (final t in _tasks) ...t.keys};
      expect(
        keys,
        unorderedEquals(const [
          'completed', 'due', 'etag', 'hidden', 'id', 'kind', 'links',
          'notes', 'parent', 'position', 'selfLink', 'status', 'title',
          'updated', 'webViewLink', //
        ]),
      );
    });
  });

  group('the vocabulary D16 §4.2 relies on', () {
    test('status takes exactly two values: needsAction and completed', () {
      expect(
        {for (final t in _tasks) t['status']},
        {'needsAction', 'completed'},
      );
    });

    test('there is no priority field at all (priority stays local-only)', () {
      for (final t in _tasks) {
        expect(t.keys.where((k) => k.toLowerCase().contains('prior')), isEmpty);
        expect(t.containsKey('importance'), isFalse);
      }
    });

    test('due is an RFC 3339 instant at UTC midnight: only the date part '
        'carries information', () {
      final due = _task('A todo with date')['due']! as String;
      expect(due, '2026-12-15T00:00:00.000Z');
      final instant = DateTime.parse(due);
      expect(instant.isUtc, isTrue);
      expect([instant.hour, instant.minute, instant.second], [0, 0, 0]);
    });

    test('completed is a full instant, and a completed task comes back '
        'hidden', () {
      final done = _task('A simple done todo');
      expect(done['completed'], '2026-12-14T15:08:15.821Z');
      expect(done['hidden'], isTrue);
      for (final t in _tasks.where((t) => t['status'] != 'completed')) {
        expect(t.containsKey('completed'), isFalse);
        expect(t.containsKey('hidden'), isFalse);
      }
    });

    test('notes keep their line breaks as \\n', () {
      expect(
        _task('Notes taskl')['notes'],
        'Here a somewhat larger description of this todo.\n'
        'Multiple lines, several paragraphs.\n'
        'Yes, and another one.',
      );
    });

    test('parent is one level deep and names a task of the same list', () {
      final ids = {for (final t in _tasks) t['id']};
      final children = _tasks.where((t) => t.containsKey('parent')).toList();
      expect(
        children.map((t) => t['title']),
        unorderedEquals(['Subtodo 1', 'Subtodo 2']),
      );
      for (final child in children) {
        expect(ids, contains(child['parent']));
        final parent = _tasks.singleWhere((t) => t['id'] == child['parent']);
        expect(parent['title'], 'A todo with a subtodo');
        expect(parent.containsKey('parent'), isFalse);
      }
    });

    test('position is a 20-digit string ordering tasks within one parent', () {
      for (final t in _tasks) {
        expect(t['position'], matches(RegExp(r'^\d{20}$')));
      }
      final sub1 = _task('Subtodo 1')['position']! as String;
      final sub2 = _task('Subtodo 2')['position']! as String;
      expect(sub1.compareTo(sub2), lessThan(0));
    });
  });

  group('D16 §4.2 inbound: Google Task → Webwork todo', () {
    test(
      'title becomes the headline, the remote id the correspondence key',
      () {
        final item = _inbound(_task('A simple open todo'));
        expect(item.headline, 'A simple open todo');
        expect(item.id, 'Rk8zUGRKeW5kTmc1X0hxRg');
      },
    );

    test('needsAction maps to not-started', () {
      expect(
        _inbound(_task('A simple open todo')).status,
        TomTodoStatus.notStarted,
      );
    });

    test('completed maps to completed, with the completion date', () {
      final item = _inbound(_task('A simple done todo'));
      expect(item.status, TomTodoStatus.completed);
      expect(item.completedDate, DateTime.utc(2026, 12, 14));
    });

    test('due maps to the date-only due of D8 §2.1', () {
      expect(
        _inbound(_task('A todo with date')).due,
        DateTime.utc(2026, 12, 15),
      );
      expect(_inbound(_task('A simple open todo')).due, isNull);
    });

    test('priority is left unset: Google has none', () {
      for (final t in _tasks) {
        expect(_inbound(t).priority, isNull);
      }
    });

    test('notes map to the description, line breaks kept', () {
      expect(
        _inbound(_task('Notes taskl')).description,
        _task('Notes taskl')['notes'],
      );
    });

    test('every task of the capture maps', () {
      expect(_tasks.map(_inbound), hasLength(7));
    });
  });

  group('D16 §4.2 outbound: Webwork todo → Google Task', () {
    test('only not-started and completed survive; the other open statuses '
        'project to needsAction', () {
      expect(_outboundStatus(TomTodoStatus.notStarted), 'needsAction');
      expect(_outboundStatus(TomTodoStatus.completed), 'completed');
      for (final s in [
        TomTodoStatus.inProgress,
        TomTodoStatus.blocked,
        TomTodoStatus.decisionNeeded,
      ]) {
        expect(_outboundStatus(s), 'needsAction', reason: '$s');
      }
    });

    test('a cancelled todo is not pushed', () {
      expect(_outboundStatus(TomTodoStatus.cancelled), isNull);
    });

    test('every value the outbound side writes is one Google sends', () {
      final sent = {for (final t in _tasks) t['status']};
      for (final s in _d16Statuses) {
        final out = _outboundStatus(s);
        if (out != null) expect(sent, contains(out), reason: '$s');
      }
    });

    test('a date-only due is written exactly as Google writes it', () {
      final item = _inbound(_task('A todo with date'));
      expect(_outboundDue(item.due!), _task('A todo with date')['due']);
    });

    test('the round trip keeps title, notes, status and due', () {
      for (final t in _tasks) {
        final item = _inbound(t);
        expect(item.headline, t['title']);
        expect(item.description, t['notes']);
        expect(_outboundStatus(item.status), t['status']);
        if (item.due != null) expect(_outboundDue(item.due!), t['due']);
      }
    });
  });
}
