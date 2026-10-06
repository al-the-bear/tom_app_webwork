import 'dart:typed_data';

import 'package:yaml/yaml.dart' as yaml;

import '../model/asset.dart';
import '../model/conflict.dart';
import '../model/document.dart';
import '../model/errors.dart';
import '../model/format_migration.dart';
import '../model/format_version.dart';
import '../model/preferences.dart';
import '../model/ref.dart';
import '../model/section.dart';
import '../model/slug.dart';
import '../yaml/section_codec.dart';
import '../yaml/yaml_writer.dart';
import 'bundle_medium.dart';

/// Result of a bundle save: the bumped manifest version plus the listed
/// warnings (e.g. stripped password sections, P7).
/// How many prior versions of a section either container keeps (D1 §8.2).
///
/// **One number, both modes.** §8.2 is one rule with two mechanisms — a
/// `.history/<uuid>/` file in mode a, a `KdbxEntry.history` element in mode b —
/// and a retention policy that differed between them would make a conversion
/// lose versions in one direction and not the other.
///
/// Twenty is a bound rather than a measurement, and the reason it is bounded at
/// all is measured: `WebworkGitHubStorage.readBundle` fetches **every** blob
/// under the container, so on the D28 GitHub tier each retained snapshot is one
/// request on **every open**. Unbounded history therefore makes opening a
/// document cost a function of its *age* rather than of its size. Twenty keeps
/// a section recoverable across a few weeks of ordinary editing — a save
/// snapshots only sections that changed — while the per-open cost stays
/// proportional to the document.
///
/// Nothing but the §8.4 conflict record *needs* history: the merge takes its
/// base from the open document, not from the container. So pruning is safe
/// exactly as long as it never touches a version a record names, which is why
/// that exception is in the rule rather than in a caller.
const int webworkHistoryDepth = 20;

class WebworkBundleSaveResult {
  final int version;
  final List<String> warnings;

  const WebworkBundleSaveResult({required this.version, required this.warnings});
}

/// Plaintext YAML bundle store — one section per file, `webwork.yaml` root
/// manifest, `.history/<uuid>/<timestamp>.webwork.yaml` prior versions.
///
/// This store is the plaintext serialization path and carries **no** `kdbx`
/// dependency (the KDBX serializer lives behind its own library entry point,
/// `tom_webwork_kdbx.dart`).
class WebworkBundleStore {
  static const manifestFileName = 'webwork.yaml';
  static const historyDirName = '.history';

  /// The live asset folder (format spec §5.6).
  static const assetsDirName = 'assets';

  /// Where retired assets go (§5.6): `.history/.assets/<assetId>.<ext>`.
  ///
  /// **Append-only, and outside the §8.2 retention rule.** A historized section
  /// that still names a retired asset resolves it from here (D21 §3.3), and a
  /// pruned section snapshot does not prove that no retained one names it —
  /// deciding that would mean reading every snapshot on every save. The KDBX
  /// counterpart keeps the asset entry's history unpruned for the same reason,
  /// so the two modes agree.
  static const assetHistoryDirName = '$historyDirName/.assets';

  final WebworkSectionCodec codec;

  /// The §10 migrations a load applies to a container in an older major.
  final WebworkFormatMigrations migrations;

  const WebworkBundleStore({
    this.codec = const WebworkSectionCodec(),
    this.migrations = WebworkFormatMigrations.none,
  });

  // ── Save ────────────────────────────────────────────────────────────────

