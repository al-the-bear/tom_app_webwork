import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:kdbx/kdbx.dart';
import 'package:yaml/yaml.dart' as yaml;

import '../model/asset.dart';
import '../model/content_hash.dart';
import '../model/conflict.dart';
import '../model/document.dart';
import '../model/errors.dart';
import '../model/format_migration.dart';
import '../model/format_version.dart';
import '../model/password_fields.dart';
import '../model/preferences.dart';
import '../model/protected_value.dart';
import '../model/ref.dart';
import '../model/section.dart';
import '../store/bundle_store.dart' show webworkHistoryDepth;
import '../yaml/section_codec.dart';
import '../yaml/yaml_writer.dart';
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
///   `webwork.version`, `webwork.conflicts` (§8.4).
///
/// This library entry point (`tom_webwork_kdbx.dart`) is the only place `kdbx`
/// (GPL-3.0) is imported — the plaintext path stays kdbx-free.
class WebworkKdbxStore {
  static final keyType = KdbxKey('webwork.type');
  static final keyContent = KdbxKey('webwork.content');
  @visibleForTesting
  static const keyRootEntry = 'webwork.rootEntry';
  static const keyFormatVersion = 'webwork.formatVersion';
  @visibleForTesting
  static const keyVersion = 'webwork.version';

  /// The native KDBX `Notes` string field — a password section's
  /// `content.notes` (§6.2, §7.6). The `kdbx` library names no constant for
  /// it, so it is spelled here once.
  static final keyNotes = KdbxKey('Notes');

  /// The §8.4 unresolved-conflict list, as a canonical YAML fragment.
  ///
  /// Meta custom-data, not an entry: the list is document-scoped, like the
  /// three keys above it. §6.2's "`webwork.*` must be entry *string* fields"
  /// rule exists so that per-entry writes push a history snapshot, and this
  /// value belongs to no entry — it is the index *into* those histories.
  @visibleForTesting
  static const keyConflicts = 'webwork.conflicts';

  /// The reserved asset-store entry (§6.6, D21): every asset's bytes as a
  /// binary attachment keyed by its id, and the metadata map as its
  /// `webwork.content`.
  @visibleForTesting
  static const assetsEntryUuid = '00000000-0000-4000-8000-000000000021';

  /// Title of the reserved asset entry (§6.6) — informational, for a KDBX
  /// browser.
  static const _assetsEntryTitle = 'Webwork Assets';

  /// The reserved preferences entry (§6.7). Its `webwork.content` is the
  /// document's `preferences:` mapping as a canonical fragment — byte-identical
  /// with the bundle manifest block's value.
  @visibleForTesting
  static const preferencesEntryUuid = '00000000-0000-4000-8000-000000000032';

  /// Title of the reserved preferences entry (§6.7). The Title of a section
  /// entry is its headline; a reserved entry has no headline, so the fixed
  /// string is there purely so a KDBX browser shows something meaningful.
  @visibleForTesting
  static const preferencesEntryTitle = 'Webwork Preferences';

  /// `webwork.type` values that mark a **reserved** entry: document-scoped data
  /// rather than a section (§6.4).
  @visibleForTesting
  static const preferencesEntryType = 'preferences';
  @visibleForTesting
  static const assetsEntryType = 'assets';
  static const _reservedEntryTypes = <String>{
    preferencesEntryType,
    assetsEntryType,
  };

  /// Whether [entry] is **not** a Webwork section — a reserved document-scoped
  /// entry (§6.4/§6.6/§6.7) or a foreign entry some other KDBX application put
  /// in the file.
  ///
  /// The discriminator is deliberately *the absence of a section type*, not
  /// membership of [_reservedEntryTypes]: a wave-1 build must skip a wave-2
  /// asset store, and a TomPass entry, without having been told they exist.
  /// Everything this returns true for is read-skipped **and write-untouched** —
  /// a build that cannot interpret an entry must not be able to destroy it.
  ///
  /// **An unknown type is not enough to make an entry a non-section** (D6 §1,
  /// D1 §6.4 as amended by woneqr44). An entry whose `webwork.content` is a
  /// section fragment — a mapping whose `type` is the entry's `webwork.type`
  /// and whose `id` is the entry's UUID — is a section of a type a later build
  /// added, and loads as an **opaque section**: in the tree, drawn as a
  /// placeholder, and written back byte-for-byte. Everything else with an
  /// unknown type — a reserved entry of a later wave, whose content is
  /// document-scoped data, or anything that does not decode — stays a
  /// non-section, read-skipped and write-untouched. The reserved types this
  /// build interprets ([_reservedEntryTypes]) are never sections.
  @visibleForTesting
  static bool isNonSectionEntry(KdbxEntry entry) {
    final typeName = entry.getString(keyType)?.getText();
    if (typeName == null || typeName.isEmpty) return true;
    if (WebworkSectionType.tryParse(typeName) != null) return false;
    if (_reservedEntryTypes.contains(typeName)) return true;
    return !_isOpaqueSectionEntry(entry, typeName);
  }

  /// Whether [entry], of the unknown type [typeName], carries a section
  /// fragment of its own — see [isNonSectionEntry].
  static bool _isOpaqueSectionEntry(KdbxEntry entry, String typeName) {
    final fragment = entry.getString(keyContent)?.getText();
    if (fragment == null || fragment.trim().isEmpty) return false;
    final Object? decoded;
    try {
      decoded = webworkToPlain(yaml.loadYaml(fragment));
    } on Object {
      return false;
    }
    if (decoded is! Map) return false;
    final id = decoded['id'];
    if (decoded['type'] != typeName || id is! String) return false;
    try {
      return webworkCanonicalSectionId(id) ==
          webworkCanonicalFromKdbxUuid(entry.uuid);
    } on FormatException {
      return false;
    }
  }

