import 'package:meta/meta.dart';
import 'package:yaml/yaml.dart' as yaml;

import '../model/errors.dart';
import '../model/password_exclusion.dart';
import '../model/ref.dart';
import '../model/script.dart';
import '../model/section.dart';
import '../model/dataset.dart';
import 'canonical_order.dart';
import 'yaml_writer.dart';

/// Section ↔ YAML fragment codec.
///
/// The same YAML fragment is used verbatim as the bundle section-file content
/// and as the KDBX entry's `webwork.content` value — the section ↔ part
/// mapping is symmetric across both modes.
class WebworkSectionCodec {
  const WebworkSectionCodec();

  /// Canonical map form of a section (what the YAML fragment contains).
  ///
  /// Built from [fields], the declared §3.1 order table (seam S1): one row per
  /// common field, in the order §3.4 rule 1 makes normative — history
  /// diffing and merge equality compare fragments byte-wise, so a reordering is
  /// a spurious change. A row that yields null is omitted. Children entries
  /// come from [_childFields] the same way.
  ///
  /// Four fields are **withheld from a password section** — `content`,
  /// `presentation`, `template` and `source` (§7.6, §3.1 fields 9–11). The withholding
  /// is done here, at the one place a fragment is produced, rather than by
  /// each caller: a password section's secrets live in native KDBX fields and
  /// "never serialized to a fragment" has to hold on every path that can
  /// write one, including a mode-b entry, a history snapshot and a merge
  /// comparison. Withheld rather than rejected, so a section that acquired a
  /// marker before its type changed still saves.
  ///
  /// An opaque section (D6 §1) is the mapping its stored fragment decodes to:
  /// this build cannot rebuild what it did not understand, so what it compares
  /// and hands on is what it read.
  Map<String, Object?> toMap(WebworkSection section) {
    if (section.isOpaque) return decodeMap(section.opaqueFragment ?? '');
    final map = <String, Object?>{};
    for (final field in fields) {
      final value = field.emit(this, section);
      if (value != null) map[field.key] = value;
    }
    return map;
  }

  /// The §3.1 common fields, in emission order — the declared field-order
  /// table seam S1 requires in place of a hand-written map. The later fields
  /// (`presentation`, `template`, `source`) hold their positions; a section
  /// that does not carry them emits nothing for them.
  static final List<WebworkFragmentField<WebworkSection>> fields = [
    WebworkFragmentField('id', (_, s) => s.id),
    WebworkFragmentField('type', (_, s) => s.type.name),
    WebworkFragmentField('headline', (_, s) => s.headline),
    WebworkFragmentField(
        'categories', (_, s) => s.categories.isEmpty ? null : s.categories),
    WebworkFragmentField('created', (_, s) => s.created.toIso8601String()),
    WebworkFragmentField('modified', (_, s) => s.modified.toIso8601String()),
    WebworkFragmentField(
      'content',
      (codec, s) => webworkWithholdsPasswordContent(s) || s.content.isEmpty
          ? null
          : codec._canonicalContent(s),
    ),
    WebworkFragmentField(
      'children',
      (_, s) => s.children.isEmpty
          ? null
          : [for (final child in s.children) _childMap(child)],
    ),
    WebworkFragmentField(
      'presentation',
      (_, s) => webworkWithholdsPasswordContent(s) ||
              s.presentation == null ||
              s.presentation!.isEmpty
          ? null
          : s.presentation!.toMap(),
    ),
    WebworkFragmentField(
      'template',
      (_, s) => !webworkWithholdsPasswordContent(s) && s.template ? true : null,
    ),
    // §3.1 field 11 (arc S18): the external anchor, verbatim.
    WebworkFragmentField(
      'source',
      (_, s) => webworkWithholdsPasswordContent(s) ? null : s.source,
    ),
  ];

  /// The keys of [fields], in order.
  @visibleForTesting
  static List<String> get fieldOrder => [for (final f in fields) f.key];

  /// A children entry's fields (§3.2): `$ref`, `embedded` (omitted when
  /// false), `alias` (omitted when absent).
  static final List<WebworkFragmentField<WebworkChild>> _childFields = [
    WebworkFragmentField(r'$ref', (_, c) => c.ref.encode()),
    WebworkFragmentField('embedded', (_, c) => c.embedded ? true : null),
    WebworkFragmentField('alias', (_, c) => c.alias),
  ];

  /// The keys of [_childFields], in order.
  @visibleForTesting
  static List<String> get childFieldOrder => [for (final f in _childFields) f.key];

