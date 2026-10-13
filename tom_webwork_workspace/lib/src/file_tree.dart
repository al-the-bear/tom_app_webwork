/// D36 §2.2: the one interface every read and write of a Workspace file goes
/// through, and its local implementation.
///
/// The port is where a second kind of folder attaches — a GitHub repository
/// folder, one commit per save, is reserved for a later wave — so no editor
/// and no part of the browser touches `dart:io` directly.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'platform/directory_watches.dart';
import 'platform/windows_recycle_bin.dart';
import 'platform/xdg_trash.dart';

/// What an entry of a directory is.
enum WebworkFileEntryKind { file, directory, link }

/// One entry of a listed directory.
class WebworkFileEntry {
  /// The entry's own name.
  final String name;

  /// Its path relative to the root, with `/` separators.
  final String path;

  final WebworkFileEntryKind kind;

  /// The size in bytes; 0 for a directory.
  final int size;

  final DateTime modified;

  /// For a link: whether it leads to a directory.
  final bool linksToDirectory;

  /// For a link: whether its target lies outside the root, or leads back into
  /// its own ancestors (D36 §2.3) — such a link is shown and never expanded.
  final bool linkLeavesRoot;

  /// Whether the process may read it (D36 §2.3: listed with a lock badge
  /// otherwise).
  final bool readable;

  const WebworkFileEntry({
    required this.name,
    required this.path,
    required this.kind,
    this.size = 0,
    required this.modified,
    this.linksToDirectory = false,
    this.linkLeavesRoot = false,
    this.readable = true,
  });

  /// Whether the tree shows it as a folder.
  bool get isDirectory =>
      kind == WebworkFileEntryKind.directory ||
      (kind == WebworkFileEntryKind.link && linksToDirectory);

  /// Whether the tree may expand it.
  bool get expandable => isDirectory && !linkLeavesRoot && readable;
}

/// The version of a file as it was read: what a write is checked against
/// (D36 §2.2).
class WebworkFileRevision {
  final DateTime modified;
  final int size;

  /// SHA-256 of the bytes read, hex.
  final String sha256;

  const WebworkFileRevision({
    required this.modified,
    required this.size,
    required this.sha256,
  });

  /// The revision of [bytes] last modified at [modified].
  factory WebworkFileRevision.of(Uint8List bytes, DateTime modified) =>
      WebworkFileRevision(
        modified: modified,
        size: bytes.length,
        sha256: webworkSha256Hex(bytes),
      );

  @override
  bool operator ==(Object other) =>
      other is WebworkFileRevision &&
      other.size == size &&
      other.sha256 == sha256;

  @override
  int get hashCode => Object.hash(size, sha256);
}

/// A file's bytes and the revision they were read at.
class WebworkFileContent {
  final Uint8List bytes;
  final WebworkFileRevision revision;

  const WebworkFileContent(this.bytes, this.revision);
}

/// A write refused because the file is no longer the revision it was read
/// at (D36 §2.2, §6.3) — someone else changed it.
class WebworkFileConflict implements Exception {
  final String path;

  /// The revision on disk now, or null when the file is gone.
  final WebworkFileRevision? current;

  const WebworkFileConflict(this.path, this.current);

  @override
  String toString() => current == null
      ? '"$path" was deleted since it was read'
      : '"$path" changed on disk since it was read';
}

/// A change under a watched directory (D36 §2.2: advisory).
class WebworkFileChange {
  /// The changed entry's path relative to the root.
  final String path;

  const WebworkFileChange(this.path);
}

/// The D36 §2.2 port, over one root.
abstract interface class WebworkFileTree {
  /// The root's absolute path.
  String get root;

  /// The entries of the directory [dir] (`''` for the root) — lazily, one
  /// directory at a time.
  Future<List<WebworkFileEntry>> list(String dir);

  /// The bytes of [path] and the revision they were read at.
  Future<WebworkFileContent> read(String path);

  /// [path]'s entry without reading it — its size decides the D36 §6.5
  /// limits before a byte is read — or null when it does not exist.
  Future<WebworkFileEntry?> stat(String path);

  /// At most [maxBytes] of [path] as text, from its end when [fromEnd] and
  /// from its start otherwise — or null when it does not exist (D36 §11.2).
  ///
  /// A cut slice drops the partial line at the cut, so the first (or last)
  /// line shown is whole; a slice with no line break at all is kept as it is.
  /// Bytes that are not UTF-8 are replaced rather than refused: a log is read
  /// to be looked at.
  Future<String?> readSlice(
    String path, {
    required int maxBytes,
    required bool fromEnd,
  });

  /// Writes [bytes] to [path] **atomically**. With [expected], refuses with a
  /// [WebworkFileConflict] when the file is no longer that revision. Answers
  /// the revision written.
  Future<WebworkFileRevision> write(
    String path,
    Uint8List bytes, {
    WebworkFileRevision? expected,
  });

  /// Creates an empty file, or with [directory] a folder.
  Future<void> create(String path, {bool directory = false});