  final KdbxFormat format;
  final WebworkSectionCodec codec;

  /// The §10 migrations a read applies to a container in an older major.
  final WebworkFormatMigrations migrations;

  WebworkKdbxStore({
    KdbxFormat? format,
    this.codec = const WebworkSectionCodec(),
    this.migrations = WebworkFormatMigrations.none,
  }) : format = format ?? KdbxFormat();

  // ── Write ───────────────────────────────────────────────────────────────

  /// Creates a fresh KDBX file for [doc] (KDBX 4.0, Argon2 via the pure-Dart
  /// PointyCastle implementation).
  KdbxFile create(
    WebworkDocument doc,
    Credentials credentials, {
    String name = 'webwork',
    List<String>? warnings,
    int historyDepth = webworkHistoryDepth,
  }) {
    final file = format.create(credentials, name);
    writeInto(doc, file, warnings: warnings, historyDepth: historyDepth);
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
  ///
  /// `webwork.formatVersion` is stamped [WebworkDocument.currentFormatVersion]
  /// (a writer always writes its own version, §10); a [file] already declaring
  /// a newer major is refused with a [WebworkVersionException] naming
  /// [locator] rather than overwritten.
  ///
  /// Refused before the file is touched, with a [WebworkFormatException]
  /// naming [locator]: a document whose root is not one of its sections
  /// (§2.1), and a section whose fragment fails the §3.4 round trip
  /// ([WebworkSectionCodec.encodeChecked]).
  void writeInto(
    WebworkDocument doc,
    KdbxFile file, {
    Map<String, WebworkSection> extraHistory = const {},
    List<String>? warnings,
    int historyDepth = webworkHistoryDepth,
    String? locator,
  }) {
    final meta = file.body.meta.customData;
    final stored = meta[keyFormatVersion];
    if (stored != null) {
      WebworkFormatVersion.checkReadable(stored, location: locator);
    }
    if (!doc.sections.containsKey(doc.rootId)) {
      throw _rootNotASection(doc.rootId, locator);
    }
    final fragments = _checkedFragments(doc, file, extraHistory, locator);
    final oldVersion = int.tryParse(meta[keyVersion] ?? '') ?? doc.version;
    final newVersion = oldVersion + 1;
    meta[keyRootEntry] = doc.rootId;
    meta[keyFormatVersion] = WebworkDocument.currentFormatVersion;
    meta[keyVersion] = newVersion.toString();
    doc
      ..version = newVersion
      ..formatVersion = WebworkDocument.currentFormatVersion;

    final group = file.body.rootGroup;
    final existing = <String, KdbxEntry>{};
    KdbxEntry? preferencesEntry;
    KdbxEntry? assetsEntry;
    for (final entry in group.entries) {
      final entryId = webworkCanonicalFromKdbxUuid(entry.uuid);
      if (isNonSectionEntry(entry)) {
        // The reserved entries this build owns; every other non-section entry
        // is left exactly where it is, and so survives the stale sweep below.
        if (entryId == preferencesEntryUuid) preferencesEntry = entry;
        if (entryId == assetsEntryUuid) assetsEntry = entry;
        continue;
      }
      existing[entryId] = entry;
    }

    // Entries of this file that are **not** live sections — recycled by an
    // earlier write, or moved out of the root group — indexed by UUID.
    //
    // Built at the first miss rather than up front, because the ordinary save
    // has no misses at all and would otherwise pay for a full recursive walk of
    // the container to learn that. Built *once* rather than per miss, because
    // the per-miss walk it replaces made a save that restores m sections cost
    // O(m × entries): measured on a container with 3000 recycled entries,
    // restoring 300 of them took 46 ms and restoring 1000 took 128 ms, against
    // a 20 ms floor for the write itself.
    Map<String, KdbxEntry>? recyclable;

    final live = <String, KdbxEntry>{};
    for (final section in doc.sections.values) {
      var entry = existing.remove(section.id);
      if (entry == null) {
        // A section can come *back*: §8.3 rule 3 makes an edit beat a deletion,
        // so a device that deleted a section and then merged the other side's
        // edit must find the entry it recycled. Minting a fresh one instead
        // would leave two entries sharing a UUID — a malformed file, visible to
        // every other reader of the format — and would sever the section's
        // history at the deletion.
        recyclable ??= _indexRecyclable(group);
        entry = _restoreFromRecycleBin(file, group, recyclable, section.id);
      }
      if (entry == null) {
        entry = KdbxEntry.create(file, group)
          ..assignUuid(webworkKdbxUuidFromCanonical(section.id));
        group.addEntry(entry);
      }
      _writeSection(section, entry, fragment: fragments[section.id]);
      // A live entry is not a deleted one. Another client may have emptied
      // the recycle bin, which records the UUID as permanently deleted, and a
      // client merging two copies removes an entry older than that record.
      // One rule for every entry written: a restored entry never has a
      // record, so it costs a lookup that finds nothing.
      file.clearDeletion(entry.uuid);
      live[section.id] = entry;
    }

    // Retained-but-not-current versions. A section that is no longer in the
    // document has no entry to hang history off, so its loser is dropped
    // rather than resurrecting a deleted section.
    final retainedIndexes = <String, int>{};
    for (final retained in extraHistory.entries) {
      final entry = live[retained.key];
      if (entry == null) continue;
      entry.history.add(_historySnapshot(retained.value, file, group,
          fragment: fragments['history:${retained.key}']));
      retainedIndexes[retained.key] = entry.history.length - 1;
    }

    _writeConflicts(
        doc, file, group, live, retainedIndexes, warnings ?? <String>[]);
    _writePreferences(doc, file, group, preferencesEntry);
    _writeAssets(doc, file, group, assetsEntry);

    // A part the document could not load (D33 §2.5) is not a deleted
    // section: its entry stays, unread and unwritten.
    for (final error in doc.partLoadErrors) {
      if (!live.containsKey(error.sectionId)) existing.remove(error.sectionId);
    }

    // Sections no longer in the document → recycle bin. Non-section entries
    // never entered [existing], so they cannot be swept.
    for (final stale in existing.values) {
      file.deleteEntry(stale);
    }

    // Pruned last, and the order is load-bearing twice over. After
    // `_writeConflicts`, because that is what assigns each record the index it
    // names — and pruning **renumbers** what is left, so the record has to be
    // re-pointed in the same pass that moves it. And after the sweep, because
    // recycling an entry is itself a modification that pushes one more history
    // element: a prune that ran first would leave a just-deleted section at
    // the bound plus one, which is the bound meaning two things depending on
    // what the save happened to do.
    _pruneHistory(doc, file, live, historyDepth);
    doc.markClean();
  }

  /// Every fragment this write may store, keyed by section id (and by
  /// `history:<id>` for [extraHistory]), each checked against the §3.4 round
  /// trip **before** the file is touched — so a refusal leaves it as it was. A
  /// section whose root-group entry already holds exactly its fragment is not
  /// re-checked: it is not rewritten.
  Map<String, String> _checkedFragments(
    WebworkDocument doc,
    KdbxFile file,
    Map<String, WebworkSection> extraHistory,
    String? locator,
  ) {
    final stored = <String, String?>{
      for (final entry in file.body.rootGroup.entries)
        webworkCanonicalFromKdbxUuid(entry.uuid):
            entry.getString(keyContent)?.getText(),
    };
    final fragments = <String, String>{};
    for (final section in doc.sections.values) {
      if (section.type == WebworkSectionType.password) continue;
      final fragment = codec.encode(section);
      fragments[section.id] = stored[section.id] == fragment
          ? fragment
          : codec.encodeChecked(section, location: locator);
    }
    for (final entry in extraHistory.entries) {
      if (entry.value.type == WebworkSectionType.password) continue;
      fragments['history:${entry.key}'] =
          codec.encodeChecked(entry.value, location: locator);
    }
    return fragments;
  }

  /// §2.1: the refusal of a document whose root is not a section — the same
  /// sentence as the bundle store's.
  static WebworkFormatException _rootNotASection(
          String rootId, String? locator) =>
      WebworkFormatException(
        'root $rootId is not a key of sections — a document\'s root must be '
        'one of its sections',
        location: locator,
      );

  /// Every entry under [group] that is **not** a live section, keyed by
  /// canonical UUID — the recycle bin above all, but any subgroup counts.
  ///
  /// A Webwork section is an entry **of the root group**: that is what [read]
  /// walks, and an entry anywhere else is not a section however it got there.
  /// That one rule is the whole membership test, so it is applied here once
  /// instead of on every lookup.
  ///
  /// First match wins on a repeated UUID. Two entries sharing one is a
  /// malformed file that nothing this package can write, so the rule is not a
  /// judgement about which copy is better — it is there so the choice is stated
  /// rather than left to iteration order.
  static Map<String, KdbxEntry> _indexRecyclable(KdbxGroup group) {
    final index = <String, KdbxEntry>{};
    for (final entry in group.getAllEntries()) {
      if (entry.parent == group) continue; // already a live section
      index.putIfAbsent(webworkCanonicalFromKdbxUuid(entry.uuid), () => entry);
    }
    return index;
  }

  /// The entry for [sectionId] in [recyclable], brought back to [group].
  ///
  /// It is moved, the same way `deleteEntry` put it where it is. The
  /// alternative, creating a second entry with the same UUID, produces a file
  /// that is malformed for every reader of the format, not merely for this one,
  /// and drops the section's history at the point it was removed.
  ///
  /// Returns null when this file holds no such entry — which covers two
  /// situations that need no telling apart, because the answer to both is to
  /// mint a fresh entry. The UUID may be genuinely new to the file; or the
  /// recycled entry may be **gone**, a `.webwork.kdbx` being an interoperable
  /// container and AuthPass, KeePass or TomPass being free to empty the recycle
  /// bin between two of our saves. In the second case the section's history
  /// really was destroyed by that client, and starting a new one is the only
  /// thing left to do — see the WONEPRPC60 group.
  ///
  /// That purge also records the UUID in `DeletedObjects`. The write clears
  /// the record for every entry it writes, minted or restored.
  KdbxEntry? _restoreFromRecycleBin(
    KdbxFile file,
    KdbxGroup group,
    Map<String, KdbxEntry> recyclable,
    String sectionId,
  ) {
    final entry = recyclable.remove(sectionId);
    if (entry == null) return null;
    file.move(entry, group);
    return entry;
  }

  /// Brings [doc]'s §8.4 records up to date against this file, and writes them
  /// to [keyConflicts].
  ///
  /// The mode-b `loser` is the **entry-history index** rather than a path,
  /// because that is how a KDBX entry addresses its own past. The three ways a
  /// record gets one mirror the bundle's exactly — a snapshot this write
  /// already pushed ([retainedIndexes]), the index the record already names if
  /// it still resolves, or the loser the record carries, pushed now. The third
  /// is what carries a record through a §9 conversion from mode a, where the
  /// same loser was named by path.
  ///
  /// Indexes stay valid across writes because `KdbxEntry.history` is
  /// append-only; a build that trims history simply falls through to case
  /// three and re-pushes.
  void _writeConflicts(
    WebworkDocument doc,
    KdbxFile file,
    KdbxGroup group,
    Map<String, KdbxEntry> live,
    Map<String, int> retainedIndexes,
    List<String> warnings,
  ) {
    final records = <Map<String, Object?>>[];
    for (final record in doc.conflicts) {
      final entry = live[record.sectionId];
      // No entry, no history to name — the same reason the bundle skips a
      // record for a section its manifest does not list.
      if (entry == null) continue;
      var index = retainedIndexes[record.sectionId] ??
          _storedLoserIndex(record.loser, entry);
      if (index == null) {
        final retained = record.retained;
        if (retained == null) {
          // Nothing left to name: the record's snapshot was already gone when
          // this document was loaded. Dropping it is the only thing a writer
          // can do — §8.4's entry *is* a pointer at a retained state — but
          // dropping it silently would let a section stop being unsettled with
          // no trace, so the save says so (D1 §9.6).
          warnings.add(_unwritableConflict(record.sectionId));
          continue;
        }
        entry.history.add(_historySnapshot(retained, file, group));
        index = entry.history.length - 1;
      }
      record.loser = index.toString();
      records.add({'section': record.sectionId, 'loser': index});
    }

    final meta = file.body.meta.customData;
    if (records.isNotEmpty) {
      meta[keyConflicts] = webworkEmitCanonicalFragment(records);
      return;
    }
    // Nothing unresolved: the key **goes away**, rather than staying behind
    // holding a blank. Mode a omits `conflicts:` from the manifest when there
    // is nothing to say, and §9 asks the two serializations to spell "nothing"
    // alike — a key reading `webwork.conflicts: ` in a KDBX browser, TomPass or
    // the D14 inspect app invites the reader to wonder what it means.
    //
    // `remove` returns null when the key was not there, so a document that
    // never conflicted is untouched without asking first.
    meta.remove(keyConflicts);
  }

  /// Drops all but the newest [depth] snapshots of each entry (D1 §8.2), and
  /// re-points every §8.4 record at where its snapshot ended up.
  ///
  /// **The renumbering is the whole difficulty, and it is why this is not the
  /// bundle's code with a different loop.** Mode a names a snapshot by a path,
  /// which removing a sibling does not change; mode b names one by its
  /// *position* in `KdbxEntry.history`, which removing an earlier element
  /// shifts. A prune that forgot to re-point would leave every record on that
  /// entry addressing the wrong version — which reads as a successful load
  /// showing the wrong "superseded" side, the one failure mode worse than
  /// showing none.
  ///
  /// The protected index is kept wherever it falls, even below the depth: a
  /// record is a pointer at a retained state (§8.4), and honouring the bound
  /// by breaking the pointer trades a size guarantee for a correctness one.
  void _pruneHistory(
    WebworkDocument doc,
    KdbxFile file,
    Map<String, KdbxEntry> live,
    int depth,
  ) {
    if (depth < 0) return;
    // Every section entry in the file, not only the live ones. A deleted
    // section is **recycled with its history** (§8.2), so a walk driven by the
    // live map would leave exactly the case where growth stops being touched
    // again — and mode a prunes a deleted section's `.history/` tree, so
    // skipping it here would make one number mean two things.
    //
    // A recycled entry cannot be named by a §8.4 record: a record anchors on a
    // section the document still has. `live[...]` is null for it, so it is
    // pruned to the bound with nothing protected, which is correct rather than
    // a shortcut.
    final byId = <String, KdbxEntry>{};
    for (final entry in file.body.rootGroup.getAllEntries()) {
      if (entry.getString(keyType) == null) continue;
      final id = webworkCanonicalFromKdbxUuid(entry.uuid);
      // The asset entry's history is where retired assets live (§6.6), and,
      // like the bundle's `.history/.assets/`, it is append-only: pruning it
      // would orphan an image a retained section snapshot still names.
      if (id == assetsEntryUuid) continue;
      byId[id] = entry;
    }
    for (final id in live.keys) {
      byId[id] = live[id]!;
    }

    for (final section in byId.entries) {
      final entry = section.value;
      final record =
          live.containsKey(section.key) ? doc.conflictFor(section.key) : null;
      final protectedIndex = int.tryParse(record?.loser ?? '');
      final total = entry.history.length;
      if (total <= depth) continue;

      final keep = <int>{
        for (var i = total - depth; i < total; i++) i,
        if (protectedIndex != null &&
            protectedIndex >= 0 &&
            protectedIndex < total)
          protectedIndex,
      };
      final kept = keep.toList()..sort();
      if (kept.length == total) continue;

      final snapshots = [for (final i in kept) entry.history[i]];
      entry.history
        ..clear()
        ..addAll(snapshots);
      if (protectedIndex != null) {
        final moved = kept.indexOf(protectedIndex);
        if (moved >= 0) record!.loser = moved.toString();
      }
    }

    // Written last so the key reflects the re-pointed indices rather than the
    // ones `_writeConflicts` emitted a moment ago.
    _restampConflicts(doc, file, live);
  }

  /// Re-emits `webwork.conflicts` from the records as they now stand.
  void _restampConflicts(
    WebworkDocument doc,
    KdbxFile file,
    Map<String, KdbxEntry> live,
  ) {
    final records = <Map<String, Object?>>[];
    for (final record in doc.conflicts) {
      if (!live.containsKey(record.sectionId)) continue;
      final index = int.tryParse(record.loser ?? '');
      if (index == null) continue;
      records.add({'section': record.sectionId, 'loser': index});
    }
    final meta = file.body.meta.customData;
    if (records.isEmpty) {
      meta.remove(keyConflicts);
      return;
    }
    meta[keyConflicts] = webworkEmitCanonicalFragment(records);
  }

  /// What a save says when a §8.4 record cannot be written.
  ///
  /// The same sentence in both serializations, because it reports the same
  /// loss: a section the document remembered as unsettled has stopped being
  /// recorded as such, and the reason is that its losing state was already
  /// unreachable before this save began.
  static String _unwritableConflict(String sectionId) =>
      'Unresolved conflict on section $sectionId is no longer recorded: its '
      'superseded state was missing from the container it was read from.';

  /// The record's own index, if it still addresses a snapshot on [entry].
  static int? _storedLoserIndex(String? loser, KdbxEntry entry) {
    final index = int.tryParse(loser ?? '');
    if (index == null || index < 0 || index >= entry.history.length) return null;
    return index;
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
        ..assignUuid(webworkKdbxUuidFromCanonical(preferencesEntryUuid));
      group.addEntry(entry);
    } else if (entry.getString(keyContent)?.getText() == fragment) {
      return; // Untouched — no spurious history snapshot.
    }
    entry.setString(KdbxKeyCommon.TITLE, PlainValue(preferencesEntryTitle));
    entry.setString(keyType, PlainValue(preferencesEntryType));
    entry.setString(keyContent, PlainValue(fragment));
  }

