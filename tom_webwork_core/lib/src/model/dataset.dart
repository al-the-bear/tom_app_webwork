/// The wave-1 **reading** surface of a D25 dataset body, and its D5 §7
/// projection.
///
/// D25 itself is wave 2: `WebworkDatasetIndex`, the query language, relations,
/// rollups and the record-scope formula evaluator are all `wtwoprp23`–`wtwoprp28`.
/// What exists in wave 1 is narrower and already load-bearing — the D1
/// serializer canonicalizes a dataset body (D25 §10.2 key order, computed
/// properties withheld) and preserves what it does not understand, so a wave-1
/// build already **reads, re-saves and round-trips** a dataset written by a
/// later one.
///
/// This file adds the other half of that: **a dataset a build can store is a
/// dataset it can render.** A body carrying `records` has its whole table in
/// the section — schema for the columns, rows for the cells — and needs no
/// index, no evaluator and no query to print. A §2.3 *section-backed* dataset
/// does not: its rows are materialized from the live tree by an index this
/// build has no part of, and a projection that rendered an empty table for one
/// would be asserting "no rows" about a dataset that has them.
///
/// So the split here is not "wave 1 vs wave 2" — it is **stored vs computed**,
/// which is D25 §3.1's own line, and it is the line the projection reports
/// across rather than guesses at.
library;

import '../serialize/plain_text_emitter.dart';
import '../serialize/section_projection.dart';
import '../serialize/serialized_block.dart';
import '../yaml/canonical_order.dart';
import 'ref.dart';
import 'section.dart';

/// The D25 §3.1 property types.
///
/// An enum rather than a string comparison because the one question the
/// projection asks of a property — is its value *stored*? — is a fact about the
/// type, and §3.1 answers it in a table. A `type:` this build does not know
/// parses to null and is treated as stored: the record carries a value for it,
/// and rendering a value we were given is never the wrong answer.
enum WebworkDatasetPropertyKind {
  text,
  number,
  date,
  select,
  multiSelect,
  relation,

  /// §3.1: computed from `expr:` (§7). **Never persisted.**
  formula,

  /// §3.1: computed from `via:`/`prop:`/`agg:` (§6). **Never persisted.**
  rollup;

  /// Whether a record carries this property's value at all.
  bool get isStored =>
      this != WebworkDatasetPropertyKind.formula &&
      this != WebworkDatasetPropertyKind.rollup;

