/// The C4 kanban body model (D8 §5).
///
/// It lives in core rather than in the Flutter package for the reason D8 §3.3
/// already established for C3 (D-WONEPRP2-1): core owns the normative type as
/// a single source, core's own codecs read it, and the seam-S6 consumers named
/// by the spec are plain-Dart planners, not widgets. Only the *editor* needs
/// Flutter.
library;

import '../query/property_query.dart';
import 'document.dart';
import 'mutation.dart';
import 'section.dart';
import 'todo.dart';

// ── §5.3 sort keys ────────────────────────────────────────────────────────

/// Board sort keys (D8 §5.3). Absent = source order.
///
/// Direction is a **property of the key**, not a user choice: the spec fixes
/// "critical > high > medium > low" and "newest first", so a `descending`
/// flag on the body would be a second way to say something the key already
/// says — and a way to say it wrongly.
enum WebworkBoardSortKey {
  headline,
  due,
  priority,
  created,
  modified;

  /// Whether this key sorts high-to-low (§5.3).
  bool get descending => switch (this) {
        WebworkBoardSortKey.headline => false,
        WebworkBoardSortKey.due => false,
        WebworkBoardSortKey.priority => true,
        WebworkBoardSortKey.created => true,
        WebworkBoardSortKey.modified => true,
      };

  static WebworkBoardSortKey parse(String value) =>
      values.firstWhere(
        (v) => v.name == value,
        orElse: () => throw FormatException('Unknown board sort key: "$value"'),
      );
}

// ── §5.2 `due` keywords ───────────────────────────────────────────────────

/// The relative `due` windows of the grammar (D8 §5.2).
enum WebworkDueKeyword {
  overdue('overdue'),
  today('today'),
  thisWeek('this-week'),
  thisMonth('this-month'),
  none('none');

  const WebworkDueKeyword(this.wire);

  final String wire;

  static WebworkDueKeyword parse(String value) =>
      values.firstWhere(
        (v) => v.wire == value,
        orElse: () => throw FormatException('Unknown due keyword: "$value"'),
      );
}

// ── §5.4 anchor references ────────────────────────────────────────────────

/// A manual column's `order` entry: `#<section-uuid>[!<item-uuid>]` (§5.4).
///
/// Fragment-only by construction — a board projects over its own document's
/// resolved tree, where section UUIDs are unique, so a locator would name a
/// scope the board does not have.
class WebworkCardAnchor {
  final String sectionId;

  /// Pins an individual todo item; null pins the whole section.
  ///
  /// The `!` qualifier mirrors D7's `!A1` cell suffix and encodes the D2 §4.1
  /// `(sectionId, blockId?)` anchor in reference syntax.
  final String? itemId;

  const WebworkCardAnchor({required this.sectionId, this.itemId});

  bool get isItem => itemId != null;

  String encode() => '#$sectionId${itemId == null ? '' : '!$itemId'}';

  static WebworkCardAnchor parse(String reference) {
    if (!reference.startsWith('#')) {
      throw FormatException(
        'A board anchor must be fragment-only and start with "#": "$reference"',
      );
    }
    final body = reference.substring(1);
    if (body.isEmpty) {
      throw FormatException('Board anchor has an empty section id: '
          '"$reference"');
    }
    final bang = body.indexOf('!');
    if (bang < 0) return WebworkCardAnchor(sectionId: body);
    final sectionId = body.substring(0, bang);
    final itemId = body.substring(bang + 1);
    if (sectionId.isEmpty || itemId.isEmpty) {
      throw FormatException('Board anchor has an empty id part: "$reference"');
    }
    return WebworkCardAnchor(sectionId: sectionId, itemId: itemId);
  }

  @override
  bool operator ==(Object other) =>
      other is WebworkCardAnchor &&
      other.sectionId == sectionId &&
      other.itemId == itemId;

  @override
  int get hashCode => Object.hash(sectionId, itemId);

  @override
  String toString() => encode();
}