  /// Writes the §6.6 reserved asset entry from what [doc]'s live sections
  /// reference (D21 §3.3).
  ///
  /// All binary changes of one save are made inside **one** `modify`, so the
  /// entry gains exactly one history snapshot per save that changed its asset
  /// set — the state before the save, which holds every asset this save
  /// retires. That snapshot is the mode-b counterpart of `.history/.assets/`.
  /// A save that changes nothing touches nothing, as for a section.
  ///
  /// Every asset to be written must already be loaded
  /// ([WebworkAssetStore.materialize]); this writer is synchronous, as the
  /// KDBX library is.
  void _writeAssets(
    WebworkDocument doc,
    KdbxFile file,
    KdbxGroup group,
    KdbxEntry? existing,
  ) {
    final live = webworkReferencedAssetIds(doc.sections.values);
    final held = <String, WebworkAsset>{
      for (final id in live) id: ?doc.assets.assets[id],
    };
    // A live id the store no longer holds may still be a binary of this
    // entry — an asset a stale-on-load store never adopted; keep it.
    final current = <String>{
      ...?existing?.binaryEntries.map((binary) => binary.key.key),
    };
    final keep = {...held.keys, ...live.intersection(current)};
    final metadata = <String, Object?>{
      for (final id in keep.toList()..sort())
        id: held[id]?.metadata() ?? _storedMetadata(existing, id),
    }..removeWhere((_, v) => v == null);
    final fragment = metadata.isEmpty ? '' : webworkEmitCanonicalFragment(metadata);

    if (keep.isEmpty && existing == null) {
      _retireUnheld(doc, live);
      return;
    }
    final unchanged = existing != null &&
        current.length == keep.length &&
        current.containsAll(keep) &&
        (existing.getString(keyContent)?.getText() ?? '') == fragment;
    if (unchanged) {
      _retireUnheld(doc, live);
      doc.assets.history = _historyOf(existing);
      return;
    }

    var entry = existing;
    if (entry == null) {
      entry = KdbxEntry.create(file, group)
        ..assignUuid(webworkKdbxUuidFromCanonical(assetsEntryUuid));
      group.addEntry(entry);
    }
    final target = entry;
    target.modify(() {
      target.setString(KdbxKeyCommon.TITLE, PlainValue(_assetsEntryTitle));
      target.setString(keyType, PlainValue(assetsEntryType));
      target.setString(keyContent, PlainValue(fragment));
      for (final id in current.difference(keep)) {
        target.removeBinary(KdbxKey(id));
      }
      for (final id in keep.difference(current)) {
        // Keyed by the id itself: an id is 64 hex characters, so the
        // library's file-name uniquifier leaves it exactly as given.
        target.createBinary(
          isProtected: false,
          name: id,
          bytes: held[id]!.loadedBytes,
        );
      }
    });
    _retireUnheld(doc, live);
    doc.assets.history = _historyOf(target);
  }

