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
/// self-consistent; validating `SectionCodec.encode` output proves the schema
/// and the writer agree, which is the thing that can break.
library;

import 'dart:convert';
import 'dart:io';

import 'package:json_schema/json_schema.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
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
  final instance = jsonDecode(jsonEncode(toPlain(yaml.loadYaml(yamlText))));
  final result = schema.validate(instance);
  if (result.isValid) return;
  final lines = result.errors
      .map((e) => '  ${e.instancePath.isEmpty ? '#' : e.instancePath}: '
          '${e.message}  (schema ${e.schemaPath})')
      .join('\n');
  fail(
    '$what does not conform to the published schema '
    '(${schema.schemaVersion}):\n$lines\n\n--- instance ---\n$yamlText',
  );
}

/// Validates a section's canonical fragment against the published section
/// schema, through the real [SectionCodec].
void expectSectionConforms(WebworkSection section) => expectMatchesSchema(
      sectionSchema,
      const SectionCodec().encode(section),
      what: 'Section "${section.headline}" (${section.type.name})',
    );
