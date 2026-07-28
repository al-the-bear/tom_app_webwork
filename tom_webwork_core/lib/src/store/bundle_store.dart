import 'dart:io';
import 'dart:typed_data';

import 'package:yaml/yaml.dart' as yaml;

import '../model/document.dart';
import '../model/preferences.dart';
import '../model/section.dart';
import '../model/slug.dart';
import '../yaml/section_codec.dart';
import '../yaml/yaml_writer.dart';
import 'bundle_medium.dart';

/// Result of a bundle save: the bumped manifest version plus the listed
/// warnings (e.g. stripped password sections, P7).
class BundleSaveResult {
  final int version;
  final List<String> warnings;

  const BundleSaveResult({required this.version, required this.warnings});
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

  final SectionCodec codec;

  const WebworkBundleStore({this.codec = const SectionCodec()});

  // ── Save ────────────────────────────────────────────────────────────────

  /// Saves [doc] into [medium].
  ///
  /// * Password sections are stripped with listed warnings (P7).
  /// * Changed/renamed/removed section files are snapshotted to
  ///   `.history/<uuid>/<timestamp>.webwork.yaml` before being replaced.
  /// * The manifest version is bumped on every save.
  /// * [extraHistory] entries (e.g. merge losers) are written directly into
  ///   `.history/` without touching the live files.
  BundleSaveResult save(
    WebworkDocument doc,
    BundleMedium medium, {
    Map<String, WebworkSection> extraHistory = const {},
    DateTime? now,
  }) {
    final timestamp = historyTimestamp(now ?? DateTime.now().toUtc());
    final strip = stripPasswordSections(doc);
    final stripped = strip.document;

    final oldManifest = _readManifest(medium);
    final oldVersion = oldManifest?.version ?? doc.version;
    final newVersion = oldVersion + 1;
    final oldFiles = oldManifest?.sections ?? const <String, String>{};

    final newFiles = <String, String>{};
    for (final section in stripped.sections.values) {
      final fragment = codec.encode(section);
      final fileName = sectionFileName(section.id, section.headline);
      newFiles[section.id] = fileName;
      final oldFile = oldFiles[section.id];
      if (oldFile != null && medium.exists(oldFile)) {
        final oldContent = medium.readString(oldFile);
        if (oldContent == fragment && oldFile == fileName) continue;
        _writeHistory(medium, section.id, timestamp, oldContent);
        medium.delete(oldFile);
      }
      medium.writeString(fileName, fragment);
    }

    // Sections removed from the document: snapshot, then remove.
    for (final entry in oldFiles.entries) {
      if (newFiles.containsKey(entry.key)) continue;
      if (!medium.exists(entry.value)) continue;
      _writeHistory(
        medium,
        entry.key,
        timestamp,
        medium.readString(entry.value),
      );
      medium.delete(entry.value);
    }

    // Extra history (merge losers etc.).
    for (final entry in extraHistory.entries) {
      _writeHistory(medium, entry.key, timestamp, codec.encode(entry.value));
    }

    doc.version = newVersion;
    medium.writeString(
      manifestFileName,
      emitYamlDocument({
        'webwork': {
          'formatVersion': stripped.formatVersion,
          'version': newVersion,
          'root': stripped.rootId,
          'sections': newFiles,
          // §5.7: an empty mapping is written as an *absent* key, so a document
          // that never touches preferences stays byte-identical to one written
          // before the key existed.
          if (stripped.preferences.isNotEmpty)
            'preferences': stripped.preferences.toMap(),
          if (strip.warnings.isNotEmpty) 'warnings': strip.warnings,
        },
      }),
    );
    doc.markClean();
    return BundleSaveResult(version: newVersion, warnings: strip.warnings);
  }

  // ── Load ────────────────────────────────────────────────────────────────

