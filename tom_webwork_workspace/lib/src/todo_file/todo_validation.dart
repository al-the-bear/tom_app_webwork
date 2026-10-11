/// D36 §7.3: a todo file checked against the schema it names.
///
/// The schema is the one the file's `# yaml-language-server: $schema=` comment
/// names, resolved against the file's own folder; a file naming none is held
/// to the D8 model's rules alone. Every finding carries the todo it belongs
/// to, so the editor shows it on that row.
library;

import 'dart:convert';

import 'package:json_schema/json_schema.dart';
import 'package:path/path.dart' as p;

import 'todo_file.dart';

/// One finding: on todo [index], or on the file when [index] is null.
class WebworkTodoFileIssue {
  const WebworkTodoFileIssue(this.message, {this.index, this.path = ''});

  final String message;
  final int? index;

  /// Where in the item, as a JSON pointer below it (`/status`), or `''`.
  final String path;

  @override
  String toString() =>
      index == null ? message : 'todo ${index! + 1}$path: $message';
}

/// Reads a schema file by absolute path; null when it is not there.
typedef WebworkSchemaReader = Future<String?> Function(String absolutePath);

/// What validation found, and which schema it used.
class WebworkTodoFileValidation {
  const WebworkTodoFileValidation(this.issues, {this.schemaPath, this.note});

  final List<WebworkTodoFileIssue> issues;

  /// The schema that was applied, or null when the model's rules were.
  final String? schemaPath;

  /// Why the named schema was not applied, when it was not.
  final String? note;

  bool get valid => issues.isEmpty;

  List<WebworkTodoFileIssue> forTodo(int index) => [
        for (final i in issues)
          if (i.index == index) i,
      ];

  Iterable<WebworkTodoFileIssue> get fileIssues =>
      issues.where((i) => i.index == null);
}

/// Validates [file], whose absolute path is [filePath].
///
/// Schemas are compiled once per path and text: a todo file is re-validated
/// on every edit, and the workspace schema is long.
class WebworkTodoFileValidator {
  WebworkTodoFileValidator({required this.read});

  final WebworkSchemaReader read;
  final Map<String, (String, JsonSchema)> _compiled = {};

  Future<WebworkTodoFileValidation> validate(
    WebworkTodoFile file,
    String filePath,
  ) async {
    final issues = <WebworkTodoFileIssue>[
      for (final e in file.entries)
        if (e.error != null) WebworkTodoFileIssue(e.error!, index: e.index),
    ];
    final ids = <String, int>{};
    for (final e in file.entries) {
      if (e.id.isEmpty) continue;
      final first = ids[e.id];
      if (first != null) {
        issues.add(WebworkTodoFileIssue(
            'The id "${e.id}" is also todo ${first + 1}.',
            index: e.index));
      } else {
        ids[e.id] = e.index;
      }
    }
    final ref = file.schemaRef;
    if (ref == null) {
      return WebworkTodoFileValidation(issues);
    }
    if (Uri.tryParse(ref)?.hasScheme ?? false) {
      return WebworkTodoFileValidation(issues,
          note: 'The schema $ref is not a local file; the todo model\'s '
              'rules were applied instead.');
    }
    final schemaPath = p.normalize(p.join(p.dirname(filePath), ref));
    final source = await read(schemaPath);
    if (source == null) {
      return WebworkTodoFileValidation(issues,
          note: 'The schema the file names, $schemaPath, was not found; the '
              'todo model\'s rules were applied instead.');
    }
    final JsonSchema schema;
    try {
      final cached = _compiled[schemaPath];
      if (cached != null && cached.$1 == source) {
        schema = cached.$2;
      } else {
        schema = JsonSchema.create(jsonDecode(source));
        _compiled[schemaPath] = (source, schema);
      }
    } on Object catch (e) {
      return WebworkTodoFileValidation(issues,
          note: 'The schema $schemaPath could not be read ($e); the todo '
              'model\'s rules were applied instead.');
    }
    final instance = <String, Object?>{
      ...file.header,
      'todos': [for (final e in file.entries) e.raw],
    };
    final result = schema.validate(_json(instance));
    for (final error in result.errors) {
      final m = RegExp(r'^/todos/(\d+)(.*)$').firstMatch(error.instancePath);
      issues.add(m == null
          ? WebworkTodoFileIssue(
              '${error.instancePath.isEmpty ? '' : '${error.instancePath}: '}'
              '${error.message}')
          : WebworkTodoFileIssue(error.message,
              index: int.parse(m.group(1)!), path: m.group(2)!));
    }
    return WebworkTodoFileValidation(issues, schemaPath: schemaPath);
  }

  /// YAML values as the JSON a schema validates: maps keyed by strings.
  static Object? _json(Object? value) => switch (value) {
        Map() => {for (final e in value.entries) '${e.key}': _json(e.value)},
        List() => [for (final v in value) _json(v)],
        _ => value,
      };
}
