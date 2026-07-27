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
/// serialize identically.
enum WebworkTodoStatus {
  notStarted('not-started'),
  inProgress('in-progress'),
  blocked('blocked'),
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
/// [due] is **date-only** (D8 §2.1): it is stored as UTC midnight and any
/// time-of-day handed in is truncated, so a provider that sends a timed VTODO
/// `DUE` cannot smuggle a wall-clock into the model.
///
/// [estimate] is a **verbatim ISO-8601 duration string** (`PT2H`, `P1D`). It
/// is not parsed here: D8 keeps the authored text so a round-trip through any
/// store is byte-stable, and only the DeepWork adapter interprets it.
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
        _due = _canonicalDue(due);

  /// Due date, always UTC midnight.
  DateTime? get due => _due;

  set due(DateTime? value) => _due = _canonicalDue(value);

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
      due: due == null ? null : DateTime.parse('${due}T00:00:00Z'),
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