// ── §5.2 `match:` conditions ──────────────────────────────────────────────

/// One `match:` object — the verbatim facet set (D8 §5.2).
///
/// It stores the facets **as written** so §5.1 can re-encode them byte-for-byte,
/// and lowers to a [WebworkPropertyQuery] for evaluation. The lowered form is
/// derived, memo-free, and never persisted.
class WebworkMatchCondition {
  /// The property keys the lowered query uses. Public because the projection
  /// builds lookups against them, and a lookup that guessed a key name would
  /// fail silently (an unknown key reads as unset, which reads as "no match").
  static const keyType = 'type';
  static const keyCategory = 'category';
  static const keyStatus = 'status';
  static const keyPriority = 'priority';
  static const keyDue = 'due';

  /// D19 §3.3's item facet: the todo items whose `tags` include a listed
  /// value. It lowers onto the todo's own `tags` property, so the evaluator,
  /// the todo index and the drop planner need no name of their own for it.
  static const keyTag = 'tag';

  /// §5.1 fixed facet order, with D19's `tag` last.
  static const _facetOrder = [
    keyType,
    keyCategory,
    keyStatus,
    keyPriority,
    keyDue,
    keyTag,
  ];

  final List<WebworkSectionType> types;
  final List<String> categories;
  final List<WebworkTodoStatus> statuses;
  final List<WebworkTodoPriority> priorities;

  /// The keyword form of `due`. Mutually exclusive with [dueFrom]/[dueTo].
  final WebworkDueKeyword? dueKeyword;
  final DateTime? dueFrom;
  final DateTime? dueTo;

  /// D19's `tag` facet: any of these in the item's `tags`.
  final List<String> tags;

  const WebworkMatchCondition({
    this.types = const [],
    this.categories = const [],
    this.statuses = const [],
    this.priorities = const [],
    this.dueKeyword,
    this.dueFrom,
    this.dueTo,
    this.tags = const [],
  });

  /// Whether this condition names an item facet, which is what makes a column
  /// an **item-card** column (§6.2).
  bool get hasItemFacets =>
      statuses.isNotEmpty ||
      priorities.isNotEmpty ||
      dueKeyword != null ||
      dueFrom != null ||
      dueTo != null ||
      tags.isNotEmpty;

  bool get isEmpty =>
      types.isEmpty &&
      categories.isEmpty &&
      !hasItemFacets;

  /// The canonical mapping, facets in §5.1 order.
  ///
  /// A single-element facet re-emits as a scalar so `{type: todo}` does not
  /// grow into `{type: [todo]}` across a load/save cycle.
  Map<String, Object?> toMap() {
    final map = <String, Object?>{};
    if (types.isNotEmpty) {
      map[keyType] = _collapse(types.map((t) => t.name).toList());
    }
    if (categories.isNotEmpty) {
      map[keyCategory] = _collapse(categories);
    }
    if (statuses.isNotEmpty) {
      map[keyStatus] = _collapse(statuses.map((s) => s.wire).toList());
    }
    if (priorities.isNotEmpty) {
      map[keyPriority] = _collapse(priorities.map((p) => p.wire).toList());
    }
    if (dueKeyword != null) {
      map[keyDue] = dueKeyword!.wire;
    } else if (dueFrom != null || dueTo != null) {
      map[keyDue] = {
        if (dueFrom != null) 'from': WebworkTodo.encodeDate(dueFrom!),
        if (dueTo != null) 'to': WebworkTodo.encodeDate(dueTo!),
      };
    }
    if (tags.isNotEmpty) map[keyTag] = _collapse(tags);
    return map;
  }

  static Object _collapse(List<String> values) =>
      values.length == 1 ? values.single : values;