  static Map<String, Object?> _childMap(WebworkChild child) {
    final map = <String, Object?>{};
    for (final field in _childFields) {
      final value = field.emit(const WebworkSectionCodec(), child);
      if (value != null) map[field.key] = value;
    }
    return map;
  }

  /// [section]'s `content`, in the order §3.4 rule 1 requires of it.
  ///
  /// Rule 1 fixes the key order inside `content` to "the key order defined by
  /// the per-type schema (§7)", and §7 says the same from its side: "keys
  /// appear in the listed order". History diffing, change detection and merge
  /// equality compare fragments byte-wise, so a body whose order followed
  /// insertion order was deterministic only while one writer built it — an
  /// editor and an import, or an agent tool and the UI, assembling the same
  /// body in different orders produced two files for one document, read as an
  /// edit on every save.
  ///
  /// Each body-bearing type therefore has its §7 list here: known keys in the
  /// listed order, then anything the list does not name **sorted by code
  /// point** (§3.4's woneprp9 rule — a reader that does not know a key must
  /// still preserve it, and insertion order would make the bytes depend on the
  /// order a writer happened to learn it). The same rule orders the item
  /// mappings §7 lists beneath a body (a todo item, a kanban column, an
  /// appointment, a column or row definition) and sorts the open mappings
  /// (`cells`, keyed by address; a column's `match`, whose vocabulary D8 owns).
  /// `text.blocks` is the dialect's own list and is left opaque, as §7.1 says.
  ///
  /// Total by construction: a value that is not the shape its schema describes
  /// is passed through untouched, so a wave-1 build re-saves a section it does
  /// not fully understand rather than corrupting one it could have preserved.
  /// `container` has no body and `password` never serializes one (§7.6).
  Map<String, Object?> _canonicalContent(WebworkSection section) =>
      switch (section.type) {
        WebworkSectionType.dataset => _canonicalDatasetBody(section.content),
        WebworkSectionType.text =>
          webworkOrderedMapping(section.content, const ['format', 'blocks']),
        WebworkSectionType.spreadsheet =>
          _canonicalSpreadsheetBody(section.content),
        WebworkSectionType.todo => webworkOrderedMapping(
            section.content,
            const ['items'],
            nested: {'items': (v) => _orderedItems(v, _todoItemKeys)},
          ),
        WebworkSectionType.kanban => webworkOrderedMapping(
            section.content,
            const ['sort', 'columns'],
            nested: {'columns': _canonicalKanbanColumns},
          ),
        WebworkSectionType.calendar => webworkOrderedMapping(
            section.content,
            const ['appointments'],
            nested: {
              'appointments': (v) => _orderedItems(v, _appointmentKeys),
            },
          ),
        // D33 §2.4 normalization is a writer's duty, and every writer in this
        // codebase does it; running it here as well makes "no `\r` survives
        // into a fragment" hold for a caller that built a body by hand.
        WebworkSectionType.script => webworkOrderedMapping(
            webworkNormalizeScriptContent(section.content),
            const ['language', 'source']),
        WebworkSectionType.container ||
        WebworkSectionType.password =>
          section.content,
        // Never reached: [encode] and [toMap] answer for an opaque section
        // from its stored fragment before a body is canonicalized.
        WebworkSectionType.unknown => section.content,
      };

  /// Serializes a section to its canonical YAML fragment.
  ///
  /// A `script` section's `content.source` is the one designated block-scalar
  /// key of §3.4 rule 4 and is written as a literal block scalar (D33 §2.3,
  /// [webworkEmitLiteralBlock]); every other string follows rule 4.
  ///
  /// An opaque section (D6 §1) encodes to the fragment it was read from, byte
  /// for byte — the format-compatibility half of extensibility: a section of a
  /// type this build does not know survives a load and a save unchanged.
  String encode(WebworkSection section) => section.isOpaque
      ? section.opaqueFragment ?? ''
      : webworkEmitYamlDocument(
        toMap(section),
        blockScalarPath: section.type == WebworkSectionType.script
            ? scriptSourcePath
            : null,
      );

