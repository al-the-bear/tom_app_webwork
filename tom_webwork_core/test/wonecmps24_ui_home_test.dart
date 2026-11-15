/// wonecmps24 — the UI-HOME seam: the notice queue and the golden harness live
/// in `tom_ui_support` and `tom_ui_testing`, and no Webwork library or test declares them again.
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
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps24'));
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

  const support = 'tom_ai/modules/tom_ui_support/lib/src';
  const testing = 'tom_ai/modules/tom_ui_testing/lib/src';
  const homes = {
    '$support/notices/notices.dart':
        'void tomShowNotice(Object? messenger) {}\n'
        'Duration tomNoticeDuration(String message) => Duration.zero;\n',
    '$testing/golden/golden_cases.dart':
        'class TomTestlogGoldenComparator {}\n',
    '$testing/golden/contrast_check.dart': 'class TomContrastFinding {}\n'
        'void expectTomReadable(Object tester) {}\n',
  };

  group('UI-HOME', () {
    test('WONECMPS24-S1: the real tree holds, and the names are read from '
        'both homes', () {
      expect(auditUiHelperHome(webworkRoot, workspaceRoot), isEmpty);
      final names = uiHelperNames(workspaceRoot);
      expect(names.types,
          containsAll(['TomTestlogGoldenComparator', 'TomContrastFinding']));
      expect(
        names.functions,
        containsAll([
          'tomShowNotice',
          'tomNoticeDuration',
          'loadTomGoldenFonts',
          'expectTomGolden',
          'expectTomReadable',
          'expectTomNoMachinePaths',
        ]),
      );
    });

    test('WONECMPS24-S2: a copy in a library or in a test — bare, or with '
        'Webwork in place of Tom — is reported', () {
      final root = fixture({
        ...homes,
        'app_webwork/tom_webwork_ui/pubspec.yaml': 'name: tom_webwork_ui\n',
        'app_webwork/tom_webwork_ui/lib/src/a.dart':
            'void webworkShowNotice(Object? messenger) {}\n'
            'void expectWebworkReadable(Object tester) {}\n',
        'app_webwork/tom_webwork_app/pubspec.yaml': 'name: tom_webwork_app\n',
        'app_webwork/tom_webwork_app/test/goldens/support/b.dart':
            'class TomContrastFinding {}\n',
      });
      final found = auditUiHelperHome(p.join(root, 'app_webwork'), root);
      expect(found.map((v) => v.seam).toSet(), {'UI-HOME'});
      final text = found.map((v) => v.message).join('\n');
      expect(text, contains('declares webworkShowNotice'));
      expect(text, contains('declares expectWebworkReadable'));
      expect(text, contains('test/goldens/support/b.dart declares '
          'TomContrastFinding'));
      expect(found, hasLength(3));
    });

    test('WONECMPS24-S3: calling the helpers, and Webwork harness names of '
        'its own, are the design', () {
      final root = fixture({
        ...homes,
        'app_webwork/tom_webwork_app/pubspec.yaml': 'name: tom_webwork_app\n',
        'app_webwork/tom_webwork_app/test/goldens/support/h.dart':
            'void goldenTestWidgets() => expectTomReadable(0);\n'
            'void expectShot() => tomShowNotice(null);\n',
      });
      expect(auditUiHelperHome(p.join(root, 'app_webwork'), root), isEmpty);
    });

    test('WONECMPS24-S4: a tree whose homes declare no helpers fails rather '
        'than passing empty', () {
      final root = fixture({
        '$support/notices/x.dart': 'class Unrelated {}\n',
        'app_webwork/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'app_webwork/tom_webwork_core/lib/a.dart': 'class A {}\n',
      });
      expect(
        auditUiHelperHome(p.join(root, 'app_webwork'), root).single.message,
        contains('prove nothing'),
      );
    });
  });
}