  static WebworkMatchCondition fromMap(Map<dynamic, dynamic> map) {
    for (final key in map.keys) {
      if (!_facetOrder.contains(key)) {
        throw FormatException(
          'Unknown board match facet: "$key". The facets are '
          '${_facetOrder.join(", ")}.',
        );
      }
    }

    WebworkDueKeyword? dueKeyword;
    DateTime? dueFrom;
    DateTime? dueTo;
    final due = map[keyDue];
    if (due is String) {
      dueKeyword = WebworkDueKeyword.parse(due);
    } else if (due is Map) {
      for (final key in due.keys) {
        if (key != 'from' && key != 'to') {
          throw FormatException('Unknown due window key: "$key"');
        }
      }
      if (due['from'] != null) dueFrom = WebworkTodo.decodeDate(due['from']!);
      if (due['to'] != null) dueTo = WebworkTodo.decodeDate(due['to']!);
      if (dueFrom == null && dueTo == null) {
        throw const FormatException(
          'A due window must set at least one of "from" / "to"',
        );
      }
    } else if (due != null) {
      throw FormatException('due must be a keyword or a {from,to} object, '
          'got: $due');
    }

    return WebworkMatchCondition(
      types: _list(keyType, map[keyType]).map(WebworkSectionType.parse).toList(),
      categories: _list(keyCategory, map[keyCategory]),
      statuses: _list(keyStatus, map[keyStatus])
          .map(WebworkTodoStatus.fromWire)
          .toList(),
      priorities: _list(keyPriority, map[keyPriority])
          .map(WebworkTodoPriority.fromWire)
          .toList(),
      dueKeyword: dueKeyword,
      dueFrom: dueFrom,
      dueTo: dueTo,
      tags: _list(keyTag, map[keyTag]),
    );
  }

  /// A facet's value: one scalar, or a list of scalars (§5.2).
  ///
  /// Anything else is **refused**, never stringified. A mapping or a nested
  /// list is the shape of a boolean operator (`{not: x}`, `{any: [...]}`),
  /// which the grammar does not have; reading it as text made
  /// `category: {not: draft}` a condition on a category literally named
  /// `{not: draft}` — a column that silently matched nothing and survived a
  /// save as if it meant something.
  static List<String> _list(String facet, Object? value) {
    if (value == null) return const [];
    final values = value is List ? value : [value];
    return [
      for (final v in values)
        if (v is Map || v is List)
          throw FormatException(
            'Board match facet "$facet" takes a value or a list of values; '
            'a nested condition such as {not: …} or {any: […]} is not part of '
            'the grammar (D8 §5.2): got $value',
          )
        else
          v.toString(),
    ];
  }

  /// Lowers this condition to the seam-S6 evaluator's terms.
  ///
  /// Derived and never persisted — [toMap] remains the stored form. Relative
  /// `due` windows resolve against [today], which is why boards re-project on
  /// render rather than materializing a window into the body.
  WebworkPropertyQuery lower({required DateTime today}) {
    final terms = <WebworkQueryTerm>[];

    if (types.isNotEmpty) {
      terms.add(WebworkQueryTerm(
        keyType,
        WebworkAnyOf(types.map((t) => t.name).toList()),
      ));
    }
    if (categories.isNotEmpty) {
      terms.add(WebworkQueryTerm(
        keyCategory,
        WebworkAnyOf(categories, hierarchical: true),
      ));
    }
    if (statuses.isNotEmpty) {
      terms.add(WebworkQueryTerm(
        keyStatus,
        WebworkAnyOf(statuses.map((s) => s.wire).toList()),
      ));
    }
    if (priorities.isNotEmpty) {
      terms.add(WebworkQueryTerm(
        keyPriority,
        WebworkAnyOf(priorities.map((p) => p.wire).toList()),
      ));
    }

    if (tags.isNotEmpty) {
      terms.add(WebworkQueryTerm(webworkTodoTagsProperty, WebworkAnyOf(tags)));
    }

    final day = DateTime.utc(today.year, today.month, today.day);
    switch (dueKeyword) {
      case null:
        if (dueFrom != null || dueTo != null) {
          terms.add(WebworkQueryTerm(
            keyDue,
            WebworkDateWindow(from: dueFrom, to: dueTo),
          ));
        }
      case WebworkDueKeyword.none:
        terms.add(const WebworkQueryTerm(keyDue, WebworkUnset()));
      case WebworkDueKeyword.overdue:
        terms.add(WebworkQueryTerm(
          keyDue,
          WebworkDateWindow(to: day.subtract(const Duration(days: 1))),
        ));
        // "…on items not in the done group" (§5.2). The grammar owns no
        // negation and needs none: the open statuses are a closed set, so the
        // exclusion is a positive term.
        terms.add(WebworkQueryTerm(
          keyStatus,
          WebworkAnyOf([
            for (final s in WebworkTodoStatus.values)
              if (!_isDone(s)) s.wire,
          ]),
        ));
      case WebworkDueKeyword.today:
        terms.add(WebworkQueryTerm(keyDue, WebworkDateWindow(from: day, to: day)));
      case WebworkDueKeyword.thisWeek:
        // ISO weeks, Monday-start.
        final monday = day.subtract(Duration(days: day.weekday - 1));
        terms.add(WebworkQueryTerm(
          keyDue,
          WebworkDateWindow(from: monday, to: monday.add(const Duration(days: 6))),
        ));
      case WebworkDueKeyword.thisMonth:
        final first = DateTime.utc(day.year, day.month, 1);
        final last = DateTime.utc(day.year, day.month + 1, 1)
            .subtract(const Duration(days: 1));
        terms.add(WebworkQueryTerm(keyDue, WebworkDateWindow(from: first, to: last)));
    }

    return WebworkPropertyQuery(terms);
  }