  /// [encode], verified against the §3.4 round-trip requirement: the fragment
  /// is decoded and re-encoded, and a fragment whose bytes do not survive is
  /// refused with a [WebworkFormatException] naming the section and
  /// [location] — writers must not persist one.
  ///
  /// Used where a part is **written** (a bundle file, a `.history/` snapshot, a
  /// KDBX `webwork.content`), not on every comparison: a part left untouched
  /// because its stored bytes already equal the fragment passed when it was
  /// written. Values the emitter has no round-trippable spelling for — a NaN, a
  /// non-string key, a `DateTime` inside `content` — are what this catches.
  String encodeChecked(WebworkSection section, {String? location}) {
    final fragment = encode(section);
    String? reread;
    Object? failure;
    try {
      reread = encode(decode(fragment));
    } on Object catch (e) {
      failure = e;
    }
    if (reread != fragment) {
      throw WebworkFormatException(
        'the fragment of section ${section.id} does not survive the §3.4 '
        'round trip${failure == null ? '' : ' ($failure)'}; refusing to write it',
        location: location,
      );
    }
    return fragment;
  }

  /// The designated block-scalar key of format 1.0 (§3.4 rule 4, D33 §2.3).
  static const List<String> scriptSourcePath = ['content', 'source'];

  /// Parses a YAML fragment back into a section.
  ///
  /// Lenient, as D33 §2.3 rule 5 requires: any representation that decodes to
  /// the string is accepted — a quoted, folded or differently indented
  /// `source` loads, and is rewritten canonically by the next [encode]. A
  /// fragment the parser rejects because a tab sits in a block scalar's
  /// indentation throws [WebworkBlockScalarTabException] naming the line
  /// (§2.5), so the store can report the cause against the part; any other
  /// parse failure is a [WebworkFormatException] (D2 §8.3).
  WebworkSection decode(String yamlText) =>
      fromMap(decodeMap(yamlText), fragment: yamlText);

  /// The YAML fragment [yamlText] as a plain mapping, before it becomes a
  /// section — the form a §10 migration rewrites. Same error contract as
  /// [decode].
  Map<String, Object?> decodeMap(String yamlText) {
    final Object? parsed;
    try {
      parsed = yaml.loadYaml(yamlText);
    } on yaml.YamlException catch (e) {
      final line = webworkBlockScalarTabLine(yamlText);
      if (line != null) {
        throw WebworkBlockScalarTabException(line, parserMessage: e.message);
      }
      throw WebworkFormatException('fragment is not well-formed YAML: '
          '${e.message}');
    }
    final plain = webworkToPlain(parsed);
    if (plain is! Map<String, Object?>) {
      throw const WebworkFormatException('fragment is not a YAML mapping');
    }
    return plain;
  }

  /// Builds a section from its decoded fragment.
  ///
  /// The `id` and every `$ref` UUID come back in canonical lower case (§2.3).
  /// A fragment that lacks a required field (`id`, `type`, `created`,
  /// `modified`), names an unknown type, holds a field of the wrong shape, or
  /// carries a `$ref` that breaks the §4.1 grammar is rejected with a
  /// [WebworkFormatException] naming the section (D2 §8.3). The container is
  /// not known here; the store that read the fragment adds it
  /// ([WebworkFormatException.at]).
  ///
  /// A `type` this build does not know is **not** rejected: the section loads
  /// opaque (D6 §1, D1 §2.2) — [WebworkSectionType.unknown], holding the type
  /// name and [fragment], the text it was decoded from, which [encode] writes
  /// back verbatim. A caller with no text (a migrated mapping) passes none,
  /// and the fragment is the mapping re-emitted. An opaque section is read
  /// leniently — only `id` is required — because its other fields are a later
  /// format's, and a reader that cannot judge them must not refuse them.
  WebworkSection fromMap(Map<String, Object?> map, {String? fragment}) {
    final rawId = map['id'];
    if (rawId is! String || rawId.isEmpty) {
      throw const WebworkFormatException('fragment has no string "id" field');
    }
    final id = webworkCanonicalSectionId(rawId);
    final typeName = map['type'];
    if (typeName is String &&
        typeName.isNotEmpty &&
        WebworkSectionType.tryParse(typeName) == null) {
      return _opaqueFromMap(
          map, id, typeName, fragment ?? webworkEmitYamlDocument(map));
    }
    try {
      return _fromMap(map, id);
    } on WebworkFormatException catch (e) {
      throw e.at(sectionId: id);
    } on FormatException catch (e) {
      throw WebworkFormatException(e.message, sectionId: id);
    } on TypeError catch (e) {
      throw WebworkFormatException('a field has the wrong shape ($e)',
          sectionId: id);
    }
  }

