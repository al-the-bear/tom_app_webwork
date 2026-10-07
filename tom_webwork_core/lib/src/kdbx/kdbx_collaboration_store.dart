/// The D11 §2.2 encrypted collaboration container: `collaboration.webwork.kdbx`.
///
/// One KDBX entry per section bucket, entry UUID = section UUID — the exact
/// mirror of the document container's section↔entry mapping (§6.2), and for the
/// same reason: a per-entry container gives each bucket its own KDBX history,
/// so the encrypted form has the per-section history the plaintext form gets
/// from `.history/`.
///
/// **Merge is not KDBX-native.** `KdbxFile.merge` reconciles at entry
/// granularity, which here is the whole bucket — two devices that each added a
/// comment to the same section would keep one comment and silently lose the
/// other. §7.2 requires additions to union, so this store reuses the *one*
/// `webworkMergeAnnotations` implementation the sidecar uses. The KDBX entry structure
/// supplies history, not merge semantics.
///
/// Behind `tom_webwork_kdbx.dart` (seam S26): the plaintext path discovers,
/// names and reports an encrypted sidecar (`collaboration_container.dart`) but
/// links no `kdbx`.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:kdbx/kdbx.dart';

import '../collaboration/annotation_merge.dart';
import '../collaboration/annotation_store.dart';
import '../collaboration/collaboration_container.dart';
import '../model/annotation.dart';
import '../model/collaboration.dart';
import '../storage/storage.dart';
import '../store/bundle_store.dart';
import 'key_provider.dart';
import 'uuid_convert.dart';

/// `WebworkAnnotationStore` over the folder's encrypted collaboration file.
///
/// The transport is [WebworkStorage] rather than the sidecar's `WebworkBundleMedium`
/// because a KDBX container is bytes, and `WebworkBundleMedium` carries strings. That
/// also gives this store compare-and-swap for free: a KDBX file's bytes change
/// on every save even when its content does not, so "did somebody else write?"
/// can only be answered by the container head, never by comparing bytes.
final class WebworkKdbxAnnotationStore extends WebworkAnnotationStoreBase {
  /// Marks the container as a Webwork collaboration file (§2.2).
  ///
  /// The mirror of the document container's `webwork.rootEntry` check: a KDBX
  /// file without this key is somebody else's password database, and opening it
  /// as a collaboration file would present its entries as annotation buckets
  /// and then overwrite them on the first flush.
  static const keyCollaboration = 'webwork.collaboration';

  /// The format version of the collaboration content, mirroring §6.1.
  static const keyFormatVersion = 'webwork.formatVersion';

  static final keyType = KdbxKey('webwork.type');
  static final keyContent = KdbxKey('webwork.content');

  /// The `webwork.type` an annotation bucket carries.
  ///
  /// Distinct from every `WebworkSectionType`, so a bucket entry can never be
  /// mistaken for a section entry even if the two containers were merged by
  /// hand — and so any *other* entry in the file (a foreign one, a future
  /// reserved one) is skipped on read and left untouched on write.
  static const _bucketType = 'collaboration-bucket';

  /// How many times a losing compare-and-swap is retried before giving up.
  ///
  /// Bounded rather than unbounded: each retry re-reads and merges, so a loop
  /// that never gives up would hide a backend that rejects every commit.
  @visibleForTesting
  static const maxCommitAttempts = 3;

  static const _codec = WebworkCollaborationCodec();

  final WebworkStorage storage;

  /// The collaboration keys (§2.3, P8).
  ///
  /// A **separate provider** from the one that opens documents, because §2.3
  /// gives the collaboration file its own default key. A single provider with a
  /// second default plus a flag telling `open` which to use would make every
  /// call site restate which kind of file it is holding.
  final WebworkKeyProvider keys;

  final KdbxFormat format;

  @override
  final WebworkAnnotationScope scope;

  /// Conflicts auto-resolved by the last [flush] (§7.2). Surfaced for the
  /// three-way merge view rather than logged — same contract as the sidecar.
  final List<WebworkAnnotationConflict> conflicts = [];

  /// The state as last read from (or written to) the container — the merge
  /// ancestor. Without it every item another device added would look like one
  /// we deleted.
  WebworkCollaboration _base = WebworkCollaboration();

