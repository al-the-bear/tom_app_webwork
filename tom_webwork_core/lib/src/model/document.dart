import 'ref.dart';
import 'section.dart';

/// The in-memory Webwork document: a set of sections keyed by UUID plus a
/// root pointer. Both serializations (YAML bundle and KDBX container) target
/// this one model.
class WebworkDocument {
  /// Current format version of the on-disk representation.
  static const currentFormatVersion = '1.0';

  String formatVersion;

  /// Monotonic save counter; bumped by the stores on every save.
  int version;

  /// UUID of the root section.
  String rootId;

  /// All sections of this document, keyed by UUID.
  final Map<String, WebworkSection> sections;

  WebworkDocument({
    required this.rootId,
    Map<String, WebworkSection>? sections,
    this.formatVersion = currentFormatVersion,
    this.version = 0,
  }) : sections = sections ?? {};

  WebworkSection get root =>
      sections[rootId] ??
      (throw StateError('Root section $rootId is missing from the document'));

  void add(WebworkSection section) => sections[section.id] = section;

  /// Resolves a `$ref`: internal refs against this document, external refs
  /// against [externalDocs] (keyed by document locator). Returns `null` when
  /// the target is unknown.
  WebworkSection? resolveRef(
    WebworkRef ref, {
    Map<String, WebworkDocument> externalDocs = const {},
  }) {
    if (ref.isInternal) return sections[ref.sectionId];
    return externalDocs[ref.documentLocator]?.sections[ref.sectionId];
  }

  /// Deep copy of the whole document.
  WebworkDocument clone() => WebworkDocument(
        rootId: rootId,
        formatVersion: formatVersion,
        version: version,
        sections: {
          for (final e in sections.entries) e.key: e.value.clone(),
        },
      );
}

/// Result of stripping password sections for a plaintext (YAML) save.
class PasswordStripResult {
  final WebworkDocument document;

  /// One human-readable warning per stripped password section; the bundle
  /// store lists these in the manifest (`warnings:`).
  final List<String> warnings;

  const PasswordStripResult({required this.document, required this.warnings});
}

/// Removes all [WebworkSectionType.password] sections (P7: passwords are
/// KDBX-only) and every child reference to them, returning the cleaned
/// document plus one listed warning per stripped section.
PasswordStripResult stripPasswordSections(WebworkDocument doc) {
  final stripped = doc.clone();
  final removedIds = <String>{};
  stripped.sections.removeWhere((id, section) {
    if (section.type == WebworkSectionType.password) {
      removedIds.add(id);
      return true;
    }
    return false;
  });
  for (final section in stripped.sections.values) {
    section.children.removeWhere(
      (child) =>
          child.ref.isInternal && removedIds.contains(child.ref.sectionId),
    );
  }
  final warnings = [
    for (final id in removedIds)
      'Password section $id ("${doc.sections[id]!.headline}") was stripped: '
          'password sections are KDBX-only and cannot be stored in a '
          'plaintext YAML bundle.',
  ];
  return PasswordStripResult(document: stripped, warnings: warnings);
}
