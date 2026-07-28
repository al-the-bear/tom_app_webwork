import 'dart:typed_data';

import 'package:kdbx/kdbx.dart';

import '../model/document.dart';
import '../model/preferences.dart';
import '../model/section.dart';
import '../yaml/section_codec.dart';
import 'uuid_convert.dart';

/// KDBX container serializer (`mydoc.webwork.kdbx`, AuthPass on-disk format).
///
/// Section ↔ entry mapping (strategy §5.1, symmetric with the bundle):
///
/// * entry UUID = section id; entry Title = headline; native Tags =
///   categories; native Times = created/modified;
/// * string field `webwork.type` = the node type;
/// * string field `webwork.content` = the **same YAML fragment** the bundle
///   would write to the section file — except for password sections, which
///   use only native KDBX fields (UserName/Password/URL) and carry **no**
///   `webwork.content` (P7: passwords are KDBX-only).
///   The `webwork.*` values are entry *string fields* (not entry custom
///   data) on purpose: string-field writes go through the entry's
///   `modify()` and therefore push a `KdbxEntry.history` snapshot, giving
///   the KDBX side the same per-section history the bundle's `.history/`
///   provides — entry custom-data writes would bypass history;
/// * meta custom-data: `webwork.rootEntry`, `webwork.formatVersion`,
///   `webwork.version`.
///
/// This library entry point (`tom_webwork_kdbx.dart`) is the only place `kdbx`
/// (GPL-3.0) is imported — the plaintext path stays kdbx-free.
class WebworkKdbxStore {
  static final keyType = KdbxKey('webwork.type');
  static final keyContent = KdbxKey('webwork.content');
  static const keyRootEntry = 'webwork.rootEntry';
  static const keyFormatVersion = 'webwork.formatVersion';
  static const keyVersion = 'webwork.version';

  /// The reserved asset-store entry (§6.6, D21). Not built in wave 1, but the
  /// read algorithm must already skip it — a wave-2 container opened by a
  /// wave-1 build must not grow a bogus section, and must not lose its assets.
  static const assetsEntryUuid = '00000000-0000-4000-8000-000000000021';

  /// The reserved preferences entry (§6.7). Its `webwork.content` is the
  /// document's `preferences:` mapping as a canonical fragment — byte-identical
  /// with the bundle manifest block's value.
  static const preferencesEntryUuid = '00000000-0000-4000-8000-000000000032';

  /// Title of the reserved preferences entry (§6.7). The Title of a section
  /// entry is its headline; a reserved entry has no headline, so the fixed
  /// string is there purely so a KDBX browser shows something meaningful.
  static const preferencesEntryTitle = 'Webwork Preferences';

  /// `webwork.type` values that mark a **reserved** entry: document-scoped data
  /// rather than a section (§6.4).
  static const preferencesEntryType = 'preferences';
  static const assetsEntryType = 'assets';
  static const reservedEntryTypes = <String>{
    preferencesEntryType,
    assetsEntryType,
  };

  /// Whether [entry] is **not** a Webwork section — a reserved document-scoped
  /// entry (§6.4/§6.6/§6.7) or a foreign entry some other KDBX application put
  /// in the file.
  ///
  /// The discriminator is deliberately *the absence of a section type*, not
  /// membership of [reservedEntryTypes]: a wave-1 build must skip a wave-2
  /// asset store, and a TomPass entry, without having been told they exist.
  /// Everything this returns true for is read-skipped **and write-untouched** —
  /// a build that cannot interpret an entry must not be able to destroy it.
  static bool isNonSectionEntry(KdbxEntry entry) {
    final typeName = entry.getString(keyType)?.getText();
    if (typeName == null || typeName.isEmpty) return true;
    return WebworkSectionType.tryParse(typeName) == null;
  }

  final KdbxFormat format;
  final SectionCodec codec;

  WebworkKdbxStore({KdbxFormat? format, this.codec = const SectionCodec()})
      : format = format ?? KdbxFormat();

  // ── Write ───────────────────────────────────────────────────────────────

  /// Creates a fresh KDBX file for [doc] (KDBX 4.0, Argon2 via the pure-Dart
  /// PointyCastle implementation).
  KdbxFile create(
    WebworkDocument doc,
    Credentials credentials, {
    String name = 'webwork',
  }) {
    final file = format.create(credentials, name);
    writeInto(doc, file);
    return file;
  }