  /// The opaque section (D6 §1) [map] describes. The common fields are read
  /// where they have the §3.1 shape, for the tree and the placeholder to show,
  /// and default where they do not; `children` are not read, because the
  /// section's structure is as opaque as its body — nothing this build holds
  /// can rewrite a slot it would then have to write back.
  WebworkSection _opaqueFromMap(
    Map<String, Object?> map,
    String id,
    String typeName,
    String fragment,
  ) {
    DateTime stamp(String key) {
      final raw = map[key];
      return (raw is String ? DateTime.tryParse(raw) : null) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    }

    final categories = map['categories'];
    final headline = map['headline'];
    return WebworkSection(
      id: id,
      type: WebworkSectionType.unknown,
      headline: headline is String ? headline : '',
      categories: [
        if (categories is List)
          for (final category in categories)
            if (category is String) category,
      ],
      created: stamp('created'),
      modified: stamp('modified'),
      content: WebworkOpaqueBody.of(typeName, fragment),
    );
  }

  WebworkSection _fromMap(Map<String, Object?> map, String id) {
    final childrenRaw = (map['children'] as List?) ?? const [];
    final typeName = map['type'];
    if (typeName is! String) {
      throw const WebworkFormatException('fragment has no string "type" field');
    }
    final type = WebworkSectionType.parse(typeName);
    // D22 §2.3 / D27 §2.2 / §3.1 field 11: a reader ignores `presentation`,
    // `template` and `source` on a password section, as a writer drops them —
    // a password is never a slide, never stamped and never an ingest.
    final readsMarkers = !webworkTypeWithholdsContent(type);
    return WebworkSection(
      id: id,
      type: type,
      headline: (map['headline'] as String?) ?? '',
      categories: ((map['categories'] as List?) ?? const []).cast<String>().toList(),
      created: DateTime.parse(_requiredString(map, 'created')),
      modified: DateTime.parse(_requiredString(map, 'modified')),
      content: (map['content'] as Map<String, Object?>?) ?? {},
      children: [
        for (final raw in childrenRaw.cast<Map<String, Object?>>())
          WebworkChild(
            ref: _parseRef(_requiredString(raw, r'$ref'), id),
            embedded: (raw['embedded'] as bool?) ?? false,
            alias: raw['alias'] as String?,
          ),
      ],
      presentation: !readsMarkers || map['presentation'] == null
          ? null
          : WebworkPresentation.fromMap(
              (map['presentation'] as Map).cast<String, Object?>(),
            ),
      template: readsMarkers && ((map['template'] as bool?) ?? false),
      source: readsMarkers ? _source(map['source']) : null,
    );
  }

  /// §3.1 field 11, checked against its one rule and nothing else: a scheme,
  /// a colon, at least one character. The scheme is not interpreted — the
  /// namespace is open (arc S18).
  static String? _source(Object? raw) {
    if (raw == null) return null;
    if (raw is! String || !webworkIsSectionSource(raw)) {
      throw WebworkFormatException(
        '"source" must be an external anchor of the form "<scheme>:<rest>", '
        'found ${raw is String ? '"$raw"' : raw.runtimeType}',
      );
    }
    return raw;
  }
}

/// The string under [key], or the §8.3 rejection naming the field.
String _requiredString(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value is String) return value;
  throw WebworkFormatException('fragment has no string "$key" field');
}

/// [ref] parsed, or the §4.1 rejection of the fragment holding it.
WebworkRef _parseRef(String ref, String sectionId) {
  try {
    return WebworkRef.parse(ref);
  } on FormatException catch (e) {
    throw WebworkFormatException(e.message, sectionId: sectionId);
  }
}

/// One row of a declared fragment field-order table (§3.4 rule 1, seam S1):
/// the key, and how its value is taken from a [T]. A null value omits the key.
final class WebworkFragmentField<T> {
  final String key;
  final Object? Function(WebworkSectionCodec codec, T value) emit;

  const WebworkFragmentField(this.key, this.emit);
}

