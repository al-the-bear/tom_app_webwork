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
/// part of the command CI already runs.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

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
  group('wonecodeprpd17 the detector', () {
    test('WONECODEPRPD17-1: a directory or file built from an upward literal '
        'is reported', () {
      for (final source in [
        "final root = Directory('UP');",
        "final f = File('UP/tom_webwork_core/pubspec.yaml');",
        "final d = Directory(\"UP/tom_webwork_core/lib\").listSync();",
        "final f = File(\n    'UP/UP/notes/x.md',\n);",
      ]) {
        expect(upwardPathDerivations(snippet(source)), isNotEmpty,
            reason: snippet(source));
      }
    });

    test('WONECODEPRPD17-2: a join or normalize that climbs is reported, '
        'wherever in the arguments the climb is', () {
      for (final source in [
        "final root = p.join(Directory.current.path, 'UP', 'UP');",
        "final root = p.normalize(p.join(here, 'UP/UP/notes'));",
        "final f = File(p.join(Directory.current.path, 'UP', 'x.yaml'));",
        "final root = p.canonicalize('UP');",
      ]) {
        expect(upwardPathDerivations(snippet(source)), isNotEmpty,
            reason: snippet(source));
      }
    });

    test('WONECODEPRPD17-3: climbing from the working directory by `.parent` '
        'or by interpolation is the same count, and is reported', () {
      for (final source in [
        'final root = CWD.parent.parent;',
        'final root = CWD.absolute.parent;',
        r"final root = '${CWD.path}/UP/UP';",
      ]) {
        expect(upwardPathDerivations(snippet(source)), isNotEmpty,
            reason: snippet(source));
      }
    });

    test('WONECODEPRPD17-4: what is not a derivation is left alone', () {
      for (final source in [
        // A directive is resolved by the compiler against the file, not
        // against where the run was started.
        "import 'UP/tool/package_seams.dart';",
        "export 'UP/UP/UP/tom_webwork_core/test/support/memory_remote.dart';",
        // A locator inside a document under test is data.
        "const locatorB = 'UP/library.webwork';",
        "final ref = WebworkRef.parse('UP/handbook.webwork#\$id');",
        "externalDocs: {'UP/library.webwork': doc}",
        "expect(WebworkHtmlEmitter.isSafeHref('UP/other.html'), isTrue);",
        "paths: {'tom_webwork_ui': 'UP/tom_webwork_ui'},",
        // A comment may explain the rule.
        "// never write Directory('UP') here\nfinal x = 1;",
        "/// `p.join(root, 'UP')` is the shape this forbids.\nfinal x = 1;",
        // A landmark walk climbs by asking, not by counting.
        'final root = tomFindRepositoryRoot();',
        "final f = File(p.join(tomFindRepositoryRoot().path, 'a', 'b.dart'));",
        "final d = Directory('lib');",
        // A spread and a cascade are not a path.
        'final all = [...first, ...second];',
        'buffer..write(1)..write(2);',
      ]) {
        expect(upwardPathDerivations(snippet(source)), isEmpty,
            reason: snippet(source));
      }
    });

    test('WONECODEPRPD17-5: a finding names the line it is on', () {
      final found = upwardPathDerivations(
          snippet("void main() {\n  final x = 1;\n  Directory('UP');\n}\n"));
      expect(found.single.line, 3);
      expect(found.single.text, contains('Directory('));
    });
  });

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
