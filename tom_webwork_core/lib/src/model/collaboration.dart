import 'package:yaml/yaml.dart' as yaml;

import '../yaml/yaml_writer.dart';
import 'annotation.dart';
import 'appointment.dart';
import 'comment.dart';

/// The D11 §1.1 collaboration content: section-anchored annotations shared by
/// **all documents in a folder**, keyed by the stable section UUID.
///
/// This models the *content* of the folder's one collaboration file
/// (`collaboration.webwork.yaml` / `.kdbx`); the container wiring reuses the
/// bundle/KDBX stores, and the GitHub-Issues backend (§6) produces the same
/// shape from a different transport. Buckets are keyed by section UUID
/// **only** — never by document — so a bucket resolves across every document in
/// the folder regardless of that document's own storage format.
///
/// Anchored **todos reuse the C3 item model verbatim** (D8 §2.1) wrapped in the
/// §1.3 envelope: a todo is a todo wherever it is stored, which is what lets
/// `WebworkTodoIndex` present both kinds with one field set.
class WebworkCollaboration {
  static const String formatVersion = '1';

  /// Annotation buckets keyed by section UUID.
  final Map<String, WebworkSectionAnnotations> sections;

  WebworkCollaboration({Map<String, WebworkSectionAnnotations>? sections})
      : sections = sections ?? {};

  /// The bucket for [sectionId], created on first use.
  WebworkSectionAnnotations bucketFor(String sectionId) =>
      sections.putIfAbsent(sectionId, WebworkSectionAnnotations.new);

  /// Comments anchored on [sectionId] (empty if none).
  List<WebworkComment> commentsFor(String sectionId) =>
      sections[sectionId]?.comments ?? const [];

  /// Appointments anchored on [sectionId] (empty if none).
  List<WebworkAppointment> appointmentsFor(String sectionId) =>
      sections[sectionId]?.appointments ?? const [];

  /// Todos anchored on [sectionId] (empty if none).
  List<WebworkAnnotatedTodo> todosFor(String sectionId) =>
      sections[sectionId]?.todos ?? const [];

  /// All `(sectionId, comment)` pairs across every bucket.
  Iterable<(String, WebworkComment)> get allComments sync* {
    for (final entry in sections.entries) {
      for (final comment in entry.value.comments) {
        yield (entry.key, comment);
      }
    }
  }

  /// All `(sectionId, appointment)` pairs across every bucket.
  Iterable<(String, WebworkAppointment)> get allAppointments sync* {
    for (final entry in sections.entries) {
      for (final appointment in entry.value.appointments) {
        yield (entry.key, appointment);
      }
    }
  }

  /// All `(sectionId, todo)` pairs across every bucket.
  Iterable<(String, WebworkAnnotatedTodo)> get allTodos sync* {
    for (final entry in sections.entries) {
      for (final todo in entry.value.todos) {
        yield (entry.key, todo);
      }
    }
  }

  /// Drops buckets that hold nothing — the in-memory counterpart of the codec
  /// rule that empty buckets are absent from the serialized form. Called after
  /// a removal so `allSections()` does not hand consumers phantom sections.
  void pruneEmpty() =>
      sections.removeWhere((_, bucket) => bucket.isEmpty);

  /// A deep copy — the merge base and the "ours" side must not alias.
  WebworkCollaboration copy() => WebworkCollaboration(sections: {
        for (final entry in sections.entries) entry.key: entry.value.copy(),
      });
}

/// The three annotation kinds anchored on one section (D11 §1.1).
class WebworkSectionAnnotations {
  final List<WebworkComment> comments;
  final List<WebworkAnnotatedTodo> todos;
  final List<WebworkAppointment> appointments;

  WebworkSectionAnnotations({
    List<WebworkComment>? comments,
    List<WebworkAnnotatedTodo>? todos,
    List<WebworkAppointment>? appointments,
  })  : comments = comments ?? [],
        todos = todos ?? [],
        appointments = appointments ?? [];

  bool get isEmpty =>
      comments.isEmpty && todos.isEmpty && appointments.isEmpty;

  bool get isNotEmpty => !isEmpty;

  WebworkSectionAnnotations copy() => WebworkSectionAnnotations(
        comments: List.of(comments),
        todos: List.of(todos),
        appointments: List.of(appointments),
      );