  /// The container head [_base] was read at, or null when the file does not
  /// exist yet.
  String? _head;

  /// Clock for the `.history/collaboration/` stamp a retirement writes;
  /// injectable so a test can assert the exact snapshot path rather than glob
  /// for it. Same contract as the sidecar's.
  final DateTime Function() clock;

  WebworkKdbxAnnotationStore({
    required this.storage,
    required this.scope,
    required this.keys,
    KdbxFormat? format,
    DateTime Function()? clock,
    super.pendingJournal,
  })  : format = format ?? KdbxFormat(),
        clock = clock ?? (() => DateTime.now().toUtc());

  /// Where this folder's encrypted collaboration file lives.
  String get locator => WebworkCollaborationForm.kdbx.locatorIn(scope.folder);

  /// Whether the container exists yet. §4.2 creates it lazily, on the first
  /// [flush] that has something to write.
  Future<bool> get exists async => await storage.headOf(locator) != null;

  @override
  @protected
  Future<void> loadAll() async {
    final opened = await _open();
    _head = opened.head;
    _base = opened.file == null
        ? WebworkCollaboration()
        : readCollaboration(opened.file!);
    state.sections
      ..clear()
      ..addAll(_base.copy().sections);
  }

  /// Writes the whole container. [sections] is ignored for the same reason the
  /// sidecar ignores it: a collaboration file is committed as one unit, so
  /// there is no partial write to perform.
  ///
  /// The per-entry write is still diffed against what is already in the file —
  /// but on **content**, not on the dirty set. After a §7.2 merge the dirty set
  /// no longer describes what changed, and writing an unchanged entry would
  /// push a spurious history snapshot.
  @override
  @protected
  Future<void> persist(Set<String> sections) async {
    conflicts.clear();
    for (var attempt = 1;; attempt++) {
      final opened = await _open();
      if (opened.head != _head) {
        final theirs = opened.file == null
            ? WebworkCollaboration()
            : readCollaboration(opened.file!);
        final result = webworkMergeAnnotations(state, theirs, base: _base);
        conflicts
          ..clear()
          ..addAll(result.conflicts);
        state.sections
          ..clear()
          ..addAll(result.merged.sections);
      }

      final file = opened.file ??
          createContainer(keys: keys, format: format, locator: locator);
      writeCollaboration(file, state);
      final bytes = await file.save();

      try {
        _head = await storage.commit(
          locator,
          WebworkChangeset.singleFile(bytes),
          expectedHead: opened.head,
          message: 'Update annotations in ${scope.folder}',
        );
      } on WebworkCasConflictException {
        if (attempt >= maxCommitAttempts) rethrow;
        // Somebody committed between our read and our write. Re-reading is what
        // makes the next pass merge rather than overwrite.
        continue;
      }
      _base = state.copy();
      return;
    }
  }

  /// D11 §5 retirement: snapshot the container into `.history/collaboration/`,
  /// then delete it.
  ///
  /// The exact symmetry of the sidecar's retirement, and deliberately so —
  /// retirement is a §5 act, not a container feature, so the two forms must be
  /// recoverable the same way. The snapshot keeps the container's **bytes**
  /// rather than its decoded content, so the per-bucket KDBX history inside it
  /// survives the retirement too; a decoded snapshot would keep only the newest
  /// version of every bucket.
  ///
  /// Recycling the entries in place was the obvious alternative and is wrong:
  /// the file would still exist, so §4.1 discovery would still find it and §4.2
  /// would still call the folder encrypted — a retired folder that still claims
  /// a backend.
  @override
  @protected
  Future<void> retireSource() async {
    final head = await storage.headOf(locator);
    if (head == null) return;
    final Uint8List bytes;
    try {
      bytes = await storage.readBytes(locator);
    } on WebworkContainerNotFoundException {
      return;
    }

    final stamp = WebworkBundleStore.historyTimestamp(clock());
    const suffix = '${WebworkCollaborationFiles.retiredMarker}.webwork.kdbx';
    var path = '${WebworkCollaborationFiles.historyDir}/$stamp$suffix';
    var counter = 1;
    while (await storage.headOf(_join(scope.folder, path)) != null) {
      path = '${WebworkCollaborationFiles.historyDir}/'
          '${stamp}_$counter$suffix';
      counter++;
    }
    await storage.commit(
      _join(scope.folder, path),
      WebworkChangeset.singleFile(bytes),
      expectedHead: null,
      message: 'Snapshot the collaboration file before retiring it',
    );

    await storage.delete(locator);
    _head = null;
    _base = WebworkCollaboration();
  }