  /// Drops from the in-memory store what the live sections no longer name —
  /// the container's history now holds it.
  static void _retireUnheld(WebworkDocument doc, Set<String> live) {
    for (final id in doc.assets.assets.keys.toList()) {
      if (!live.contains(id)) doc.assets.retire(id);
    }
  }

  /// The metadata [entry] already records for [id], if any.
  Map<String, Object?>? _storedMetadata(KdbxEntry? entry, String id) {
    final fragment = entry?.getString(keyContent)?.getText();
    if (fragment == null || fragment.trim().isEmpty) return null;
    final map = webworkToPlain(yaml.loadYaml(fragment));
    if (map is! Map) return null;
    final meta = map[id];
    return meta is Map ? meta.cast<String, Object?>() : null;
  }

  /// A detached history-only entry holding [section].
  ///
  /// It is never added to [group] — only to a live entry's `history`, which is
  /// where KDBX serializes it.
  KdbxEntry _historySnapshot(
    WebworkSection section,
    KdbxFile file,
    KdbxGroup group, {
    String? fragment,
  }) {
    final entry = KdbxEntry.create(file, group, isHistoryEntry: true)
      ..assignUuid(webworkKdbxUuidFromCanonical(section.id));
    _writeSection(section, entry, fragment: fragment);
    return entry;
  }