  /// Renames or moves [from] to [to] within the root.
  Future<void> rename(String from, String to);

  /// Deletes [path] by moving it to the platform's trash. Answers false when
  /// there is no trash to move it to — the caller then asks before
  /// [deletePermanently] (D36 §2.2: nothing is unlinked without a way back).
  Future<bool> trash(String path);

  /// Deletes [path] for good, after the user confirmed it.
  Future<void> deletePermanently(String path);

  /// Whether [path] exists.
  bool exists(String path);

  /// Changes under the root, or null when the platform refuses to watch
  /// (D36 §3.4: the area then refreshes on focus).
  ///
  /// [descend] is asked, with a folder's path, whether changes inside it are
  /// wanted; the browser answers from its last walk, so a folder the walk
  /// does not enter need not be watched. An implementation may watch more
  /// than it is asked to — a native recursive watch costs the same either
  /// way — but never less.
  Stream<WebworkFileChange>? watch({bool Function(String path)? descend});
}

/// The [WebworkFileTree] over a local folder.
class WebworkLocalFileTree implements WebworkFileTree {
  /// [watchEachDirectory] chooses how [watch] is recursive: one watch per
  /// directory ([WebworkDirectoryWatches]) or the platform's own recursive
  /// watch. It is true on Linux, where `Directory.watch` is not recursive,
  /// and false elsewhere; a test sets it to run the Linux way on any host.
  WebworkLocalFileTree(String root, {bool? watchEachDirectory})
      : root = p.normalize(p.absolute(root)),
        _watchEachDirectory = watchEachDirectory ?? Platform.isLinux;

  final bool _watchEachDirectory;

  @override
  final String root;

  /// The root's real path, links resolved — what a link target is compared
  /// with.
  late final String _realRoot = () {
    try {
      return Directory(root).resolveSymbolicLinksSync();
    } on FileSystemException {
      return root;
    }
  }();

  String _realDirectory(String dir) =>
      dir.isEmpty ? _realRoot : p.join(_realRoot, p.joinAll(dir.split('/')));

  String _abs(String path) =>
      path.isEmpty ? root : p.join(root, p.joinAll(path.split('/')));

  String _rel(String absolute) => absolute == root
      ? ''
      : p.split(p.relative(absolute, from: root)).join('/');

  @override
  Future<List<WebworkFileEntry>> list(String dir) async {
    final directory = Directory(_abs(dir));
    final entries = <WebworkFileEntry>[];
    await for (final entity in directory.list(followLinks: false)) {
      final name = p.basename(entity.path);
      final path = dir.isEmpty ? name : '$dir/$name';
      final stat = await entity.stat();
      if (entity is Link) {
        String? target;
        try {
          target = await entity.resolveSymbolicLinks();
        } on FileSystemException {
          target = null;
        }
        final targetType =
            target == null ? null : FileSystemEntity.typeSync(target);
        final isDir = targetType == FileSystemEntityType.directory;
        // D36 §2.3: a link outside the root, or back into its own ancestors,
        // is shown and never expanded — a cycle cannot make listing endless.
        // Compared as real paths: the root itself may sit behind a link
        // (macOS's /var is /private/var), and a resolved target never names
        // the unresolved form.
        final real = _realRoot;
        final here = p.join(_realDirectory(dir), name);
        final inside = target != null &&
            (p.isWithin(real, target) || p.equals(real, target));
        final ancestor = target != null &&
            (p.isWithin(target, here) || p.equals(target, real));
        entries.add(WebworkFileEntry(
          name: name,
          path: path,
          kind: WebworkFileEntryKind.link,
          modified: stat.modified,
          linksToDirectory: isDir,
          linkLeavesRoot: !inside || ancestor,
          readable: target != null,
        ));
        continue;
      }
      final isDir = entity is Directory;
      entries.add(WebworkFileEntry(
        name: name,
        path: path,
        kind: isDir ? WebworkFileEntryKind.directory : WebworkFileEntryKind.file,
        size: isDir ? 0 : stat.size,
        modified: stat.modified,
        readable: _readable(stat),
      ));
    }
    return entries;
  }

  /// Whether the owner may read — the case that matters for a single-user
  /// workspace; a stat that does not say is taken as readable and the read
  /// itself reports the truth.
  static bool _readable(FileStat stat) =>
      stat.mode == 0 || (stat.mode & 0x100) != 0;

  @override
  Future<WebworkFileContent> read(String path) async {
    final file = File(_abs(path));
    final bytes = await file.readAsBytes();
    final modified = await file.lastModified();
    return WebworkFileContent(bytes, WebworkFileRevision.of(bytes, modified));
  }

  @override
  Future<String?> readSlice(
    String path, {
    required int maxBytes,
    required bool fromEnd,
  }) async {
    final file = File(_abs(path));
    if (!file.existsSync()) return null;
    final handle = await file.open();
    try {
      final size = await handle.length();
      final cut = size > maxBytes;
      final start = fromEnd && cut ? size - maxBytes : 0;
      await handle.setPosition(start);
      final bytes = await handle.read(cut ? maxBytes : size);
      final text = utf8.decode(bytes, allowMalformed: true);
      if (!cut) return text;
      return fromEnd ? webworkTrimToLineStart(text) : webworkTrimToLineEnd(text);
    } finally {
      await handle.close();
    }
  }