/// The 1-based line of the first tab that sits in a block scalar's
/// **indentation** in [text], or null when there is none (D33 §2.5).
///
/// A tab *after* a block's indentation is content and legal (D33 §2.4); one
/// before the indentation is reached is what makes the fragment ill-formed.
/// The block's indentation is the explicit indicator when the header has one,
/// else the first non-empty line's — as YAML infers it.
int? webworkBlockScalarTabLine(String text) {
  final header = RegExp(
      r'^( *)(?:- +)*[^#\s].*?:[ \t]+[|>]([1-9]?)[+-]?([1-9]?)[ \t]*(?:#.*)?$');
  final lines = text.split('\n');
  int? parent; // the header line's indentation, while inside a block
  int? content; // the block's content indentation, once known
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].endsWith('\r')
        ? lines[i].substring(0, lines[i].length - 1)
        : lines[i];
    if (parent != null) {
      var spaces = 0;
      while (spaces < line.length && line.codeUnitAt(spaces) == 0x20) {
        spaces++;
      }
      final rest = line.substring(spaces);
      final blank = rest.trim().isEmpty;
      final tabAt = rest.startsWith('\t');
      if (tabAt && (content == null || spaces < content)) {
        if (content != null || spaces > parent || !blank) return i + 1;
      }
      if (blank) continue;
      if (content == null && spaces > parent) {
        content = spaces;
        continue;
      }
      if (content != null && spaces >= content) continue;
      parent = null;
      content = null;
    }
    final match = header.firstMatch(line);
    if (match != null) {
      parent = match.group(1)!.length;
      final digit =
          match.group(2)!.isNotEmpty ? match.group(2)! : match.group(3)!;
      content = digit.isEmpty ? null : parent + int.parse(digit);
    }
  }
  return null;
}

/// §7.3's shared todo field set, "emitted in exactly this order".
const _todoItemKeys = [
  'id',
  'title',
  'description',
  'status',
  'priority',
  'due',
  'estimate',
  'tags',
  'dependencies',
];

/// §7.5's appointment keys, in the order the three examples list them.
const _appointmentKeys = [
  'id',
  'title',
  'allDay',
  'start',
  'end',
  'description',
  'location',
  'recurrence',
  'exceptions',
];

/// §7.4's column keys: a condition column is `name, match, sort`, a manual
/// column `name, manual, order`; one list serves both.
const _kanbanColumnKeys = ['name', 'match', 'sort', 'manual', 'order'];

/// A list of item mappings, each ordered by [keys]; a non-list, or an item
/// that is not a mapping, passes through.
Object? _orderedItems(Object? items, List<String> keys) {
  if (items is! List) return items;
  return [
    for (final item in items)
      if (item is Map<Object?, Object?>) webworkOrderedMapping(item, keys) else item,
  ];
}

/// An open mapping (§3.4 woneprp9): every key sorted by code point, with
/// [nested] applied to each value.
Object? _sortedMapping(Object? value, {Object? Function(Object?)? nested}) {
  if (value is! Map<Object?, Object?>) return value;
  return webworkOrderedMapping(
    value,
    const [],
    nested: nested == null
        ? const {}
        : {for (final key in value.keys) if (key is String) key: nested},
  );
}

Object? _canonicalKanbanColumns(Object? columns) {
  if (columns is! List) return columns;
  return [
    for (final column in columns)
      if (column is Map<Object?, Object?>)
        webworkOrderedMapping(
          column,
          _kanbanColumnKeys,
          nested: {'match': (v) => _sortedMapping(v)},
        )
      else
        column,
  ];
}

/// §7.2: `columns, rows, cells`; a column is `key, width`, a row `key,
/// height`; `cells` is keyed by address and so sorts as an open mapping, and a
/// cell holds exactly one of `value`, `formula`, `$ref`.
Map<String, Object?> _canonicalSpreadsheetBody(Map<String, Object?> content) =>
    webworkOrderedMapping(
      content,
      const ['columns', 'rows', 'cells'],
      nested: {
        'columns': (v) => _orderedItems(v, const ['key', 'width']),
        'rows': (v) => _orderedItems(v, const ['key', 'height']),
        'cells': (v) => _sortedMapping(
              v,
              nested: (cell) => cell is Map<Object?, Object?>
                  ? webworkOrderedMapping(cell, const ['value', 'formula', r'$ref'])
                  : cell,
            ),
      },
    );