  /// Saves [doc] into [medium].
  ///
  /// * Password sections are stripped with listed warnings (P7).
  /// * **Only sections whose encoded bytes or file name actually differ are
  ///   touched** — see the comparison in the section loop below.
  /// * Changed/renamed/removed section files are snapshotted to
  ///   `.history/<uuid>/<timestamp>.webwork.yaml` before being replaced.
  /// * The manifest version is bumped on every save.
  /// * [extraHistory] entries (e.g. merge losers) are written directly into
  ///   `.history/` without touching the live files.
  /// * [doc]'s unresolved §8.4 conflicts are listed under `conflicts:`, each
  ///   naming the `.history/` snapshot that holds the auto-losing state.
  /// * The manifest is stamped [WebworkDocument.currentFormatVersion] — a
  ///   writer always writes its own version (§10) — and a container already
  ///   holding a newer major is refused with a [WebworkVersionException]
  ///   rather than overwritten.
  /// * Two sections mapping to one file name (§5.2) fail the save with a
  ///   [WebworkNameCollisionException] before anything is written.
  /// * A document whose root is not one of its sections (§2.1, §5.3) fails the
  ///   save with a [WebworkFormatException] before anything is written.
  /// * Every fragment written is checked against the §3.4 round trip
  ///   ([WebworkSectionCodec.encodeChecked]); one that fails it fails the save.
  /// * The manifest `sections:` map is emitted sorted by section id, so its
  ///   bytes do not depend on the order sections were added.
  ///
  /// [locator] names the container in those refusals.
  Future<WebworkBundleSaveResult> save(
    WebworkDocument doc,
    WebworkBundleMedium medium, {
    Map<String, WebworkSection> extraHistory = const {},
    DateTime? now,
    int historyDepth = webworkHistoryDepth,
    String? locator,
  }) async {
    final timestamp = historyTimestamp(now ?? DateTime.now().toUtc());
    final strip = webworkStripPasswordSections(doc);
    final stripped = strip.document;

    final oldManifest = await _readManifest(medium, locator: locator);
    final oldVersion = oldManifest?.version ?? doc.version;
    final newVersion = oldVersion + 1;
    final oldFiles = oldManifest?.sections ?? const <String, String>{};

    final newFiles = _sectionFileNames(stripped, locator);
    // A part this document could not load (D33 §2.5) is kept exactly as it
    // is — its manifest binding and its file, unread and unwritten — when the
    // save goes back into the container it came from. Without this the save
    // after a per-part load error would treat the part as a deleted section.
    for (final error in doc.partLoadErrors) {
      if (newFiles.containsKey(error.sectionId)) continue;
      if (oldFiles[error.sectionId] != error.part) continue;
      if (!await medium.exists(error.part)) continue;
      newFiles[error.sectionId] = error.part;
    }
    if (!newFiles.containsKey(stripped.rootId)) {
      throw _rootNotASection(stripped.rootId, locator);
    }
    // Every fragment this save may write, checked against the §3.4 round trip
    // before the container is touched — so a refusal leaves it as it was. A
    // part whose stored bytes already equal its fragment is not re-checked: it
    // passed when it was written, and it is not written now.
    final fragments = <String, String>{};
    final oldContents = <String, String>{};
    for (final section in stripped.sections.values) {
      final oldFile = oldFiles[section.id];
      if (oldFile != null && await medium.exists(oldFile)) {
        oldContents[section.id] = await medium.readString(oldFile);
      }
      final fragment = codec.encode(section);
      fragments[section.id] = oldContents[section.id] == fragment
          ? fragment
          : codec.encodeChecked(section, location: locator);
    }
    final retainedFragments = {
      for (final entry in extraHistory.entries)
        entry.key: codec.encodeChecked(entry.value, location: locator),
    };
    for (final section in stripped.sections.values) {
      final fragment = fragments[section.id]!;
      final fileName = newFiles[section.id]!;
      final oldFile = oldFiles[section.id];
      final oldContent = oldContents[section.id];
      if (oldFile != null && oldContent != null) {
        // The partial changeset (woneprpb34). A section that encodes to exactly
        // what the container already holds, under exactly the name it already
        // has, is not written — so a save costs writes proportional to the
        // *edit* rather than to the document.
        //
        // This is not a micro-optimization, and it is the only thing standing
        // between a one-word edit and a full rewrite. `WebworkRecordingBundleMedium`
        // turns whatever this loop does into the changeset a `WebworkStorage`
        // commits, so on the GitHub tier every write here is a blob upload and
        // every skip is one that does not happen; a 200-section document would
        // otherwise upload 200 blobs per save and produce a commit history in
        // which every section is touched every time.
        //
        // The comparison is against the **container**, not against any
        // in-memory ancestor, which is what keeps a CAS retry honest: the
        // retry re-serializes over the re-read container (see
        // `WebworkDocumentStore.save`), so the sections the race winner already
        // stored compare equal and are left alone — including their
        // `.history/`, which must not gain an entry for a version that was
        // never displaced.
        if (oldContent == fragment && oldFile == fileName) continue;
        await _writeHistory(medium, section.id, timestamp, oldContent);
        await medium.delete(oldFile);
      }
      await medium.writeString(fileName, fragment);
    }

    // Sections removed from the document: snapshot, then remove.
    for (final entry in oldFiles.entries) {
      if (newFiles.containsKey(entry.key)) continue;
      if (!await medium.exists(entry.value)) continue;
      await _writeHistory(
        medium,
        entry.key,
        timestamp,
        await medium.readString(entry.value),
      );
      await medium.delete(entry.value);
    }

    final assets = await _saveAssets(doc, stripped, medium, oldManifest);
    // The document's history area is now this container's, whatever it was
    // read from — a retirement this save made is only reachable here.
    doc.assets.history = (id) => _historicalAsset(medium, id);

    // Extra history (merge losers etc.).
    final retainedPaths = <String, String>{};
    for (final entry in extraHistory.entries) {
      retainedPaths[entry.key] = await _writeHistory(
          medium, entry.key, timestamp, retainedFragments[entry.key]!);
    }

    // What this bundle has to say about itself, which outlives the save that
    // first said it. A bundle reopened and saved again holds no password
    // section to strip, so `strip.warnings` is empty — and writing only that
    // would erase the one record that sections are missing, at the first edit
    // anybody made.
    final standing = [
      ...?oldManifest?.warnings.where((w) => !strip.warnings.contains(w)),
      ...strip.warnings,
    ];
    final warnings = [...strip.warnings];
    final conflicts = await _storeConflicts(
      doc,
      stripped,
      medium,
      timestamp,
      retainedPaths,
      warnings,
    );

    // Pruned *after* the conflicts are stored, because `_storeConflicts` is
    // what decides which snapshot each record names — and a prune that ran
    // first could delete the file the record was about to point at.
    await _pruneHistory(medium, conflicts, historyDepth);

    doc
      ..version = newVersion
      ..formatVersion = WebworkDocument.currentFormatVersion;
    await medium.writeString(
      manifestFileName,
      webworkEmitYamlDocument({
        'webwork': {
          'formatVersion': WebworkDocument.currentFormatVersion,
          'version': newVersion,
          'root': stripped.rootId,
          'sections': {
            for (final id in newFiles.keys.toList()..sort()) id: newFiles[id],
          },
          if (assets.isNotEmpty) 'assets': assets,
          // §5.7: an empty mapping is written as an *absent* key, so a document
          // that never touches preferences stays byte-identical to one written
          // before the key existed.
          if (stripped.preferences.isNotEmpty)
            'preferences': stripped.preferences.toMap(),
          if (standing.isNotEmpty) 'warnings': standing,
          if (conflicts.isNotEmpty) 'conflicts': conflicts,
        },
      }),
    );
    doc.markClean();
    // The manifest above carries the strip warnings only, and the *result*
    // carries what this save did. The difference is durability: a stripped
    // password section is a standing property of this bundle, which a load
    // hands to the document as `storedWarnings`; a conflict the writer could
    // not record is a fact about **this save**, and writing it into the file
    // would have it reported again every time the document is opened.
    return WebworkBundleSaveResult(version: newVersion, warnings: warnings);
  }

