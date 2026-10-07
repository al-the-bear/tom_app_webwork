/// The **shared todo model** (D8 §2.1/§2.2).
///
/// One field set is used by the workspace `*.todo.yaml` schema, the C3 todo
/// content type, and the DeepWork task model. The two enums below are the
/// single normative source for every todo-shaped thing in Webwork — including
/// the D11 collaboration todos and the VTODO mapping in D16 §4.2 — which is
/// why they live in `tom_webwork_core` next to [WebworkAppointment] rather
/// than in the (not yet built) C3 package.
library;

/// Todo lifecycle state (D8 §2.1). Wire names match the workspace
/// `todo.schema.json` enum exactly, so a `*.todo.yaml` item and a C3 item
/// serialize identically — in both directions: the six values here are the six
/// the schema lists, which `_bin/check_todo_model.py` in the workspace holds
/// (the AI-STATE seam keeps this package from reading the schema itself).
///
/// [decisionNeeded] is the workspace's: a todo with an open question the user
/// has to answer before work can start. It is an **open** status (not in the
/// done group) and, like [blocked], one the checkbox cannot express.
enum WebworkTodoStatus {
  notStarted('not-started'),
  inProgress('in-progress'),
  blocked('blocked'),
  decisionNeeded('decision-needed'),
  completed('completed'),
  cancelled('cancelled');

  const WebworkTodoStatus(this.wire);

  final String wire;

  static WebworkTodoStatus fromWire(String value) => values.firstWhere(
        (s) => s.wire == value,
        orElse: () => throw FormatException('Unknown todo status: "$value"'),
      );
}

/// Todo priority (D8 §2.1), ordered low → critical.
enum WebworkTodoPriority {
  low('low'),
  medium('medium'),
  high('high'),
  critical('critical');

  const WebworkTodoPriority(this.wire);

  final String wire;

  static WebworkTodoPriority fromWire(String value) => values.firstWhere(
        (p) => p.wire == value,
        orElse: () => throw FormatException('Unknown todo priority: "$value"'),
      );
}

/// One todo item.
///
/// [due] is **date-only** (D8 §2.1). The two boundaries treat that differently
/// on purpose: [fromMap] — the *wire* boundary — rejects anything that is not
/// exactly `YYYY-MM-DD`, because a stored time-of-day means the file is wrong
/// and silently dropping it would hide that. The constructor — the *API*
/// boundary — truncates instead, because a Dart `DateTime` always carries a
/// time and callers such as the VTODO import (D9 §6.3) legitimately hand one
/// in for coercion.
///
/// [estimate] is a **verbatim ISO-8601 duration string** (`PT2H`, `P1D`). Its
/// form is validated but its value is never round-tripped through a Dart
/// `Duration`: `P1D` and `PT24H` denote the same span but are different
/// authored text, and D8 keeps the text so a save is byte-stable. Only the
/// DeepWork adapter interprets it, at consumption.
/// The property a todo's tags answer under in the D2 §6a index and the board
/// lookup — what the D19 `tag` facet lowers onto.
const webworkTodoTagsProperty = 'tags';

class WebworkTodo {
  /// Stable todo id (becomes the iCalendar `UID` on export).
  final String id;

  String title;
  String? description;
  WebworkTodoStatus status;
  WebworkTodoPriority? priority;
  String? estimate;
  List<String> tags;
  List<String> dependencies;

  DateTime? _due;

  WebworkTodo({
    required this.id,
    required this.title,
    this.description,
    this.status = WebworkTodoStatus.notStarted,
    this.priority,
    DateTime? due,
    this.estimate,
    List<String> tags = const [],
    List<String> dependencies = const [],
  })  : tags = List.of(tags),
        dependencies = List.of(dependencies),
        _due = _canonicalDue(due) {
    if (estimate != null) _checkEstimate(estimate!);
  }

  /// Due date, always UTC midnight.
  DateTime? get due => _due;

  set due(DateTime? value) => _due = _canonicalDue(value);

  /// True for the **done group** (D8 §2.2): `completed` and `cancelled`.
  bool get isDone =>
      status == WebworkTodoStatus.completed ||
      status == WebworkTodoStatus.cancelled;