  static bool _isDone(WebworkTodoStatus status) =>
      status == WebworkTodoStatus.completed ||
      status == WebworkTodoStatus.cancelled;
}

// ── §5.1 columns and board ────────────────────────────────────────────────

/// One board column (D8 §5.1) — either a **condition** column or a **manual**
/// one, never both and never neither.
///
/// The invariant is carried by the two constructors rather than by a validate()
/// call: a column with both a `match` and an `order` is not a column in a bad
/// state, it is a thing the format has no meaning for.
class WebworkBoardColumn {
  /// Display-only and renameable — columns have **no stable id**, which is
  /// why kanban carries no block-level annotation anchors (§5.1).
  String name;

  /// Non-null exactly for condition columns.
  WebworkMatchCondition? match;

  /// Per-column sort override. Meaningful only on condition columns.
  WebworkBoardSortKey? sort;

  /// Anchor references, in display order. Populated only on manual columns.
  List<WebworkCardAnchor> order;

  /// D19 §3.1: the target date that makes a manual column a **milestone**.
  /// Null on every condition column and on a plain manual one.
  WebworkMilestone? milestone;

  WebworkBoardColumn.condition({
    required this.name,
    required WebworkMatchCondition this.match,
    this.sort,
  })  : order = [],
        milestone = null;

  WebworkBoardColumn.manual({
    required this.name,
    List<WebworkCardAnchor>? order,
    this.milestone,
  })  : match = null,
        sort = null,
        order = order ?? [];

  bool get manual => match == null;

  /// Whether this column is a D19 milestone — exactly "carries a `milestone`
  /// block". Its identity is the column on its board; there is no milestone id.
  bool get isMilestone => milestone != null;

  /// The canonical mapping, keys in §5.1 order as D19 §3.1 extends it
  /// (`name, match, manual, milestone, sort, order`).
  Map<String, Object?> toMap() => {
        'name': name,
        if (match != null) 'match': match!.toMap(),
        if (manual) 'manual': true,
        if (milestone != null) 'milestone': milestone!.toMap(),
        if (sort != null) 'sort': sort!.name,
        if (manual) 'order': order.map((a) => a.encode()).toList(),
      };

  static const _keyOrder = [
    'name',
    'match',
    'manual',
    'milestone',
    'sort',
    'order',
  ];