  /// Writes [doc] into an existing [file] in place.
  ///
  /// Modified entries automatically receive a KDBX history snapshot
  /// (`KdbxEntry.onBeforeModify` pushes the previous state), giving the same
  /// per-section history the bundle provides via `.history/`. The
  /// `webwork.version` counter is bumped on every write.
  ///
  /// [extraHistory] carries versions that must be *retained* without becoming
  /// current — merge losers, above all. They are pushed straight into the
  /// entry's KDBX history, which is this format's `.history/<uuid>/…`: the
  /// argument, the meaning and the caller are identical to
  /// `WebworkBundleStore.save(extraHistory: …)`, only the storage mechanism
  /// differs.
  void writeInto(
    WebworkDocument doc,
    KdbxFile file, {
    Map<String, WebworkSection> extraHistory = const {},
  }) {
    final meta = file.body.meta.customData;
    final oldVersion = int.tryParse(meta[keyVersion] ?? '') ?? doc.version;
    final newVersion = oldVersion + 1;
    meta[keyRootEntry] = doc.rootId;
    meta[keyFormatVersion] = doc.formatVersion;
    meta[keyVersion] = newVersion.toString();
    doc.version = newVersion;

    final group = file.body.rootGroup;
    final existing = <String, KdbxEntry>{};
    KdbxEntry? preferencesEntry;
    for (final entry in group.entries) {
      final entryId = canonicalFromKdbxUuid(entry.uuid);
      if (isNonSectionEntry(entry)) {
        // The one reserved entry this build owns; every other non-section entry
        // is left exactly where it is, and so survives the stale sweep below.
        if (entryId == preferencesEntryUuid) preferencesEntry = entry;
        continue;
      }
      existing[entryId] = entry;
    }

    final live = <String, KdbxEntry>{};
    for (final section in doc.sections.values) {
      var entry = existing.remove(section.id);
      if (entry == null) {
        entry = KdbxEntry.create(file, group)
          ..assignUuid(kdbxUuidFromCanonical(section.id));
        group.addEntry(entry);
      }
      _writeSection(section, entry);
      live[section.id] = entry;
    }

    // Retained-but-not-current versions. A section that is no longer in the
    // document has no entry to hang history off, so its loser is dropped
    // rather than resurrecting a deleted section.
    for (final retained in extraHistory.entries) {
      live[retained.key]?.history.add(
            _historySnapshot(retained.value, file, group),
          );
    }

    _writePreferences(doc, file, group, preferencesEntry);

    // Sections no longer in the document → recycle bin. Non-section entries
    // never entered [existing], so they cannot be swept.
    for (final stale in existing.values) {
      file.deleteEntry(stale);
    }
    doc.markClean();
  }

  /// Writes the §6.7 reserved preferences entry from [doc]'s preferences.
  ///
  /// The entry carries **only** `webwork.type` / `webwork.content` and a fixed
  /// Title: it is not a section, so it has no categories, no times worth
  /// tracking and no protected values. An empty mapping removes the entry
  /// entirely — the exact counterpart of the bundle's absent `preferences:`
  /// key, so the two modes agree on "states nothing" as well as on content.
  void _writePreferences(
    WebworkDocument doc,
    KdbxFile file,
    KdbxGroup group,
    KdbxEntry? existing,
  ) {
    final fragment = doc.preferences.encode();
    if (fragment.isEmpty) {
      if (existing != null) file.deleteEntry(existing);
      return;
    }
    var entry = existing;
    if (entry == null) {
      entry = KdbxEntry.create(file, group)
        ..assignUuid(kdbxUuidFromCanonical(preferencesEntryUuid));
      group.addEntry(entry);
    } else if (entry.getString(keyContent)?.getText() == fragment) {
      return; // Untouched — no spurious history snapshot.
    }
    entry.setString(KdbxKeyCommon.TITLE, PlainValue(preferencesEntryTitle));
    entry.setString(keyType, PlainValue(preferencesEntryType));
    entry.setString(keyContent, PlainValue(fragment));
  }

  /// A detached history-only entry holding [section].
  ///
  /// It is never added to [group] — only to a live entry's `history`, which is
  /// where KDBX serializes it.
  KdbxEntry _historySnapshot(
    WebworkSection section,
    KdbxFile file,
    KdbxGroup group,
  ) {
    final entry = KdbxEntry.create(file, group, isHistoryEntry: true)
      ..assignUuid(kdbxUuidFromCanonical(section.id));
    _writeSection(section, entry);
    return entry;
  }

