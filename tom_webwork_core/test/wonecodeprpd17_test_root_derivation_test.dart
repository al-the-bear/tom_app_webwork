/// wonecodeprpd17 — no test derives a real directory by counting upward.
///
/// `tom_test_support`'s `roots.dart` finds the repository and the workspace
/// by landmark. Before it existed, four sites appended `..` to the runner's
/// working directory, each with its own count. A count is right at exactly one
/// depth, and what these walks reach for is optional, so a wrong root is not
/// an error: it is a skip whose stated reason is untrue. One instance went
/// unnoticed for six weeks and was found by a person reading the file.
///
/// The helper made the right thing available. It did not make the wrong thing
/// fail, which is what this does — as a seam in the package audit, so it is
/// part of the command CI already runs. The detector itself,
/// `upwardPathDerivations`, is `package:tom_build_base/seams.dart`'s and is
/// tested there; this file holds the seam over this repository.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';
import 'package:tom_test_support/roots.dart';

/// A snippet with `UP` standing for the two dots and `CWD` for the working
/// directory.
///
/// Written that way because the audit reads this file too, and it matches
/// text: a fixture spelled out in full here would be the shape it reports.
String snippet(String withPlaceholder) => withPlaceholder
    .replaceAll('UP', '..')
    .replaceAll('CWD', 'Directory.current');

void main() {
  group('wonecodeprpd17 the seam', () {
    final webworkRoot = tomFindRepositoryRoot().path;

    test('WONECODEPRPD17-6: no test in the repository derives a root by '
        'counting', () {
      expect(
          auditTestRootDerivation(
            webworkRoot,
            resolveWorkspaceRoot(webworkRoot),
          ).map((v) => v.message),
          isEmpty);
    });

    test('WONECODEPRPD17-7: the seam is part of the whole audit', () {
      final scratch = Directory(
          p.join(tomWorkspaceZtmp().path, 'wonecodeprpd17_seam'))
        ..createSync(recursive: true);
      addTearDown(() => scratch.deleteSync(recursive: true));

      // A repository of one package with one test that counts.
      void write(String path, String text) =>
          File(p.join(scratch.path, path))
            ..createSync(recursive: true)
            ..writeAsStringSync(text);
      write('tom_webwork_core/pubspec.yaml', 'name: tom_webwork_core\n');
      write(
          'tom_ai/devops/tom_test_support/lib/roots.dart',
          'Directory tomFindRepositoryRoot() => Directory.current;\n');
      write('tom_webwork_core/test/counting_test.dart',
          snippet("void main() {\n  Directory('UP');\n}\n"));

      final found = auditTestRootDerivation(scratch.path, scratch.path);
      expect(found, hasLength(1));
      expect(found.single.seam, 'TEST-ROOT');
      expect(found.single.message,
          contains('tom_webwork_core/test/counting_test.dart:2'));
      expect(found.single.message, contains('tomFindRepositoryRoot'));
    });

    test('WONECODEPRPD17-8: a walk that found no tests, or no helper to '
        'point at, fails rather than passing empty', () {
      final scratch = Directory(
          p.join(tomWorkspaceZtmp().path, 'wonecodeprpd17_empty'))
        ..createSync(recursive: true);
      addTearDown(() => scratch.deleteSync(recursive: true));
      File(p.join(scratch.path, 'tom_webwork_core', 'pubspec.yaml'))
        ..createSync(recursive: true)
        ..writeAsStringSync('name: tom_webwork_core\n');

      final messages =
          auditTestRootDerivation(scratch.path, scratch.path)
              .map((v) => v.message)
              .join();
      expect(messages, contains('no test files'));

      File(p.join(scratch.path, 'tom_webwork_core', 'test', 'a_test.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('void main() {}\n');
      expect(
          auditTestRootDerivation(scratch.path, scratch.path)
              .map((v) => v.message)
              .join(),
          contains('roots.dart does not declare'));
    });
  });
}
