import 'dart:convert';
import 'dart:typed_data';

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
abstract class BundleMedium {
  bool exists(String path);

  Uint8List readBytes(String path);
  void writeBytes(String path, Uint8List bytes);

  void delete(String path);

  /// All file paths (relative, `/`-separated), including `.history/` files.
  List<String> listFiles();

  /// The file at [path] decoded as utf8 — the form every text file in a
  /// bundle (section YAML, the manifest) is addressed through.
  String readString(String path) => utf8.decode(readBytes(path));

  /// Writes [content] as utf8.
  void writeString(String path, String content) =>
      writeBytes(path, Uint8List.fromList(utf8.encode(content)));

  /// Moves a file, byte-for-byte — so the D21 §3 snapshot that retires an
  /// asset into `.history/.assets/` is the asset, not a mangled decode of it.
  void move(String from, String to) {
    writeBytes(to, readBytes(from));
    delete(from);
  }
}

/// Bundle backed by an in-memory path→bytes map; converts to/from ZIP.
class MemoryBundleMedium extends BundleMedium {
  final Map<String, Uint8List> files;

  MemoryBundleMedium([Map<String, Uint8List>? files]) : files = files ?? {};

  /// A bundle whose files are given as text — the shape a test or a fixture
  /// naturally writes, encoded utf8 on the way in so the map this holds is
  /// the same map either constructor produces.
  factory MemoryBundleMedium.fromText(Map<String, String> files) =>
      MemoryBundleMedium({
        for (final entry in files.entries)
          entry.key: Uint8List.fromList(utf8.encode(entry.value)),
      });

  /// Decodes a `mydoc.webwork.zip` archive into a memory bundle.
  factory MemoryBundleMedium.fromZip(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final files = <String, Uint8List>{};
    for (final entry in archive) {
      if (entry.isFile) {
        files[entry.name] = Uint8List.fromList(entry.content as List<int>);
      }
    }
    return MemoryBundleMedium(files);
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
  bool exists(String path) => files.containsKey(path);

  @override
  Uint8List readBytes(String path) =>
      files[path] ?? (throw StateError('No such bundle file: $path'));

  @override
  void writeBytes(String path, Uint8List bytes) => files[path] = bytes;

  @override
  void delete(String path) => files.remove(path);

  @override
  List<String> listFiles() => files.keys.toList()..sort();
}
