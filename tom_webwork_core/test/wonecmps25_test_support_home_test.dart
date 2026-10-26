/// wonecmps25 — the TESTSUPPORT-HOME seam: the shared test support lives in
/// `tom_test_support`, `tom_core_storage`, `tom_core_llm` and
/// `tom_reusable_ui`, and no Webwork library or test declares it again.
///
/// Exercised against the real tree, where it holds, and against synthetic
/// trees built to cross it, including the anti-vacuity branch.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps25'));
  var counter = 0;

  String fixture(Map<String, String> files) {
    final root = p.join(scratch.path, 'seam${counter++}');
    final dir = Directory(root);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    for (final entry in files.entries) {
      final file = File(p.join(root, entry.key));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    return root;
  }

  const homes = {
    'tom_ai/basics/tom_test_support/lib/roots.dart':
        'Directory tomFindRepositoryRoot() => Directory.current;\n',
    'tom_ai/basics/tom_test_support/lib/github_live.dart':
        'class TomGitHubLiveConfig {}\n'
        'String tomLiveSkipReason() => "";\n',
    'tom_ai/core/tom_core_storage/lib/src/testing/memory_remote.dart':
        'class TomMemoryRemote {}\n'
        'class TomMemoryStorage {}\n',
  };

  group('TESTSUPPORT-HOME', () {
    test('WONECMPS25-S1: the real tree holds, and the names are read from '
        'every home', () {
      expect(auditTestSupportHome(webworkRoot, workspaceRoot), isEmpty);
      final names = testSupportNames(workspaceRoot);
      expect(
        names.types,
        containsAll([
          'TomGitHubLiveConfig',
          'TomGitHubCredentialClass',
          'TomPumpUntilTimeout',
          'TomMemoryRemote',
          'TomMemoryStorage',
          'TomStaleHead',
          'TomPumpUntil',
        ]),
      );
      expect(
        names.functions,
        containsAll([
          'tomFindRepositoryRoot',
          'tomFindWorkspaceRoot',
          'tomWorkspaceZtmp',
          'tomDartCli',
          'requireTomDartCli',
          'tomPumpUntil',
          'tomLiveSkipReason',
          'llmFakeRun',
          'describeTomScreen',
        ]),
      );
    });

    test('WONECMPS25-S2: a copy in a library or in a test — bare, with '
        'Webwork in place of Tom, or under the name Webwork\'s own copy '
        'had — is reported', () {
      final root = fixture({
        ...homes,
        'app_webwork/tom_webwork_ui/pubspec.yaml': 'name: tom_webwork_ui\n',
        'app_webwork/tom_webwork_ui/lib/src/a.dart':
            'class WebworkGitHubLiveConfig {}\n',
        'app_webwork/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'app_webwork/tom_webwork_core/test/support/b.dart':
            'class MemoryStorage {}\n'
            'Directory findWebworkRepoRoot() => Directory.current;\n'
            'class TomMemoryRemote {}\n',
      });
      final found = auditTestSupportHome(p.join(root, 'app_webwork'), root);
      expect(found.map((v) => v.seam).toSet(), {'TESTSUPPORT-HOME'});
      final text = found.map((v) => v.message).join('\n');
      expect(text, contains('declares WebworkGitHubLiveConfig'));
      expect(
        text,
        contains(
          'declares MemoryStorage; the shared test '
          'support has it as TomMemoryStorage',
        ),
      );
      expect(text, contains('declares findWebworkRepoRoot'));
      expect(text, contains('declares TomMemoryRemote'));
      expect(found, hasLength(4));
    });

    test('WONECMPS25-S3: calling the support, a double of a different kind '
        'under a name of its own, and a type that builds on the shared one '
        'are the design', () {
      final root = fixture({
        ...homes,
        'app_webwork/tom_webwork_web/pubspec.yaml': 'name: tom_webwork_web\n',
        'app_webwork/tom_webwork_web/test/a_test.dart':
            'final root = tomFindRepositoryRoot();\n'
            'class GitHubMapStorage {}\n'
            'class RefusingStorage extends TomMemoryStorage {}\n',
      });
      expect(auditTestSupportHome(p.join(root, 'app_webwork'), root), isEmpty);
    });

    test('WONECMPS25-S4: a tree whose homes declare none of the support fails '
        'rather than passing empty', () {
      final root = fixture({
        'tom_ai/basics/tom_test_support/lib/x.dart': 'class Unrelated {}\n',
        'app_webwork/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'app_webwork/tom_webwork_core/lib/a.dart': 'class A {}\n',
      });
      expect(
        auditTestSupportHome(p.join(root, 'app_webwork'), root).single.message,
        contains('prove nothing'),
      );
    });
  });
}
