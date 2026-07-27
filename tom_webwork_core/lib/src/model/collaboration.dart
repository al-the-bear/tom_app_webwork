import 'package:yaml/yaml.dart' as yaml;

import '../yaml/yaml_writer.dart';
import 'appointment.dart';
import 'todo.dart';

/// The §6.1 sidecar collaboration store: section-anchored annotations shared
/// by **all documents in a folder**, keyed by the stable section UUID.
///
/// This models the *content* of the folder's one collaboration file
/// (`collaboration.webwork.kdbx`, or the parallel `.zip`); the container
/// wiring reuses the bundle/KDBX stores. Each annotation kind is a list under
/// the section's bucket. Anchored **todos reuse the C3 item model verbatim**
/// (D8 §2.2) — a todo is a todo wherever it is stored, which is what lets
/// [WebworkTodoIndex] present both kinds with one field set.
class WebworkCollaboration {
  static const String formatVersion = '1';

  /// Annotation buckets keyed by section UUID.
  final Map<String, WebworkSectionAnnotations> sections;

  WebworkCollaboration({Map<String, WebworkSectionAnnotations>? sections})
      : sections = sections ?? {};

  /// The bucket for [sectionId], created on first use.
  WebworkSectionAnnotations bucketFor(String sectionId) =>
      sections.putIfAbsent(sectionId, WebworkSectionAnnotations.new);

  /// Appointments anchored on [sectionId] (empty if none).
  List<WebworkAppointment> appointmentsFor(String sectionId) =>
      sections[sectionId]?.appointments ?? const [];

  /// Todos anchored on [sectionId] (empty if none).
  List<WebworkTodo> todosFor(String sectionId) =>
      sections[sectionId]?.todos ?? const [];

  /// All `(sectionId, appointment)` pairs across every bucket.
  Iterable<(String, WebworkAppointment)> get allAppointments sync* {
    for (final entry in sections.entries) {
      for (final appointment in entry.value.appointments) {
        yield (entry.key, appointment);
      }
    }
  }

  /// All `(sectionId, todo)` pairs across every bucket.
  Iterable<(String, WebworkTodo)> get allTodos sync* {
    for (final entry in sections.entries) {
      for (final todo in entry.value.todos) {
        yield (entry.key, todo);
      }
    }
  }
}

/// The annotations anchored on one section.
class WebworkSectionAnnotations {
  final List<WebworkAppointment> appointments;
  final List<WebworkTodo> todos;

  WebworkSectionAnnotations({
    List<WebworkAppointment>? appointments,
    List<WebworkTodo>? todos,
  })  : appointments = appointments ?? [],
        todos = todos ?? [];

  bool get isEmpty => appointments.isEmpty && todos.isEmpty;
}

/// Deterministic YAML codec for the collaboration store content.
///
/// Sections are sorted by UUID, appointments by (start, id), and todos by id,
/// so every save yields byte-identical output — the same determinism contract
/// the bundle store relies on for history snapshots.
///
/// Anchored todos are sorted rather than kept in stored order (the opposite of
/// C3 items): a sidecar is appended to by several authors and merged per
/// section, so a canonical order is what makes two hosts' files converge.
/// There is no display order to preserve — the anchor is the section, not a
/// position in a list.
class WebworkCollaborationCodec {
  const WebworkCollaborationCodec();

  String encode(WebworkCollaboration collaboration) {
    final sectionIds = collaboration.sections.keys.toList()..sort();
    final sectionsMap = <String, Object?>{};
    for (final id in sectionIds) {
      final bucket = collaboration.sections[id]!;
      if (bucket.isEmpty) continue;
      final todos = List.of(bucket.todos)
        ..sort((a, b) => a.id.compareTo(b.id));
      sectionsMap[id] = {
        if (bucket.appointments.isNotEmpty)
          'appointments': [
            for (final a
                in WebworkCalendarCodec.sortedAppointments(bucket.appointments))
              a.toMap(),
          ],
        if (todos.isNotEmpty)
          'todos': [for (final t in todos) t.toMap()],
      };
    }
    return emitYamlDocument({
      'collaboration': {
        'version': WebworkCollaboration.formatVersion,
        'sections': sectionsMap,
      },
    });
  }

  WebworkCollaboration decode(String text) {
    final doc = yaml.loadYaml(text);
    if (doc is! Map) {
      throw const FormatException('Collaboration file is not a YAML map');
    }
    final root = doc['collaboration'];
    if (root is! Map) {
      throw const FormatException(
          'Collaboration file has no "collaboration" root');
    }
    final sectionsNode = root['sections'];
    final sections = <String, WebworkSectionAnnotations>{};
    if (sectionsNode is Map) {
      for (final entry in sectionsNode.entries) {
        final bucket = entry.value;
        if (bucket is! Map) continue;
        final rawAppointments = bucket['appointments'];
        final rawTodos = bucket['todos'];
        sections[entry.key.toString()] = WebworkSectionAnnotations(
          appointments: [
            if (rawAppointments is List)
              for (final item in rawAppointments)
                WebworkAppointment.fromMap(item as Map<dynamic, dynamic>),
          ],
          todos: [
            if (rawTodos is List)
              for (final item in rawTodos)
                WebworkTodo.fromMap(item as Map<dynamic, dynamic>),
          ],
        );
      }
    }
    return WebworkCollaboration(sections: sections);
  }
}
