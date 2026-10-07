import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:archive/archive.dart';

/// Storage abstraction under a YAML bundle: the same layout (section files,
/// `webwork.yaml` manifest, `.history/` tree) is backed either by a real
/// directory (`mydoc.webwork/`) or by an in-memory map that converts to/from
/// a ZIP archive (`mydoc.webwork.zip`).
///
/// **Bytes are the primitive, text is the convenience.** A bundle is a keyed
/// *file* medium, not a keyed *text* medium: D21 §3 puts content-addressed
/// assets at `assets/<assetId>.<ext>` beside the section YAML, and a bundle
/// that could only carry text had nowhere to put a PNG. So [readBytes] and
/// [writeBytes] are what an implementation supplies, and [readString] /
/// [writeString] are utf8 over them, defined once here so no implementation
/// can encode a section file differently from another.
///
/// Nothing about the plaintext format changes: a section YAML file is still
/// written and read through the string pair, and is still utf8 on disk.
///
/// The directory-backed implementation is deliberately **not** here — it lives
/// in `src/store/directory_medium.dart`, behind the `tom_webwork_io.dart`
/// entry point, because a single `dart:io` import in this file would make the
/// bundle store, and everything that reaches it, unlinkable on web (D3 §5).
/// **A write is atomic**, and that is part of the contract rather than a
/// property of one implementation. A reader must see either the file's previous
/// contents or its new ones, never a prefix of the new ones.
///
/// It is stated here, and not offered as an opt-in `writeBytesAtomic`, because
/// no caller of this class wants a torn file and an opt-in safety primitive is
/// one the next caller forgets. The consequence is not theoretical: the D3 §4
/// commit journal rewrites its whole file on every mutation, and its entire
/// reason to exist is surviving a process death — so the moment it is most
/// likely to be interrupted is the moment its own write is in flight. A
/// truncated YAML file does not degrade to "one entry short": it does not
/// parse, and an unparseable journal is indistinguishable from an empty one.
/// The same argument covers a torn `webwork.yaml`, which is the map from
/// section UUIDs to files and therefore the whole document.
///
/// Two of the three implementations satisfy this for free — a map assignment
/// and a `localStorage.setItem` are each a single step — so only the
/// directory-backed one has work to do.
/// **Every member is asynchronous, and that is what makes a bundle cheap to
/// save.** It was synchronous, which forced `WebworkStorage.readBundle` to
/// pre-fetch the whole container before handing it over — the medium could not
/// go to the network (or the disk) when asked, so everything had to be there
/// already. That included `.history/`, so the cost of a save grew with the
/// document's entire edit history and never shrank: a one-word edit to a
/// 200-section document with a year of snapshots fetched thousands of blobs to
/// decide it needed to write one.
///
/// Asynchronous, a medium reads a member **on demand**, so a save costs the
/// manifest plus the sections it actually compares — proportional to the
/// document, not to its history. The interface is the load-bearing part: the
/// selectivity could have been pushed into `readBundle` instead (fetch the
/// manifest, then only the blobs it names), but that would teach the storage
/// layer the format's file layout, which is a seam this codebase has otherwise
/// kept clean.
abstract class WebworkBundleMedium {
  Future<bool> exists(String path);

  Future<Uint8List> readBytes(String path);

  /// Replaces the file at [path], atomically (see the class doc).
  Future<void> writeBytes(String path, Uint8List bytes);

  Future<void> delete(String path);

  /// All file paths (relative, `/`-separated), including `.history/` files.
  ///
  /// Cheap by contract: an implementation backed by a remote answers from a
  /// listing it already holds rather than by reading the files. The retention
  /// sweep calls it on every save and reads none of what it names.
  Future<List<String>> listFiles();

  /// The file at [path] decoded as utf8 — the form every text file in a
  /// bundle (section YAML, the manifest) is addressed through.
  Future<String> readString(String path) async =>
      utf8.decode(await readBytes(path));

  /// Writes [content] as utf8.
  Future<void> writeString(String path, String content) =>
      writeBytes(path, Uint8List.fromList(utf8.encode(content)));

  /// Moves a file, byte-for-byte — so the D21 §3 snapshot that retires an
  /// asset into `.history/.assets/` is the asset, not a mangled decode of it.
  ///
  /// **Not atomic as a whole**, unlike [writeBytes]: this default is a copy and
  /// a delete, so an interruption between them leaves the file at both paths.
  /// That is deliberate rather than overlooked — every caller is a `.history/`
  /// snapshot, where the duplicate is harmless and the next save redoes the
  /// move — and an implementation that can do better should say so by
  /// overriding, as the directory-backed one does.
  Future<void> move(String from, String to) async {
    await writeBytes(to, await readBytes(from));
    await delete(from);
  }
}

