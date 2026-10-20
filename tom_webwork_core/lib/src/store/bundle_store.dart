import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:tom_basics/utilities.dart';
import 'package:meta/meta.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:yaml/yaml.dart' as yaml;

import '../model/asset.dart';
import '../model/document.dart';
import '../model/errors.dart';
import '../model/format_migration.dart';
import '../model/format_version.dart';
import '../model/preferences.dart';
import '../model/ref.dart';
import '../model/section.dart';
import '../model/slug.dart';
import '../yaml/section_codec.dart';

/// Result of a bundle save: the bumped manifest version plus the listed
/// warnings (e.g. stripped password sections, P7).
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
  @visibleForTesting
  static const historyDirName = '.history';

  /// The asset layout (format spec §5.6): live assets under `assets/`,
  /// retired ones in `.history/.assets/<assetId>.<ext>` — **append-only, and
  /// outside the §8.2 retention rule**, because a historized section that
  /// still names a retired asset resolves it from there (D21 §3.3). The KDBX
  /// counterpart keeps the asset entry's history unpruned for the same reason,
  /// so the two modes agree.
  static const _assets = TomAssetBundleLayout(
    types: webworkAssetTypes,
    historyDir: '$historyDirName/.assets',
  );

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
    TomBundleMedium medium, {
    Map<String, WebworkSection> extraHistory = const {},
    DateTime? now,
    int historyDepth = tomHistoryDepth,
    String? locator,
  }) async {
    final history = _historyIn(
      medium,
      tomHistoryStamp(now ?? DateTime.now().toUtc()),
    );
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
        // between a one-word edit and a full rewrite. `TomRecordingBundleMedium`
        // turns whatever this loop does into the changeset a `TomStorage`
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
        await history.retain(section.id, oldContent);
        await medium.delete(oldFile);
      }
      await medium.writeString(fileName, fragment);
    }

    // Sections removed from the document: snapshot, then remove.
    for (final entry in oldFiles.entries) {
      if (newFiles.containsKey(entry.key)) continue;
      if (!await medium.exists(entry.value)) continue;
      await history.retain(entry.key, await medium.readString(entry.value));
      await medium.delete(entry.value);
    }

    // The layout leaves the document's history area pointing at this
    // container, whatever it was read from — a retirement this save made is
    // only reachable here.
    final assets = await _assets.save(
      doc.assets,
      webworkReferencedAssetIds(stripped.sections.values),
      medium,
      previous: oldManifest?.assets ?? const {},
    );

    // Extra history (merge losers etc.).
    final retainedPaths = <String, String>{};
    for (final entry in extraHistory.entries) {
      retainedPaths[entry.key] =
          await history.retain(entry.key, retainedFragments[entry.key]!);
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
      history,
      retainedPaths,
      warnings,
    );

    // Pruned *after* the conflicts are stored, because `_storeConflicts` is
    // what decides which snapshot each record names — and a prune that ran
    // first could delete the file the record was about to point at.
    await history.prune(
      depth: historyDepth,
      protected: {
        for (final record in conflicts)
          record['section'] as String: record['loser'] as String,
      },
    );

    doc
      ..version = newVersion
      ..formatVersion = WebworkDocument.currentFormatVersion;
    await medium.writeString(
      manifestFileName,
      tomEmitYamlDocument({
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
  Future<WebworkDocument> load(TomBundleMedium medium, {String? locator}) async {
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
    try {
      _assets.load(doc.assets, manifest.assets, medium);
    } on FormatException catch (e) {
      throw WebworkFormatException(
        '${e.message} in $manifestFileName',
        location: locator,
      );
    }
    // §8.4: a document with unresolved conflicts stays fully loadable, and the
    // records come back with it. The losing state is read out of the snapshot
    // the record names, so a reopened document can render the three-way view —
    // and can be written to the other mode (§9) — without a second lookup.
    for (final record in manifest.conflicts) {
      final path = record.loser;
      if (path != null && await medium.exists(path)) {
        record.retained = decodePart(
          await medium.readString(path),
          sectionId: record.key,
        );
      }
    }
    doc.adoptConflicts(manifest.conflicts);
    doc.markClean();
    return doc;
  }

  /// History file paths for [sectionId], oldest first.
  Future<List<String>> historyFiles(
          TomBundleMedium medium, String sectionId) =>
      _historyIn(medium, '').versionsOf(sectionId);

  /// Decoded history versions for [sectionId], oldest first.
  @visibleForTesting
  Future<List<WebworkSection>> historyVersions(
          TomBundleMedium medium, String sectionId) async =>
      [
        for (final path in await historyFiles(medium, sectionId))
          codec.decode(await medium.readString(path)),
      ];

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

  /// The D1 §8.2 history of [medium]: `.history/<uuid>/<stamp>.webwork.yaml`,
  /// with the asset layout's append-only `.history/.assets/` left alone.
  static TomMediumHistoryStore _historyIn(
    TomBundleMedium medium,
    String stamp,
  ) =>
      TomMediumHistoryStore(
        medium: medium,
        stamp: stamp,
        directory: historyDirName,
        extension: '.webwork.yaml',
        exclude: _assets.isHistoryPath,
      );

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
    TomMediumHistoryStore history,
    Map<String, String> retainedPaths,
    List<String> warnings,
  ) async {
    final emitted = <Map<String, Object?>>[];
    for (final record in doc.conflicts) {
      if (!stripped.sections.containsKey(record.key)) continue;
      final path = retainedPaths[record.key] ??
          await _storedLoserPath(history, record) ??
          await _retainLoser(history, record);
      if (path == null) {
        // Nothing left to name — see the KDBX writer's twin. Reported rather
        // than dropped in silence (D1 §9.6), in the same words, because it is
        // the same loss whichever container it happens in.
        warnings.add(_unwritableConflictWarning(record.key));
        continue;
      }
      record.loser = path;
      emitted.add({'section': record.key, 'loser': path});
    }
    return emitted;
  }

  /// What a save says when a §8.4 record cannot be written.
  ///
  /// Public and shared with `WebworkKdbxStore`: the two serializations report
  /// the same loss and D1 §9.6 asks them to spell it alike, so a reader cannot
  /// tell from the sentence which container they were in.
  static String _unwritableConflictWarning(String sectionId) =>
      'Unresolved conflict on section $sectionId is no longer recorded: its '
      'superseded state was missing from the container it was read from.';

  /// The record's own path, if it names one that is still on disk.
  Future<String?> _storedLoserPath(
    TomMediumHistoryStore history,
    TomConflictRecord<WebworkSection> record,
  ) async {
    final path = record.loser;
    if (path == null) return null;
    return await history.holds(record.key, path) ? path : null;
  }

  Future<String?> _retainLoser(
    TomMediumHistoryStore history,
    TomConflictRecord<WebworkSection> record,
  ) async {
    final retained = record.retained;
    if (retained == null) return null;
    return history.retain(record.key, codec.encodeChecked(retained));
  }

  /// §2.1/§5.3: the refusal of a document whose root is not a section.
  static WebworkFormatException _rootNotASection(
          String rootId, String? locator) =>
      WebworkFormatException(
        'root $rootId is not a key of sections — a document\'s root must be '
        'one of its sections',
        location: locator,
      );

  /// The manifest, or null when [medium] holds none — refused by §10 when it
  /// declares a newer major format version than this build reads.
  Future<_Manifest?> _readManifest(
    TomBundleMedium medium, {
    String? locator,
  }) async {
    if (!await medium.exists(manifestFileName)) return null;
    final Object? raw;
    try {
      raw = tomYamlToPlain(yaml.loadYaml(await medium.readString(manifestFileName)));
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
            TomConflictRecord<WebworkSection>(
              key:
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
  final List<TomConflictRecord<WebworkSection>> conflicts;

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
