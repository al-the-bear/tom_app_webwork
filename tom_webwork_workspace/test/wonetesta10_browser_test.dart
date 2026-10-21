/// wonetesta10 — D36 §2.1, §4: the browser over a fixture tree — roots,
/// presets, the walk with its hidden counts, and what reaches the device file.
// Moving to the trash runs the platform's helper (osascript, gio or
// trash-put; a shell call on Windows); the longest wait this file states is
// two seconds. The
// real-watch test states its own, longer bound.
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_forge_core/io.dart';
import 'package:tom_forge_files/tom_forge_files.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import 'support/fixture_tree.dart';

List<String> _visible(WebworkTreeModel model, String dir) =>
    [for (final n in model.children[dir] ?? const []) n.name];

void main() {
  late Directory root;
  setUp(() => root = webworkWriteFixtureTree());
  tearDown(() => root.deleteSync(recursive: true));

  group('WONETESTA10-W the walk', () {
    test('WONETESTA10-W1: All files — dot and gitignored entries hidden and '
        'counted, folders first, then names case-insensitively [1011]',
        () async {
      final model = await webworkScanTree(
        ForgeLocalFileSystem(root.path),
        ForgeBuiltInPresets.allFiles.filter,
      );
      expect(_visible(model, ''), ['alpha', 'beta', 'README.md']);
      expect(model.hidden.map((h) => h.path),
          containsAll(['.gitignore', '.hidden', 'run.log', 'beta/build']));
      expect(model.hiddenIn[''], 3);
      expect(model.hiddenIn['beta'], 1);
      // A gitignored folder is not descended into: nothing below it counts.
      expect(model.hidden.map((h) => h.path), isNot(contains('beta/build/out.txt')));
      expect(model.hidden.firstWhere((h) => h.path == 'run.log').rule,
          'gitignored entries: hide');
    });

    test('WONETESTA10-W2: the quest preset — a folder shows only for what is '
        'inside it, archived siblings and history hidden [1011]', () async {
      final model = await webworkScanTree(
        ForgeLocalFileSystem(root.path),
        ForgeBuiltInPresets.questFolder.filter,
      );
      expect(_visible(model, ''), ['alpha', 'beta', 'README.md']);
      final alpha = _visible(model, 'alpha');
      expect(alpha, containsAll([
        'overview.alpha.md',
        'todos.alpha.todo.yaml',
        'session-todo.mbp.alpha.todo.yaml',
        'live-trail.md',
        'config.yaml',
        'secrets.env',
      ]));
      expect(alpha, isNot(contains('todos-archived.alpha.todo.yaml')));
      expect(alpha, isNot(contains('history')));
      expect(alpha, isNot(contains('image.png')));
      expect(_visible(model, 'beta'), ['overview.beta.md']);
      final todo = model.children['alpha']!
          .firstWhere((n) => n.name == 'session-todo.mbp.alpha.todo.yaml');
      expect(todo.todo!.family, TomTodoFileFamily.session);
    });

    test('WONETESTA10-W3: a filter that hides everything still counts every '
        'hidden entry [1011]', () async {
      final model = await webworkScanTree(
        ForgeLocalFileSystem(root.path),
        ForgeFilter([ForgeGlobRule('**', include: false)]),
      );
      expect(model.children['']!, isEmpty);
      expect(model.hiddenTotal, greaterThan(10));
    });

    test('WONETESTA10-W4: the walk stops at its limit and says so [1011]',
        () async {
      final model = await webworkScanTree(
        ForgeLocalFileSystem(root.path),
        ForgeBuiltInPresets.allFiles.filter,
        limit: 3,
      );
      expect(model.truncated, isTrue);
    });
  });

  group('WONETESTA10-R roots and presets', () {
    test('WONETESTA10-R1: adding a root shows it and writes the device keys; '
        'removing it touches no file [1011]', () async {
      final written = <WebworkWorkspaceSettings>[];
      final browser = WebworkWorkspaceBrowser(write: (s) async {
        written.add(s);
        return true;
      });
      addTearDown(browser.dispose);
      await browser.addRoot(root.path, name: 'Quests');
      expect(browser.current!.name, 'Quests');
      expect(browser.model, isNotNull);
      expect(written.last.roots.single.path, p.normalize(root.path));
      expect(written.last.lastRoot, p.normalize(root.path));

      final before = root.listSync(recursive: true).length;
      await browser.removeRoot(browser.current!.path);
      expect(browser.current, isNull);
      expect(written.last.roots, isEmpty);
      expect(root.listSync(recursive: true).length, before);
    });

    test('WONETESTA10-R2: adopting the device file writes nothing [1011]',
        () async {
      var writes = 0;
      final browser = WebworkWorkspaceBrowser(write: (_) async {
        writes++;
        return true;
      });
      addTearDown(browser.dispose);
      await browser.adopt(WebworkWorkspaceSettings(
        roots: [WebworkWorkspaceRoot(name: 'Q', path: root.path)],
        lastRoot: root.path,
      ));
      expect(browser.current?.name, 'Q');
      expect(writes, 0);
    });

    test('WONETESTA10-R3: an edited filter is the preset, modified; saving it '
        'as a preset selects it; deleting it falls back to All files '
        '[1011]', () async {
      final browser = WebworkWorkspaceBrowser();
      addTearDown(browser.dispose);
      await browser.addRoot(root.path);
      await browser.selectPreset(ForgeBuiltInPresets.questFolderName);
      expect(browser.filterState.modified, isFalse);
      await browser.editFilter(ForgeFilter([
        ...browser.filter.rules,
        ForgeGlobRule('beta/**', include: false),
      ]));
      expect(browser.filterState.modified, isTrue);
      expect(browser.preset.name, ForgeBuiltInPresets.questFolderName);
      expect(_visible(browser.model!, ''), isNot(contains('beta')));

      expect(await browser.saveAsPreset('All files'), isFalse,
          reason: 'a built-in name cannot be taken');
      expect(await browser.saveAsPreset('Quests without beta'), isTrue);
      expect(browser.preset.name, 'Quests without beta');
      expect(browser.filterState.modified, isFalse);

      expect(await browser.renamePreset('Quests without beta', 'No beta'),
          isTrue);
      expect(browser.preset.name, 'No beta');
      await browser.deletePreset('No beta');
      expect(browser.preset.name, ForgeBuiltInPresets.allFilesName);
    });

    test('WONETESTA10-R4: the settings survive the device file\'s form '
        '[1011]', () async {
      final browser = WebworkWorkspaceBrowser();
      addTearDown(browser.dispose);
      await browser.addRoot(root.path, name: 'Q');
      await browser.selectPreset(ForgeBuiltInPresets.textFilesName);
      await browser.saveAsPreset('Mine');
      final s = browser.settings;
      final again = WebworkWorkspaceSettings.decode(
        roots: s.encodeRoots(),
        lastRoot: s.lastRoot,
        filters: s.encodeFilters(),
        presets: s.encodePresets(),
      );
      expect(again.roots.single.name, 'Q');
      expect(again.filters[s.lastRoot]!.preset, 'Mine');
      expect(again.presets.single.name, 'Mine');
    });

    test('WONETESTA10-R5: a root whose folder is gone stays listed, marked '
        'missing [1011]', () async {
      final gone = Directory.systemTemp.createTempSync('webwork_ws_gone');
      final browser = WebworkWorkspaceBrowser();
      addTearDown(browser.dispose);
      await browser.addRoot(gone.path);
      gone.deleteSync();
      await browser.refresh();
      expect(browser.roots, hasLength(1));
      expect(browser.rootMissing, isTrue);
    });
  });

  group('WONETESTA10-W5 the watch', () {
    test('WONETESTA10-W5a: a change the tree reports reaches the tree after '
        'the debounce, in one rescan for a burst, with the hidden count '
        'updated [1012]', () async {
      final tree = _DrivenTree(root.path);
      final browser = WebworkWorkspaceBrowser(treeFor: (_) => tree);
      addTearDown(browser.dispose);
      await browser.addRoot(root.path);
      expect(browser.watching, isTrue);
      final rootHidden = browser.model!.hiddenIn[''];
      final scans = tree.rootListings;

      File(p.join(root.path, 'fresh.md')).writeAsStringSync('new');
      File(p.join(root.path, '.later')).writeAsStringSync('hidden');
      // A burst: three events in one turn are one rescan.
      tree
        ..report('fresh.md')
        ..report('.later')
        ..report('fresh.md');
      expect(tree.rootListings, scans, reason: 'nothing rescans before the '
          'debounce ends');
      await _nextScan(browser);
      expect(tree.rootListings, scans + 1);
      expect(_visible(browser.model!, ''), contains('fresh.md'));
      expect(browser.model!.hiddenIn[''], rootHidden! + 1);
      expect(browser.model!.hidden.map((h) => h.path), contains('.later'));
    });

    test('WONETESTA10-W5b: a watch that ends or fails stops watching, and '
        'the browser still refreshes on request [1012]', () async {
      final tree = _DrivenTree(root.path);
      final browser = WebworkWorkspaceBrowser(treeFor: (_) => tree);
      addTearDown(browser.dispose);
      await browser.addRoot(root.path);
      tree.fail();
      await Future<void>.delayed(Duration.zero);
      expect(browser.watching, isFalse);
      File(p.join(root.path, 'fresh.md')).writeAsStringSync('new');
      await browser.refresh();
      expect(_visible(browser.model!, ''), contains('fresh.md'));
    });

    // The real platform watch over a real folder. It waits on the browser's
    // own notification rather than a deadline, so a slow machine only makes
    // it slower; the test's timeout is the bound. A write made before the
    // platform's watch is established can be missed, so the file is written
    // again each time a wait for the browser comes back without it.
    test('WONETESTA10-W5c: a file written outside the browser reaches the '
        'tree — through the platform watch, or the folder check when the '
        'watch says nothing (wonetestc1) [1019]', () async {
      if (!FileSystemEntity.isWatchSupported) {
        markTestSkipped('this platform does not watch');
        return;
      }
      final browser = WebworkWorkspaceBrowser();
      addTearDown(browser.dispose);
      await browser.addRoot(root.path);
      expect(browser.watching, isTrue);
      final fresh = File(p.join(root.path, 'fresh.md'));
      var round = 0;
      while (!_visible(browser.model!, '').contains('fresh.md')) {
        fresh.writeAsStringSync('new ${round++}');
        await _nextScan(browser, orAfter: const Duration(seconds: 2));
      }
      expect(_visible(browser.model!, ''), contains('fresh.md'));
    }, timeout: const Timeout(Duration(seconds: 30)));
  });
}

