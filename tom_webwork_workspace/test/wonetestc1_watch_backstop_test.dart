/// wonetestc1 — the Workspace tree converges whether or not the platform's
/// watch delivers.
///
/// Measured on macOS while the full workspace suite runs: a watch can deliver
/// nothing for its whole life — no event, no error, no end — and a change made
/// between the walk and the watch's start is never reported. So the browser
/// checks the folders its walk entered against their modification times
/// (`verifyEvery`, B), and the per-directory watch's bookkeeping is tested
/// over watches the test drives itself (F); its run against the platform is
/// WONETESTB15-W1/W2, on Linux, where it is the watch the browser uses.
// Waits in real time for the tree; the longest wait it states is five
// seconds.
@Timeout(Duration(seconds: 30))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_webwork_workspace/src/platform/directory_watches.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

/// A local tree whose watch is alive and never says anything.
class _SilentTree extends WebworkLocalFileTree {
  _SilentTree(super.root);

  final StreamController<WebworkFileChange> _never =
      StreamController<WebworkFileChange>.broadcast();

  @override
  Stream<WebworkFileChange>? watch({bool Function(String path)? descend}) =>
      _never.stream;
}

List<String> _visible(WebworkTreeModel model, String dir) =>
    [for (final n in model.children[dir] ?? const []) n.name];

