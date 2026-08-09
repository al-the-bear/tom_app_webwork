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

  /// Whether [locator] addresses a directory rather than a single file.
  ///
  /// The filesystem is asked first and the suffix consulted only for a path
  /// that does not exist yet. A backend must address more than documents — a
  /// folder holding a collaboration sidecar (D11 §4.1) and the sidecar itself
  /// carry no `WebworkDocumentFormat` suffix at all, so deriving the answer
  /// from the name alone made every one of those calls a `FormatException`.
  static bool _isDirectoryLocator(String locator) {
    if (Directory(locator).existsSync()) return true;
    if (File(locator).existsSync()) return false;
    return locator
        .toLowerCase()
        .endsWith(WebworkDocumentFormat.folderBundle.extension);
  }

  @override
  Future<List<WebworkStorageEntry>> list(String locator) async {
    if (!_isDirectoryLocator(locator)) {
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
    //
    // Binary files are **skipped, not fatal**. A `BundleMedium` is a keyed
    // *text* medium, so bytes have no representation in it at all — and a
    // folder is entitled to hold them: D11 §2.2 puts `collaboration.webwork.kdbx`
    // in the document's own folder, and a §5 retirement puts a second one under
    // `.history/collaboration/`. Decoding blind therefore made a perfectly legal
    // folder unopenable, and the failure surfaced as a `FileSystemException`
    // about UTF-8 several layers away from anything the user did.
    //
    // Skipping loses nothing: `commit` writes a changeset, never the medium, so
    // an omitted file is not an erased one — and no bundle consumer addresses a
    // file it cannot read as text.
    final files = <String, String>{};
    for (final entity in dir.listSync(recursive: true).whereType<File>()) {
      final String text;
      try {
        text = entity.readAsStringSync();
      } on FileSystemException {
        continue;
      }
      files[_relative(dir, entity.path)] = text;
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
    if (_isDirectoryLocator(locator)) {
      final dir = Directory(locator);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      return;
    }
    final file = File(locator);
    if (file.existsSync()) file.deleteSync();
  }

  @override
  Future<String?> headOf(String locator) async {
    if (!_isDirectoryLocator(locator)) {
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
  ///
  /// FNV-1a 64, carried as two 32-bit halves. The halves are not an
  /// optimization: written the obvious way, the offset basis and the mask are
  /// integer literals above 2^53, which dart2js rejects outright — so the
  /// obvious spelling makes every library that reaches this one unlinkable on
  /// web (D3 §5). Split this way, no literal and no intermediate leaves the
  /// range a double represents exactly, and only `*`, `+`, `%`, `~/` and `^`
  /// are used, all of which agree across the VM and dart2js.
  ///
  /// The 64-bit value is unchanged. The *rendering* is not: the direct version
  /// masked with `0xFFFFFFFFFFFFFFFF`, which is `-1` in signed 64-bit and
  /// therefore a no-op, so `toRadixString` emitted a leading `-` whenever the
  /// top bit was set — a 17-character token that `padLeft(16, '0')` was
  /// evidently meant to prevent. Tokens are opaque and recomputed on read, so
  /// the change costs at most one spurious CAS mismatch per directory-backed
  /// container, which resolves through the ordinary conflict path.
  static String _digest(String input) {
    const wrap = 0x100000000; // 2^32
    var high = 0xcbf29ce4;
    var low = 0x84222325;
    for (final byte in utf8.encode(input)) {
      low ^= byte;
      // (high:low) * 0x100000001b3, truncated to 64 bits. The prime's halves
      // are 0x100 and 0x1b3, so the widest intermediate is under 2^42.
      final product = low * 0x1b3;
      high = (high * 0x1b3 + low * 0x100 + product ~/ wrap) % wrap;
      low = product % wrap;
    }
    return high.toRadixString(16).padLeft(8, '0') +
        low.toRadixString(16).padLeft(8, '0');
  }
}