/// Bundle backed by an in-memory path→bytes map; converts to/from ZIP.
class WebworkMemoryBundleMedium extends WebworkBundleMedium {
  final Map<String, Uint8List> files;

  WebworkMemoryBundleMedium([Map<String, Uint8List>? files]) : files = files ?? {};

  /// A bundle whose files are given as text — the shape a test or a fixture
  /// naturally writes, encoded utf8 on the way in so the map this holds is
  /// the same map either constructor produces.
  @visibleForTesting
  factory WebworkMemoryBundleMedium.fromText(Map<String, String> files) =>
      WebworkMemoryBundleMedium({
        for (final entry in files.entries)
          entry.key: Uint8List.fromList(utf8.encode(entry.value)),
      });

  /// Decodes a `mydoc.webwork.zip` archive into a memory bundle.
  factory WebworkMemoryBundleMedium.fromZip(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final files = <String, Uint8List>{};
    for (final entry in archive) {
      if (entry.isFile) {
        files[entry.name] = Uint8List.fromList(entry.content as List<int>);
      }
    }
    return WebworkMemoryBundleMedium(files);
  }

  /// Encodes this bundle (including `.history/`) as a ZIP archive.
  Uint8List toZip() {
    final archive = Archive();
    final paths = files.keys.toList()..sort();
    for (final path in paths) {
      final bytes = files[path]!;
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  Future<Uint8List> readBytes(String path) async =>
      files[path] ?? (throw StateError('No such bundle file: $path'));

  /// Atomic for free: a map assignment is a single step, so no reader can
  /// observe a partial value.
  @override
  Future<void> writeBytes(String path, Uint8List bytes) async =>
      files[path] = bytes;

  @override
  Future<void> delete(String path) async => files.remove(path);

  @override
  Future<List<String>> listFiles() async => files.keys.toList()..sort();
}

/// A read-through view of a container: reads pass through, writes are refused.
///
/// What `WebworkStorage.readBundle` hands back. It used to hand back a
/// pre-fetched *copy*, which was detached by being a copy — and which made
/// every save cost the whole container, `.history/` included. A lazy medium
/// cannot be a copy, so detachment moved to `WebworkRecordingBundleMedium` (which
/// buffers writes) and the read side became explicitly read-only here.
///
/// Refusing rather than accepting-and-discarding is the point: a medium that
/// silently swallowed a write would produce a save that looked like it worked
/// and sent nothing. One decorator rather than a refusal per backend, so the
/// two tiers cannot disagree about what a `readBundle` result does.
class WebworkReadOnlyBundleMedium extends WebworkBundleMedium {
  final WebworkBundleMedium base;

  WebworkReadOnlyBundleMedium(this.base);

  @override
  Future<bool> exists(String path) => base.exists(path);

  @override
  Future<Uint8List> readBytes(String path) => base.readBytes(path);

  @override
  Future<List<String>> listFiles() => base.listFiles();

  @override
  Future<void> writeBytes(String path, Uint8List bytes) async =>
      throw UnsupportedError(_message);

  @override
  Future<void> delete(String path) async => throw UnsupportedError(_message);

  static const _message =
      'A `readBundle` medium is a view of the container. Writes go through '
      'WebworkRecordingBundleMedium and reach storage as one commit.';
}

/// Copies the bundle [from] holds into the empty medium [to], every file byte
/// for byte (format spec §5.4, §9.2) — the directory ↔ ZIP conversion.
///
/// A repackaging, **not a save**: no fragment is decoded or re-encoded, the
/// manifest is copied as it stands (so neither `version` nor `formatVersion`
/// moves), `.history/` and `assets/` go across unchanged, and nothing is
/// snapshotted. Two refusals, both [StateError]s raised before anything is
/// written: a source with no `webwork.yaml` manifest is not a bundle, and a
/// non-empty target would keep files the source does not hold, so the result
/// would not be the same tree.
Future<void> webworkRepackageBundle(WebworkBundleMedium from, WebworkBundleMedium to) async {
  final files = await from.listFiles();
  if (!files.contains(_manifestFileName)) {
    throw StateError(
        'Not a Webwork bundle: no $_manifestFileName to repackage');
  }
  final existing = await to.listFiles();
  if (existing.isNotEmpty) {
    throw StateError('Repackaging needs an empty target; it already holds '
        '${existing.length} file(s), starting with ${existing.first}');
  }
  for (final path in files) {
    await to.writeBytes(path, await from.readBytes(path));
  }
}

/// `WebworkBundleStore.manifestFileName`, restated so this file keeps no
/// import on the store.
const _manifestFileName = 'webwork.yaml';