/// Waits, in real time, until [done] holds; false after [within].
Future<bool> _until(bool Function() done,
    {Duration within = const Duration(seconds: 5)}) async {
  final deadline = DateTime.now().add(within);
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  return true;
}

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('wonetestc1-'));
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  group('WONETESTC1-B the browser without a working watch', () {
    WebworkWorkspaceBrowser browser({Duration? every}) {
      final b = WebworkWorkspaceBrowser(
        treeFor: _SilentTree.new,
        verifyEvery: every,
      );
      addTearDown(b.dispose);
      return b;
    }

    test('WONETESTC1-B1: the walk records every folder it entered with its '
        'modification time [1019]', () async {
      Directory(p.join(root.path, 'a', 'b')).createSync(recursive: true);
      Directory(p.join(root.path, '.git')).createSync();
      final model = await webworkScanTree(
          WebworkLocalFileTree(root.path), WebworkBuiltInPresets.allFiles.filter);
      expect(model.directories.keys, unorderedEquals(['', 'a', 'a/b']),
          reason: '.git is hidden whole and not entered');
      expect(model.directories['a/b'],
          Directory(p.join(root.path, 'a', 'b')).statSync().modified);
    });

    test('WONETESTC1-B2: a file added at the root and one added two folders '
        'down reach the tree though the watch never speaks [1019]', () async {
      Directory(p.join(root.path, 'a', 'b')).createSync(recursive: true);
      final b = browser(every: const Duration(milliseconds: 100));
      await b.addRoot(root.path);
      expect(b.watching, isTrue);

      File(p.join(root.path, 'fresh.md')).writeAsStringSync('x');
      expect(await _until(() => _visible(b.model!, '').contains('fresh.md')),
          isTrue);
      File(p.join(root.path, 'a', 'b', 'deep.md')).writeAsStringSync('x');
      expect(
          await _until(() => _visible(b.model!, 'a/b').contains('deep.md')),
          isTrue);
      File(p.join(root.path, 'a', 'b', 'deep.md')).deleteSync();
      expect(
          await _until(() => !_visible(b.model!, 'a/b').contains('deep.md')),
          isTrue,
          reason: 'a removal changes its folder\'s time too');
    });

    test('WONETESTC1-B3: with the check off, the same tree never learns of '
        'the file — what the check is for [1019]', () async {
      final b = browser();
      await b.addRoot(root.path);
      File(p.join(root.path, 'fresh.md')).writeAsStringSync('x');
      expect(
          await _until(() => _visible(b.model!, '').contains('fresh.md'),
              within: const Duration(seconds: 1)),
          isFalse);
    });

    test('WONETESTC1-B4: an unchanged tree is not walked again [1019]',
        () async {
      final b = browser(every: const Duration(milliseconds: 50));
      await b.addRoot(root.path);
      final first = b.model;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(identical(b.model, first), isTrue);
    });
  });

  test('WONETESTC1-B5: a check that walks again as the browser is disposed '
      'ends quietly [1019]', () async {
    Directory(p.join(root.path, 'a')).createSync();
    final b = WebworkWorkspaceBrowser(
      treeFor: _SilentTree.new,
      verifyEvery: const Duration(milliseconds: 20),
    );
    await b.addRoot(root.path);
    var notified = 0;
    b.addListener(() => notified++);
    // A change, so the next check walks again — and the browser goes while
    // that walk is in flight.
    File(p.join(root.path, 'a', 'x.md')).writeAsStringSync('x');
    await _until(() => notified > 0, within: const Duration(seconds: 2));
    b.dispose();
    // A walk still running when dispose came may end now; it must not
    // notify a disposed notifier (which asserts).
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });

  group('WONETESTC1-F the per-directory watch, over watches the test drives',
      () {
    late Map<String, StreamController<FileSystemEvent>> driven;
    WebworkDirectoryWatches watches({bool Function(String)? descend}) {
      driven = {};
      return WebworkDirectoryWatches(
        root.path,
        descend: descend ?? (_) => true,
        watchDirectory: (dir) =>
            (driven[dir] = StreamController<FileSystemEvent>.broadcast())
                .stream,
      );
    }

    String rel(String absolute) => p.relative(absolute, from: root.path);

    test('WONETESTC1-F1: every directory is watched; a folder that appears '
        'is watched with what is in it, and its changes are reported [1019]',
        () async {
      Directory(p.join(root.path, 'a', 'b')).createSync(recursive: true);
      final w = watches();
      final changes = <String>[];
      final sub = w.stream.listen((path) => changes.add(rel(path)));
      addTearDown(sub.cancel);
      await w.started;
      expect(driven.keys.map(rel), unorderedEquals(['.', 'a', 'a/b']));

      final later = p.join(root.path, 'later');
      Directory(p.join(later, 'deep')).createSync(recursive: true);
      driven[root.path]!.add(FileSystemCreateEvent(later, true));
      expect(await _until(() => w.watchedCount == 5), isTrue);
      expect(driven.keys.map(rel), containsAll(['later', 'later/deep']));

      final file = p.join(later, 'deep', 'g.txt');
      driven[p.join(later, 'deep')]!.add(FileSystemModifyEvent(file, false, true));
      await Future<void>.delayed(Duration.zero);
      expect(changes, containsAll(['later', p.join('later', 'deep', 'g.txt')]));
    });

    test('WONETESTC1-F2: a folder the walk does not enter is not watched; a '
        'deleted folder\'s watches end, its own and those below it [1019]',
        () async {
      Directory(p.join(root.path, '.git', 'objects')).createSync(recursive: true);
      Directory(p.join(root.path, 'src', 'lib')).createSync(recursive: true);
      final w = watches(descend: (dir) => dir != '.git');
      final sub = w.stream.listen((_) {});
      addTearDown(sub.cancel);
      await w.started;
      expect(driven.keys.map(rel), unorderedEquals(['.', 'src', 'src/lib']));

      driven[root.path]!
          .add(FileSystemDeleteEvent(p.join(root.path, 'src'), true));
      await Future<void>.delayed(Duration.zero);
      expect(w.watchedCount, 1);
    });

    test('WONETESTC1-F3: a failing folder below the root is dropped and the '
        'rest keep running; a failing root ends the stream with the error '
        '[1019]', () async {
      Directory(p.join(root.path, 'a')).createSync();
      final w = watches();
      final errors = <Object>[];
      final sub = w.stream.listen((_) {}, onError: errors.add);
      addTearDown(sub.cancel);
      await w.started;

      driven[p.join(root.path, 'a')]!
          .addError(const FileSystemException('gone'));
      await Future<void>.delayed(Duration.zero);
      expect(w.watchedCount, 1);
      expect(errors, isEmpty);

      driven[root.path]!.addError(const FileSystemException('unmounted'));
      await Future<void>.delayed(Duration.zero);
      expect(errors, hasLength(1));
    });
  });
}