  @override
  Future<WebworkFileEntry?> stat(String path) async {
    final absolute = _abs(path);
    final type = FileSystemEntity.typeSync(absolute, followLinks: true);
    if (type == FileSystemEntityType.notFound) return null;
    final stat = await FileStat.stat(absolute);
    final isDir = type == FileSystemEntityType.directory;
    return WebworkFileEntry(
      name: p.basename(absolute),
      path: path,
      kind: isDir ? WebworkFileEntryKind.directory : WebworkFileEntryKind.file,
      size: isDir ? 0 : stat.size,
      modified: stat.modified,
      readable: _readable(stat),
    );
  }

  @override
  Future<WebworkFileRevision> write(
    String path,
    Uint8List bytes, {
    WebworkFileRevision? expected,
  }) async {
    final target = File(_abs(path));
    if (expected != null) {
      final current = await _revisionOf(target);
      if (current != expected) throw WebworkFileConflict(path, current);
    }
    // Atomic: a sibling temporary file, flushed, renamed over the target. A
    // crash leaves either the old file or the new one, never half of one.
    final temp = File(
      p.join(
        target.parent.path,
        '.${p.basename(target.path)}.webwork-${DateTime.now().microsecondsSinceEpoch}.tmp',
      ),
    );
    final handle = await temp.open(mode: FileMode.writeOnly);
    try {
      await handle.writeFrom(bytes);
      await handle.flush();
    } finally {
      await handle.close();
    }
    await temp.rename(target.path);
    return WebworkFileRevision.of(bytes, await target.lastModified());
  }

  static Future<WebworkFileRevision?> _revisionOf(File file) async {
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    return WebworkFileRevision.of(bytes, await file.lastModified());
  }

  @override
  Future<void> create(String path, {bool directory = false}) async {
    if (directory) {
      await Directory(_abs(path)).create(recursive: true);
    } else {
      await File(_abs(path)).create(recursive: true, exclusive: true);
    }
  }

  @override
  Future<void> rename(String from, String to) async {
    final source = _abs(from);
    final destination = _abs(to);
    if (FileSystemEntity.typeSync(destination) !=
        FileSystemEntityType.notFound) {
      throw FileSystemException('already exists', destination);
    }
    await (FileSystemEntity.isDirectorySync(source)
            ? Directory(source)
            : File(source))
        .rename(destination);
  }

  @override
  Future<bool> trash(String path) async {
    final absolute = _abs(path);
    if (Platform.isMacOS) {
      // Finder's own delete, so the item can be put back from the Trash.
      final result = await Process.run('osascript', [
        '-e',
        'tell application "Finder" to delete (POSIX file ${jsonEncode(absolute)} as alias)',
      ]);
      return result.exitCode == 0;
    }
    if (Platform.isLinux) {
      // The desktop's own tools first: they know each mount's trash.
      for (final command in const [
        ['gio', 'trash'],
        ['trash-put'],
      ]) {
        try {
          final result =
              await Process.run(command.first, [...command.skip(1), absolute]);
          if (result.exitCode == 0) return true;
        } on ProcessException {
          continue;
        }
      }
      // Neither installed: the home trash, as the specification writes it.
      return webworkXdgTrash(absolute);
    }
    if (Platform.isWindows) return webworkWindowsRecycle(absolute);
    return false;
  }

  @override
  Future<void> deletePermanently(String path) async {
    final absolute = _abs(path);
    if (FileSystemEntity.isDirectorySync(absolute)) {
      await Directory(absolute).delete(recursive: true);
    } else {
      await File(absolute).delete();
    }
  }

  @override
  bool exists(String path) =>
      FileSystemEntity.typeSync(_abs(path)) != FileSystemEntityType.notFound;

  @override
  Stream<WebworkFileChange>? watch({bool Function(String path)? descend}) {
    if (!FileSystemEntity.isWatchSupported) return null;
    if (_watchEachDirectory) {
      return WebworkDirectoryWatches(root, descend: descend ?? (_) => true)
          .stream
          .map((absolute) => WebworkFileChange(_rel(absolute)));
    }
    try {
      return Directory(root)
          .watch(recursive: true)
          .map((event) => WebworkFileChange(_rel(event.path)));
    } on FileSystemException {
      return null;
    }
  }
}

/// [text] without its first, partial line — a tail slice's cut. Text with no
/// line break is returned whole: there is nothing to snap to.
String webworkTrimToLineStart(String text) {
  final nl = text.indexOf('\n');
  return nl < 0 ? text : text.substring(nl + 1);
}

/// [text] without its last, partial line — a head slice's cut.
String webworkTrimToLineEnd(String text) {
  final nl = text.lastIndexOf('\n');
  return nl < 0 ? text : text.substring(0, nl + 1);
}
