/// Webwork's iCalendar dialect (D9 §6.1 export / §6.2 import, D16 §4.2).
///
/// The codec — RFC 5545 parsing and writing, the warnings report, override
/// detachment — is `tom_calendar_model`'s [ICalendarCodec]. What is Webwork's
/// is its name on the wire (the `PRODID`, and `X-WEBWORK-` for the extension
/// properties: `X-WEBWORK-SECTION` is the section a component belongs to) and
/// its todo model: a `VTODO` is a [CalendarTask], and this maps a
/// [TomItem] onto one and back.
library;

import 'package:meta/meta.dart';
import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

/// One exported/imported VTODO: a todo plus the section it belongs to
/// (D16 §4.2).
class WebworkICalTodo {
  final TomItem todo;
  final String? sectionId;

  const WebworkICalTodo({required this.todo, this.sectionId});

  @override
  bool operator ==(Object other) =>
      other is WebworkICalTodo &&
      other.todo == todo &&
      other.sectionId == sectionId;

  @override
  int get hashCode => Object.hash(todo, sectionId);

  @override
  String toString() => 'WebworkICalTodo($todo @$sectionId)';
}

/// The result of decoding an `.ics` document (D9 §6.2): its events, its
/// `VTODO`s as Webwork todos, and every warning.
class WebworkICalImport {
  /// Each event's anchor is the section it belongs to.
  final List<ICalendarEvent> events;
  final List<WebworkICalTodo> todos;

  /// Everything the import reinterpreted or discarded, deduplicated.
  final List<ICalendarWarning> warnings;

  /// `RECURRENCE-ID` overrides whose series was **not** in the file; the
  /// import plan adds them to the series the target section holds.
  final List<ICalendarDetachedOccurrence> detachedOccurrences;

  /// Whether Webwork wrote the file. Such a file states every field Webwork
  /// keeps, so an import takes its todos as they are; a todo from another
  /// calendar is one the import creates (D8 §2.1).
  final bool writtenByWebwork;

  const WebworkICalImport({
    this.events = const [],
    this.todos = const [],
    this.warnings = const [],
    this.detachedOccurrences = const [],
    this.writtenByWebwork = false,
  });
}

/// Encoder/decoder between Webwork's appointments and todos and an `.ics`
/// document.
class WebworkICalendarCodec {
  const WebworkICalendarCodec();

  @visibleForTesting
  static const String prodId = '-//Webwork//tom_webwork_core//EN';

  /// The prefix of Webwork's extension properties.
  static const String _extensionPrefix = 'X-WEBWORK';

  static const _codec = ICalendarCodec(
    prodId: prodId,
    extensionPrefix: _extensionPrefix,
  );

  /// Encodes [events] and [todos] as one VCALENDAR document.
  ///
  /// [dtStamp] becomes every component's required `DTSTAMP`. It defaults to
  /// the Unix epoch so output is deterministic; pass `DateTime.now()` when
  /// exporting for real interchange.
  String encode({
    List<ICalendarEvent> events = const [],
    List<WebworkICalTodo> todos = const [],
    DateTime? dtStamp,
  }) => _codec.encode(
    events: events,
    tasks: [
      for (final entry in todos)
        ICalendarTask(task: _taskOf(entry.todo), anchor: entry.sectionId),
    ],
    dtStamp: dtStamp,
  );

  /// Decodes the VEVENTs and VTODOs of an `.ics` document. Never throws on
  /// foreign input: an unusable component is skipped and reported.
  WebworkICalImport decode(String ics) {
    final decoded = _codec.decode(ics);
    final warnings = [...decoded.warnings];
    return WebworkICalImport(
      events: decoded.events,
      todos: [
        for (final entry in decoded.tasks)
          WebworkICalTodo(
            todo: _todoOf(entry.task, warnings),
            sectionId: entry.anchor,
          ),
      ],
      warnings: warnings,
      detachedOccurrences: decoded.detachedOccurrences,
      writtenByWebwork: decoded.writtenByProducer,
    );
  }

  // --- the todo mapping (D16 §4.2) ------------------------------------------

  /// The fields a VTODO's own properties carry; everything else of a todo
  /// travels in `X-WEBWORK-FIELDS`.
  static const _carriedFields = {
    'id',
    'title',
    'description',
    'status',
    'priority',
    'due',
    'estimate',
    'tags',
    'dependencies',
  };