  // ── Load ────────────────────────────────────────────────────────────────

  /// Loads the document [medium] holds.
  ///
  /// A manifest whose `formatVersion` has a newer major than this build reads
  /// is refused with a [WebworkVersionException] naming both versions and
  /// [locator] (§10); a newer minor loads. An older major is migrated through
  /// [migrations] — every fragment read, before it becomes a section — and the
  /// document comes back in the current format with
  /// [WebworkDocument.migratedFrom] set; a missing migration step refuses the
  /// load with a [WebworkFormatException]. The load writes nothing: the first
  /// save is the migrating write, and it snapshots every part it rewrites.
  ///
  /// Section ids are normalized to canonical lower case (§2.3) — manifest keys,
  /// `root`, fragment ids, `$ref` targets and conflict records alike. A
  /// manifest whose `root` is not a key of `sections` is refused with a
  /// [WebworkFormatException] naming [locator] (§5.3).
  Future<WebworkDocument> load(WebworkBundleMedium medium, {String? locator}) async {
    final manifest = await _readManifest(medium, locator: locator);
    if (manifest == null) {
      throw WebworkFormatException(
        'the bundle has no $manifestFileName manifest',
        location: locator,
      );
    }
    if (!manifest.sections.containsKey(manifest.root)) {
      throw _rootNotASection(manifest.root, locator);
    }
    final plan = migrations.planFor(manifest.formatVersion, location: locator);
    // A structural problem in a fragment names its section; this adds the
    // container (D2 §8.3).
    WebworkSection decodePart(String text, {String? sectionId}) {
      try {
        final map = codec.decodeMap(text);
        // The text goes along: an opaque section (D6 §1) is kept as it was
        // read. A migrated one is a new mapping, re-emitted.
        return plan == null
            ? codec.fromMap(map, fragment: text)
            : codec.fromMap(plan.migrate(map));
      } on WebworkFormatException catch (e) {
        throw e.at(location: locator, sectionId: sectionId);
      }
    }

    final doc = WebworkDocument(
      rootId: manifest.root,
      formatVersion: plan == null
          ? manifest.formatVersion
          : WebworkDocument.currentFormatVersion,
      migratedFrom: plan?.from,
      version: manifest.version,
      preferences: manifest.preferences,
      storedWarnings: manifest.warnings,
    );
    for (final entry in manifest.sections.entries) {
      final WebworkSection section;
      try {
        section = decodePart(
          await medium.readString(entry.value),
          sectionId: entry.key,
        );
      } on WebworkBlockScalarTabException catch (e) {
        // D33 §2.5: a hard load error for this part, and for this part only —
        // a document is not lost because one file in it was hand-broken. The
        // root is the exception: with no root there is nothing to open, so
        // the load is refused naming the container, the part and the line.
        final error = WebworkPartLoadError(
          container: locator,
          part: entry.value,
          sectionId: entry.key,
          line: e.line,
          cause: WebworkBlockScalarTabException.cause,
        );
        if (entry.key == manifest.root) throw error.rootRefusal;
        doc.adoptPartLoadError(error);
        continue;
      }
      if (section.id != entry.key) {
        throw WebworkFormatException(
          'section file ${entry.value} declares id ${section.id} but the '
          'manifest maps it to ${entry.key}',
          location: locator,
          sectionId: entry.key,
        );
      }
      doc.adoptSection(section);
    }
    // §5.6: the bytes stay in the container until something needs them, and
    // are checked against their id when it does. Verifying here would make
    // opening a GitHub bundle download every image it holds.
    for (final entry in manifest.assets.entries) {
      final meta = entry.value;
      final file = meta['file'] as String;
      final mime = meta['mime'] as String;
      final kind = WebworkAssetKind.tryParse(meta['kind']) ??
          (throw WebworkFormatException(
              'asset ${entry.key} in $manifestFileName has kind '
              '"${meta['kind']}", which is neither bitmap nor vector',
              location: locator));
      doc.assets.adopt(WebworkAsset.stored(
        id: entry.key,
        mime: mime,
        kind: kind,
        byteCount: (meta['bytes'] as num).toInt(),
        load: () => medium.readBytes(file),
        where: file,
      ));
    }
    doc.assets.history = (id) => _historicalAsset(medium, id);
    // §8.4: a document with unresolved conflicts stays fully loadable, and the
    // records come back with it. The losing state is read out of the snapshot
    // the record names, so a reopened document can render the three-way view —
    // and can be written to the other mode (§9) — without a second lookup.
    for (final record in manifest.conflicts) {
      final path = record.loser;
      if (path != null && await medium.exists(path)) {
        record.retained = decodePart(
          await medium.readString(path),
          sectionId: record.sectionId,
        );
      }
    }
    doc.adoptConflicts(manifest.conflicts);
    doc.markClean();
    return doc;
  }

