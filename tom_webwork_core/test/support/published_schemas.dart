/// Loads the **published** JSON schemas and validates real serializer output
/// against them.
///
/// `app_webwork/.tom/json-schema/` is the machine-readable form of the D1
/// format. Publishing it and never executing it is worse than not publishing
/// it at all: the schema and the codecs then drift silently, and a D1
/// amendment can land on one side while every test still passes. So these
/// helpers read the *same files that ship*, never a copy — a fixture would
/// re-introduce exactly the drift this exists to prevent.
///
/// The instance under test is always the output of a real codec, never a
/// hand-written literal. Validating a literal proves the schema is
/// self-consistent; validating `WebworkSectionCodec.encode` output proves the schema
/// and the writer agree, which is the thing that can break.
library;

import 'dart:convert';
import 'dart:io';

import 'package:json_schema/json_schema.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:yaml/yaml.dart' as yaml;

/// The published section-fragment schema (`webwork-section.schema.json`).
final JsonSchema sectionSchema = _load('webwork-section.schema.json');

/// The published bundle-manifest schema (`webwork-manifest.schema.json`).
final JsonSchema manifestSchema = _load('webwork-manifest.schema.json');

JsonSchema _load(String fileName) {
  final file = File(p.join(_schemaDir, fileName));
  if (!file.existsSync()) {
    throw StateError(
      'Published schema not found: ${file.path}. The schemas are part of the '
      'format spec, not test fixtures — if one was moved, this path is what '
      'needs updating, not the test.',
    );
  }
  return JsonSchema.create(
    jsonDecode(file.readAsStringSync()) as Object,
    schemaVersion: SchemaVersion.draft2020_12,
  );
}

/// Walks up from the test's working directory to `app_webwork/.tom/json-schema`.
///
/// Resolved rather than hard-coded relative, because `dart test` and the IDE
/// runner disagree about the working directory and a `../../` literal silently
/// works in one and not the other.
String get _schemaDir {
  var dir = Directory.current.absolute;
  while (true) {
    final candidate = Directory(p.join(dir.path, '.tom', 'json-schema'));
    if (candidate.existsSync()) return candidate.path;
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
        'No .tom/json-schema directory above ${Directory.current.path}',
      );
    }
    dir = parent;
  }
}

/// Fails the enclosing test if [yamlText] violates [schema], naming every
/// offending JSON pointer.
///
/// Takes the serialized *text* rather than the map the codec built, so the
/// YAML emitter is inside the assertion too: a fragment whose map is valid but
/// whose emission mangles a scalar is exactly the drift worth catching.
void expectMatchesSchema(
  JsonSchema schema,
  String yamlText, {
  required String what,
}) {
  final instance = jsonDecode(jsonEncode(tomYamlToPlain(yaml.loadYaml(yamlText))));
  final result = schema.validate(instance);
  if (result.isValid) return;
  // A per-type body failure arrives as one pathless `allOf` violation; the
  // branch re-run below turns it into the pointers it was hiding.
  final refined = _branchErrors(schema, instance);
  final reported = <ValidationError>[
    for (final error in result.errors)
      if (refined.isEmpty || !error.schemaPath.startsWith('/allOf')) error,
    ...refined,
  ];
  final lines = reported
      .map((e) => '  ${e.instancePath.isEmpty ? '#' : e.instancePath}: '
          '${e.message}  (schema ${e.schemaPath})')
      .join('\n');
  fail(
    '$what does not conform to the published schema '
    '(${schema.schemaVersion}):\n$lines\n\n--- instance ---\n$yamlText',
  );
}