  WebworkDocument load(BundleMedium medium) {
    final manifest = _readManifest(medium);
    if (manifest == null) {
      throw StateError('Bundle has no $manifestFileName manifest');
    }
    final doc = WebworkDocument(
      rootId: manifest.root,
      formatVersion: manifest.formatVersion,
      version: manifest.version,
      preferences: manifest.preferences,
    );
    for (final entry in manifest.sections.entries) {
      final section = codec.decode(medium.readString(entry.value));
      if (section.id != entry.key) {
        throw StateError(
          'Section file ${entry.value} declares id ${section.id} but the '
          'manifest maps it to ${entry.key}',
        );
      }
      doc.add(section);
    }
    doc.markClean();
    return doc;
  }

  /// Warnings listed in the bundle manifest (e.g. stripped passwords).
  List<String> manifestWarnings(BundleMedium medium) =>
      _readManifest(medium)?.warnings ?? const [];

  /// History file paths for [sectionId], oldest first.
  List<String> historyFiles(BundleMedium medium, String sectionId) => medium
      .listFiles()
      .where((f) => f.startsWith('$historyDirName/$sectionId/'))
      .toList()
    ..sort();

  /// Decoded history versions for [sectionId], oldest first.
  List<WebworkSection> historyVersions(BundleMedium medium, String sectionId) =>
      [
        for (final path in historyFiles(medium, sectionId))
          codec.decode(medium.readString(path)),
      ];

  // ── Convenience wrappers ────────────────────────────────────────────────

  BundleSaveResult saveToDirectory(
    WebworkDocument doc,
    Directory dir, {
    Map<String, WebworkSection> extraHistory = const {},
    DateTime? now,
  }) =>
      save(doc, DirectoryBundleMedium(dir), extraHistory: extraHistory, now: now);

  WebworkDocument loadFromDirectory(Directory dir) =>
      load(DirectoryBundleMedium(dir));

  /// Saves to a ZIP archive; [existing] preserves prior state (history,
  /// version counter) across saves.
  Uint8List saveToZip(
    WebworkDocument doc, {
    Uint8List? existing,
    Map<String, WebworkSection> extraHistory = const {},
    DateTime? now,
  }) {
    final medium = existing == null
        ? MemoryBundleMedium()
        : MemoryBundleMedium.fromZip(existing);
    save(doc, medium, extraHistory: extraHistory, now: now);
    return medium.toZip();
  }

  WebworkDocument loadFromZip(Uint8List bytes) =>
      load(MemoryBundleMedium.fromZip(bytes));

  // ── Internals ───────────────────────────────────────────────────────────

  void _writeHistory(
    BundleMedium medium,
    String sectionId,
    String timestamp,
    String content,
  ) {
    var path = '$historyDirName/$sectionId/$timestamp.webwork.yaml';
    var counter = 1;
    while (medium.exists(path)) {
      path = '$historyDirName/$sectionId/${timestamp}_$counter.webwork.yaml';
      counter++;
    }
    medium.writeString(path, content);
  }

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

  _Manifest? _readManifest(BundleMedium medium) {
    if (!medium.exists(manifestFileName)) return null;
    final raw = toPlain(yaml.loadYaml(medium.readString(manifestFileName)))
        as Map<String, Object?>;
    final body = raw['webwork'] as Map<String, Object?>;
    return _Manifest(
      formatVersion: body['formatVersion'].toString(),
      version: body['version'] as int,
      root: body['root'] as String,
      sections: ((body['sections'] as Map<String, Object?>?) ?? {})
          .map((k, v) => MapEntry(k, v as String)),
      preferences: body['preferences'] == null
          ? WebworkPreferences.empty
          : WebworkPreferences.fromMap(
              (body['preferences'] as Map).cast<String, Object?>(),
              location: manifestFileName,
            ),
      warnings: [...((body['warnings'] as List?) ?? const []).cast<String>()],
    );
  }
}

class _Manifest {
  final String formatVersion;
  final int version;
  final String root;
  final Map<String, String> sections;
  final WebworkPreferences preferences;
  final List<String> warnings;

  const _Manifest({
    required this.formatVersion,
    required this.version,
    required this.root,
    required this.sections,
    required this.preferences,
    required this.warnings,
  });
}
