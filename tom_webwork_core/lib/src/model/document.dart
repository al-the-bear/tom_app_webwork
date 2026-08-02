import 'dart:async';

import 'change_event.dart';
import 'conflict.dart';
import 'errors.dart';
import 'preferences.dart';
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

  /// Document-scoped preferences (format spec §5.7 / §6.7).
  ///
  /// Read-only from outside: the one write path is [updatePreferences], so
  /// that every change to them is a mutation on the change stream rather than
  /// a side channel (S8).
  WebworkPreferences get preferences => _preferences;
  WebworkPreferences _preferences;

  /// §8.4 records of conflicts nobody has resolved yet, keyed by section.
  ///
  /// One record per section: a second unresolved conflict on the same section
  /// supersedes the first, because the live section already holds the newer
  /// auto-chosen winner and the older loser is history in its own right.
  final Map<String, WebworkConflictRecord> _conflicts = {};

  final StreamController<WebworkChangeEvent> _changes =
      StreamController<WebworkChangeEvent>.broadcast(sync: true);

  /// Broadcast change stream (spec_core_model §8.2). Events are emitted after
  /// the mutation is applied, synchronously in mutation order.
  Stream<WebworkChangeEvent> get changes => _changes.stream;

  /// Whether the in-memory document differs from the last loaded/saved state.
  bool get dirty => _dirty;
  bool _dirty = false;

  WebworkDocument({
    required this.rootId,
    Map<String, WebworkSection>? sections,
    WebworkPreferences preferences = WebworkPreferences.empty,
    this.formatVersion = currentFormatVersion,
    this.version = 0,
  })  : sections = sections ?? {},
        _preferences = preferences;

  WebworkSection get root =>
      sections[rootId] ??
      (throw StateError('Root section $rootId is missing from the document'));

  void add(WebworkSection section) => sections[section.id] = section;

  /// Records that the in-memory state now matches what is stored. Called by
  /// the stores after a load and after a successful save.
  void markClean() => _dirty = false;

  /// Replaces one group of [preferences] wholesale — the D2 §2.3 mutation, and
  /// the **only** write path to document preferences.
  ///
  /// Whole-group rather than key-by-key because a half-authored permission set
  /// is a set nobody authored. Passing null for [mapping] removes the group.
  ///
  /// Only groups this build knows ([WebworkPreferences.knownGroups]) may be
  /// written or removed: an unknown group is preserved verbatim on rewrite
  /// (§5.7), and a build that cannot validate a group must not be able to
  /// destroy it either.
  ///
  /// Emits a [WebworkChangeKind.preferencesChanged] event with a **null**
  /// `sectionId` and does not touch any section's `modified`.
  void updatePreferences(
    String group,
    Map<String, Object?>? mapping, {
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    if (!WebworkPreferences.knownGroups.contains(group)) {
      throw WebworkFormatException(
        'preference group "$group" is not known to this build. Unknown groups '
        'are preserved verbatim and cannot be written or removed through '
        'updatePreferences.',
      );
    }
    final next = _preferences.withGroup(group, mapping);
    if (next == _preferences) return;
    _preferences = next;
    _dirty = true;
    _emit(WebworkChangeEvent(
      kind: WebworkChangeKind.preferencesChanged,
      origin: origin,
      group: group,
    ));
  }

  // ── §8.4 conflict records ───────────────────────────────────────────────

  /// The unresolved conflicts this document carries, in the order they were
  /// recorded. Read-only: the write paths are [recordConflict],
  /// [resolveConflict] and [adoptConflicts], so that the queue cannot diverge
  /// from the change stream (S8).
  List<WebworkConflictRecord> get conflicts =>
      List.unmodifiable(_conflicts.values);

  bool get hasConflicts => _conflicts.isNotEmpty;

  WebworkConflictRecord? conflictFor(String sectionId) =>
      _conflicts[sectionId];

  /// Records that [sectionId] was settled automatically and still needs a
  /// person — §8.4. Called by the merge, which is the only thing that can know
  /// it; [retained] is the losing state, which the next save stores and names.
  void recordConflict(
    WebworkConflictRecord record, {
    WebworkChangeOrigin origin = WebworkChangeOrigin.merge,
  }) {
    _conflicts[record.sectionId] = record;
    _dirty = true;
    _emit(WebworkChangeEvent(
      sectionId: record.sectionId,
      kind: WebworkChangeKind.conflictsChanged,
      origin: origin,
    ));
  }

  /// Removes the record for [sectionId] — §8.4's "resolving a conflict removes
  /// its record; the superseded states remain in history".
  ///
  /// Deliberately does **not** touch history or the live section: accepting a
  /// side is an ordinary section mutation the caller makes first, and this
  /// records only that nobody has to look at it again. Returns whether there
  /// was anything to resolve.
  bool resolveConflict(
    String sectionId, {
    WebworkChangeOrigin origin = WebworkChangeOrigin.user,
  }) {
    if (_conflicts.remove(sectionId) == null) return false;
    _dirty = true;
    _emit(WebworkChangeEvent(
      sectionId: sectionId,
      kind: WebworkChangeKind.conflictsChanged,
      origin: origin,
    ));
    return true;
  }

  /// Adopts [records] as the stored set — the stores' load path, which is not
  /// a user mutation and so leaves [dirty] alone.
  void adoptConflicts(
    Iterable<WebworkConflictRecord> records, {
    WebworkChangeOrigin origin = WebworkChangeOrigin.load,
  }) {
    _conflicts
      ..clear()
      ..addEntries(records.map((r) => MapEntry(r.sectionId, r)));
    for (final record in _conflicts.values) {
      _emit(WebworkChangeEvent(
        sectionId: record.sectionId,
        kind: WebworkChangeKind.conflictsChanged,
        origin: origin,
      ));
    }
  }

  /// Adopts [preferences] as the stored state — used by the stores on load and
  /// by merge, neither of which is a user mutation. Emits a `load`/`merge`
  /// event so incremental consumers still see the transition.
  void adoptPreferences(
    WebworkPreferences preferences, {
    WebworkChangeOrigin origin = WebworkChangeOrigin.load,
  }) {
    _preferences = preferences;
    for (final group in preferences.groupNames) {
      _emit(WebworkChangeEvent(
        kind: WebworkChangeKind.preferencesChanged,
        origin: origin,
        group: group,
      ));
    }
  }

  void _emit(WebworkChangeEvent event) {
    if (!_changes.isClosed) _changes.add(event);
  }

  /// Releases the change stream. A document that is closed emits nothing more.
  Future<void> dispose() => _changes.close();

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
  WebworkDocument clone() {
    final copy = WebworkDocument(
      rootId: rootId,
      formatVersion: formatVersion,
      version: version,
      preferences: _preferences.clone(),
      sections: {
        for (final e in sections.entries) e.key: e.value.clone(),
      },
    );
    // Copied silently rather than through [adoptConflicts]: a clone has no
    // listeners yet, and a copy is not a transition anyone observed.
    for (final record in _conflicts.values) {
      copy._conflicts[record.sectionId] = record.clone();
    }
    return copy;
  }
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