/// The errors of the one per-type branch [instance] selected, or empty.
///
/// The published schema states each type's body as an `allOf` of `if`/`then`
/// pairs keyed on `type`, and `json_schema` reports **every** failure inside
/// one of them as a single `allOf` violation at the document root, with an
/// empty instance path and the whole instance inlined into the message. So a
/// malformed spreadsheet cell, todo item, appointment, script body and dataset
/// property all failed identically, and WONECODEPRP3-5's promise that the
/// harness names the pointer held only for top-level `properties` failures.
///
/// Re-validating against the selected branch alone recovers the pointer,
/// because the collapse happens at the `allOf` and not below it: the same
/// instance against the same sub-schema reports
/// `/content/views/0/renderer  enum violated`. `$ref`s still resolve — the
/// branch is a node of the loaded document, not a detached copy — so this costs
/// nothing but a second validation pass on a test that is already failing.
///
/// **Only when exactly one branch matched.** Each `if` is `properties: {type:
/// {const: …}}`, which a fragment with **no** `type` at all satisfies
/// vacuously — nine times over — and reporting nine branches' worth of errors
/// would bury the real fault, which in that case is the missing `type` the root
/// already names. Zero matches means an unknown `type`, where the root's own
/// enum error already carries `/type`.
List<ValidationError> _branchErrors(JsonSchema schema, Object? instance) {
  final matched = <JsonSchema>[];
  for (final branch in schema.allOf) {
    final condition = branch.ifSchema;
    final consequent = branch.thenSchema;
    if (condition == null || consequent == null) continue;
    if (condition.validate(instance).isValid) matched.add(consequent);
  }
  if (matched.length != 1) return const [];
  return matched.single.validate(instance).errors;
}

/// Validates a section's canonical fragment against the published section
/// schema, through the real [WebworkSectionCodec].
void expectSectionConforms(WebworkSection section) {
  final fragment = const WebworkSectionCodec().encode(section);
  final what = 'Section "${section.headline}" (${section.type.name})';
  expectMatchesSchema(sectionSchema, fragment, what: what);
  expectNoComputedValuesPersisted(fragment, what: what);
  expectDatasetNamesResolve(fragment, what: what);
}

/// The §3.3 intrinsic properties — always readable on a **section-backed**
/// record without a schema entry.
///
/// Exactly the C4 `match:` facets plus identity and timestamps, which is what
/// lets a legacy board filter re-read unchanged (§9).
const datasetIntrinsics = <String>{
  'id',
  'type',
  'headline',
  'status',
  'priority',
  'due',
  'tag',
  'category',
  'created',
  'modified',
};

