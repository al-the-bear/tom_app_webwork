/// Package discovery: found from the directory, never listed (woneqrc11).
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_webwork_build/tom_webwork_build.dart';

import 'support/scratch.dart';

const _dartPubspec = 'name: x\nenvironment:\n  sdk: ^3.0.0\n';
const _flutterPubspec =
    'name: y\nenvironment:\n  sdk: ^3.0.0\ndependencies:\n  flutter:\n    sdk: flutter\n';

void main() {
  group('WONEQRC4 package discovery', () {
    late Directory root;
    setUp(() {
      root = scratchDir('discovery');
      writeFile(root, 'tom_repository.yaml', 'name: fixture\n');
      writeFile(root, 'tom_webwork_a/pubspec.yaml', _dartPubspec);
      writeFile(root, 'tom_webwork_b/pubspec.yaml', _flutterPubspec);
      // A nested package with its own suite: the parent's run does not reach it.
      writeFile(root, 'tom_webwork_b/example/pubspec.yaml', _flutterPubspec);
      writeFile(root, 'tom_webwork_b/example/test/x_test.dart', '');
      // A nested package without one: analysed as part of its parent.
      writeFile(root, 'tom_webwork_a/stub/pubspec.yaml', _dartPubspec);
      // Build output carries vendored pubspecs.
      writeFile(root, 'tom_webwork_a/build/pubspec.yaml', _dartPubspec);
      writeFile(root, 'tom_webwork_a/build/test/x_test.dart', '');
      // Not a tom_webwork_* package, and a directory with no pubspec.
      writeFile(root, 'other/pubspec.yaml', _dartPubspec);
      // A package in a folder that is not a tom_webwork_* package: not ours.
      writeFile(root, 'reusable/tom_kit/pubspec.yaml', _dartPubspec);
      Directory(p.join(root.path, 'tom_webwork_empty')).createSync();
      // A probe: measured by hand, skipped like buildkit's scans skip it.
      writeFile(root, 'tom_webwork_probe/pubspec.yaml', _flutterPubspec);
      writeFile(root, 'tom_webwork_probe/test/x_test.dart', '');
      writeFile(root, 'tom_webwork_probe/buildkit_skip.yaml', '# a probe\n');
    });

    test('WONEQRC4-1: finds the packages, nested suites included, sorted', () {
      final ws = WebworkCiWorkspace.find(
        from: p.join(root.path, 'tom_webwork_a'),
      );
      expect(ws.repoRoot, root.absolute.path);
      final found = ws.discoverPackages();
      expect(found.map((x) => x.name), [
        'tom_webwork_a',
        'tom_webwork_b',
        'tom_webwork_b/example',
      ]);
      expect(found.map((x) => x.isFlutter), [false, true, true]);
      expect(found.last.logName, 'tom_webwork_b.example');
    });

    test('WONEQRC4-2: outside a repository it says so', () {
      expect(
        () => WebworkCiWorkspace.find(from: Platform.pathSeparator),
        throwsStateError,
      );
    });

    test('WONEQRC4-3: the lock path: override, workspace ztmp, repo ztmp', () {
      final ws = WebworkCiWorkspace(repoRoot: '/r', workspaceRoot: '/w');
      expect(
        ws.flutterLockPath(environment: {'TOM_FLUTTER_LOCK': '/x/l'}),
        '/x/l',
      );
      expect(
        ws.flutterLockPath(environment: {}),
        p.join('/w', 'ztmp', 'flutter.lock'),
      );
      expect(
        WebworkCiWorkspace(repoRoot: '/r').flutterLockPath(environment: {}),
        p.join('/r', 'ztmp', 'flutter.lock'),
      );
    });
  });

  group('WONEQRC4 two repositories', () {
    test('WONEQRC4-7: the libraries are found through the application\'s '
        'path dependency on tom_webwork_core, and their Forge neighbours are '
        'not Webwork\'s', () {
      final root = scratchDir('two_repositories');
      writeFile(root, 'apps/tom_repository.yaml', 'name: apps\n');
      writeFile(
        root,
        'apps/tom_webwork_app/pubspec.yaml',
        '$_flutterPubspec  tom_webwork_core:\n'
            '    path: ../../libs/tom_webwork_core\n',
      );
      writeFile(
        root,
        'libs/tom_webwork_core/pubspec.yaml',
        '${_dartPubspec}dependencies:\n  tom_forge_core:\n'
            '    path: ../tom_forge_core\n',
      );
      writeFile(root, 'libs/tom_forge_core/pubspec.yaml', _dartPubspec);
      final ws = WebworkCiWorkspace.find(
        from: p.join(root.path, 'apps', 'tom_webwork_app'),
      );
      expect(ws.librariesRoot, p.join(root.absolute.path, 'libs'));
      expect(ws.discoverPackages().map((x) => x.name), [
        'tom_webwork_app',
        'tom_webwork_core',
      ]);
      expect(
        ws.package('tom_webwork_core').directory,
        p.join(root.absolute.path, 'libs', 'tom_webwork_core'),
      );
      expect(ws.forgePackages().map((x) => x.name), ['tom_forge_core']);
      expect(ws.sharedPackages().map((x) => p.basename(x.directory)), [
        'tom_forge_core',
      ]);
    });
  });

  group('WONEQRC4 the real repository', () {
    final ws = WebworkCiWorkspace.find();

    test('WONEQRC4-4: discovery reaches every package (anti-vacuity)', () {
      final names = ws.discoverPackages().map((x) => x.name).toList();
      // Every top-level tom_webwork_* directory with a pubspec is in the
      // list, but a probe (`buildkit_skip.yaml`).
      bool skipped(Directory d) =>
          File(p.join(d.path, 'buildkit_skip.yaml')).existsSync();
      // Both repositories: the applications here, the libraries in
      // tom_forge_modules.
      final libraries = ws.librariesRoot;
      expect(libraries, isNotNull);
      expect(p.basename(libraries!), 'modules_forge');
      final dirs = [
        for (final e in [
          ...Directory(ws.repoRoot).listSync(),
          ...Directory(libraries).listSync(),
        ])
          if (e is Directory &&
              p.basename(e.path).startsWith('tom_webwork_') &&
              File(p.join(e.path, 'pubspec.yaml')).existsSync() &&
              !skipped(e))
            p.basename(e.path),
      ];
      expect(names, containsAll(dirs));
      expect(names, isNot(contains('tom_webwork_md_probe')));
      expect(
        names,
        containsAll([
          'tom_webwork_core',
          'tom_webwork_build',
          'tom_webwork_webforge',
        ]),
      );
      expect(names.length, greaterThanOrEqualTo(17));
      expect(ws.package('tom_webwork_core').isFlutter, isFalse);
      expect(ws.package('tom_webwork_ui').isFlutter, isTrue);
      expect(
        p.isWithin(libraries, ws.package('tom_webwork_core').directory),
        isTrue,
      );
      expect(
        p.isWithin(ws.repoRoot, ws.package('tom_webwork_app').directory),
        isTrue,
      );
      // Webwork's own libraries are not shared packages, and Forge's
      // packages beside them are not Webwork's.
      expect(
        ws.sharedPackages().map((x) => p.basename(x.directory)),
        isNot(contains('tom_webwork_core')),
      );
      expect(
        ws.forgePackages().map((x) => x.name),
        isNot(contains('tom_webwork_core')),
      );
    });

    test('WONEQRC4-5: Forge core is found through core\'s path dependency', () {
      final core = ws.forgePackages().singleWhere(
        (x) => x.name == 'tom_forge_core',
      );
      expect(p.basename(core.directory), 'tom_forge_core');
      expect(File(p.join(core.directory, 'pubspec.yaml')).existsSync(), isTrue);
    });

    test('WONEQRC4-5-B: the AI server package is found through '
        'tom_webwork_ai\'s dependency: by path, else the workspace\'s clone '
        'of the version it resolves from pub.dev', () {
      final dir = ws.agentSdkDir();
      expect(p.basename(dir), 'tom_core_agentic');
      expect(
        File(p.join(dir, 'node', 'package-lock.json')).existsSync(),
        isTrue,
      );
    });

    test('WONEQRC4-6: the workspace lock is the container ztmp one', () {
      expect(ws.workspaceRoot, isNotNull);
      expect(
        ws.flutterLockPath(environment: {}),
        p.join(ws.workspaceRoot!, 'ztmp', 'flutter.lock'),
      );
    });
  });
}
