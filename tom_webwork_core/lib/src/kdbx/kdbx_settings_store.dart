import 'package:kdbx/kdbx.dart';

/// The user-settings container `settings.webwork.kdbx` (D3 §1.2).
///
/// **This class knows no group names.** It offers group access, entry access,
/// and the sole-entry `webwork.content` fragment accessors that D3 §1.2's
/// single-entry groups (`preferences`, `scripting`, `conversion-service`) are
/// built from — and nothing else. Every actual group (`tokens`, `keys`,
/// `identity`, `locations`, `scripting`, …) is a **caller**, so the §1.2 table
/// is an open registry in fact and not merely in prose: adding a group is
/// adding a consumer, never an edit here (seam S23).
///
/// The consequence worth stating: this file must not grow a `switch` on a group
/// name, a group enum, or a validation table. The moment it does, the registry
/// has closed.
class WebworkKdbxSettingsStore {
  /// Meta custom-data marking the container as a settings file (D3 §1.2).
  static const metaMarker = 'webwork.settings';
  static const metaVersion = 'webwork.settingsVersion';

  /// Version of the settings layout this build writes.
  static const currentVersion = '1.0';

  /// The one string field a single-entry group carries. Same key as a
  /// document section's content field on purpose: it is the same idea —
  /// a deterministic YAML fragment parked on a KDBX entry.
  static final keyContent = KdbxKey('webwork.content');

  final KdbxFile file;

  WebworkKdbxSettingsStore(this.file);

  /// Creates a fresh settings container.
  static WebworkKdbxSettingsStore create(
    KdbxFormat format,
    Credentials credentials, {
    String name = 'settings',
  }) =>
      WebworkKdbxSettingsStore(format.create(credentials, name))..markAsSettings();

  /// Whether [file] carries the §1.2 settings markers.
  bool get isSettingsContainer =>
      file.body.meta.customData[metaMarker] == 'true';

  /// The layout version recorded in the container, or null when unmarked.
  String? get settingsVersion => file.body.meta.customData[metaVersion];

  /// Writes the §1.2 markers. Idempotent.
  void markAsSettings() {
    file.body.meta.customData[metaMarker] = 'true';
    file.body.meta.customData[metaVersion] = currentVersion;
  }

  // ── Groups & entries ────────────────────────────────────────────────────

  /// Group names present in the container. Not a registry — just what is
  /// there, which is how a settings UI can show a group this build predates.
  List<String> get groupNames =>
      [for (final group in file.body.rootGroup.groups) group.name.get() ?? ''];

  /// The group named [name], created on demand.
  KdbxGroup group(String name) {
    final root = file.body.rootGroup;
    for (final existing in root.groups) {
      if (existing.name.get() == name) return existing;
    }
    return file.createGroup(parent: root, name: name);
  }

  /// Entries of [groupName], in file order.
  List<KdbxEntry> entries(String groupName) => group(groupName).entries.toList();

  /// The entry of [groupName] whose Title is [title], or null.
  KdbxEntry? entryByTitle(String groupName, String title) {
    for (final entry in group(groupName).entries) {
      if (entry.getString(KdbxKeyCommon.TITLE)?.getText() == title) return entry;
    }
    return null;
  }

  /// The entry of [groupName] titled [title], created (and titled) on demand.
  KdbxEntry requireEntryByTitle(String groupName, String title) {
    final existing = entryByTitle(groupName, title);
    if (existing != null) return existing;
    final target = group(groupName);
    final entry = KdbxEntry.create(file, target);
    target.addEntry(entry);
    entry.setString(KdbxKeyCommon.TITLE, PlainValue(title));
    return entry;
  }

  /// Removes the entry of [groupName] titled [title], if present.
  void removeEntryByTitle(String groupName, String title) {
    final entry = entryByTitle(groupName, title);
    if (entry != null) file.deleteEntry(entry);
  }

  // ── Single-entry (fragment) groups ──────────────────────────────────────

  /// The `webwork.content` fragment of a **single-entry** group, or null when
  /// the group states nothing.
  ///
  /// "The sole entry" is read as *the first* rather than *the only* one so a
  /// container written by a build with a different idea of the group still
  /// yields a value instead of an error — settings are advisory, and a
  /// settings file that cannot be read at all is worse than one read
  /// conservatively.
  String? readFragment(String groupName) {
    final entries = group(groupName).entries;
    if (entries.isEmpty) return null;
    return entries.first.getString(keyContent)?.getText();
  }

  /// Replaces the `webwork.content` fragment of a single-entry group. A null or
  /// blank [fragment] removes the entry, so "states nothing" has exactly one
  /// on-disk representation.
  void writeFragment(String groupName, String? fragment) {
    final target = group(groupName);
    final existing = target.entries.isEmpty ? null : target.entries.first;
    if (fragment == null || fragment.trim().isEmpty) {
      if (existing != null) file.deleteEntry(existing);
      return;
    }
    final entry = existing ?? requireEntryByTitle(groupName, groupName);
    if (entry.getString(keyContent)?.getText() == fragment) return;
    entry.setString(keyContent, PlainValue(fragment));
  }

  Future<List<int>> saveBytes() => file.save();
}
