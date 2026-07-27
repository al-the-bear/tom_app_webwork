import 'dart:typed_data';

import 'package:kdbx/kdbx.dart';

import '../model/document.dart';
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
    final existing = <String, KdbxEntry>{
      for (final entry in group.entries) canonicalFromKdbxUuid(entry.uuid): entry,
    };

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

    // Sections no longer in the document → recycle bin.
    for (final stale in existing.values) {
      file.deleteEntry(stale);
    }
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
      doc.add(_readSection(entry));
    }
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