  /// An unmodifiable view — what [WebworkAnnotationStore.annotationsFor] hands
  /// out, so a consumer cannot mutate the store's state behind its back and
  /// skip the change event.
  WebworkSectionAnnotations get readOnly => WebworkSectionAnnotations(
        comments: List.unmodifiable(comments),
        todos: List.unmodifiable(todos),
        appointments: List.unmodifiable(appointments),
      );

  /// The bucket's own map, in the §1.5 order. Reused verbatim by the KDBX
  /// per-bucket entry form (§2.2) and by the GitHub fenced block (§6.2), which
  /// is why it is a bucket method and not inlined in the codec.
  Map<String, Object?> toMap() => {
        if (comments.isNotEmpty)
          'comments': [for (final c in WebworkComment.sorted(comments)) c.toMap()],
        if (todos.isNotEmpty)
          'todos': [
            for (final t in WebworkAnnotatedTodo.sorted(todos)) t.toMap(),
          ],
        if (appointments.isNotEmpty)
          'appointments': [
            for (final a in WebworkCalendarCodec.sortedAppointments(appointments))
              a.toMap(),
          ],
      };

  static WebworkSectionAnnotations fromMap(Map<dynamic, dynamic> map) {
    final rawComments = map['comments'];
    final rawTodos = map['todos'];
    final rawAppointments = map['appointments'];
    return WebworkSectionAnnotations(
      comments: [
        if (rawComments is List)
          for (final item in rawComments)
            WebworkComment.fromMap(item as Map<dynamic, dynamic>),
      ],
      todos: [
        if (rawTodos is List)
          for (final item in rawTodos)
            WebworkAnnotatedTodo.fromMap(item as Map<dynamic, dynamic>),
      ],
      appointments: [
        if (rawAppointments is List)
          for (final item in rawAppointments)
            WebworkAppointment.fromMap(item as Map<dynamic, dynamic>),
      ],
    );
  }
}

/// Deterministic YAML codec for the collaboration content (D11 §1.5).
///
/// Sections are sorted by UUID, comments by `(created, id)`, todos by `id`, and
/// appointments by `(start, id)`, so every save yields byte-identical output —
/// the same determinism contract the bundle store relies on for history
/// snapshots.
///
/// Anchored todos are sorted rather than kept in stored order (the opposite of
/// C3 items): a sidecar is appended to by several authors and merged per
/// section, so a canonical order is what makes two hosts' files converge.
/// There is no display order to preserve — the anchor is the section, not a
/// position in a list. Comments sort chronologically because a comment list
/// *is* a thread and reads in that order.
class WebworkCollaborationCodec {
  const WebworkCollaborationCodec();

  String encode(WebworkCollaboration collaboration) {
    final sectionIds = collaboration.sections.keys.toList()..sort();
    final sectionsMap = <String, Object?>{};
    for (final id in sectionIds) {
      final bucket = collaboration.sections[id]!;
      if (bucket.isEmpty) continue;
      sectionsMap[id] = bucket.toMap();
    }
    return webworkEmitYamlDocument({
      'collaboration': {
        'version': WebworkCollaboration.formatVersion,
        'sections': sectionsMap,
      },
    });
  }

  /// One bucket's YAML fragment — what a KDBX entry's `webwork.content` holds
  /// (§2.2), and what §6.2's fenced block carries.
  ///
  /// Deliberately **not** `webworkEmitCanonicalFragment`: that sorts keys, which would
  /// give `appointments, comments, todos` and break the §1.5 field order. The
  /// order comes from [WebworkSectionAnnotations.toMap], so a bucket's bytes
  /// here are the same bytes the plaintext sidecar writes under that section's
  /// key — which is what makes the yaml↔kdbx conversion a re-container rather
  /// than a re-serialization.
  String encodeBucket(WebworkSectionAnnotations bucket) =>
      webworkEmitYamlDocument(bucket.toMap());

  /// The inverse of [encodeBucket]. An empty or blank fragment is an empty
  /// bucket — a bucket that states nothing and one that is absent must not
  /// decode differently.
  WebworkSectionAnnotations decodeBucket(String fragment) {
    if (fragment.trim().isEmpty) return WebworkSectionAnnotations();
    final doc = yaml.loadYaml(fragment);
    if (doc == null) return WebworkSectionAnnotations();
    if (doc is! Map) {
      throw const FormatException('Collaboration bucket is not a YAML map');
    }
    return WebworkSectionAnnotations.fromMap(doc);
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
        sections[entry.key.toString()] =
            WebworkSectionAnnotations.fromMap(bucket);
      }
    }
    return WebworkCollaboration(sections: sections);
  }
}