  static WebworkBoardColumn fromMap(Map<dynamic, dynamic> map) {
    for (final key in map.keys) {
      if (!_keyOrder.contains(key)) {
        throw FormatException(
          'Unknown board column key: "$key". The keys are '
          '${_keyOrder.join(", ")}.',
        );
      }
    }

    final name = map['name'];
    if (name is! String || name.isEmpty) {
      throw const FormatException('A board column requires a non-empty "name"');
    }

    final hasMatch = map.containsKey('match');
    final isManual = map['manual'] == true;
    if (hasMatch == isManual) {
      throw FormatException(
        'Board column "$name" must have exactly one of "match" or '
        '"manual: true".',
      );
    }

    if (isManual) {
      if (map.containsKey('sort')) {
        throw FormatException(
          'Board column "$name" is manual; "sort" is not meaningful on a '
          'manual column — its "order" list is the order.',
        );
      }
      final rawOrder = map['order'];
      if (rawOrder != null && rawOrder is! List) {
        throw FormatException('Board column "$name": "order" must be a list');
      }
      final rawMilestone = map['milestone'];
      if (rawMilestone != null && rawMilestone is! Map) {
        throw FormatException(
            'Board column "$name": "milestone" must be a mapping');
      }
      return WebworkBoardColumn.manual(
        name: name,
        milestone: rawMilestone == null
            ? null
            : WebworkMilestone.fromMap(rawMilestone as Map, column: name),
        order: [
          for (final entry in (rawOrder as List? ?? const []))
            WebworkCardAnchor.parse(entry.toString()),
        ],
      );
    }

    if (map.containsKey('milestone')) {
      throw FormatException(
        'Board column "$name" is a condition column; a milestone is a manual '
        'column, because its large todos are an explicit sequence, not a '
        'query (D19 §3.1).',
      );
    }
    final rawMatch = map['match'];
    if (rawMatch is! Map) {
      throw FormatException('Board column "$name": "match" must be a mapping');
    }
    return WebworkBoardColumn.condition(
      name: name,
      match: WebworkMatchCondition.fromMap(rawMatch),
      sort: map['sort'] == null
          ? null
          : WebworkBoardSortKey.parse(map['sort'].toString()),
    );
  }
}

/// D19 §3.1's `milestone` block: a required, date-only target.
///
/// Only the shape lives here. What a milestone *means* — the computed and
/// actual dates, at-risk, progress — is D19's planning layer, read from this
/// block and never written into it.
class WebworkMilestone {
  /// The target day, at UTC midnight.
  final DateTime target;

  WebworkMilestone({required DateTime target})
      : target = DateTime.utc(target.year, target.month, target.day);

  Map<String, Object?> toMap() => {'target': WebworkTodo.encodeDate(target)};

  static WebworkMilestone fromMap(Map<dynamic, dynamic> map,
      {required String column}) {
    for (final key in map.keys) {
      if (key != 'target') {
        throw FormatException(
            'Board column "$column": unknown milestone key "$key"');
      }
    }
    final target = map['target'];
    if (target == null) {
      throw FormatException(
          'Board column "$column": a milestone requires a "target" date');
    }
    return WebworkMilestone(target: WebworkTodo.decodeDate(target));
  }

  @override
  bool operator ==(Object other) =>
      other is WebworkMilestone && other.target == target;

  @override
  int get hashCode => target.hashCode;
}

/// A kanban section body: an optional default sort plus the ordered columns.
class WebworkBoard {
  /// Board-default sort key; a column's own `sort` overrides it.
  WebworkBoardSortKey? sort;

  /// Column list order = display order, left to right.
  List<WebworkBoardColumn> columns;

  WebworkBoard({this.sort, List<WebworkBoardColumn>? columns})
      : columns = columns ?? [];

  /// The index of the manual column [anchor] is pinned in, or null.
  ///
  /// At most one: §5.4 makes "a reference appears in at most one manual column"
  /// a model invariant, which the codec enforces on read and write.
  int? manualColumnOf(WebworkCardAnchor anchor) {
    for (var i = 0; i < columns.length; i++) {
      if (columns[i].manual && columns[i].order.contains(anchor)) return i;
    }
    return null;
  }