  /// Writes [section] onto [entry]. [fragment] is its already-checked
  /// canonical fragment; without one it is encoded and checked here.
  void _writeSection(
    WebworkSection section,
    KdbxEntry entry, {
    String? fragment,
  }) {
    final isPassword = section.type == WebworkSectionType.password;
    fragment = isPassword ? null : fragment ?? codec.encodeChecked(section);

    // An opaque section (D6 §1) whose entry already holds its fragment is not
    // touched at all — not even its Title or Tags, which a later build set and
    // this one cannot judge.
    if (section.isOpaque &&
        entry.getString(keyContent)?.getText() == fragment) {
      return;
    }

    // Skip untouched sections so no spurious history entries accumulate.
    if (!isPassword &&
        entry.getString(keyContent)?.getText() == fragment &&
        entry.getString(KdbxKeyCommon.TITLE)?.getText() == section.headline) {
      return;
    }
    // A password section has no fragment to compare, so its D10 §2.1 fields
    // are compared one by one — the secret by digest, never by text. Read
    // through the typed view, which is what refuses a `String` secret
    // (D10 §2.3) before any of it reaches the entry.
    final fields = isPassword ? WebworkPasswordFields.of(section) : null;
    if (fields != null && _passwordEntryHolds(entry, section, fields)) return;

    entry.setString(KdbxKeyCommon.TITLE, PlainValue(section.headline));
    entry.tags.set(section.categories.join(';'));
    entry.setString(keyType, PlainValue(section.typeName));
    if (fields != null) {
      // Only the five D10 §2.1 fields plus the common ones above (§6.2):
      // every other string field and every attachment on the entry is a
      // foreign application's and stays exactly as it was (D10 §2.2).
      entry.setString(
        KdbxKeyCommon.USER_NAME,
        fields.username == null ? null : PlainValue(fields.username!),
      );
      entry.setString(
        KdbxKeyCommon.PASSWORD,
        fields.password == null
            ? null
            : ProtectedValue.fromString(fields.password!.reveal()),
      );
      entry.setString(
        KdbxKeyCommon.URL,
        fields.url == null ? null : PlainValue(fields.url!),
      );
      entry.setString(
        keyNotes,
        fields.notes == null ? null : PlainValue(fields.notes!),
      );
    } else {
      entry.setString(keyContent, PlainValue(fragment!));
    }
    entry.times.creationTime.set(section.created);
    entry.times.lastModificationTime.set(section.modified);
  }