/// Fails if a `dataset` fragment names a property that resolves to nothing.
///
/// The published schema validates the *shape* of every name-bearing key and can
/// say nothing about whether the name RESOLVES, because that is a cross-field
/// dependency between `schema[].name` and keys elsewhere in the body — the same
/// JSON Schema 2020-12 limit that forced the never-serialized rule out of the
/// schema. So a `filter` on a column that does not exist validates cleanly and
/// then renders a view that is silently unfiltered, which is the failure mode
/// worth catching: there is no error, just a wrong answer.
///
/// Four classes, all answerable **from the body alone**:
///
/// 1. a `views[].filter` or `source.match` key naming neither a declared
///    property nor an intrinsic;
/// 2. a `views[].sort[].key` naming no column;
/// 3. a `views[].groupBy` naming no column;
/// 4. a `rollup`'s `via` naming no `relation` property (§6.2).
///
/// A rollup's `prop` is **deliberately not checked**: it names a property of the
/// *target* dataset, which is a different section and possibly a different
/// document, so resolving it needs `WebworkDatasetIndex` (§5) rather than this
/// body. Silence here is that boundary, not an oversight.
///
/// **Intrinsics resolve only when the dataset can hold section-backed records**
/// — §3.3 grants them "for section-backed records", and the schema's own
/// `datasetMatch` note observes that a lightweight dataset may legitimately
/// declare `status` itself. So a lightweight body must declare every name it
/// filters on, while a body carrying `source` may use the intrinsic set. `id` is
/// always resolvable: every record row has one (§2.2).
///
/// Lives in test support for the reason [expectNoComputedValuesPersisted]
/// originally did — there is nothing else to put it in yet. Its home is
/// `WebworkDatasetIndex`, which is also the only thing that can complete it.
void expectDatasetNamesResolve(String yamlText, {required String what}) {
  final fragment = tomYamlToPlain(yaml.loadYaml(yamlText)) as Map<String, Object?>;
  if (fragment['type'] != 'dataset') return;
  final content = fragment['content'] as Map<String, Object?>? ?? const {};

  final properties = (content['schema'] as List? ?? const [])
      .cast<Map<String, Object?>>();
  final declared = <String>{
    for (final property in properties) property['name'] as String,
  };
  final relations = <String>{
    for (final property in properties)
      if (property['type'] == 'relation') property['name'] as String,
  };
  final resolvable = <String>{
    ...declared,
    'id',
    if (content.containsKey('source')) ...datasetIntrinsics,
  };

  final offences = <String>[];
  void check(String pointer, String? name, {required String kind}) {
    if (name == null || resolvable.contains(name)) return;
    offences.add('  $pointer: "$name" names no $kind');
  }

  void checkMatch(String pointer, Object? match) {
    if (match is! Map<String, Object?>) return;
    for (final key in match.keys) {
      check('$pointer/$key', key, kind: 'declared property or intrinsic');
    }
  }

  checkMatch('/content/source/match',
      (content['source'] as Map<String, Object?>?)?['match']);

  for (final (index, view)
      in (content['views'] as List? ?? const []).cast<Map<String, Object?>>().indexed) {
    final at = '/content/views/$index';
    checkMatch('$at/filter', view['filter']);
    check('$at/groupBy', view['groupBy'] as String?,
        kind: 'declared property or intrinsic');
    for (final (sortIndex, entry)
        in (view['sort'] as List? ?? const []).cast<Map<String, Object?>>().indexed) {
      check('$at/sort/$sortIndex/key', entry['key'] as String?,
          kind: 'declared property or intrinsic');
    }
  }

  for (final (index, property) in properties.indexed) {
    if (property['type'] != 'rollup') continue;
    final via = property['via'] as String?;
    if (via == null || relations.contains(via)) continue;
    offences.add('  /content/schema/$index/via: "$via" names no `relation` '
        'property');
  }

  if (offences.isEmpty) return;
  fail(
    '$what names a property that resolves to nothing (D25 §4.1/§4.2/§6.2 — a '
    'view that filters, sorts or groups on a missing column renders silently '
    'wrong rather than reporting an error):\n${offences.join('\n')}\n\n'
    '--- instance ---\n$yamlText',
  );
}

/// Fails if a `dataset` fragment persists a value for a property its own schema
/// declares `formula` or `rollup` (D25 §3.1/§10.2: computed values are never
/// written; every load recomputes).
///
/// This lives here rather than in `webwork-section.schema.json` because the rule
/// is a dependency between `schema[].type` and the *keys* of each `records[]`
/// row, and JSON Schema 2020-12 has no way to reference instance data from
/// within a constraint (`$data` is an Ajv extension, not part of the draft). The
/// published schema says so in its `datasetRecord` description; this is the
/// enforcement that description promises.
///
/// It is the rule most worth enforcing separately: violating it costs nothing at
/// write time and produces a file that validates, loads, and quietly serves a
/// stale computed value forever after the inputs change.
void expectNoComputedValuesPersisted(String yamlText, {required String what}) {
  final fragment = tomYamlToPlain(yaml.loadYaml(yamlText)) as Map<String, Object?>;
  if (fragment['type'] != 'dataset') return;
  final content = fragment['content'] as Map<String, Object?>? ?? const {};

  final computed = <String>{
    for (final property
        in (content['schema'] as List? ?? const []).cast<Map<String, Object?>>())
      if (property['type'] == 'formula' || property['type'] == 'rollup')
        property['name'] as String,
  };
  if (computed.isEmpty) return;

  final offences = <String>[
    for (final (index, record) in (content['records'] as List? ?? const [])
        .cast<Map<String, Object?>>()
        .indexed)
      for (final key in record.keys.where(computed.contains))
        '  /content/records/$index/$key: '
            '"$key" is declared computed, but the row persists ${record[key]}',
  ];
  if (offences.isEmpty) return;

  fail(
    '$what persists a computed property value (D25 §3.1: `formula` and '
    '`rollup` values are never serialized):\n${offences.join('\n')}\n\n'
    '--- instance ---\n$yamlText',
  );
}