  /// History file paths for [sectionId], oldest first.
  Future<List<String>> historyFiles(
          WebworkBundleMedium medium, String sectionId) async =>
      (await medium.listFiles())
          .where((f) => f.startsWith('$historyDirName/$sectionId/'))
          .toList()
        ..sort();

  /// Decoded history versions for [sectionId], oldest first.
  Future<List<WebworkSection>> historyVersions(
          WebworkBundleMedium medium, String sectionId) async =>
      [
        for (final path in await historyFiles(medium, sectionId))
          codec.decode(await medium.readString(path)),
      ];

  // ── Convenience wrappers ────────────────────────────────────────────────
  //
  // The directory-backed pair lives in `bundle_store_io.dart` as an extension,
  // behind the `tom_webwork_io.dart` entry point. Keeping them here would have
  // put `dart:io` in the signature of the store itself, and with it every
  // consumer of the plaintext path — including web, which D3 §5 gives a GitHub
  // backend and no filesystem. ZIP has no such problem: it is bytes.

  /// Saves to a ZIP archive; [existing] preserves prior state (history,
  /// version counter) across saves.
  Future<Uint8List> saveToZip(
    WebworkDocument doc, {
    Uint8List? existing,
    Map<String, WebworkSection> extraHistory = const {},
    DateTime? now,
  }) async {
    final medium = existing == null
        ? WebworkMemoryBundleMedium()
        : WebworkMemoryBundleMedium.fromZip(existing);
    await save(doc, medium, extraHistory: extraHistory, now: now);
    return medium.toZip();
  }