  // ── Container ───────────────────────────────────────────────────────────

  Future<({KdbxFile? file, String? head})> _open() async {
    final head = await storage.headOf(locator);
    if (head == null) return (file: null, head: null);
    final Uint8List bytes;
    try {
      bytes = await storage.readBytes(locator);
    } on WebworkContainerNotFoundException {
      return (file: null, head: null);
    }
    return (
      file: await openContainer(
        keys: keys,
        format: format,
        locator: locator,
        bytes: bytes,
      ),
      head: head,
    );
  }

  /// Opens [bytes] as a collaboration container, refusing a KDBX file that is
  /// not one.
  ///
  /// Static and shared with [WebworkKdbxCollaborationContainerCodec]: the
  /// encrypted form now has two readers — this store, for a folder that writes
  /// its own container, and the D28 §9 sync unit, for one the loop converges —
  /// and two copies of the meta check is how the two would eventually disagree
  /// about what counts as a collaboration file.
  ///
  /// The check is not defensive padding. A KDBX file without
  /// [keyCollaboration] is somebody else's password database, and opening it as
  /// a collaboration file would present its entries as annotation buckets and
  /// then overwrite them on the first write.
  static Future<KdbxFile> openContainer({
    required WebworkKeyProvider keys,
    required KdbxFormat format,
    required String locator,
    required Uint8List bytes,
  }) async {
    final file = await keys.open(format, locator, bytes);
    if (file.body.meta.customData[keyCollaboration] == null) {
      throw StateError(
        'KDBX file $locator has no $keyCollaboration meta custom-data — it is '
        'not a Webwork collaboration container',
      );
    }
    return file;
  }

  /// An empty collaboration container, stamped so [openContainer] recognises it.
  static KdbxFile createContainer({
    required WebworkKeyProvider keys,
    required KdbxFormat format,
    required String locator,
  }) {
    final credentials = keys.keyFor(locator);
    if (credentials == null) {
      throw WebworkKeyRequiredException(
        locator,
        'no collaboration key is configured, so the encrypted collaboration '
        'file cannot be created',
      );
    }
    final file = format.create(credentials, 'webwork-collaboration');
    final meta = file.body.meta.customData;
    meta[keyCollaboration] = WebworkCollaboration.formatVersion;
    meta[keyFormatVersion] = WebworkCollaboration.formatVersion;
    return file;
  }

  /// Rebuilds the collaboration content from a container.
  ///
  /// Static because the conversion action reads a container it does not own a
  /// store for, and duplicating the entry walk is how the two forms drift.
  static WebworkCollaboration readCollaboration(KdbxFile file) {
    final sections = <String, WebworkSectionAnnotations>{};
    for (final entry in file.body.rootGroup.entries) {
      if (!isBucketEntry(entry)) continue;
      final sectionId = webworkCanonicalFromKdbxUuid(entry.uuid);
      final bucket =
          _codec.decodeBucket(entry.getString(keyContent)?.getText() ?? '');
      if (bucket.isEmpty) continue;
      sections[sectionId] = bucket;
    }
    return WebworkCollaboration(sections: sections);
  }

