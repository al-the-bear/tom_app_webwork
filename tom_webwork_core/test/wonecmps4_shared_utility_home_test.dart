/// wonecmps4 — the UTIL-HOME seam: a utility that moved to
/// `package:tom_basics/utilities.dart` is not declared again in Webwork.
///
/// Exercised against the real tree, where it holds, and against synthetic
/// trees built to cross it, including the anti-vacuity branches.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps4'));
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

  const basics = '''
abstract interface class TomCancellationToken {}
final class TomCancellationSource {}
class TomGlob {}
String tomSha256Hex(List<int> bytes) => '';
String tomSlugify(String text, {String fallback = 'section'}) => text;
String tomShortId(String uuid) => uuid;
String tomYamlScalar(String value) => value;
String tomNewlineOf(String text) => '\\n';
List<int> tomEncodeText(String text, Object encoding) => const [];
Object tomDecodeTextBytes(List<int> bytes) => bytes;
''';

  Map<String, String> tree(Map<String, String> webworkFiles) => {
    '$sharedUtilitiesHome/all.dart': basics,
    'app/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
    'app/tom_webwork_core/lib/src/clean.dart':
        "import 'package:tom_basics/utilities.dart';\n"
        "String name(String h) => tomSlugify(h);\n",
    for (final e in webworkFiles.entries)
      'app/tom_webwork_core/lib/src/${e.key}': e.value,
  };

  List<SeamViolation> run(String root) =>
      auditSharedUtilityHome(p.join(root, 'app'), root);

  test('WONECMPS4-S1: the real tree holds', () {
    expect(auditSharedUtilityHome(webworkRoot, workspaceRoot), isEmpty);
  });

  test('WONECMPS4-S2: the names are read from tom_basics, types and functions '
      'apart', () {
    final names = sharedUtilityNames(workspaceRoot);
    expect(
      names.types,
      containsAll(['CancellationToken', 'Gitignore', 'Glob']),
    );
    expect(
      names.functions,
      containsAll(['sha256Hex', 'slugify', 'yamlScalar']),
    );
  });

  test('WONECMPS4-S3: negative control — importing and calling the shared one, '
      'and a type that shares a function\'s name, pass', () {
    final root = fixture(tree({'node.dart': 'class YamlScalar {}\n'}));
    expect(run(root), isEmpty);
  });

  test('WONECMPS4-S4: a copy, bare or Webwork-prefixed, type or function, '
      'fires', () {
    final root = fixture(
      tree({
        'a.dart': 'class WebworkCancellationToken {}\n',
        'b.dart': 'String webworkSha256Hex(List<int> b) => "";\n',
        'c.dart': 'final class Glob {}\n',
        'd.dart': 'String slugify(String s) => s;\n',
      }),
    );
    final messages = run(root).map((v) => v.message).join('\n');
    expect(run(root), hasLength(4), reason: messages);
    for (final name in [
      'WebworkCancellationToken',
      'webworkSha256Hex',
      'Glob',
      'slugify',
    ]) {
      expect(messages, contains('declares $name'));
    }
  });

  test('WONECMPS4-S5: no utilities in tom_basics, or no Webwork library, is a '
      'check that proved nothing', () {
    final noBasics = fixture({
      'app/tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
      'app/tom_webwork_core/lib/a.dart': 'int a() => 1;\n',
    });
    expect(run(noBasics).single.message, contains('only 0 name(s)'));
    final noWebwork = fixture({'$sharedUtilitiesHome/all.dart': basics});
    expect(run(noWebwork).single.message, contains('proved nothing'));
  });
}