  /// Whether [entry] already holds [section] exactly — Title, Tags, the four
  /// §2.1 text fields, the secret by digest, and the Times — so that a save
  /// which touched another section does not push a history snapshot onto
  /// this entry (§6.3 step 3, "skip the write when unchanged").
  bool _passwordEntryHolds(
    KdbxEntry entry,
    WebworkSection section,
    WebworkPasswordFields fields,
  ) {
    String? text(KdbxKey key) => entry.getString(key)?.getText();
    if (text(KdbxKeyCommon.TITLE) != section.headline) return false;
    if ((entry.tags.get() ?? '') != section.categories.join(';')) return false;
    if (text(keyType) != section.typeName) return false;
    if (text(KdbxKeyCommon.USER_NAME) != fields.username) return false;
    if (text(KdbxKeyCommon.URL) != fields.url) return false;
    if (text(keyNotes) != fields.notes) return false;
    final stored = entry.getString(KdbxKeyCommon.PASSWORD);
    final storedDigest =
        stored == null ? null : webworkSha256OfText(stored.getText() ?? '');
    if (storedDigest != fields.password?.digest) return false;
    return entry.times.creationTime.get() == section.created &&
        entry.times.lastModificationTime.get() == section.modified;
  }

  // ── Read ────────────────────────────────────────────────────────────────

  /// Rebuilds the document model from a KDBX file.
  ///
  /// A `webwork.formatVersion` with a newer major than this build reads is
  /// refused with a [WebworkVersionException] naming both versions and
  /// [locator] (§10); a newer minor loads. An older major is migrated through
  /// [migrations] on every fragment read, and the document comes back in the
  /// current format with [WebworkDocument.migratedFrom] set; the next
  /// [writeInto] rewrites each changed entry, which pushes its pre-migration
  /// state to the entry history.
  ///
  /// **A Webwork container carries both `webwork.rootEntry` and
  /// `webwork.formatVersion`** (D1 §6.2, D12 §2.1). A file lacking either is
  /// not one — a KeePass database named `*.webwork.kdbx` is the case — and is
  /// refused with a [WebworkForeignContainerException] naming [locator] and
  /// the missing key, rather than opened as an empty document or read under a
  /// version it never stated. Every container this store writes carries both.
  ///
  /// `webwork.rootEntry` must name a root-group section entry (§2.1); one that
  /// does not is refused with a [WebworkFormatException] naming [locator].
  /// Section ids are normalized to canonical lower case (§2.3).
  WebworkDocument read(KdbxFile file, {String? locator}) {
    final meta = file.body.meta.customData;
    final missing = [
      for (final key in const [keyRootEntry, keyFormatVersion])
        if (meta[key] == null) key,
    ];
    if (missing.isNotEmpty) {
      throw WebworkForeignContainerException(
        'the KDBX file has no ${missing.join(' and no ')} meta custom-data — '
        'not a Webwork container',
        location: locator,
      );
    }
    final rootId = webworkCanonicalSectionId(meta[keyRootEntry]!);
    final formatVersion = meta[keyFormatVersion]!;
    WebworkFormatVersion.checkReadable(formatVersion, location: locator);
    final plan = migrations.planFor(formatVersion, location: locator);
    final doc = WebworkDocument(
      rootId: rootId,
      formatVersion:
          plan == null ? formatVersion : WebworkDocument.currentFormatVersion,
      migratedFrom: plan?.from,
      version: int.tryParse(meta[keyVersion] ?? '') ?? 0,
    );
    final sectionEntries = <String, KdbxEntry>{};
    for (final entry in file.body.rootGroup.entries) {
      if (isNonSectionEntry(entry)) {
        final entryId = webworkCanonicalFromKdbxUuid(entry.uuid);
        if (entryId == preferencesEntryUuid) {
          doc.adoptPreferences(WebworkPreferences.decode(
            entry.getString(keyContent)?.getText() ?? '',
            location: 'KDBX entry $preferencesEntryUuid',
          ));
        }
        if (entryId == assetsEntryUuid) _readAssets(entry, doc, locator);
        // Any other non-section entry is skipped, not dropped: it stays in the
        // file untouched (see [writeInto]) and simply never becomes a section.
        continue;
      }
      final WebworkSection section;
      try {
        section = _readSection(entry, plan, locator);
      } on WebworkBlockScalarTabException catch (e) {
        // D33 §2.5: a hard load error for this entry alone; the rest of the
        // document loads, and [writeInto] leaves the entry where it is. The
        // root entry is the exception: with no root there is nothing to open,
        // so the load is refused naming the container, the entry and the line.
        final id = webworkCanonicalFromKdbxUuid(entry.uuid);
        final error = WebworkPartLoadError(
          container: locator,
          part: id,
          sectionId: id,
          line: e.line,
          cause: WebworkBlockScalarTabException.cause,
        );
        if (id == rootId) throw error.rootRefusal;
        doc.adoptPartLoadError(error);
        continue;
      }
      sectionEntries[section.id] = entry;
      doc.adoptSection(section);
    }
    if (!doc.sections.containsKey(rootId)) {
      throw _rootNotASection(rootId, locator);
    }
    doc.adoptConflicts(
        _readConflicts(meta[keyConflicts], sectionEntries, plan, locator));
    doc.markClean();
    return doc;
  }