  Future<WebworkDocument> loadFromZip(Uint8List bytes) =>
      load(WebworkMemoryBundleMedium.fromZip(bytes));

  // ── Internals ───────────────────────────────────────────────────────────

  /// Every section's §5.2 file name, keyed by section id — computed in full
  /// before the save writes anything, so a collision fails a save that has
  /// not touched the container yet.
  Map<String, String> _sectionFileNames(
    WebworkDocument stripped,
    String? locator,
  ) {
    final names = <String, String>{};
    final owners = <String, String>{};
    for (final section in stripped.sections.values) {
      final fileName = webworkSectionFileName(section.id, section.headline);
      final owner = owners[fileName];
      if (owner != null) {
        throw WebworkNameCollisionException(
          fileName: fileName,
          firstSectionId: owner,
          secondSectionId: section.id,
          location: locator,
        );
      }
      owners[fileName] = section.id;
      names[section.id] = fileName;
    }
    return names;
  }

  /// Brings `assets/` in line with what [stripped]'s sections reference, and
  /// returns the manifest `assets:` map (format spec §5.6, D21 §3.3).
  ///
  /// * A referenced asset already in `assets/` costs nothing: the file name is
  ///   the hash, so an existing file holds exactly these bytes. Only an asset
  ///   the container lacks is written, which is what keeps a save proportional
  ///   to the edit.
  /// * A referenced asset the document no longer holds — retired by an
  ///   earlier save and named again by an undo — comes back from the history
  ///   area. Without that, undoing a block deletion across a save would leave
  ///   a block whose bytes are on disk and unreachable.
  /// * An asset nothing references is copied to `.history/.assets/` and then
  ///   removed from `assets/` — never hard-deleted. One the container never
  ///   held (ingested and then dropped before any save) goes to the history
  ///   area too, so an undo after this save still finds it.
  Future<Map<String, Object?>> _saveAssets(
    WebworkDocument doc,
    WebworkDocument stripped,
    WebworkBundleMedium medium,
    _Manifest? oldManifest,
  ) async {
    final live = await doc.assets.reviveReferenced(stripped.sections.values);
    final oldAssets = oldManifest?.assets ?? const <String, Map<String, Object?>>{};
    final written = <String, Object?>{};

    for (final id in (live.toList()..sort())) {
      final asset = doc.assets.assets[id];
      if (asset == null) {
        // Named and nowhere: the block renders the §2.2 placeholder. A stale
        // manifest entry is kept only if its file is still there.
        final stale = oldAssets[id];
        if (stale != null && await medium.exists(stale['file'] as String)) {
          written[id] = stale;
        }
        continue;
      }
      final file = '$assetsDirName/${asset.id}.${asset.extension}';
      if (!await medium.exists(file)) {
        await medium.writeBytes(file, await asset.bytes());
      }
      written[id] = {'file': file, ...asset.metadata()};
    }

    for (final entry in oldAssets.entries) {
      if (live.contains(entry.key)) continue;
      final file = entry.value['file'] as String;
      if (!await medium.exists(file)) continue;
      final retired = '$assetHistoryDirName/${file.split('/').last}';
      if (!await medium.exists(retired)) {
        await medium.writeBytes(retired, await medium.readBytes(file));
      }
      await medium.delete(file);
    }
    for (final asset in doc.assets.assets.values.toList()) {
      if (live.contains(asset.id)) continue;
      if (!oldAssets.containsKey(asset.id)) {
        final retired = '$assetHistoryDirName/${asset.id}.${asset.extension}';
        if (!await medium.exists(retired)) {
          await medium.writeBytes(retired, await asset.bytes());
        }
      }
      doc.assets.retire(asset.id);
    }
    return written;
  }

