/// `:shared`'s discovery: the packages outside the repository that Webwork
/// reaches by `path:` dependency, found from the pubspecs, never listed.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_webwork_build/tom_webwork_build.dart';

import 'support/scratch.dart';

String _pubspec(
  String name, {
  Map<String, String> deps = const {},
  Map<String, String> devDeps = const {},
  bool flutter = false,
}) {
  final b = StringBuffer('name: $name\nenvironment:\n  sdk: ^3.0.0\n');
  b.writeln('dependencies:');
  if (flutter) b.writeln('  flutter:\n    sdk: flutter');
  b.writeln('  meta: ^1.15.0');
  deps.forEach((k, v) => b.writeln('  $k:\n    path: $v'));
  if (devDeps.isNotEmpty) {
    b.writeln('dev_dependencies:');
    devDeps.forEach((k, v) => b.writeln('  $k:\n    path: $v'));
  }
  return b.toString();
}

void main() {
  group('WONECMPB23 shared packages', () {
    late Directory root;
    late WebworkCiWorkspace ws;

    setUp(() {
      // <root>/repo is the repository; everything else is the workspace.
      root = scratchDir('shared');
      writeFile(root, 'repo/tom_repository.yaml', 'name: fixture\n');
      writeFile(
        root,
        'repo/tom_webwork_a/pubspec.yaml',
        _pubspec(
          'tom_webwork_a',
          deps: {
            // Outside: reached directly.
            'lib_one': '../../libs/lib_one',
            // Inside the repository: never a shared package.
            'tom_webwork_b': '../tom_webwork_b',
          },
          // A Webwork package's dev dependency is on its correctness surface.
          devDeps: {'test_kit': '../../libs/test_kit'},
        ),
      );
      writeFile(
        root,
        'repo/tom_webwork_b/pubspec.yaml',
        _pubspec('tom_webwork_b', flutter: true),
      );
      writeFile(
        root,
        'repo/tom_webwork_kit/pubspec.yaml',
        _pubspec('kit', deps: {'ui_lib': '../../libs/ui_lib'}),
      );
      // Transitive: lib_one -> lib_two; lib_two depends back into the repo.
      writeFile(
        root,
        'libs/lib_one/pubspec.yaml',
        _pubspec(
          'lib_one',
          deps: {'lib_two': '../lib_two'},
          // A shared package's own dev dependency is not followed.
          devDeps: {'lib_dev_only': '../lib_dev_only'},
        ),
      );
      writeFile(
        root,
        'libs/lib_two/pubspec.yaml',
        _pubspec('lib_two', deps: {'kit': '../../repo/tom_webwork_kit'}),
      );
      writeFile(root, 'libs/lib_dev_only/pubspec.yaml', _pubspec('x'));
      writeFile(root, 'libs/test_kit/pubspec.yaml', _pubspec('test_kit'));
      writeFile(
        root,
        'libs/ui_lib/pubspec.yaml',
        _pubspec('ui_lib', flutter: true),
      );
      ws = WebworkCiWorkspace(
        repoRoot: p.join(root.absolute.path, 'repo'),
        workspaceRoot: root.absolute.path,
      );
    });

    test('WONECMPB23-1: finds the closure outside the repository, sorted, '
        'named from the workspace', () {
      final found = ws.sharedPackages();
      expect(found.map((x) => x.name), [
        'libs/lib_one',
        'libs/lib_two',
        'libs/test_kit',
        'libs/ui_lib',
      ]);
      expect(found.map((x) => x.logName), contains('libs.lib_one'));
    });

    test('WONECMPB23-2: a shared package\'s own dev dependencies are not '
        'followed, and nothing inside the repository is shared', () {
      final names = ws.sharedPackages().map((x) => x.name);
      expect(names, isNot(contains('libs/lib_dev_only')));
      expect(names.where((n) => n.startsWith('repo/')), isEmpty);
    });

    test('WONECMPB23-3: the runner follows each package (dart or flutter)', () {
      final byName = {for (final x in ws.sharedPackages()) x.name: x};
      expect(byName['libs/lib_one']!.isFlutter, isFalse);
      expect(byName['libs/ui_lib']!.isFlutter, isTrue);
    });

    test('WONECMPB23-4: a path dependency on a directory without a pubspec '
        'is an error naming both ends', () {
      writeFile(
        root,
        'libs/lib_two/pubspec.yaml',
        _pubspec('lib_two', deps: {'gone': '../gone'}),
      );
      expect(
        ws.sharedPackages,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('lib_two'), contains('gone')),
          ),
        ),
      );
    });

    test('WONECMPB23-5: without a workspace, names are taken from the '
        'repository\'s parent', () {
      final alone = WebworkCiWorkspace(
        repoRoot: p.join(root.absolute.path, 'repo'),
      );
      expect(alone.sharedPackages().first.name, 'libs/lib_one');
    });
  });

  group('WONECMPB23 what has no suite', () {
    late Directory pkg;
    setUp(() => pkg = scratchDir('nosuite'));

    test('WONECMPB23-7: no test/ directory, no test file, only empty '
        'placeholders, or a real suite', () {
      expect(webworkCiNoSuiteReason(pkg.path), 'no test/ directory');
      Directory(p.join(pkg.path, 'test')).createSync();
      expect(webworkCiNoSuiteReason(pkg.path), contains('no *_test.dart'));
      writeFile(pkg, 'test/a_test.dart', '');
      writeFile(pkg, 'test/sub/b_test.dart', '// nothing here\n');
      expect(webworkCiNoSuiteReason(pkg.path), contains('placeholders'));
      writeFile(pkg, 'test/sub/b_test.dart', 'void main() {}\n');
      expect(webworkCiNoSuiteReason(pkg.path), isNull);
    });

    test('WONECMPB23-8: every listed skip names a reason', () {
      for (final entry in webworkCiSharedSkips.entries) {
        expect(entry.value, isNotEmpty, reason: entry.key);
      }
    });
  });

  group('WONECMPB23 the real tree', () {
    test('WONECMPB23-6: reaches the packages Webwork is built on '
        '(anti-vacuity)', () {
      final ws = WebworkCiWorkspace.find();
      final names = ws.sharedPackages().map(ws.pubspecName).toList();
      expect(
        names,
        containsAll([
          'tom_forge_core',
          // tom_query is taken from pub.dev (^0.2.0), so it is no path
          // dependency and :shared does not run it; so are Tom Core and what
          // its releases pull in (tom_core_storage, tom_core_sync,
          // tom_core_agentic, tom_kdbx_store, tom_git, tom_llm,
          // tom_test_support), taken by version.
          'tom_formula',
          'tom_calendar_model',
          'tom_d4rt_host',
          'tom_file_session',
          // The Tom UI modules Webwork's reusable UI is.
          'tom_ui_support',
          'tom_ui_testing',
          'tom_host_ui',
          'tom_credentials_ui',
          'tom_sync_ui',
          'tom_calendar_ui',
          'tom_file_editors',
          'tom_todo_ui',
          'tom_ai_trail_ui',
        ]),
      );
      expect(
        names,
        isNot(contains('tom_webwork_core')),
        reason: 'it lives in this repository and :test runs it',
      );
      for (final runner in webworkCiSharedRunners.keys) {
        expect(
          names,
          contains(runner),
          reason: 'a special runner for a package that is not shared',
        );
      }
    });
  });
}