  /// Writes [collaboration] into [file] in place, one entry per bucket.
  ///
  /// Buckets no longer present go to the **recycle bin** (§2.2), not to a hard
  /// delete: a bucket removed on one device must still be recoverable, and a
  /// KDBX deletion is how the format records a tombstone another device's merge
  /// can see.
  static void writeCollaboration(
    KdbxFile file,
    WebworkCollaboration collaboration, {
    int historyDepth = webworkHistoryDepth,
  }) {
    final group = file.body.rootGroup;
    final existing = <String, KdbxEntry>{
      for (final entry in group.entries)
        if (isBucketEntry(entry)) webworkCanonicalFromKdbxUuid(entry.uuid): entry,
    };

    // Sorted so a freshly created container lists its entries in the same order
    // the §1.5 plaintext form lists its sections.
    for (final sectionId in collaboration.sections.keys.toList()..sort()) {
      final bucket = collaboration.sections[sectionId]!;
      if (bucket.isEmpty) continue;
      var entry = existing.remove(sectionId);
      if (entry == null) {
        entry = KdbxEntry.create(file, group)
          ..assignUuid(webworkKdbxUuidFromCanonical(sectionId));
        group.addEntry(entry);
      }
      writeBucket(entry, sectionId, bucket);
      // The rule the document store keeps: a live entry is not recorded as
      // permanently deleted, whatever another client did to the recycle bin.
      file.clearDeletion(entry.uuid);
    }

    for (final stale in existing.values) {
      file.deleteEntry(stale);
    }
    _pruneHistory(file, historyDepth);
  }

  /// D11 §2.2's retention: each bucket keeps its newest [depth] versions.
  ///
  /// Every bucket in the file, the recycled ones with them: a bucket is
  /// recycled with its history, and one that is never written again is the
  /// one a walk of the live buckets would never bound.
  static void _pruneHistory(KdbxFile file, int depth) {
    if (depth < 0) return;
    for (final entry in file.body.rootGroup.getAllEntries()) {
      if (!isBucketEntry(entry)) continue;
      final surplus = entry.history.length - depth;
      if (surplus <= 0) continue;
      final kept = entry.history.sublist(surplus);
      entry.history
        ..clear()
        ..addAll(kept);
    }
  }

  /// Writes one bucket onto one entry, skipping an unchanged one.
  ///
  /// The Title is the section UUID: a bucket has no headline of its own, and a
  /// KDBX browser showing the UUID is what lets a person match an entry to the
  /// section it annotates.
  static void writeBucket(
    KdbxEntry entry,
    String sectionId,
    WebworkSectionAnnotations bucket,
  ) {
    final fragment = _codec.encodeBucket(bucket);
    if (entry.getString(keyContent)?.getText() == fragment &&
        entry.getString(KdbxKeyCommon.TITLE)?.getText() == sectionId) {
      return; // Untouched — no spurious history snapshot.
    }
    entry.setString(KdbxKeyCommon.TITLE, PlainValue(sectionId));
    entry.setString(keyType, PlainValue(_bucketType));
    entry.setString(keyContent, PlainValue(fragment));
  }

  /// Whether [entry] is an annotation bucket rather than a foreign or reserved
  /// entry. Everything this returns false for is read-skipped and
  /// write-untouched — a build that cannot interpret an entry must not be able
  /// to destroy it.
  static bool isBucketEntry(KdbxEntry entry) =>
      entry.getString(keyType)?.getText() == _bucketType;
}

/// Converts a folder's collaboration file to the other container form
/// (D11 §4.2: conversion is an explicit action, never a consequence).
///
/// Decode → re-encode into the other container, carrying history across, then
/// remove the source. The content is byte-identical either way because both
/// forms serialize a bucket through
/// [WebworkCollaborationCodec.encodeBucket].
///
/// Refuses rather than guesses in the two ambiguous cases: when both files
/// already exist (§4.1's diagnostic — converting would silently discard one),
/// and when neither does (there is nothing to convert, and creating an empty
/// file in the target form is what §4.2's lazy creation already does).
Future<WebworkCollaborationForm> webworkConvertCollaborationContainer({
  required WebworkStorage storage,
  required WebworkAnnotationScope scope,
  required WebworkCollaborationForm target,
  required WebworkKeyProvider keys,
  KdbxFormat? format,
}) async {
  final kdbxFormat = format ?? KdbxFormat();
  final found = await webworkDiscoverCollaboration(storage: storage, scope: scope);
  if (found.bothPresent) {
    throw StateError(
      'Cannot convert the collaboration file in ${scope.folder}: both '
      '${WebworkCollaborationFiles.kdbx} and '
      '${WebworkCollaborationFiles.yaml} exist. Remove or rename one first — '
      'converting would discard the other.',
    );
  }
  final source = found.form;
  if (source == null) {
    throw StateError(
      'Cannot convert the collaboration file in ${scope.folder}: the folder '
      'has none. One is created on the first annotation, in the form the '
      '`collaboration` setting names.',
    );
  }
  if (source == target) return target;

  final sourceLocator = source.locatorIn(scope.folder);
  final targetLocator = target.locatorIn(scope.folder);

  if (target == WebworkCollaborationForm.kdbx) {
    await _convertYamlToKdbx(
      storage: storage,
      scope: scope,
      keys: keys,
      format: kdbxFormat,
      sourceLocator: sourceLocator,
      targetLocator: targetLocator,
    );
  } else {
    await _convertKdbxToYaml(
      storage: storage,
      keys: keys,
      format: kdbxFormat,
      sourceLocator: sourceLocator,
      targetLocator: targetLocator,
      folder: scope.folder,
    );
  }

  // The source goes last, and a removal that fails takes the target back out:
  // otherwise a delete refused after the commit leaves BOTH files, the folder
  // re-opens on whichever §4.1 prefers (the encrypted one), and the panel's
  // "left as it was, still open on it" is false in both halves. Measured
  // (woneprpd93). The discard is best effort — if it fails too, both files
  // survive and §4.1 discovery names the situation when the folder re-opens.
  try {
    await storage.delete(sourceLocator);
  } catch (_) {
    try {
      await storage.delete(targetLocator);
    } catch (_) {}
    rethrow;
  }
  return target;
}