  /// Pins [anchor] into the manual column at [column], at position [at] of its
  /// `order` (null appends) — **moving** it there from wherever it was pinned.
  ///
  /// A move, not an insert, because of the §5.4 invariant: an anchor already
  /// in another manual column leaves it, and one already in this column is
  /// re-positioned rather than duplicated. One body write, so the caller's
  /// single board store is one undo entry for both halves.
  void pin(WebworkCardAnchor anchor, {required int column, int? at}) {
    final target = columns[column];
    if (!target.manual) {
      throw ArgumentError.value(column, 'column',
          'Column "${target.name}" is a condition column; only a manual column '
          'pins a card');
    }
    var index = at ?? target.order.length;
    final existing = target.order.indexOf(anchor);
    if (existing >= 0 && existing < index) index -= 1;
    for (final c in columns) {
      if (c.manual) c.order.remove(anchor);
    }
    target.order.insert(index.clamp(0, target.order.length), anchor);
  }

  /// Throws when an anchor appears more than once across the manual columns
  /// (§5.4) — in two columns, or twice in one.
  void checkAnchorsUnique() {
    final seen = <WebworkCardAnchor, String>{};
    for (final column in columns) {
      if (!column.manual) continue;
      for (final anchor in column.order) {
        final first = seen[anchor];
        if (first != null) {
          throw FormatException(
            'Board anchor ${anchor.encode()} is pinned in '
            '${first == column.name ? 'column "$first" twice' : 'both "$first" and "${column.name}"'}; '
            'a reference may appear in at most one manual column (D8 §5.4).',
          );
        }
        seen[anchor] = column.name;
      }
    }
  }
}

/// Reads and writes the C4 body (D8 §5.1).
class WebworkBoardCodec {
  const WebworkBoardCodec();

  static const _keyOrder = ['sort', 'columns'];

  WebworkBoard boardFromContent(Map<String, Object?> content) {
    for (final key in content.keys) {
      if (!_keyOrder.contains(key)) {
        throw FormatException(
          'Unknown kanban body key: "$key". Wave 1 accepts '
          '${_keyOrder.join(", ")}.',
        );
      }
    }
    final rawColumns = content['columns'];
    if (rawColumns != null && rawColumns is! List) {
      throw const FormatException('kanban "columns" must be a list');
    }
    return WebworkBoard(
      sort: content['sort'] == null
          ? null
          : WebworkBoardSortKey.parse(content['sort'].toString()),
      columns: [
        for (final column in (rawColumns as List? ?? const []))
          WebworkBoardColumn.fromMap(column as Map),
      ],
    )..checkAnchorsUnique();
  }

  WebworkBoard boardFromSection(WebworkSection section) {
    if (section.type != WebworkSectionType.kanban) {
      throw StateError(
        'Section ${section.id} is a ${section.type.name} section, not a kanban '
        'board.',
      );
    }
    return boardFromContent(section.content);
  }

  /// The body for [board]. Refuses a board that pins one anchor twice (§5.4),
  /// so the invariant holds on the write as well as on the read.
  Map<String, Object?> contentFromBoard(WebworkBoard board) {
    board.checkAnchorsUnique();
    return {
      if (board.sort != null) 'sort': board.sort!.name,
      'columns': board.columns.map((c) => c.toMap()).toList(),
    };
  }

  /// Replaces [section]'s body with [board]'s, through the D2 §2.3 mutation
  /// API. Returns the inverse, or null when the body was already this.
  WebworkSectionEdit? storeBoardInSection(
    WebworkSection section,
    WebworkBoard board, {
    String label = 'Edit board',
  }) {
    if (section.type != WebworkSectionType.kanban) {
      throw StateError(
        'Cannot store a board in ${section.id}: it is a ${section.type.name} '
        'section.',
      );
    }
    return webworkWriteContent(section, contentFromBoard(board), label: label);
  }
}