  /// A detached copy carrying the same id.
  ///
  /// Needed wherever a candidate value has to be evaluated or edited *without*
  /// touching the stored item: the §7.1 drop planner tests "the item as it
  /// would be" before deciding, and the D8 §3.3 write-through has to keep the
  /// pre-write value intact to serve as the edit's inverse. Both would
  /// otherwise hand-roll the same nine-field clone.
  WebworkTodo copy() => WebworkTodo(
        id: id,
        title: title,
        description: description,
        status: status,
        priority: priority,
        due: _due,
        estimate: estimate,
        tags: tags,
        dependencies: dependencies,
      );

  static DateTime? _canonicalDue(DateTime? value) {
    if (value == null) return null;
    final u = value.toUtc();
    return DateTime.utc(u.year, u.month, u.day);
  }

  /// `yyyy-MM-dd` — the date-only form used in the YAML bodies.
  static String encodeDate(DateTime date) {
    final u = date.toUtc();
    String p2(int v) => v.toString().padLeft(2, '0');
    return '${u.year.toString().padLeft(4, '0')}-${p2(u.month)}-${p2(u.day)}';
  }

  static final RegExp _dateRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// Parses a stored `due`, rejecting anything that is not date-only.
  static DateTime decodeDate(Object value) {
    final text = value.toString();
    if (!_dateRe.hasMatch(text)) {
      throw FormatException(
          'Todo "due" must be date-only "yyyy-MM-dd": "$text"');
    }
    return DateTime.parse('${text}T00:00:00Z');
  }

  /// ISO-8601 durations, `P[nY][nM][nW][nD][T[nH][nM][nS]]`, requiring at
  /// least one component so bare `P` / `PT` are rejected.
  static final RegExp _durationRe = RegExp(
    r'^P(?!$)(\d+Y)?(\d+M)?(\d+W)?(\d+D)?(T(?!$)(\d+H)?(\d+M)?(\d+(\.\d+)?S)?)?$',
  );

  /// Validates the **form** of an `estimate` without interpreting its value —
  /// the string is stored exactly as authored (D8 §2.1).
  static void _checkEstimate(String estimate) {
    if (!_durationRe.hasMatch(estimate)) {
      throw FormatException(
          'Todo "estimate" must be an ISO-8601 duration: "$estimate"');
    }
  }

  /// Field order is fixed (D8 §2.2) so every save path yields identical YAML.
  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        if (description != null) 'description': description,
        'status': status.wire,
        if (priority != null) 'priority': priority!.wire,
        if (_due != null) 'due': encodeDate(_due!),
        if (estimate != null) 'estimate': estimate,
        if (tags.isNotEmpty) 'tags': List.of(tags),
        if (dependencies.isNotEmpty) 'dependencies': List.of(dependencies),
      };

  static const Set<String> _fields = {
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

  /// Parses a stored item. The unknown-field gate is what makes the swf9
  /// `text` → `title` rename **enforced rather than aliased**: a legacy item
  /// is rejected outright instead of being read through a fallback that would
  /// keep the old name alive forever.
  static WebworkTodo fromMap(Map<dynamic, dynamic> map) {
    for (final key in map.keys) {
      if (!_fields.contains(key)) {
        throw FormatException('Unknown todo field: "$key"');
      }
    }
    final id = map['id'];
    final title = map['title'];
    if (id is! String || title is! String) {
      throw FormatException('Invalid todo map (id/title): $map');
    }
    final status = map['status'];
    final priority = map['priority'];
    final due = map['due'];
    return WebworkTodo(
      id: id,
      title: title,
      description: map['description'] as String?,
      status: status == null
          ? WebworkTodoStatus.notStarted
          : WebworkTodoStatus.fromWire(status.toString()),
      priority: priority == null
          ? null
          : WebworkTodoPriority.fromWire(priority.toString()),
      due: due == null ? null : decodeDate(due),
      estimate: map['estimate'] as String?,
      tags: [for (final t in (map['tags'] as List? ?? const [])) t.toString()],
      dependencies: [
        for (final d in (map['dependencies'] as List? ?? const []))
          d.toString()
      ],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WebworkTodo &&
      other.id == id &&
      other.title == title &&
      other.description == description &&
      other.status == status &&
      other.priority == priority &&
      other._due == _due &&
      other.estimate == estimate &&
      _listEquals(other.tags, tags) &&
      _listEquals(other.dependencies, dependencies);

  @override
  int get hashCode => Object.hash(id, title, description, status, priority,
      _due, estimate, Object.hashAll(tags), Object.hashAll(dependencies));

  @override
  String toString() => 'WebworkTodo($id "$title" ${status.wire})';

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