const _codec = WebworkCollaborationCodec();

/// The **plaintext** `.history/collaboration/` snapshots in [folder], oldest
/// first.
///
/// The stamp sorts lexicographically in chronological order by construction
/// (`WebworkBundleStore.historyTimestamp`), so sorting paths *is* sorting by
/// time and no parsing is needed.
///
/// Filtered on the `.webwork.yaml` suffix, not just the folder prefix: the same
/// history folder also holds the `.webwork.kdbx` snapshots a §5 retirement
/// writes, and the only caller feeds every path it returns to the YAML codec.
/// A prefix-only filter therefore turns "this folder was once encrypted" into a
/// crash in the next conversion.
Future<List<String>> _historyPaths(
  WebworkStorage storage,
  String folder,
) async {
  final prefix = '${WebworkCollaborationFiles.historyDir}/';
  final List<WebworkStorageEntry> entries;
  try {
    entries = await storage.list(folder);
  } on WebworkContainerNotFoundException {
    return const [];
  }
  return entries
      .where((entry) =>
          entry.isFile &&
          entry.path.startsWith(prefix) &&
          entry.path.endsWith('.webwork.yaml'))
      .map((entry) => entry.path)
      .toList()
    ..sort();
}

String _join(String folder, String path) {
  if (folder.isEmpty) return path;
  final trimmed =
      folder.endsWith('/') ? folder.substring(0, folder.length - 1) : folder;
  return '$trimmed/$path';
}

Future<void> _convertYamlToKdbx({
  required WebworkStorage storage,
  required WebworkAnnotationScope scope,
  required WebworkKeyProvider keys,
  required KdbxFormat format,
  required String sourceLocator,
  required String targetLocator,
}) async {
  final credentials = keys.keyFor(targetLocator);
  if (credentials == null) {
    throw WebworkKeyRequiredException(
      targetLocator,
      'no collaboration key is configured, so the plaintext collaboration '
      'file cannot be converted to an encrypted one',
    );
  }

  final current = _codec.decode(
    utf8.decode(await storage.readBytes(sourceLocator)),
  );

  final file = format.create(credentials, 'webwork-collaboration');
  final meta = file.body.meta.customData;
  meta[WebworkKdbxAnnotationStore.keyCollaboration] =
      WebworkCollaboration.formatVersion;
  meta[WebworkKdbxAnnotationStore.keyFormatVersion] =
      WebworkCollaboration.formatVersion;

  // History first, so each entry's snapshots sit *behind* its current value:
  // KDBX history is append-only, so the order the snapshots are pushed in is
  // the order a reader sees them.
  final historyPaths = await _historyPaths(storage, scope.folder);
  final snapshots = <String, List<WebworkSectionAnnotations>>{};
  for (final path in historyPaths) {
    final snapshot = _codec.decode(
      utf8.decode(await storage.readBytes(_join(scope.folder, path))),
    );
    for (final entry in snapshot.sections.entries) {
      snapshots.putIfAbsent(entry.key, () => []).add(entry.value);
    }
  }

  final group = file.body.rootGroup;
  for (final sectionId in current.sections.keys.toList()..sort()) {
    final bucket = current.sections[sectionId]!;
    if (bucket.isEmpty) continue;
    final entry = KdbxEntry.create(file, group)
      ..assignUuid(webworkKdbxUuidFromCanonical(sectionId));
    group.addEntry(entry);
    // A section whose history exists but which is gone from the current file
    // gets no entry — the same rule the document store applies, and the reason
    // is the same: there is nothing live to hang the history off.
    for (final past in snapshots[sectionId] ?? const []) {
      final historyEntry = KdbxEntry.create(file, group, isHistoryEntry: true)
        ..assignUuid(webworkKdbxUuidFromCanonical(sectionId));
      WebworkKdbxAnnotationStore.writeBucket(historyEntry, sectionId, past);
      entry.history.add(historyEntry);
    }
    WebworkKdbxAnnotationStore.writeBucket(entry, sectionId, bucket);
  }

  await storage.commit(
    targetLocator,
    WebworkChangeset.singleFile(await file.save()),
    expectedHead: null,
    message: 'Convert collaboration file to the encrypted form',
  );
}

