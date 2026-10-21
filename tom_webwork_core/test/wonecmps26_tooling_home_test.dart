/// wonecmps26 — the TOOLING-HOME seam: the CI framework and the seam engine
/// live in `tom_build_base`, the unreferenced-export audit in
/// `tom_build_kit`, and no Webwork library, tool or test declares them again.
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
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps26'));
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

  const base = 'tom_ai/basics/tom_build_base/lib/src';
  const homes = {
    '$base/ci/ci_run.dart':
        'class CiRun {}\nclass CiLock {}\n'
        'String ciSummaryLine() => "";\n'
        'List<String> resolveCiStages() => [];\n',
    '$base/seams/seam_audit.dart': 'class SeamViolation {}\n',
    'tom_ai/basics/tom_build_kit/lib/src/unreferenced/u.dart':
        'class UnreferencedExportReport {}\n',
  };

  group('TOOLING-HOME', () {
    test('WONECMPS26-S1: the real tree holds, and the names are read from '
        'every home', () {
      expect(auditToolingHome(webworkRoot, workspaceRoot), isEmpty);
      final names = toolingNames(workspaceRoot);
      expect(
        names.types,
        containsAll([
          'CiRun',
          'CiLock',
          'CiProcessRunner',
          'SeamViolation',
          'Pubspec',
          'EntryPointRule',
          'UnreferencedExportReport',
          'AllowedUnreferencedExport',
        ]),
      );
      expect(
        names.functions,
        containsAll([
          'ciSummaryLine',
          'resolveCiStages',
          'importClosureOf',
          'dependencyReach',
          'runSeamAudits',
          'auditUnreferencedExports',
        ]),
      );
    });

    test('WONECMPS26-S2: a copy in a library, a tool or a test — bare, with '
        'Webwork in front, or under the name Webwork\'s copy had — is '
        'reported', () {
      final root = fixture({
        ...homes,
        'app_webwork/tom_webwork_build/pubspec.yaml':
            'name: tom_webwork_build\n',
        'app_webwork/tom_webwork_build/lib/src/a.dart':
            'class WebworkCiLock {}\n'
            'String webworkCiSummaryLine() => "";\n',
        'app_webwork/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'app_webwork/tom_webwork_core/tool/seams.dart':
            'class SeamViolation {}\n',
        'app_webwork/tom_webwork_core/test/t.dart':
            'List<String> resolveWebworkCiStages() => [];\n',
      });
      final found = auditToolingHome(p.join(root, 'app_webwork'), root);
      expect(found.map((v) => v.seam).toSet(), {'TOOLING-HOME'});
      final text = found.map((v) => v.message).join('\n');
      expect(text, contains('declares WebworkCiLock'));
      expect(text, contains('declares webworkCiSummaryLine'));
      expect(text, contains('tool/seams.dart declares SeamViolation'));
      expect(
        text,
        contains(
          'declares resolveWebworkCiStages; the tooling has '
          'it as resolveCiStages',
        ),
      );
      expect(found, hasLength(4));
    });

    test('WONECMPS26-S3: using the tooling, and Webwork names of its own, are '
        'the design', () {
      final root = fixture({
        ...homes,
        'app_webwork/tom_webwork_build/pubspec.yaml':
            'name: tom_webwork_build\n',
        'app_webwork/tom_webwork_build/lib/a.dart':
            'class WebworkCiWorkspace {}\n'
            'final run = CiRun();\n'
            'const webworkCiStages = ["test"];\n'
            'bool Function(String) webworkCiInAll() => (_) => true;\n',
      });
      expect(auditToolingHome(p.join(root, 'app_webwork'), root), isEmpty);
    });

    test('WONECMPS26-S4: a tree whose homes declare none of the tooling fails '
        'rather than passing empty', () {
      final root = fixture({
        '$base/ci/x.dart': 'class Unrelated {}\n',
        'app_webwork/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'app_webwork/tom_webwork_core/lib/a.dart': 'class A {}\n',
      });
      expect(
        auditToolingHome(p.join(root, 'app_webwork'), root).single.message,
        contains('prove nothing'),
      );
    });
  });
}