  /// A retired asset from `.history/.assets/`, or null when there is none.
  ///
  /// The file name is all the metadata there is, so the MIME type comes back
  /// from the extension — the one place the §5.6 rule "resolution never uses
  /// the file name" yields, because the manifest entry that named the file is
  /// gone with the asset. The bytes are still verified against the id.
  Future<WebworkAsset?> _historicalAsset(WebworkBundleMedium medium, String id) async {
    for (final entry in webworkAssetMimeTypes.entries) {
      final path = '$assetHistoryDirName/$id.${entry.value.$1}';
      if (!await medium.exists(path)) continue;
      final bytes = await medium.readBytes(path);
      return WebworkAsset.verified(
        id: id,
        mime: entry.key,
        kind: entry.value.$2,
        bytes: bytes,
        where: path,
      );
    }
    return null;
  }

  /// Writes one `.history/` snapshot and returns the path it landed on.
  ///
  /// The path is returned rather than recomputed by the caller because this is
  /// the only place that knows it: a same-stamp collision is disambiguated with
  /// a `_1`, `_2`… suffix, and a §8.4 conflict record has to name the file that
  /// was actually written.
  Future<String> _writeHistory(
    WebworkBundleMedium medium,
    String sectionId,
    String timestamp,
    String content,
  ) async {
    var path = '$historyDirName/$sectionId/$timestamp.webwork.yaml';
    var counter = 1;
    while (await medium.exists(path)) {
      path = '$historyDirName/$sectionId/${timestamp}_$counter.webwork.yaml';
      counter++;
    }
    await medium.writeString(path, content);
    return path;
  }