  /// The kind [name] denotes, or null when this build does not know it.
  static WebworkDatasetPropertyKind? tryParse(String? name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

/// One entry of a dataset's `schema` list (D25 §2.1).
class WebworkDatasetProperty {
  final String name;

  /// Null when the body names a `type:` this build does not know.
  final WebworkDatasetPropertyKind? kind;

  /// The entry as stored, so nothing is lost by reading it through this view.
  final Map<String, Object?> raw;

  const WebworkDatasetProperty({
    required this.name,
    required this.kind,
    required this.raw,
  });

  /// Computed properties are absent from every record (§3.1), so a build with
  /// no evaluator has nothing to put in the column.
  bool get isComputed => kind != null && !kind!.isStored;

  /// A property definition's keys in their declared order (D25 §10.2, D1 §3.4
  /// rule 1): identity (`name`, `type`), then the per-type keys in the order
  /// §3.1/§3.2/§6/§7 introduce them. A key not listed sorts after them by code
  /// point, so a later format's key is preserved without its position
  /// depending on the writer.
  static const keyOrder = [
    'name',
    'type',
    'options',
    'source',
    'target',
    'single',
    'via',
    'prop',
    'agg',
    'expr',
  ];

  /// [raw] — one entry of a `schema` list — in [keyOrder]. The one ordering
  /// the section codec writes and [toMap] answers.
  static Map<String, Object?> canonicalMap(Map<Object?, Object?> raw) =>
      webworkOrderedMapping(raw, keyOrder);

  /// The definition as it serializes.
  Map<String, Object?> toMap() => canonicalMap(raw);
}

/// The D25 §8.2 renderer set.
enum WebworkDatasetRenderer {
  table,
  board,
  calendar,
  gallery,
  list,
  timeline,
  form,
  chart;

  /// The renderer [name] denotes, or null when this build does not know it.
  static WebworkDatasetRenderer? tryParse(String? name) {
    for (final renderer in values) {
      if (renderer.name == name) return renderer;
    }
    return null;
  }
}

/// A saved view descriptor (D25 §8.3): `{id, name, renderer, filter?, sort?,
/// groupBy?}` over one dataset — pure configuration, no computed data, no
/// storage of its own.
///
/// Wave 1 reads and writes the descriptor and does nothing else with it: no
/// renderer draws one and no index evaluates its `filter`. The model exists
/// so the canonical form has one owner — the D1 §3.4 order the section codec
/// writes is [canonicalMap], the same function [toMap] answers, so a
/// descriptor built here and one canonicalized from a body are byte-identical.
class WebworkDatasetView {
  /// The view's UUID (§8.3, same UUID space as sections — D-D25-2).
  final String id;
  final String name;

  /// The renderer as written — kept as a string, so a renderer a later build
  /// adds survives this one. [rendererKind] is the typed reading.
  final String renderer;

  /// The §4.1 `match:` condition, or null for every record.
  final Map<String, Object?>? filter;

  /// The §4.2 sort keys, each `{key, asc?}`, or null for source order.
  final List<Map<String, Object?>>? sort;

  /// The grouping property of a `board` or `chart` view.
  final String? groupBy;

  /// Keys this build does not know, preserved verbatim (D1 §3.4 woneprp9).
  final Map<String, Object?> extra;

  const WebworkDatasetView({
    required this.id,
    required this.name,
    required this.renderer,
    this.filter,
    this.sort,
    this.groupBy,
    this.extra = const {},
  });

  /// The descriptor keys in their D25 §8.3 order.
  static const keyOrder = ['id', 'name', 'renderer', 'filter', 'sort', 'groupBy'];

  /// A sort entry's keys (§4.2).
  static const sortKeyOrder = ['key', 'asc'];

  /// The typed renderer, or null when this build does not know it.
  WebworkDatasetRenderer? get rendererKind =>
      WebworkDatasetRenderer.tryParse(renderer);

  /// [raw] — one entry of a `views` list — in canonical order: [keyOrder],
  /// then unknown keys by code point; the `filter` mapping sorted by code
  /// point (an open `match:` vocabulary, as a kanban column's is); each `sort`
  /// entry in [sortKeyOrder]. Total: a value of the wrong shape passes
  /// through untouched.
  static Map<String, Object?> canonicalMap(Map<Object?, Object?> raw) =>
      webworkOrderedMapping(
        raw,
        keyOrder,
        nested: {
          'filter': (value) => value is Map<Object?, Object?>
              ? webworkOrderedMapping(value, const [])
              : value,
          'sort': (value) => value is! List
              ? value
              : [
                  for (final entry in value)
                    if (entry is Map<Object?, Object?>)
                      webworkOrderedMapping(entry, sortKeyOrder)
                    else
                      entry,
                ],
        },
      );

  /// Reads one `views` entry, or null when it lacks the three keys §8.3 does
  /// not mark optional (`id`, `name`, `renderer`) or holds one of the wrong
  /// shape. The id comes back in canonical lower case (D1 §2.3).
  static WebworkDatasetView? fromMap(Map<Object?, Object?> raw) {
    final map = canonicalMap(raw);
    final id = map['id'];
    final name = map['name'];
    final renderer = map['renderer'];
    final filter = map['filter'];
    final sort = map['sort'];
    final groupBy = map['groupBy'];
    if (id is! String || !webworkIsUuid(id)) return null;
    if (name is! String || renderer is! String) return null;
    if (filter != null && filter is! Map) return null;
    if (sort != null && (sort is! List || sort.any((e) => e is! Map))) {
      return null;
    }
    if (groupBy != null && groupBy is! String) return null;
    return WebworkDatasetView(
      id: webworkCanonicalSectionId(id),
      name: name,
      renderer: renderer,
      filter: (filter as Map?)?.cast<String, Object?>(),
      sort: sort == null
          ? null
          : [
              for (final entry in sort as List)
                (entry as Map).cast<String, Object?>(),
            ],
      groupBy: groupBy as String?,
      extra: {
        for (final entry in map.entries)
          if (!keyOrder.contains(entry.key)) entry.key: entry.value,
      },
    );
  }

  /// The descriptor as it serializes — [canonicalMap] of its fields.
  Map<String, Object?> toMap() => canonicalMap({
        ...extra,
        'id': id,
        'name': name,
        'renderer': renderer,
        if (filter != null) 'filter': filter,
        if (sort != null) 'sort': sort,
        if (groupBy != null) 'groupBy': groupBy,
      });
}

/// One lightweight row (D25 §2.2 case 2).
class WebworkDatasetRecord {
  /// The record's UUID — identity, not data, which is why it is not a column.
  final String id;
  final Map<String, Object?> values;

  const WebworkDatasetRecord({required this.id, required this.values});
}

/// A record the reader refused, and why (D25 §2.2).
class WebworkRefusedDatasetRecord {
  /// The row as stored. It stays in the section's body — the refusal is the
  /// reader's, and the body is preserved on save like any other key.
  final Map<String, Object?> raw;
  final String reason;

  const WebworkRefusedDatasetRecord({required this.raw, required this.reason});
}

/// A dataset body as wave 1 can read it.
class WebworkDataset {
  final List<WebworkDatasetProperty> schema;

  /// The rows whose `id` is a UUID, ids in canonical lower case, in stored
  /// order.
  final List<WebworkDatasetRecord> records;

  /// Rows whose `id` is missing or not a UUID. D25 §2.2 makes record identity
  /// always a UUID — a row without one cannot be addressed by `#<uuid>`, so no
  /// relation, annotation or reference can name it, and reading it as a
  /// record would hand out an identity the format does not grant.
  final List<WebworkRefusedDatasetRecord> refusedRecords;

  /// The saved view descriptors (§8.3) that read; an entry missing `id`,
  /// `name` or `renderer` is not one.
  final List<WebworkDatasetView> views;

  /// §2.3: the body declares a `source` query instead of inline rows.
  final bool sectionBacked;

  /// False when `schema` is missing or is not a list of property maps. D25 §2.1
  /// says a dataset MUST carry one, so a body without it is malformed — and is
  /// reported rather than rendered as an empty table, for the same reason a
  /// section-backed one is.
  final bool wellFormed;

  const WebworkDataset({
    required this.schema,
    required this.records,
    this.refusedRecords = const [],
    this.views = const [],
    required this.sectionBacked,
    required this.wellFormed,
  });

  /// Reads [content] — the raw `content` map of a `dataset` section.
  ///
  /// Total and lenient in the same way the D1 canonicalizer is: anything whose
  /// shape does not match §2.1 leaves [wellFormed] false rather than throwing.
  /// A build that refused to *read* a malformed dataset would also refuse to
  /// print the document containing it.
  factory WebworkDataset.fromContent(Map<String, Object?> content) {
    final rawSchema = content['schema'];
    final sectionBacked = content['source'] != null;
    if (rawSchema is! List) {
      return WebworkDataset(
        schema: const [],
        records: const [],
        sectionBacked: sectionBacked,
        wellFormed: false,
      );
    }

    final schema = <WebworkDatasetProperty>[];
    for (final entry in rawSchema) {
      if (entry is! Map) continue;
      final map = entry.map((key, value) => MapEntry('$key', value));
      final name = map['name'];
      if (name is! String || name.isEmpty) continue;
      schema.add(WebworkDatasetProperty(
        name: name,
        kind: WebworkDatasetPropertyKind.tryParse(map['type'] as String?),
        raw: map,
      ));
    }

    final rawRecords = content['records'];
    final records = <WebworkDatasetRecord>[];
    final refused = <WebworkRefusedDatasetRecord>[];
    if (rawRecords is List) {
      for (final entry in rawRecords) {
        if (entry is! Map) continue;
        final map = entry.map((key, value) => MapEntry('$key', value));
        final id = map['id'];
        if (id is! String || !webworkIsUuid(id)) {
          refused.add(WebworkRefusedDatasetRecord(
            raw: map,
            reason: id == null
                ? 'the record has no id'
                : 'the record id "$id" is not a UUID',
          ));
          continue;
        }
        map.remove('id');
        records.add(WebworkDatasetRecord(
          id: webworkCanonicalSectionId(id),
          values: map,
        ));
      }
    }

    final rawViews = content['views'];
    return WebworkDataset(
      schema: schema,
      records: records,
      refusedRecords: refused,
      views: [
        if (rawViews is List)
          for (final entry in rawViews)
            if (entry is Map<Object?, Object?>)
              ?WebworkDatasetView.fromMap(entry),
      ],
      sectionBacked: sectionBacked,
      wellFormed: true,
    );
  }

  /// Reads a `dataset` section's body.
  factory WebworkDataset.fromSection(WebworkSection section) =>
      WebworkDataset.fromContent(section.content);

  /// The properties whose values a record actually carries.
  List<WebworkDatasetProperty> get storedProperties =>
      [for (final property in schema) if (!property.isComputed) property];

  /// The properties §3.1 recomputes on every load.
  List<WebworkDatasetProperty> get computedProperties =>
      [for (final property in schema) if (property.isComputed) property];

  /// The record [id] names, or null. [id] is compared in canonical case.
  WebworkDatasetRecord? recordById(String id) {
    final canonical = webworkCanonicalSectionId(id);
    for (final record in records) {
      if (record.id == canonical) return record;
    }
    return null;
  }
}

/// What a `#<uuid>` naming a **record** resolves to (D25 §2.2): the dataset
/// section that stores it, and the record.
///
/// Answered by `WebworkDocument.resolveRecordRef`, beside `resolveRef` and not
/// through it: `resolveRef` is the section path every walk, embed and render
/// takes, and a record is not a section — a record id placed in a child slot
/// stays unresolved there, as it always was. Record and section ids share one
/// UUID space (D-D25-2), so the two answers are disjoint by identity.
class WebworkRecordRef {
  /// The reference that was resolved.
  final WebworkRef ref;

  /// The `dataset` section whose `records` hold the record.
  final WebworkSection section;

  final WebworkDatasetRecord record;

  const WebworkRecordRef({
    required this.ref,
    required this.section,
    required this.record,
  });

  @override
  String toString() => 'WebworkRecordRef(${ref.encode()} in ${section.id})';
}

/// The record [recordId] names among [sections]' stored rows, as a
/// [WebworkRecordRef] for [ref], or null.
///
/// Only a stored (lightweight-row) record answers: a §2.3 section-backed
/// record *is* a section, and its id resolves through `resolveRef`.
WebworkRecordRef? webworkFindRecord(
  Iterable<WebworkSection> sections,
  WebworkRef ref,
) {
  for (final section in sections) {
    if (section.type != WebworkSectionType.dataset) continue;
    final record =
        WebworkDataset.fromSection(section).recordById(ref.sectionId);
    if (record != null) {
      return WebworkRecordRef(ref: ref, section: section, record: record);
    }
  }
  return null;
}

/// The D25 dataset's D5 §7 projection: **its stored rows as a table**.
///
/// The same shape the spreadsheet projection emits — one [WebworkTableBlock]
/// with a header row — because §8.2's `table` renderer is a property-keyed
/// spreadsheet and a flattened dataset is a flattened table. It is bound into
/// the §7 registry beside the type it renders, per the woneprpb7 rule that the
/// visitor owns no per-type formatting.
class WebworkDatasetCodec {
  const WebworkDatasetCodec();

  /// The columns, in order: the schema's **stored** properties, then any record
  /// key no property names, sorted by code point.
  ///
  /// The trailing group is D1 §3.4's own rule for an open key set, applied for
  /// its own reason: a reader that does not know a key must still preserve it,
  /// and a *print* that dropped it would be a preserved key nobody can see.
  /// Insertion order is deliberately not used — the bytes of a canonical body
  /// do not depend on the order a writer happened to learn a key, and neither
  /// should the columns.
  List<String> columnsOf(WebworkDataset dataset) {
    final named = {for (final property in dataset.schema) property.name};
    final extras = <String>{};
    for (final record in dataset.records) {
      for (final key in record.values.keys) {
        if (!named.contains(key)) extras.add(key);
      }
    }
    return [
      for (final property in dataset.storedProperties) property.name,
      ...extras.toList()..sort(),
    ];
  }

  /// Projects [dataset]. [warn] receives anything the caller has to be told —
  /// a stream warning, not a silent omission.
  ///
  /// `id` is not a column: a record's UUID is identity, not data, exactly as a
  /// section's is, and §8.2's table renderer shows property columns.
  List<WebworkSerializedBlock> project(
    WebworkDataset dataset, {
    required String headline,
    void Function(String message) warn = _ignore,
  }) {
    final label = headline.trim().isEmpty ? 'dataset' : '"$headline"';

    if (!dataset.wellFormed) {
      warn('Dataset $label has no readable schema and was not rendered; D25 '
          '§2.1 requires one. Its body is preserved unchanged on save.');
      return const [
        WebworkMarkerBlock(
          WebworkMarkerKind.unsupportedContent,
          '[dataset could not be read]',
        ),
      ];
    }

    if (dataset.sectionBacked) {
      // §2.3: the rows are materialized from the live tree by
      // `WebworkDatasetIndex` (wtwoprp23), which this build does not have. An
      // empty table here would assert "no rows" about a dataset that has them.
      warn('Dataset $label selects its rows from the document (D25 §2.3) and '
          'was not rendered: computing them needs the dataset index, which '
          'this build does not have.');
      return const [
        WebworkMarkerBlock(
          WebworkMarkerKind.unsupportedContent,
          '[dataset rows are computed and were not rendered]',
        ),
      ];
    }

    final refused = dataset.refusedRecords;
    if (refused.isNotEmpty) {
      // Not rendered: a row without a UUID is not a record (§2.2). Said, so a
      // table one row short is not mistaken for the whole body.
      warn('Dataset $label: ${refused.length} '
          'row${refused.length == 1 ? '' : 's'} without a UUID id '
          '${refused.length == 1 ? 'was' : 'were'} not rendered — D25 §2.2 '
          'makes a record\'s id a UUID. The body is preserved unchanged on '
          'save.');
    }

    final computed = dataset.computedProperties;
    if (computed.isNotEmpty) {
      // Omitted rather than shown empty. A declared column with blank cells
      // reads as "no values", which is false; an absent column leaves a table
      // that is internally consistent and a warning that says what is missing.
      warn('Dataset $label: ${computed.length} computed '
          'propert${computed.length == 1 ? 'y' : 'ies'} '
          '(${computed.map((p) => p.name).join(', ')}) '
          '${computed.length == 1 ? 'was' : 'were'} left out — D25 §3.1 '
          'recomputes formula and rollup values on load, and this build has no '
          'evaluator (wtwoprp25).');
    }

    final columns = columnsOf(dataset);
    if (columns.isEmpty) return const [];
    return [
      WebworkTableBlock(
        [
          columns,
          for (final record in dataset.records)
            [for (final column in columns) _cellText(record.values[column])],
        ],
        hasHeader: true,
      ),
    ];
  }

  /// [project] over a `dataset` section — the [WebworkSectionProjection] the §7
  /// registry binds.
  List<WebworkSerializedBlock> projectBody(WebworkProjectionContext context) =>
      project(
        WebworkDataset.fromSection(context.section),
        headline: context.section.headline,
        warn: context.warn,
      );

  /// The plain-text flavor of [project] — derived, never written twice.
  List<String> plainTextLines(WebworkDataset dataset, {String headline = ''}) =>
      const WebworkPlainTextEmitter()
          .emit(project(dataset, headline: headline));

  /// The §5.2 searchable text of a dataset body: its stored cell values.
  ///
  /// Derived from the same table the projection builds, so what a user can read
  /// in a print is what a user can find in a search. The header row is included
  /// — a property name is as findable a thing as a value, and dropping it would
  /// mean a dataset's columns are the one part of a document nothing indexes.
  String searchText(WebworkDataset dataset) {
    if (!dataset.wellFormed || dataset.sectionBacked) return '';
    final columns = columnsOf(dataset);
    return [
      ...columns,
      for (final record in dataset.records)
        for (final column in columns)
          _cellText(record.values[column]),
    ].where((value) => value.isNotEmpty).join('\n');
  }

  /// One record's text, in column order — the D2 §4.1 anchor projection.
  ///
  /// A record is an anchorable sub-unit for the same reason a todo item and an
  /// appointment are: D25 §2.2 mints its id in the one UUID space, so a D11
  /// annotation can point at `#<section>!<record>` exactly as it points at a
  /// checklist row. Without this a dataset row would be the one list entry in
  /// the product that cannot be quoted in a comment.
  String recordText(WebworkDatasetRecord record, WebworkDataset dataset) => [
        for (final column in columnsOf(dataset)) _cellText(record.values[column]),
      ].where((value) => value.isNotEmpty).join(' ');

  /// One cell's text.
  ///
  /// A list joins with `, ` — that is `multiSelect` and `relation` alike, and a
  /// relation's `$ref` strings are shown verbatim for the reason the sheet
  /// projection shows a section cell's ref verbatim: resolving it is a
  /// traversal, and a projection does not traverse.
  static String _cellText(Object? value) => switch (value) {
        null => '',
        String() => value,
        List() => value.map(_cellText).where((v) => v.isNotEmpty).join(', '),
        _ => '$value',
      };

  static void _ignore(String message) {}
}