  static CalendarTask _taskOf(TomItem todo) {
    final extra = {
      for (final entry in todo.toMap().entries)
        if (!_carriedFields.contains(entry.key)) entry.key: entry.value,
    };
    return CalendarTask(
      id: todo.id,
      title: todo.headline,
      description: todo.description,
      status: _statusToWire(todo.status),
      priority: todo.priority == null ? null : _priorityToWire(todo.priority!),
      due: todo.due,
      estimate: todo.estimate,
      tags: todo.tags,
      dependencies: todo.dependencies,
      // The workspace-schema fields (wonetesta5) — blockers, decisions,
      // notes, scope, references, authorship and the dates — as one JSON
      // value in the schema's own field names, so the export stays lossless
      // and an import of our own file restores them exactly.
      fields: extra.isEmpty ? null : extra,
    );
  }

  static TomItem _todoOf(CalendarTask task, List<ICalendarWarning> warnings) {
    final extra = _extraFields(task, warnings);
    return TomItem(
      id: task.id,
      headline: task.title,
      description: task.description,
      status: _statusFromWire(task.status),
      priority: _priorityFromWire(task.priority),
      due: task.due,
      estimate: task.estimate,
      tags: task.tags,
      dependencies: task.dependencies,
      links: TomItemLinks(external: extra?.links.external ?? const []),
      blockedBy: extra?.blockedBy ?? const [],
      blockedUntil: extra?.blockedUntil ?? const [],
      notes: extra?.notes,
      created: extra?.created,
      updated: extra?.updated,
      completedDate: extra?.completedDate,
      author: extra?.author,
      completedBy: extra?.completedBy,
      workflow: TomItemWorkflow(
        scope: extra?.workflow?.scope?.copy(),
        decisions: extra?.workflow?.decisions ?? const [],
        archived: extra?.workflow?.archived,
        deleted: extra?.workflow?.deleted,
      ),
    );
  }

  /// Reads `X-WEBWORK-FIELDS` through the todo codec's own parser, so an
  /// import accepts exactly what a body accepts. A value that does not parse
  /// is reported and dropped — the todo itself still imports.
  static TomItem? _extraFields(
    CalendarTask task,
    List<ICalendarWarning> warnings,
  ) {
    final fields = task.fields;
    if (fields == null) return null;
    try {
      return TomItem.fromMap({...fields, 'id': task.id, 'title': ''});
    } on Object catch (error) {
      final reason = error is FormatException ? error.message : '$error';
      warnings.add(
        ICalendarWarning(
          kind: ICalendarWarningKind.droppedProperty,
          message:
              '$_extensionPrefix-FIELDS of VTODO ${task.id} could not be read: '
              '$reason',
        ),
      );
      return null;
    }
  }

  static CalendarTaskStatus _statusToWire(TomTodoStatus status) =>
      switch (status) {
        // `blocked`, `decision-needed`, `failed`, `waiting-for-repeat`,
        // `group` (a todo group) and `none` (an item not treated as a todo)
        // have no RFC 5545 form; D16 §4.2 projects them onto NEEDS-ACTION — the next
        // piece of work has not started — and restores the exact level from
        // the connector's correspondence facet. A plain import reads
        // NEEDS-ACTION back as `not-started` (D8 §2.1).
        TomTodoStatus.none ||
        TomTodoStatus.notStarted ||
        TomTodoStatus.blocked ||
        TomTodoStatus.decisionNeeded ||
        TomTodoStatus.failed ||
        TomTodoStatus.waitingForRepeat ||
        TomTodoStatus.group => CalendarTaskStatus.needsAction,
        TomTodoStatus.inProgress => CalendarTaskStatus.inProcess,
        TomTodoStatus.completed => CalendarTaskStatus.completed,
        TomTodoStatus.cancelled => CalendarTaskStatus.cancelled,
      };

  static TomTodoStatus _statusFromWire(CalendarTaskStatus status) =>
      switch (status) {
        CalendarTaskStatus.needsAction => TomTodoStatus.notStarted,
        CalendarTaskStatus.inProcess => TomTodoStatus.inProgress,
        CalendarTaskStatus.completed => TomTodoStatus.completed,
        CalendarTaskStatus.cancelled => TomTodoStatus.cancelled,
      };

  /// The RFC 5545 §3.8.1.9 1–9 scale. The chosen representatives make the
  /// band projection **its own inverse**, so a Webwork→wire→Webwork trip is
  /// lossless without needing a correspondence facet.
  static int _priorityToWire(TomTodoPriority priority) => switch (priority) {
    TomTodoPriority.critical => 1,
    TomTodoPriority.high => 3,
    TomTodoPriority.medium => 5,
    TomTodoPriority.low => 7,
  };

  static TomTodoPriority? _priorityFromWire(int? value) {
    if (value == null) return null;
    if (value <= 2) return TomTodoPriority.critical;
    if (value <= 4) return TomTodoPriority.high;
    if (value == 5) return TomTodoPriority.medium;
    return TomTodoPriority.low;
  }
}