  /// Brings [doc]'s §8.4 records up to date against what is actually stored,
  /// and returns the manifest `conflicts:` list.
  ///
  /// A record can only be emitted once its losing state is genuinely in
  /// `.history/`, because the record's whole content is the section plus the
  /// path of that snapshot. So each record is satisfied by the first of three
  /// that applies:
  ///
  /// 1. a snapshot this save already wrote for that section ([retainedPaths]) —
  ///    the ordinary case, where the caller passed the merge losers;
  /// 2. the path the record already names, if it is still there — a re-save of
  ///    an unresolved conflict must not duplicate the snapshot;
  /// 3. the loser the record carries, written now — which is what makes the
  ///    record survive a caller that merged without passing `extraHistory`, and
  ///    what carries a record across a §9 conversion from the other mode.
  ///
  /// A record naming a section this bundle does not contain is skipped, not
  /// dropped from the document: a stripped password section (P7) is absent from
  /// the plaintext bundle, so a manifest entry for it would point at nothing.
  Future<List<Map<String, Object?>>> _storeConflicts(
    WebworkDocument doc,
    WebworkDocument stripped,
    WebworkBundleMedium medium,
    String timestamp,
    Map<String, String> retainedPaths,
    List<String> warnings,
  ) async {
    final emitted = <Map<String, Object?>>[];
    for (final record in doc.conflicts) {
      if (!stripped.sections.containsKey(record.sectionId)) continue;
      final path = retainedPaths[record.sectionId] ??
          await _storedLoserPath(medium, record) ??
          await _retainLoser(medium, record, timestamp);
      if (path == null) {
        // Nothing left to name — see the KDBX writer's twin. Reported rather
        // than dropped in silence (D1 §9.6), in the same words, because it is
        // the same loss whichever container it happens in.
        warnings.add(unwritableConflictWarning(record.sectionId));
        continue;
      }
      record.loser = path;
      emitted.add({'section': record.sectionId, 'loser': path});
    }
    return emitted;
  }

  /// What a save says when a §8.4 record cannot be written.
  ///
  /// Public and shared with `WebworkKdbxStore`: the two serializations report
  /// the same loss and D1 §9.6 asks them to spell it alike, so a reader cannot
  /// tell from the sentence which container they were in.
  static String unwritableConflictWarning(String sectionId) =>
      'Unresolved conflict on section $sectionId is no longer recorded: its '
      'superseded state was missing from the container it was read from.';

  /// Drops all but the newest [depth] snapshots of each section (D1 §8.2).
  ///
  /// Walks `.history/` itself rather than the live section list, because a
  /// **deleted** section keeps its snapshots and has no live entry to be
  /// reached through — and a deletion is exactly the case where history stops
  /// growing and starts sitting there forever.
  ///
  /// [protected] are the paths the manifest's `conflicts:` list names. A record
  /// is a pointer at a retained state (§8.4), so pruning one is what turns a
  /// resolvable conflict into the unreachable kind woneprpc58 had to teach the
  /// merge view to render — self-inflicted, and in a routine save.
  ///
  /// Lexicographic order **is** chronological here: §8.2 fixes the stamp as
  /// `YYYYMMDD'T'HHmmssSSS`, and the `_1`, `_2` disambiguators a same-stamp
  /// collision appends sort after the bare stamp, which is the order they were
  /// written in.
  Future<void> _pruneHistory(
    WebworkBundleMedium medium,
    List<Map<String, Object?>> conflicts,
    int depth,
  ) async {
    if (depth < 0) return;
    final protected = {
      for (final record in conflicts) record['loser'] as String,
    };
    final bySection = <String, List<String>>{};
    for (final path in await medium.listFiles()) {
      if (!path.startsWith('$historyDirName/')) continue;
      final rest = path.substring(historyDirName.length + 1);
      final slash = rest.indexOf('/');
      // `.history/collaboration/…` is the D11 §5 sidecar's tree, not a
      // section's, and is not this policy's to prune; `.history/.assets/` is
      // append-only (see [assetHistoryDirName]).
      if (slash <= 0) continue;
      if (path.startsWith('$assetHistoryDirName/')) continue;
      bySection.putIfAbsent(rest.substring(0, slash), () => []).add(path);
    }
    for (final paths in bySection.values) {
      paths.sort();
      final surplus = paths.length - depth;
      if (surplus <= 0) continue;
      for (final path in paths.take(surplus)) {
        if (protected.contains(path)) continue;
        await medium.delete(path);
      }
    }
  }

  /// The record's own path, if it names one that is still on disk.
  Future<String?> _storedLoserPath(
      WebworkBundleMedium medium, WebworkConflictRecord record) async {
    final path = record.loser;
    if (path == null || !path.startsWith('$historyDirName/')) return null;
    return await medium.exists(path) ? path : null;
  }

