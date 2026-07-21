import 'package:yaml/yaml.dart' as yaml;

import '../yaml/yaml_writer.dart';
import 'appointment.dart';

/// The §6.1 sidecar collaboration store: section-anchored annotations shared
/// by **all documents in a folder**, keyed by the stable section UUID.
///
/// This models the *content* of the folder's one collaboration file
/// (`collaboration.webwork.kdbx`, or the parallel `.zip`); the container
/// wiring reuses the swb1 bundle/KDBX stores. Only **appointments** are
/// modeled so far — comments and todos are the same shape (a list per
/// annotation kind under the section's bucket) and follow in production work.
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

  /// All `(sectionId, appointment)` pairs across every bucket.
  Iterable<(String, WebworkAppointment)> get allAppointments sync* {
    for (final entry in sections.entries) {
      for (final appointment in entry.value.appointments) {
        yield (entry.key, appointment);
      }
    }
  }
}

/// The annotations anchored on one section.
class WebworkSectionAnnotations {
  final List<WebworkAppointment> appointments;

  WebworkSectionAnnotations({List<WebworkAppointment>? appointments})
      : appointments = appointments ?? [];

  bool get isEmpty => appointments.isEmpty;
}

/// Deterministic YAML codec for the collaboration store content.
///
/// Sections are sorted by UUID and appointments by (start, id), so every
/// save yields byte-identical output — the same determinism contract the
/// bundle store relies on for history snapshots.
class WebworkCollaborationCodec {
  const WebworkCollaborationCodec();

  String encode(WebworkCollaboration collaboration) {
    final sectionIds = collaboration.sections.keys.toList()..sort();
    final sectionsMap = <String, Object?>{};
    for (final id in sectionIds) {
      final bucket = collaboration.sections[id]!;
      if (bucket.isEmpty) continue;
      sectionsMap[id] = {
        'appointments': [
          for (final a
              in WebworkCalendarCodec.sortedAppointments(bucket.appointments))
            a.toMap(),
        ],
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
        sections[entry.key.toString()] = WebworkSectionAnnotations(
          appointments: [
            if (rawAppointments is List)
              for (final item in rawAppointments)
                WebworkAppointment.fromMap(item as Map<dynamic, dynamic>),
          ],
        );
      }
    }
    return WebworkCollaboration(sections: sections);
  }
}