/// A local tree whose watch stream the test drives.
class _DrivenTree extends ForgeLocalFileSystem {
  _DrivenTree(super.root);

  final StreamController<ForgeFileChange> _changes =
      StreamController<ForgeFileChange>();

  /// How many times the root was listed — one per walk.
  int rootListings = 0;

  void report(String path) => _changes.add(ForgeFileChange(path, uriOf(path)));

  void fail() => _changes.addError(const FileSystemException('gone'));

  @override
  Stream<ForgeFileChange>? watch({bool Function(String path)? descend}) =>
      _changes.stream;

  @override
  Future<List<ForgeFileEntry>> list(Uri dir) {
    if (pathOf(dir)?.isEmpty ?? false) rootListings++;
    return super.list(dir);
  }
}

/// Completes when [browser] next finishes a walk — or, with [orAfter], when
/// that much time passed with none (the caller then acts again).
Future<void> _nextScan(WebworkWorkspaceBrowser browser, {Duration? orAfter}) {
  final done = Completer<void>();
  var started = false;
  void listener() {
    if (browser.scanning) started = true;
    if (started && !browser.scanning && !done.isCompleted) done.complete();
  }

  browser.addListener(listener);
  Timer? timer;
  if (orAfter != null) {
    timer = Timer(orAfter, () {
      if (!started && !done.isCompleted) done.complete();
    });
  }
  return done.future.whenComplete(() {
    timer?.cancel();
    browser.removeListener(listener);
  });
}