  Future<String?> _retainLoser(
    WebworkBundleMedium medium,
    WebworkConflictRecord record,
    String timestamp,
  ) async {
    final retained = record.retained;
    if (retained == null) return null;
    return _writeHistory(
      medium,
      record.sectionId,
      timestamp,
      codec.encodeChecked(retained),
    );
  }

  /// §2.1/§5.3: the refusal of a document whose root is not a section.
  static WebworkFormatException _rootNotASection(
          String rootId, String? locator) =>
      WebworkFormatException(
        'root $rootId is not a key of sections — a document\'s root must be '
        'one of its sections',
        location: locator,
      );

  /// The `.history/` file-name stamp: `yyyyMMddTHHmmssSSS`, UTC.
  ///
  /// Public because the collaboration sidecar snapshots into the same
  /// `.history/` tree (D11 §2.1) and two spellings of the same stamp would
  /// make one folder's history sort inconsistently.
  static String historyTimestamp(DateTime time) {
    String two(int n) => n.toString().padLeft(2, '0');
    String three(int n) => n.toString().padLeft(3, '0');
    return '${time.year}${two(time.month)}${two(time.day)}'
        'T${two(time.hour)}${two(time.minute)}${two(time.second)}'
        '${three(time.millisecond)}';
  }

  /// The manifest, or null when [medium] holds none — refused by §10 when it
  /// declares a newer major format version than this build reads.
  Future<_Manifest?> _readManifest(
    WebworkBundleMedium medium, {
    String? locator,
  }) async {
    if (!await medium.exists(manifestFileName)) return null;
    final Object? raw;
    try {
      raw = webworkToPlain(yaml.loadYaml(await medium.readString(manifestFileName)));
    } on yaml.YamlException catch (e) {
      throw WebworkFormatException(
        '$manifestFileName is not well-formed YAML: ${e.message}',
        location: locator,
      );
    }
    final body = raw is Map ? raw['webwork'] : null;
    if (body is! Map<String, Object?>) {
      throw WebworkFormatException(
        '$manifestFileName has no "webwork" mapping',
        location: locator,
      );
    }
    final root = body['root'];
    if (root is! String) {
      throw WebworkFormatException(
        '$manifestFileName names no root section',
        location: locator,
      );
    }
    final formatVersion = body['formatVersion'].toString();
    WebworkFormatVersion.checkReadable(formatVersion, location: locator);
    try {
      return _Manifest(
        formatVersion: formatVersion,
        version: body['version'] as int,
        root: webworkCanonicalSectionId(root),
        sections: ((body['sections'] as Map<String, Object?>?) ?? {}).map(
            (k, v) => MapEntry(webworkCanonicalSectionId(k), v as String)),
        assets: ((body['assets'] as Map<String, Object?>?) ?? {}).map(
            (k, v) => MapEntry(k, (v as Map).cast<String, Object?>())),
        preferences: body['preferences'] == null
            ? WebworkPreferences.empty
            : WebworkPreferences.fromMap(
                (body['preferences'] as Map).cast<String, Object?>(),
                location: manifestFileName,
              ),
        warnings: [
          ...((body['warnings'] as List?) ?? const []).cast<String>()
        ],
        conflicts: [
          for (final raw in (body['conflicts'] as List?) ?? const [])
            WebworkConflictRecord(
              sectionId:
                  webworkCanonicalSectionId((raw as Map)['section'] as String),
              loser: raw['loser'] as String,
            ),
        ],
      );
    } on TypeError catch (e) {
      throw WebworkFormatException(
        '$manifestFileName has a field of the wrong shape ($e)',
        location: locator,
      );
    }
  }
}

class _Manifest {
  final String formatVersion;
  final int version;
  final String root;
  final Map<String, String> sections;
  final Map<String, Map<String, Object?>> assets;
  final WebworkPreferences preferences;
  final List<String> warnings;
  final List<WebworkConflictRecord> conflicts;

  const _Manifest({
    required this.formatVersion,
    required this.version,
    required this.root,
    required this.sections,
    required this.assets,
    required this.preferences,
    required this.warnings,
    required this.conflicts,
  });
}
