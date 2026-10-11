/// wonetesta10 — D36 §2.1, §4: the browser over a fixture tree — roots,
/// presets, the walk with its hidden counts, and what reaches the device file.
// Moving to the trash runs the platform's helper (osascript, gio,
// PowerShell); the longest wait this file states is ten seconds.
@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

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
        WebworkLocalFileTree(root.path),
        WebworkBuiltInPresets.allFiles.filter,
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
        WebworkLocalFileTree(root.path),
        WebworkBuiltInPresets.questFolder.filter,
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
      expect(todo.todo!.family, WebworkTodoFileFamily.session);
    });

    test('WONETESTA10-W3: a filter that hides everything still counts every '
        'hidden entry [1011]', () async {
      final model = await webworkScanTree(
        WebworkLocalFileTree(root.path),
        WebworkFilter([WebworkGlobRule('**', include: false)]),
      );
      expect(model.children['']!, isEmpty);
      expect(model.hiddenTotal, greaterThan(10));
    });

    test('WONETESTA10-W4: the walk stops at its limit and says so [1011]',
        () async {
      final model = await webworkScanTree(
        WebworkLocalFileTree(root.path),
        WebworkBuiltInPresets.allFiles.filter,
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
      await browser.selectPreset(WebworkBuiltInPresets.questFolderName);
      expect(browser.filterState.modified, isFalse);
      await browser.editFilter(WebworkFilter([
        ...browser.filter.rules,
        WebworkGlobRule('beta/**', include: false),
      ]));
      expect(browser.filterState.modified, isTrue);
      expect(browser.preset.name, WebworkBuiltInPresets.questFolderName);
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
      expect(browser.preset.name, WebworkBuiltInPresets.allFilesName);
    });

    test('WONETESTA10-R4: the settings survive the device file\'s form '
        '[1011]', () async {
      final browser = WebworkWorkspaceBrowser();
      addTearDown(browser.dispose);
      await browser.addRoot(root.path, name: 'Q');
      await browser.selectPreset(WebworkBuiltInPresets.textFilesName);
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
      expect(browser.roots, hasLength(1));
      expect(browser.rootExists(browser.roots.single), isFalse);
    });
  });

  test('WONETESTA10-W5: a file written outside the browser reaches the tree '
      'through the watch [1011]', () async {
    if (!FileSystemEntity.isWatchSupported) {
      markTestSkipped('this platform does not watch');
      return;
    }
    final browser = WebworkWorkspaceBrowser();
    addTearDown(browser.dispose);
    await browser.addRoot(root.path);
    expect(browser.watching, isTrue);
    File(p.join(root.path, 'fresh.md')).writeAsStringSync('new');
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!_visible(browser.model!, '').contains('fresh.md') &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(_visible(browser.model!, ''), contains('fresh.md'));
  });
}
