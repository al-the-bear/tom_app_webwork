/// wonetestb15 — the Workspace browser's platform-specific parts, as far as
/// one host can run them.
///
///  (1) Watching one directory at a time — the way the tree is watched on
///      Linux, where `Directory.watch(recursive: true)` is not recursive —
///      sees an edit below the root, a file in a folder created after the
///      watch began, and nothing inside a folder the walk does not enter.
///      Run on Linux only (wonetestc1).
///  (2) The home trash of the freedesktop.org Trash specification, the
///      Linux fallback when neither `gio` nor `trash-put` is installed.
///  (3) The walk names the folders it does not enter, which is what the
///      watch is told.
///
/// The same behaviours on Linux and Windows themselves are checked by
/// `tool/platform_check/run.sh`, in containers.
// Waits for filesystem events: the longest bound this file states is ten
// seconds per event.
@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_webwork_workspace/src/platform/directory_watches.dart';
import 'package:tom_webwork_workspace/src/platform/xdg_trash.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

import 'support/fixture_tree.dart';

/// Writes [write] until [changes] reports [path], so a watch that is still
/// being set up does not make the test flaky; fails after ten seconds.
Future<void> _seen(
  List<String> changes,
  String path,
  void Function() write,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!changes.contains(path)) {
    expect(DateTime.now().isBefore(deadline), isTrue,
        reason: '$path never reported; saw $changes');
    write();
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

/// Why the platform's per-directory watch is not run here, or null where it
/// is (wonetestc1). The browser uses it on Linux only; macOS and Windows use
/// the platform's recursive watch. On macOS a watch can also deliver nothing
/// for its whole life while the machine is busy — measured in one or two of
/// three full workspace suite runs — so a test there would measure the
/// platform's delivery, not this class. Its bookkeeping is held on every host
/// by WONETESTC1-F1..F3 over driven watches, and the tree's convergence
/// without the watch by WONETESTC1-B2.
final String? _platformWatchSkip = !FileSystemEntity.isWatchSupported
    ? 'this platform does not watch'
    : !Platform.isLinux
        ? 'the per-directory watch is the Linux watch; its run against the '
            'platform is measured on Linux (tool/platform_check/run.sh)'
        : null;

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('wonetestb15-'));
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  group('WONETESTB15-W watching one directory at a time', () {
    test('WONETESTB15-W1: an edit below the root and a file in a folder made '
        'later are both reported [1013]', () async {
      if (_platformWatchSkip case final why?) {
        markTestSkipped(why);
        return;
      }
      Directory(p.join(root.path, 'a', 'b')).createSync(recursive: true);
      final nested = File(p.join(root.path, 'a', 'b', 'f.txt'))
        ..writeAsStringSync('1');
      final changes = <String>[];
      final watches = WebworkDirectoryWatches(root.path, descend: (_) => true);
      final sub = watches.stream
          .listen((path) => changes.add(p.relative(path, from: root.path)));
      addTearDown(sub.cancel);
      // The watches start asynchronously; on a loaded machine a write made
      // before they exist is never seen (wonetestb18).
      await watches.started;

      await _seen(changes, p.join('a', 'b', 'f.txt'),
          () => nested.writeAsStringSync('2'));

      Directory(p.join(root.path, 'later', 'deep')).createSync(recursive: true);
      final fresh = File(p.join(root.path, 'later', 'deep', 'g.txt'));
      await _seen(changes, p.join('later', 'deep', 'g.txt'),
          () => fresh.writeAsStringSync('x'));
    });

    test('WONETESTB15-W2: a folder the walk does not enter is not watched, '
        'and a deleted folder\'s watches end [1013]', () async {
      if (_platformWatchSkip case final why?) {
        markTestSkipped(why);
        return;
      }
      Directory(p.join(root.path, '.git', 'objects')).createSync(recursive: true);
      Directory(p.join(root.path, 'src', 'lib')).createSync(recursive: true);
      final watches = WebworkDirectoryWatches(
        root.path,
        descend: (dir) => dir != '.git',
      );
      final changes = <String>[];
      final sub = watches.stream.listen(changes.add);
      addTearDown(sub.cancel);
      await watches.started;
      final probe = File(p.join(root.path, 'src', 'lib', 'probe.txt'));
      await _seen(changes, probe.path, () => probe.writeAsStringSync('x'));
      // root, src, src/lib — not .git, not .git/objects.
      expect(watches.watchedCount, 3);

      Directory(p.join(root.path, 'src')).deleteSync(recursive: true);
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (watches.watchedCount != 1) {
        expect(DateTime.now().isBefore(deadline), isTrue,
            reason: 'still watching ${watches.watchedCount} directories');
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    });
  });

  group('WONETESTB15-T the home trash', () {
    test('WONETESTB15-T1: a file and a folder move into Trash/files with a '
        'record of where they were and when [1013]', () {
      final data = Directory(p.join(root.path, 'data'))..createSync();
      final file = File(p.join(root.path, 'my notes.md'))..writeAsStringSync('n');
      final folder = Directory(p.join(root.path, 'old'))..createSync();
      File(p.join(folder.path, 'inside.txt')).writeAsStringSync('i');
      final env = {'XDG_DATA_HOME': data.path};
      final at = DateTime(2026, 10, 13, 9, 5, 7);

      expect(webworkXdgTrash(file.path, environment: env, now: at), isTrue);
      expect(webworkXdgTrash(folder.path, environment: env, now: at), isTrue);
      expect(file.existsSync(), isFalse);
      expect(folder.existsSync(), isFalse);

      final trash = p.join(data.path, 'Trash');
      expect(File(p.join(trash, 'files', 'my notes.md')).readAsStringSync(),
          'n');
      expect(
          File(p.join(trash, 'files', 'old', 'inside.txt')).existsSync(), isTrue);
      expect(
        File(p.join(trash, 'info', 'my notes.md.trashinfo')).readAsStringSync(),
        '[Trash Info]\n'
        'Path=${Uri(path: file.path)}\n'
        'DeletionDate=2026-10-13T09:05:07\n',
      );
      expect(Uri(path: file.path).toString(), contains('my%20notes.md'));
    });

    test('WONETESTB15-T2: a second item of the same name gets its own name '
        'in the trash [1013]', () {
      final data = Directory(p.join(root.path, 'data'))..createSync();
      final env = {'XDG_DATA_HOME': data.path};
      for (final dir in ['one', 'two']) {
        final file = File(p.join(root.path, dir, 'same.txt'))
          ..createSync(recursive: true)
          ..writeAsStringSync(dir);
        expect(webworkXdgTrash(file.path, environment: env), isTrue);
      }
      final files = p.join(data.path, 'Trash', 'files');
      expect(File(p.join(files, 'same.txt')).readAsStringSync(), 'one');
      expect(File(p.join(files, 'same.txt.1')).readAsStringSync(), 'two');
      expect(File(p.join(data.path, 'Trash', 'info', 'same.txt.1.trashinfo'))
          .existsSync(), isTrue);
    });

    test('WONETESTB15-T3: with no home the item stays where it is [1013]', () {
      final file = File(p.join(root.path, 'kept.txt'))..writeAsStringSync('k');
      expect(webworkXdgTrash(file.path, environment: const {}), isFalse);
      expect(file.existsSync(), isTrue);
    });
  });

  test('WONETESTB15-S1: the walk names the folders it does not enter [1013]',
      () async {
    final fixture = webworkWriteFixtureTree();
    addTearDown(() => fixture.deleteSync(recursive: true));
    final model = await webworkScanTree(
      WebworkLocalFileTree(fixture.path),
      WebworkBuiltInPresets.allFiles.filter,
    );
    expect(model.skipped, contains('beta/build'));
    expect(model.children.keys, isNot(contains('beta/build')));
  });
}
