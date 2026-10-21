/// The **shared todo model** (D8 §2.1/§2.2).
///
/// One field set is used by the workspace `*.todo.yaml` schema, the C3 todo
/// content type, and the DeepWork task model. The two enums below are the
/// single normative source for every todo-shaped thing in Webwork — including
/// the D11 collaboration todos and the VTODO mapping in D16 §4.2 — which is
/// why they live in `tom_webwork_core` next to [CalendarAppointment] rather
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

  /// Workspace-schema scope (wonetesta5): where the todo applies.
  WebworkTodoScope? scope;

  /// Open and answered questions (wonetesta5). An entry with no answer makes
  /// the todo `decision-needed` — see [webworkApplyDecisionRule].
  List<WebworkTodoDecision> decisions;

  /// Documents and resources the todo points at (wonetesta5).
  List<WebworkTodoReference> references;

  List<String> dependencies;

  /// Todos (or `<quest>/<todo>` pairs) that block this one (wonetesta5).
  List<String> blockedBy;

  /// Publish conditions that block this one, each `<package> >= <x.y.z>`
  /// (wonetesta5) — the form `_bin/check_todo_blocks.py` reads.
  List<String> blockedUntil;

  /// Free-form context (wonetesta5).
  String? notes;

  /// Who wrote the todo, and who completed it (wonetesta5).
  String? author;
  String? completedBy;

  DateTime? _due;
  DateTime? _created;
  DateTime? _updated;
  DateTime? _completedDate;
  DateTime? _archived;
  DateTime? _deleted;

  WebworkTodo({
    required this.id,
    required this.title,
    this.description,
    this.status = WebworkTodoStatus.notStarted,
    this.priority,
    DateTime? due,
    this.estimate,
    List<String> tags = const [],
    this.scope,
    List<WebworkTodoDecision> decisions = const [],
    List<WebworkTodoReference> references = const [],
    List<String> dependencies = const [],
    List<String> blockedBy = const [],
    List<String> blockedUntil = const [],
    this.notes,
    DateTime? created,
    DateTime? updated,
    DateTime? completedDate,
    this.author,
    this.completedBy,
    DateTime? archived,
    DateTime? deleted,
  })  : tags = List.of(tags),
        decisions = [for (final d in decisions) d.copy()],
        references = List.of(references),
        dependencies = List.of(dependencies),
        blockedBy = List.of(blockedBy),
        blockedUntil = List.of(blockedUntil),
        _due = _canonicalDue(due),
        _created = _canonicalDue(created),
        _updated = _canonicalDue(updated),
        _completedDate = _canonicalDue(completedDate),
        _archived = _canonicalDue(archived),
        _deleted = _canonicalDue(deleted) {
    if (estimate != null) _checkEstimate(estimate!);
    for (final condition in this.blockedUntil) {
      checkBlockedUntil(condition);
    }
  }

  /// Due date, always UTC midnight.
  DateTime? get due => _due;

  set due(DateTime? value) => _due = _canonicalDue(value);

  /// The workspace schema's dates (wonetesta5), date-only like [due].
  DateTime? get created => _created;
  set created(DateTime? value) => _created = _canonicalDue(value);
  DateTime? get updated => _updated;
  set updated(DateTime? value) => _updated = _canonicalDue(value);
  DateTime? get completedDate => _completedDate;
  set completedDate(DateTime? value) => _completedDate = _canonicalDue(value);
  DateTime? get archived => _archived;
  set archived(DateTime? value) => _archived = _canonicalDue(value);
  DateTime? get deleted => _deleted;
  set deleted(DateTime? value) => _deleted = _canonicalDue(value);

  /// Records that this todo was written on [on] by [author] (D8 §2.1).
  ///
  /// The one place a new todo gets its `created` date and its `author`, so
  /// every surface that makes one — a checklist row, the annotation panel,
  /// the todo-file editor, an import — writes the same two fields the same
  /// way. A null [author] (no identity is set) leaves `author` absent rather
  /// than writing a placeholder into a shared file.
  void recordCreation({required DateTime on, String? author}) {
    created = on;
    if (author != null) this.author = author;
  }

  /// Moves this todo to [next] on [on], keeping the completion facts true
  /// (D8 §2.1): entering `completed` records `completed_date` and
  /// `completed_by` ([by], left absent when null); leaving `completed` clears
  /// both, since a reopened todo was not completed. `updated` is stamped.
  /// Moving to the status it already has changes nothing.
  void changeStatus(WebworkTodoStatus next,
      {required DateTime on, String? by}) {
    if (next == status) return;
    final wasCompleted = status == WebworkTodoStatus.completed;
    status = next;
    updated = on;
    if (next == WebworkTodoStatus.completed) {
      completedDate = on;
      completedBy = by;
    } else if (wasCompleted) {
      completedDate = null;
      completedBy = null;
    }
  }

  /// True for the **done group** (D8 §2.2): `completed` and `cancelled`.
  bool get isDone =>
      status == WebworkTodoStatus.completed ||
      status == WebworkTodoStatus.cancelled;

  /// True while at least one decision has no answer.
  bool get hasOpenDecision => decisions.any((d) => d.isOpen);

  /// True when a blocker is recorded — a todo id or a publish condition.
  bool get hasBlocker => blockedBy.isNotEmpty || blockedUntil.isNotEmpty;

  /// A detached copy carrying the same id.
  ///
  /// Needed wherever a candidate value has to be evaluated or edited *without*
  /// touching the stored item: the §7.1 drop planner tests "the item as it
  /// would be" before deciding, and the D8 §3.3 write-through has to keep the
  /// pre-write value intact to serve as the edit's inverse.
  WebworkTodo copy() => WebworkTodo(
        id: id,
        title: title,
        description: description,
        status: status,
        priority: priority,
        due: _due,
        estimate: estimate,
        tags: tags,
        scope: scope?.copy(),
        decisions: decisions,
        references: references,
        dependencies: dependencies,
        blockedBy: blockedBy,
        blockedUntil: blockedUntil,
        notes: notes,
        created: _created,
        updated: _updated,
        completedDate: _completedDate,
        author: author,
        completedBy: completedBy,
        archived: _archived,
        deleted: _deleted,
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

  /// Parses a stored date field, rejecting anything that is not date-only.
  static DateTime decodeDate(Object value, {String field = 'due'}) {
    final text = value.toString();
    if (!_dateRe.hasMatch(text)) {
      throw FormatException(
          'Todo "$field" must be date-only "yyyy-MM-dd": "$text"');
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

  /// `<package> >= <x.y.z>` or `<package> > <x.y.z>` — the form
  /// `_bin/check_todo_blocks.py` reads.
  static final RegExp _blockedUntilRe = RegExp(
    r'^[a-z][a-z0-9_]*\s*>=?\s*\d+\.\d+\.\d+$',
  );

  /// Validates one `blocked_until` condition.
  static void checkBlockedUntil(String condition) {
    if (!_blockedUntilRe.hasMatch(condition.trim())) {
      throw FormatException('Todo "blocked_until" must read '
          '"<package> >= <x.y.z>": "$condition"');
    }
  }

  /// Field order is the workspace schema's (D8 §2.2 as amended by
  /// wonetesta5) so every save path yields identical YAML, and a field is
  /// written only when it holds something.
  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        if (description != null) 'description': description,
        'status': status.wire,
        if (priority != null) 'priority': priority!.wire,
        if (_due != null) 'due': encodeDate(_due!),
        if (estimate != null) 'estimate': estimate,
        if (tags.isNotEmpty) 'tags': List.of(tags),
        if (scope != null && !scope!.isEmpty) 'scope': scope!.toMap(),
        if (decisions.isNotEmpty)
          'decisions': [for (final d in decisions) d.toMap()],
        if (references.isNotEmpty)
          'references': [for (final r in references) r.toMap()],
        if (dependencies.isNotEmpty) 'dependencies': List.of(dependencies),
        if (blockedBy.isNotEmpty) 'blocked_by': List.of(blockedBy),
        if (blockedUntil.isNotEmpty) 'blocked_until': List.of(blockedUntil),
        if (notes != null) 'notes': notes,
        if (_created != null) 'created': encodeDate(_created!),
        if (_updated != null) 'updated': encodeDate(_updated!),
        if (_completedDate != null)
          'completed_date': encodeDate(_completedDate!),
        if (author != null) 'author': author,
        if (completedBy != null) 'completed_by': completedBy,
        if (_archived != null) 'archived': encodeDate(_archived!),
        if (_deleted != null) 'deleted': encodeDate(_deleted!),
      };

  /// The closed field set: exactly the workspace todo schema's properties
  /// (its `todo` definition forbids any other). The workspace script
  /// `_bin/check_todo_model.py` holds this set to the schema in both
  /// directions.
  static const Set<String> fields = {
    'id',
    'title',
    'description',
    'status',
    'priority',
    'due',
    'estimate',
    'tags',
    'scope',
    'decisions',
    'references',
    'dependencies',
    'blocked_by',
    'blocked_until',
    'notes',
    'created',
    'updated',
    'completed_date',
    'author',
    'completed_by',
    'archived',
    'deleted',
  };

  static List<String> _strings(Object? value) => [
        for (final v in (value as List? ?? const [])) v.toString(),
      ];

  static DateTime? _date(Map<dynamic, dynamic> map, String key) =>
      map[key] == null ? null : decodeDate(map[key] as Object, field: key);

  /// Parses a stored item. The unknown-field gate is what makes the swf9
  /// `text` → `title` rename **enforced rather than aliased**, and keeps the
  /// set the schema's.
  static WebworkTodo fromMap(Map<dynamic, dynamic> map) {
    for (final key in map.keys) {
      if (!fields.contains(key)) {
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
    final scope = map['scope'];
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
      due: _date(map, 'due'),
      estimate: map['estimate'] as String?,
      tags: _strings(map['tags']),
      scope: scope == null ? null : WebworkTodoScope.fromMap(scope as Map),
      decisions: [
        for (final d in (map['decisions'] as List? ?? const []))
          WebworkTodoDecision.fromMap(d as Map),
      ],
      references: [
        for (final r in (map['references'] as List? ?? const []))
          WebworkTodoReference.fromMap(r as Map),
      ],
      dependencies: _strings(map['dependencies']),
      blockedBy: _strings(map['blocked_by']),
      blockedUntil: _strings(map['blocked_until']),
      notes: map['notes'] as String?,
      created: _date(map, 'created'),
      updated: _date(map, 'updated'),
      completedDate: _date(map, 'completed_date'),
      author: map['author'] as String?,
      completedBy: map['completed_by'] as String?,
      archived: _date(map, 'archived'),
      deleted: _date(map, 'deleted'),
    );
  }

  /// Equal when the stored forms are equal — every field, in its wire form.
  @override
  bool operator ==(Object other) =>
      other is WebworkTodo && _deepEquals(other.toMap(), toMap());

  @override
  int get hashCode => Object.hash(id, title, status, _due);

  @override
  String toString() => 'WebworkTodo($id "$title" ${status.wire})';

  static bool _deepEquals(Object? a, Object? b) {
    if (a is Map && b is Map) {
      if (a.length != b.length) return false;
      for (final key in a.keys) {
        if (!b.containsKey(key) || !_deepEquals(a[key], b[key])) return false;
      }
      return true;
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_deepEquals(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }
}

/// D8 §2.1 / workspace schema: the decision rule (wonetesta5).
///
/// Applied to an edit, comparing [todo] (the edited value) with [previous]
/// (the value before it): when the edit opens a question on a todo that had
/// none open, the todo becomes `decision-needed`; when it answers or removes
/// the last open question of a `decision-needed` todo, the todo goes back to
/// `not-started`. A done todo keeps its status, and a status the user chose
/// in an edit that did not change the open questions is left alone — setting
/// `decision-needed` by hand stays possible. Returns true when it changed the
/// status. The details editor applies it before a save, so the answer and the
/// status are one undo entry.
bool webworkApplyDecisionRule(
  WebworkTodo todo, {
  required WebworkTodo previous,
}) {
  if (todo.isDone) return false;
  final wasOpen = previous.hasOpenDecision;
  final isOpen = todo.hasOpenDecision;
  if (isOpen && !wasOpen && todo.status != WebworkTodoStatus.decisionNeeded) {
    todo.status = WebworkTodoStatus.decisionNeeded;
    return true;
  }
  if (!isOpen && wasOpen && todo.status == WebworkTodoStatus.decisionNeeded) {
    todo.status = WebworkTodoStatus.notStarted;
    return true;
  }
  return false;
}

/// One open or answered question on a todo (workspace schema `decisions`).
class WebworkTodoDecision {
  WebworkTodoDecision({
    required this.summary,
    required this.decisionNeeded,
    this.decision,
  });

  /// One line naming what has to be decided.
  String summary;

  /// The full question, its context and the options.
  String decisionNeeded;

  /// The answer, or null while the question is open.
  String? decision;

  bool get isOpen => decision == null || decision!.trim().isEmpty;

  WebworkTodoDecision copy() => WebworkTodoDecision(
        summary: summary,
        decisionNeeded: decisionNeeded,
        decision: decision,
      );

  Map<String, Object?> toMap() => {
        'summary': summary,
        'decision_needed': decisionNeeded,
        if (decision != null && decision!.trim().isNotEmpty)
          'decision': decision,
      };

  static WebworkTodoDecision fromMap(Map<dynamic, dynamic> map) {
    for (final key in map.keys) {
      if (!const {'summary', 'decision_needed', 'decision'}.contains(key)) {
        throw FormatException('Unknown todo decision field: "$key"');
      }
    }
    return WebworkTodoDecision(
      summary: (map['summary'] ?? '').toString(),
      decisionNeeded: (map['decision_needed'] ?? '').toString(),
      decision: map['decision']?.toString(),
    );
  }
}

/// Where a todo applies (workspace schema `scope`).
class WebworkTodoScope {
  WebworkTodoScope({
    this.project,
    List<String> projects = const [],
    this.module,
    this.area,
    List<String> files = const [],
    this.path,
  })  : projects = List.of(projects),
        files = List.of(files);

  String? project;
  List<String> projects;
  String? module;
  String? area;
  List<String> files;
  String? path;

  bool get isEmpty =>
      project == null &&
      projects.isEmpty &&
      module == null &&
      area == null &&
      files.isEmpty &&
      path == null;

  WebworkTodoScope copy() => WebworkTodoScope(
        project: project,
        projects: projects,
        module: module,
        area: area,
        files: files,
        path: path,
      );

  Map<String, Object?> toMap() => {
        if (project != null) 'project': project,
        if (projects.isNotEmpty) 'projects': List.of(projects),
        if (module != null) 'module': module,
        if (area != null) 'area': area,
        if (files.isNotEmpty) 'files': List.of(files),
        if (path != null) 'path': path,
      };

  static WebworkTodoScope fromMap(Map<dynamic, dynamic> map) {
    for (final key in map.keys) {
      if (!const {'project', 'projects', 'module', 'area', 'files', 'path'}
          .contains(key)) {
        throw FormatException('Unknown todo scope field: "$key"');
      }
    }
    return WebworkTodoScope(
      project: map['project']?.toString(),
      projects: [for (final p in (map['projects'] as List? ?? const [])) '$p'],
      module: map['module']?.toString(),
      area: map['area']?.toString(),
      files: [for (final f in (map['files'] as List? ?? const [])) '$f'],
      path: map['path']?.toString(),
    );
  }
}

/// A document or resource a todo points at (workspace schema `references`):
/// a workspace file, a URL, or a note — at least one of the three.
class WebworkTodoReference {
  const WebworkTodoReference({
    this.type,
    this.path,
    this.url,
    this.description,
    this.lines,
  });

  final String? type;
  final String? path;
  final String? url;
  final String? description;
  final String? lines;

  Map<String, Object?> toMap() => {
        if (type != null) 'type': type,
        if (path != null) 'path': path,
        if (url != null) 'url': url,
        if (description != null) 'description': description,
        if (lines != null) 'lines': lines,
      };

  static WebworkTodoReference fromMap(Map<dynamic, dynamic> map) {
    for (final key in map.keys) {
      if (!const {'type', 'path', 'url', 'description', 'lines'}
          .contains(key)) {
        throw FormatException('Unknown todo reference field: "$key"');
      }
    }
    final reference = WebworkTodoReference(
      type: map['type']?.toString(),
      path: map['path']?.toString(),
      url: map['url']?.toString(),
      description: map['description']?.toString(),
      lines: map['lines']?.toString(),
    );
    if (reference.path == null &&
        reference.url == null &&
        reference.description == null) {
      throw const FormatException(
          'A todo reference needs a path, a url or a description');
    }
    return reference;
  }

  @override
  bool operator ==(Object other) =>
      other is WebworkTodoReference &&
      other.type == type &&
      other.path == path &&
      other.url == url &&
      other.description == description &&
      other.lines == lines;

  @override
  int get hashCode => Object.hash(type, path, url, description, lines);
}
