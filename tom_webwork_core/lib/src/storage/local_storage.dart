import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../store/bundle_medium.dart';
import 'commit_progress.dart';
import 'document_format.dart';
import 'lfs_pointer.dart';
import 'object_ceiling.dart';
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
class WebworkLocalFileSystemStorage extends WebworkStorage {
  static const _tempSuffix = '.webwork-tmp';

  const WebworkLocalFileSystemStorage();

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
    final bytes = file.readAsBytesSync();
    webworkRefuseLfsPointer(locator, p.basename(locator), bytes,
        remedy: lfsRemedy);
    return bytes;
  }

  /// The remedy here is a different one from the GitHub backend's, and that is
  /// the whole reason the sentence is supplied per backend rather than baked
  /// into the refusal: on disk a pointer means the working tree was never
  /// smudged, which `git lfs pull` fixes. The diagnosis is identical; what the
  /// reader can do about it is not.
  static const lfsRemedy =
      'This working tree holds the pointer rather than the object; run '
      '`git lfs pull` (or install git-lfs and re-checkout) to materialise it.';

  /// A read-through view of the folder, not a copy of it.
  ///
  /// It used to read **every** file into memory before returning — including
  /// `.history/`, so the cost of opening a bundle grew with the document's
  /// entire edit history and a one-word save paid for all of it. Reading on
  /// demand makes a save cost the manifest plus the sections it compares.
  ///
  /// The D3 §2.3 LFS refusal moves with the read, which is an improvement
  /// rather than a compromise: a pointer is now refused when the file holding
  /// it is actually read, instead of failing the whole open because some
  /// unrelated snapshot nobody was going to look at is LFS-stored.
  @override
  Future<WebworkBundleMedium> readBundle(String locator) async {
    final dir = Directory(locator);
    if (!dir.existsSync()) throw WebworkContainerNotFoundException(locator);
    return WebworkReadOnlyBundleMedium(_LocalBundleMedium(dir, locator));
  }

  @override
  Future<String> commit(
    String locator,
    WebworkChangeset changeset, {
    String? expectedHead,
    String? message,
    // Deliberately unused: a local save is a handful of `writeAsBytesSync`
    // calls and is over before a frame renders, so reporting progress through
    // it would be inventing a wait to display. The port makes the sink
    // optional for exactly this backend.
    WebworkCommitProgressSink? onProgress,
  }) async {
    webworkGuardChangeset(locator, changeset, this);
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

/// Reads a folder's files on demand, guarding each against D3 §2.3's LFS
/// pointer.
///
/// Separate from `WebworkDirectoryBundleMedium`, which is the *writable* medium the
/// io convenience pair and the device-local journal use. The guard belongs to
/// the storage tier rather than to the medium: an LFS pointer is a fact about
/// a repository working tree, and the journal's own medium has no business
/// knowing about it.
class _LocalBundleMedium extends WebworkBundleMedium {
  final Directory root;
  final String locator;

  _LocalBundleMedium(this.root, this.locator);

  File _file(String path) => File(p.join(root.path, path));

  @override
  Future<bool> exists(String path) async => _file(path).existsSync();

  @override
  Future<Uint8List> readBytes(String path) async {
    final file = _file(path);
    if (!file.existsSync()) {
      throw WebworkContainerNotFoundException('$locator/$path');
    }
    final bytes = file.readAsBytesSync();
    webworkRefuseLfsPointer(locator, path, bytes,
        remedy: WebworkLocalFileSystemStorage.lfsRemedy);
    return bytes;
  }

  @override
  Future<List<String>> listFiles() async {
    if (!root.existsSync()) return [];
    return root
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => p.relative(f.path, from: root.path))
        .map((rel) => rel.replaceAll(r'\', '/'))
        .toList()
      ..sort();
  }

  @override
  Future<void> writeBytes(String path, Uint8List bytes) async =>
      throw UnsupportedError('unreachable: wrapped read-only');

  @override
  Future<void> delete(String path) async =>
      throw UnsupportedError('unreachable: wrapped read-only');
}
