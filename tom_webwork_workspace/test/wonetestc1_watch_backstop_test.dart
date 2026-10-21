/// wonetestc1 — the Workspace tree converges whether or not the platform's
/// watch delivers.
///
/// Measured on macOS while the full workspace suite runs: a watch can deliver
/// nothing for its whole life — no event, no error, no end — and a change made
/// between the walk and the watch's start is never reported. So the browser
/// checks the folders its walk entered against their modification times
/// (`verifyEvery`). The per-directory watch's bookkeeping, and its run
/// against the platform, are tested in tom_forge_core (WATCH-F, WATCH-W).
// Waits in real time for the tree; the longest wait it states is five
// seconds.
@Timeout(Duration(seconds: 30))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_forge_core/io.dart';
import 'package:tom_forge_files/tom_forge_files.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

/// A local tree whose watch is alive and never says anything.
class _SilentTree extends ForgeLocalFileSystem {
  _SilentTree(super.root);

  final StreamController<ForgeFileChange> _never =
      StreamController<ForgeFileChange>.broadcast();

  @override
  Stream<ForgeFileChange>? watch({bool Function(String path)? descend}) =>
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
          ForgeLocalFileSystem(root.path), ForgeBuiltInPresets.allFiles.filter);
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
}
