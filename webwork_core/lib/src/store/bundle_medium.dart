import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

/// Storage abstraction under a YAML bundle: the same layout (section files,
/// `webwork.yaml` manifest, `.history/` tree) is backed either by a real
/// directory (`mydoc.webwork/`) or by an in-memory map that converts to/from
/// a ZIP archive (`mydoc.webwork.zip`).
abstract class BundleMedium {
  bool exists(String path);
  String readString(String path);
  void writeString(String path, String content);
  void delete(String path);

  /// All file paths (relative, `/`-separated), including `.history/` files.
  List<String> listFiles();

  void move(String from, String to) {
    writeString(to, readString(from));
    delete(from);
  }
}

/// Bundle backed by a real directory on disk.
class DirectoryBundleMedium extends BundleMedium {
  final Directory root;

  DirectoryBundleMedium(this.root);

  File _file(String path) => File(p.join(root.path, path));

  @override
  bool exists(String path) => _file(path).existsSync();

  @override
  String readString(String path) => _file(path).readAsStringSync();

  @override
  void writeString(String path, String content) {
    final file = _file(path);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  @override
  void delete(String path) {
    final file = _file(path);
    if (file.existsSync()) file.deleteSync();
  }

  @override
  List<String> listFiles() {
    if (!root.existsSync()) return [];
    return root
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => p.relative(f.path, from: root.path))
        .map((rel) => rel.replaceAll(r'\', '/'))
        .toList()
      ..sort();
  }
}

/// Bundle backed by an in-memory path→content map; converts to/from ZIP.
class MemoryBundleMedium extends BundleMedium {
  final Map<String, String> files;

  MemoryBundleMedium([Map<String, String>? files]) : files = files ?? {};

  /// Decodes a `mydoc.webwork.zip` archive into a memory bundle.
  factory MemoryBundleMedium.fromZip(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final files = <String, String>{};
    for (final entry in archive) {
      if (entry.isFile) {
        files[entry.name] = utf8.decode(entry.content as List<int>);
      }
    }
    return MemoryBundleMedium(files);
  }

  /// Encodes this bundle (including `.history/`) as a ZIP archive.
  Uint8List toZip() {
    final archive = Archive();
    final paths = files.keys.toList()..sort();
    for (final path in paths) {
      final bytes = utf8.encode(files[path]!);
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  @override
  bool exists(String path) => files.containsKey(path);

  @override
  String readString(String path) =>
      files[path] ?? (throw StateError('No such bundle file: $path'));

  @override
  void writeString(String path, String content) => files[path] = content;

  @override
  void delete(String path) => files.remove(path);

  @override
  List<String> listFiles() => files.keys.toList()..sort();
}
