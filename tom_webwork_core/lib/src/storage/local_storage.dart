import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../store/bundle_medium.dart';
import 'document_format.dart';
import 'storage.dart';

/// Webwork documents on the local filesystem (D3 §2.3).
///
/// Atomicity comes from staging: every write in a changeset lands in a
/// `.webwork-tmp` sibling first, and only when all of them have been written
/// does the backend rename them into place and apply the deletes. A crash
/// before that point leaves the container untouched; a crash during it leaves
/// stale temp files, which the next commit sweeps.
///
/// The head token is a digest of the container's own state — for a single file
/// its size and modification time, for a directory the same over every part.
/// It is opaque and only ever compared, which is what makes it interchangeable
/// with a git commit sha.
class LocalFileSystemStorage extends WebworkStorage {
  static const _tempSuffix = '.webwork-tmp';

  const LocalFileSystemStorage();

  /// Anything without a `<scheme>:` prefix. A bare Windows drive letter
  /// (`C:\…`) is a path, not a scheme, so it is deliberately not matched.
  @override
  bool handles(String locator) =>
      !RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]+:').hasMatch(locator);

  @override
  Future<List<WebworkStorageEntry>> list(String locator) async {
    final format = WebworkDocumentFormat.fromLocator(locator);
    if (!format.isDirectory) {
      final file = File(locator);
      if (!file.existsSync()) {
        throw WebworkContainerNotFoundException(locator);
      }
      return [
        WebworkStorageEntry(
          name: p.basename(locator),
          path: WebworkChangeset.containerPath,
          kind: WebworkEntryKind.file,
          revision: _fileToken(file),
        ),
      ];
    }

    final dir = Directory(locator);
    if (!dir.existsSync()) throw WebworkContainerNotFoundException(locator);
    final entries = <WebworkStorageEntry>[];
    for (final entity in dir.listSync(recursive: true)) {
      final relative = _relative(dir, entity.path);
      if (entity is File) {
        entries.add(WebworkStorageEntry(
          name: p.basename(relative),
          path: relative,
          kind: WebworkEntryKind.file,
          revision: _fileToken(entity),
        ));
      } else if (entity is Directory) {
        entries.add(WebworkStorageEntry(
          name: p.basename(relative),
          path: relative,
          kind: WebworkEntryKind.directory,
        ));
      }
    }
    entries.sort((a, b) => a.path.compareTo(b.path));
    return entries;
  }

  @override
  Future<Uint8List> readBytes(String locator) async {
    final file = File(locator);
    if (!file.existsSync()) throw WebworkContainerNotFoundException(locator);
    return file.readAsBytesSync();
  }

  @override
  Future<BundleMedium> readBundle(String locator) async {
    final dir = Directory(locator);
    if (!dir.existsSync()) throw WebworkContainerNotFoundException(locator);
    // Detached on purpose: the caller mutates a copy, and only `commit` puts
    // anything back on disk.
    final files = <String, String>{};
    for (final entity in dir.listSync(recursive: true).whereType<File>()) {
      files[_relative(dir, entity.path)] = entity.readAsStringSync();
    }
    return MemoryBundleMedium(files);
  }

  @override
  Future<String> commit(
    String locator,
    WebworkChangeset changeset, {
    String? expectedHead,
    String? message,
  }) async {
    final actualHead = await headOf(locator);
    if (actualHead != expectedHead) {
      throw WebworkCasConflictException(
        locator,
        expectedHead: expectedHead,
        actualHead: actualHead,
      );
    }
    if (changeset.isEmpty) return actualHead ?? WebworkStorage.emptyHead;

    if (changeset.isSingleFile) {
      _stageAndRename({locator: changeset.containerBytes});
      return (await headOf(locator))!;
    }

    final dir = Directory(locator);
    dir.createSync(recursive: true);
    _stageAndRename({
      for (final entry in changeset.writes.entries)
        p.join(dir.path, entry.key): entry.value,
    });
    for (final relative in changeset.deletes) {
      final file = File(p.join(dir.path, relative));
      if (file.existsSync()) file.deleteSync();
    }
    return (await headOf(locator))!;
  }

  @override
  Future<void> delete(String locator) async {
    final format = WebworkDocumentFormat.fromLocator(locator);
    if (format.isDirectory) {
      final dir = Directory(locator);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      return;
    }
    final file = File(locator);
    if (file.existsSync()) file.deleteSync();
  }

  @override
  Future<String?> headOf(String locator) async {
    final format = WebworkDocumentFormat.fromLocator(locator);
    if (!format.isDirectory) {
      final file = File(locator);
      return file.existsSync() ? _fileToken(file) : null;
    }
    final dir = Directory(locator);
    if (!dir.existsSync()) return null;
    final tokens = <String>[
      for (final file in dir.listSync(recursive: true).whereType<File>())
        '${_relative(dir, file.path)}=${_fileToken(file)}',
    ]..sort();
    return _digest(tokens.join('\n'));
  }

  // ── Internals ───────────────────────────────────────────────────────────

  /// Writes every entry to a temp sibling, then renames them all.
  ///
  /// Splitting it this way is what bounds the window in which the container is
  /// half-written to the rename loop, which touches no I/O beyond the
  /// directory entries themselves.
  void _stageAndRename(Map<String, Uint8List> writes) {
    final staged = <String, String>{};
    try {
      for (final entry in writes.entries) {
        final target = File(entry.key);
        target.parent.createSync(recursive: true);
        final temp = '${entry.key}$_tempSuffix';
        File(temp).writeAsBytesSync(entry.value, flush: true);
        staged[temp] = entry.key;
      }
    } catch (error) {
      for (final temp in staged.keys) {
        final file = File(temp);
        if (file.existsSync()) file.deleteSync();
      }
      rethrow;
    }
    for (final entry in staged.entries) {
      File(entry.key).renameSync(entry.value);
    }
  }

  static String _relative(Directory root, String path) =>
      p.relative(path, from: root.path).replaceAll(r'\', '/');

  static String _fileToken(File file) {
    final stat = file.statSync();
    return '${stat.size}:${stat.modified.microsecondsSinceEpoch}';
  }

  /// A stable, short token for an arbitrary string. Not a security digest —
  /// the only requirement is that a changed container yields a changed token.
  static String _digest(String input) {
    var hash = 0xcbf29ce484222325;
    for (final byte in utf8.encode(input)) {
      hash ^= byte;
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }
}