  void _writeSection(WebworkSection section, KdbxEntry entry) {
    final isPassword = section.type == WebworkSectionType.password;
    final fragment = isPassword ? null : codec.encode(section);

    // Skip untouched sections so no spurious history entries accumulate.
    if (!isPassword &&
        entry.getString(keyContent)?.getText() == fragment &&
        entry.getString(KdbxKeyCommon.TITLE)?.getText() == section.headline) {
      return;
    }

    entry.setString(KdbxKeyCommon.TITLE, PlainValue(section.headline));
    entry.tags.set(section.categories.join(';'));
    entry.setString(keyType, PlainValue(section.type.name));
    if (isPassword) {
      final username = section.content['username'] as String?;
      final password = section.content['password'] as String?;
      final url = section.content['url'] as String?;
      entry.setString(
        KdbxKeyCommon.USER_NAME,
        username == null ? null : PlainValue(username),
      );
      entry.setString(
        KdbxKeyCommon.PASSWORD,
        password == null ? null : ProtectedValue.fromString(password),
      );
      entry.setString(KdbxKeyCommon.URL, url == null ? null : PlainValue(url));
    } else {
      entry.setString(keyContent, PlainValue(fragment!));
    }
    entry.times.creationTime.set(section.created);
    entry.times.lastModificationTime.set(section.modified);
  }

  // ── Read ────────────────────────────────────────────────────────────────

  /// Rebuilds the document model from a KDBX file.
  WebworkDocument read(KdbxFile file) {
    final meta = file.body.meta.customData;
    final rootId = meta[keyRootEntry] ??
        (throw StateError('KDBX file has no $keyRootEntry meta custom-data — '
            'not a Webwork container'));
    final doc = WebworkDocument(
      rootId: rootId,
      formatVersion:
          meta[keyFormatVersion] ?? WebworkDocument.currentFormatVersion,
      version: int.tryParse(meta[keyVersion] ?? '') ?? 0,
    );
    for (final entry in file.body.rootGroup.entries) {
      if (isNonSectionEntry(entry)) {
        if (canonicalFromKdbxUuid(entry.uuid) == preferencesEntryUuid) {
          doc.adoptPreferences(WebworkPreferences.decode(
            entry.getString(keyContent)?.getText() ?? '',
            location: 'KDBX entry $preferencesEntryUuid',
          ));
        }
        // Any other non-section entry is skipped, not dropped: it stays in the
        // file untouched (see [writeInto]) and simply never becomes a section.
        continue;
      }
      doc.add(_readSection(entry));
    }
    doc.markClean();
    return doc;
  }

  WebworkSection _readSection(KdbxEntry entry) {
    final id = canonicalFromKdbxUuid(entry.uuid);
    final typeName = entry.getString(keyType)?.getText() ??
        (throw StateError('Entry $id has no webwork.type string field'));
    final type = WebworkSectionType.parse(typeName);
    if (type == WebworkSectionType.password) {
      final tags = entry.tags.get() ?? '';
      return WebworkSection(
        id: id,
        type: type,
        headline: entry.getString(KdbxKeyCommon.TITLE)?.getText() ?? '',
        categories: tags.isEmpty ? [] : tags.split(';'),
        created: entry.times.creationTime.get() ?? DateTime.now().toUtc(),
        modified:
            entry.times.lastModificationTime.get() ?? DateTime.now().toUtc(),
        content: {
          if (entry.getString(KdbxKeyCommon.USER_NAME) != null)
            'username': entry.getString(KdbxKeyCommon.USER_NAME)!.getText(),
          if (entry.getString(KdbxKeyCommon.PASSWORD) != null)
            'password': entry.getString(KdbxKeyCommon.PASSWORD)!.getText(),
          if (entry.getString(KdbxKeyCommon.URL) != null)
            'url': entry.getString(KdbxKeyCommon.URL)!.getText(),
        },
      );
    }
    final fragment = entry.getString(keyContent)?.getText() ??
        (throw StateError('Entry $id has no webwork.content string field'));
    final section = codec.decode(fragment);
    if (section.id != id) {
      throw StateError(
        'Entry UUID $id does not match section id ${section.id} in its '
        'webwork.content fragment',
      );
    }
    return section;
  }

  // ── Bytes / merge ───────────────────────────────────────────────────────

  Future<Uint8List> saveBytes(KdbxFile file) => file.save();

  Future<KdbxFile> load(Uint8List bytes, Credentials credentials) =>
      format.read(bytes, credentials);

  /// Merges [other] into [into] using the kdbx-native per-entry merge.
  ///
  /// Both files must share the same root-group UUID (i.e. be divergent
  /// copies of the same document). Note: `KdbxFile.merge` is marked
  /// "not yet finished" upstream but works for divergent copies; the
  /// Webwork-side per-UUID merge (`mergeDocuments`) is the fallback.
  MergeContext merge(KdbxFile into, KdbxFile other) => into.merge(other);
}