Future<void> _convertKdbxToYaml({
  required WebworkStorage storage,
  required WebworkKeyProvider keys,
  required KdbxFormat format,
  required String sourceLocator,
  required String targetLocator,
  required String folder,
}) async {
  final file = await keys.open(
    format,
    sourceLocator,
    await storage.readBytes(sourceLocator),
  );
  final current = WebworkKdbxAnnotationStore.readCollaboration(file);

  // Per-entry history becomes whole-file history, which is what the plaintext
  // form has. The snapshots are grouped by their modification time so that
  // versions written together land in one file, and each file is completed
  // with every *other* section's newest version at or before that time — a
  // whole-file snapshot is the state of the whole folder, not of one bucket.
  final versions = <String, List<({DateTime at, WebworkSectionAnnotations b})>>{};
  final stamps = <DateTime>{};
  for (final entry in file.body.rootGroup.entries) {
    if (!WebworkKdbxAnnotationStore.isBucketEntry(entry)) continue;
    final sectionId = webworkCanonicalFromKdbxUuid(entry.uuid);
    for (final past in entry.history) {
      if (!WebworkKdbxAnnotationStore.isBucketEntry(past)) continue;
      final at = past.times.lastModificationTime.get();
      if (at == null) continue;
      final bucket = _codec.decodeBucket(
        past.getString(WebworkKdbxAnnotationStore.keyContent)?.getText() ?? '',
      );
      versions.putIfAbsent(sectionId, () => []).add((at: at, b: bucket));
      stamps.add(at);
    }
  }
  for (final list in versions.values) {
    list.sort((a, b) => a.at.compareTo(b.at));
  }

  final ordered = stamps.toList()..sort();
  final writes = <String, Uint8List>{};
  for (final stamp in ordered) {
    final snapshot = WebworkCollaboration();
    for (final section in versions.entries) {
      WebworkSectionAnnotations? newest;
      for (final version in section.value) {
        if (version.at.isAfter(stamp)) break;
        newest = version.b;
      }
      if (newest != null && newest.isNotEmpty) {
        snapshot.sections[section.key] = newest;
      }
    }
    final path = '${WebworkCollaborationFiles.historyDir}/'
        '${WebworkBundleStore.historyTimestamp(stamp.toUtc())}.webwork.yaml';
    writes[path] = Uint8List.fromList(utf8.encode(_codec.encode(snapshot)));
  }

  for (final write in writes.entries) {
    await storage.commit(
      _join(folder, write.key),
      WebworkChangeset.singleFile(write.value),
      expectedHead: null,
      message: 'Carry collaboration history across the conversion',
    );
  }

  await storage.commit(
    targetLocator,
    WebworkChangeset.singleFile(
      Uint8List.fromList(utf8.encode(_codec.encode(current))),
    ),
    expectedHead: null,
    message: 'Convert collaboration file to the plaintext form',
  );
}