  /// Adopts every asset of the §6.6 entry, verifying each binary against its
  /// id **now**: a decrypted container already holds the bytes, so the check
  /// costs a hash and nothing else. A binary named in the metadata map but
  /// absent is skipped — it resolves to the D21 §2.2 placeholder, never a
  /// load failure.
  void _readAssets(KdbxEntry entry, WebworkDocument doc, String? locator) {
    final where = 'KDBX entry $assetsEntryUuid';
    final fragment = entry.getString(keyContent)?.getText() ?? '';
    final map = fragment.trim().isEmpty
        ? const <String, Object?>{}
        : (webworkToPlain(yaml.loadYaml(fragment)) as Map).cast<String, Object?>();
    for (final item in map.entries) {
      final binary = entry.getBinary(KdbxKey(item.key));
      if (binary == null) continue;
      final meta = (item.value as Map).cast<String, Object?>();
      doc.assets.adopt(WebworkAsset.verified(
        id: item.key,
        mime: meta['mime'] as String,
        kind: WebworkAssetKind.tryParse(meta['kind']) ??
            (throw WebworkFormatException(
                'asset ${item.key} in $where has kind "${meta['kind']}", '
                'which is neither bitmap nor vector',
                location: locator)),
        bytes: binary.value,
        where: where,
      ));
    }
    doc.assets.history = _historyOf(entry);
  }

  /// The §6.6 entry's history as a [WebworkAssetHistory].
  WebworkAssetHistory _historyOf(KdbxEntry entry) {
    final where = 'KDBX entry $assetsEntryUuid';
    return (id) async {
      // Newest snapshot first: the most recent state that still held it.
      for (final old in entry.history.reversed) {
        final binary = old.getBinary(KdbxKey(id));
        if (binary == null) continue;
        final meta = _storedMetadata(old, id);
        final mime = meta?['mime'] as String? ?? 'application/octet-stream';
        return WebworkAsset.verified(
          id: id,
          mime: mime,
          kind: WebworkAssetKind.tryParse(meta?['kind']) ??
              WebworkAssetKind.bitmap,
          bytes: binary.value,
          where: '$where history',
        );
      }
      return null;
    };
  }

  /// Parses [keyConflicts] and rehydrates each record's losing state out of the
  /// entry history index it names (§8.4).
  ///
  /// A record whose section or history index no longer resolves is **kept**,
  /// with a null `retained`, rather than dropped. The two modes used to
  /// disagree here — the bundle kept such a record and this loader dropped it —
  /// and D1 §9.6 now settles it in favour of keeping, because the record
  /// carries two facts and only one of them has gone. *Which section is
  /// unsettled* is not re-derivable from anything else in the container, and a
  /// document that silently comes back looking settled is the worse failure:
  /// the merge picked a winner and nobody ever confirmed it.
  ///
  /// What the loss costs is stated at the two places it is visible — the D5 §5
  /// row renders the superseded side as unreachable rather than as a deletion,
  /// and the next save reports the record it could not write.
  List<WebworkConflictRecord> _readConflicts(
    String? fragment,
    Map<String, KdbxEntry> sectionEntries,
    WebworkMigrationPlan? plan,
    String? locator,
  ) {
    if (fragment == null || fragment.trim().isEmpty) return const [];
    final decoded = webworkToPlain(yaml.loadYaml(fragment));
    if (decoded is! List) {
      throw WebworkFormatException(
        '$keyConflicts must be a list, found ${decoded.runtimeType} — not a '
        'conforming §8.4 record',
        location: locator,
      );
    }
    final records = <WebworkConflictRecord>[];
    for (final raw in decoded.cast<Map<String, Object?>>()) {
      final sectionId = webworkCanonicalSectionId(raw['section'] as String);
      final index = raw['loser'] as int;
      final entry = sectionEntries[sectionId];
      final resolves =
          entry != null && index >= 0 && index < entry.history.length;
      records.add(WebworkConflictRecord(
        sectionId: sectionId,
        loser: index.toString(),
        retained: resolves
            ? _readSection(entry.history[index], plan, locator)
            : null,
      ));
    }
    return records;
  }