/// The D25 §10.2 key order for a `dataset` body, with §3.1's computed
/// properties withheld.
///
/// Two rules, applied in one pass because they read the same input — the body's
/// own `schema` list, which names the properties and says which of them are
/// derived:
///
/// * **Order.** §10.2 fixes `content` as `schema, records, source, views`;
///   the `schema` list in its listed order (it is the column order) with each
///   property definition's keys in [WebworkDatasetProperty.keyOrder]; the
///   `records` list **by `id`**, each record's keys `id` then the schema's
///   listed order; and the `views` list **by `id`**, each descriptor's keys in
///   [WebworkDatasetView.keyOrder]. D1 §3.4 rule 1
///   makes that normative rather than cosmetic: history diffing, change
///   detection and merge equality all compare fragments byte-wise, so a body
///   that re-keyed itself between two writers would read as an edit on every
///   save. Keys the schema does not name are emitted **sorted by code point**,
///   which is §3.4's woneprp9 rule for an open key set and is here for its
///   reason: a reader that does not know a key must still preserve it, and
///   insertion order would make the bytes depend on the order a writer happened
///   to learn it.
/// * **Withholding.** §3.1 says `formula` and `rollup` values are never
///   serialized — every load recomputes them. Done here, at the one place a
///   fragment is produced, for the same reason the password withholding above
///   is: the rule has to hold on every path that writes a fragment, including a
///   KDBX entry, a history snapshot and a merge comparison. Withheld rather
///   than rejected, so a body that acquired a stale computed value some other
///   way still saves — and saves *correctly*, which refusing it would not.
///
/// Total by construction. A body whose `schema` or `records` are not the shapes
/// §10.2 describes is passed through untouched: a wave-1 build must be able to
/// re-save a dataset it does not fully understand, and guessing at a malformed
/// one would turn a file it could have preserved into one it corrupted.
Map<String, Object?> _canonicalDatasetBody(Map<String, Object?> content) {
  const declaredOrder = ['schema', 'records', 'source', 'views'];
  final schema = content['schema'];
  if (schema != null && schema is! List) return content;

  final properties = <Map<Object?, Object?>>[
    for (final property in (schema as List? ?? const []))
      if (property is Map<Object?, Object?>) property,
  ];
  final names = <String>[
    for (final property in properties)
      if (property['name'] case final String name) name,
  ];
  final computed = <String>{
    for (final property in properties)
      if (property['type'] == 'formula' || property['type'] == 'rollup')
        if (property['name'] case final String name) name,
  };

  Object? canonicalSchema(Object? value) => value is! List
      ? value
      : [
          for (final property in value)
            if (property is Map<Object?, Object?>)
              WebworkDatasetProperty.canonicalMap(property)
            else
              property,
        ];

  Object? canonicalRecords(Object? records) {
    if (records is! List) return records;
    return webworkSortedById([
      for (final record in records)
        if (record is Map<Object?, Object?>)
          _orderedRow(record, names: names, computed: computed)
        else
          record,
    ]);
  }

  Object? canonicalViews(Object? views) {
    if (views is! List) return views;
    return webworkSortedById([
      for (final view in views)
        if (view is Map<Object?, Object?>)
          WebworkDatasetView.canonicalMap(view)
        else
          view,
    ]);
  }

  Object? valueOf(String key) => switch (key) {
        'schema' => canonicalSchema(content[key]),
        'records' => canonicalRecords(content[key]),
        'views' => canonicalViews(content[key]),
        _ => content[key],
      };

  return {
    for (final key in declaredOrder)
      if (content.containsKey(key)) key: valueOf(key),
    for (final key in webworkSortedRemainder(content.keys, declaredOrder))
      key: content[key],
  };
}

/// One record row: `id`, then the schema's listed order, then whatever is left
/// — and never a computed property.
Map<String, Object?> _orderedRow(
  Map<Object?, Object?> record, {
  required List<String> names,
  required Set<String> computed,
}) {
  final row = <String, Object?>{
    for (final entry in record.entries)
      if (entry.key case final String key)
        if (!computed.contains(key)) key: entry.value,
  };
  return {
    if (row.containsKey('id'))
      'id': row['id'] is String
          ? webworkCanonicalSectionId(row['id']! as String)
          : row['id'],
    for (final name in names)
      if (name != 'id' && row.containsKey(name)) name: row[name],
    for (final key in webworkSortedRemainder(row.keys, ['id', ...names]))
      key: row[key],
  };
}

/// Converts `package:yaml` node types into plain Dart maps/lists/scalars.
Object? webworkToPlain(Object? node) {
  if (node is yaml.YamlMap) {
    return <String, Object?>{
      for (final e in node.entries) e.key.toString(): webworkToPlain(e.value),
    };
  }
  if (node is yaml.YamlList) return [for (final e in node) webworkToPlain(e)];
  if (node is Map) {
    return <String, Object?>{
      for (final e in node.entries) e.key.toString(): webworkToPlain(e.value),
    };
  }
  if (node is List) return [for (final e in node) webworkToPlain(e)];
  return node;
}

/// Deep structural equality over plain maps / lists / scalars.
bool webworkDeepEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !webworkDeepEquals(a[key], b[key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!webworkDeepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}