  /// One section entry as a section. Every structural problem — a missing
  /// `webwork.type` or `webwork.content` field, an unknown type, a fragment
  /// that does not decode, an id that disagrees with the entry UUID — is a
  /// [WebworkFormatException] naming [locator] and the entry's section
  /// (D2 §8.3).
  WebworkSection _readSection(
    KdbxEntry entry,
    WebworkMigrationPlan? plan,
    String? locator,
  ) {
    final id = webworkCanonicalFromKdbxUuid(entry.uuid);
    try {
      return _readSectionOf(entry, id, plan);
    } on WebworkFormatException catch (e) {
      throw e.at(location: locator, sectionId: id);
    }
  }

  WebworkSection _readSectionOf(
    KdbxEntry entry,
    String id,
    WebworkMigrationPlan? plan,
  ) {
    final typeName = entry.getString(keyType)?.getText() ??
        (throw const WebworkFormatException(
            'the entry has no webwork.type string field'));
    // An unknown name is an opaque section here — [isNonSectionEntry] has
    // already let through only the ones whose fragment is section-shaped — and
    // the fragment's own `type` says so to the codec.
    if (WebworkSectionType.tryParse(typeName) == WebworkSectionType.password) {
      final tags = entry.tags.get() ?? '';
      return WebworkSection(
        id: id,
        type: WebworkSectionType.password,
        headline: entry.getString(KdbxKeyCommon.TITLE)?.getText() ?? '',
        categories: tags.isEmpty ? [] : tags.split(';'),
        created: entry.times.creationTime.get() ?? DateTime.now().toUtc(),
        modified:
            entry.times.lastModificationTime.get() ?? DateTime.now().toUtc(),
        content: _readPasswordFields(entry).toContent(),
      );
    }
    final fragment = entry.getString(keyContent)?.getText() ??
        (throw const WebworkFormatException(
            'the entry has no webwork.content string field'));
    final map = codec.decodeMap(fragment);
    // The text goes along: an opaque section (D6 §1) is kept as it was read.
    final section = plan == null
        ? codec.fromMap(map, fragment: fragment)
        : codec.fromMap(plan.migrate(map));
    if (section.id != id) {
      throw WebworkFormatException(
        'the entry UUID $id does not match section id ${section.id} in its '
        'webwork.content fragment',
      );
    }
    return section;
  }

  /// The D10 §2.1 fields of a password [entry]: the secret wrapped in a
  /// [WebworkProtectedValue] the moment it is read, so no `String` of it is
  /// held by the model; every other string field listed by **name** with its
  /// protected flag, and the attachments counted (D10 §2.2) — the values stay
  /// on the entry, preserved and never read.
  static WebworkPasswordFields _readPasswordFields(KdbxEntry entry) {
    final secret = entry.getString(KdbxKeyCommon.PASSWORD);
    return WebworkPasswordFields(
      username: entry.getString(KdbxKeyCommon.USER_NAME)?.getText(),
      password: secret == null
          ? null
          : WebworkProtectedValue.of(secret.getText() ?? ''),
      url: entry.getString(KdbxKeyCommon.URL)?.getText(),
      notes: entry.getString(keyNotes)?.getText(),
      foreignFields: [
        for (final field in entry.stringEntries)
          if (!_ownsPasswordField(field.key))
            WebworkForeignField(
              field.key.key,
              protected: field.value is ProtectedValue,
            ),
      ],
      attachmentCount: entry.binaryEntries.length,
    );
  }

  /// Whether [key] is one Webwork writes on a password entry (§6.2): the
  /// five native fields and every `webwork.*` field. Anything else is foreign.
  static bool _ownsPasswordField(KdbxKey key) =>
      key == KdbxKeyCommon.TITLE ||
      key == KdbxKeyCommon.USER_NAME ||
      key == KdbxKeyCommon.PASSWORD ||
      key == KdbxKeyCommon.URL ||
      key == keyNotes ||
      key.key.startsWith('webwork.');

  // ── Bytes / merge ───────────────────────────────────────────────────────

  Future<Uint8List> saveBytes(KdbxFile file) => file.save();

  Future<KdbxFile> load(Uint8List bytes, Credentials credentials) =>
      format.read(bytes, credentials);

  // There is deliberately **no** container-level merge here. Two divergent
  // `.webwork.kdbx` copies reconcile the way two divergent bundles do — read
  // both, `webworkMergeDocuments` against the common ancestor, [writeInto] the result
  // — which is what makes §8.3 one contract rather than a rule for mode a and a
  // library call for mode b.
  //
  // `KdbxFile.merge` is not that contract, and the gap is measured rather than
  // assumed (woneprpb17): it is two-way, so it cannot tell a deletion from an
  // absence and lets a deletion outrank an edit (§8.3 rule 3 forbids that
  // outright); it settles genuine disagreements silently, leaving no §8.4
  // record and never raising the D5 §5 view; and it reconciles *entries*, so
  // the document-scoped meta custom-data — `webwork.version` (rule 4) and
  // `webwork.conflicts` — does not merge at all.
  //
  // This is the same conclusion D11 §7.2 reached for the collaboration sidecar,
  // for the same reason: KDBX entries supply per-section **history**, not merge
  // semantics.
}
