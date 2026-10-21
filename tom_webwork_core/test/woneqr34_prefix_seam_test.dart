/// woneqr34 item 7 — every public name core exports carries the `Webwork`
/// prefix (D2 §1.1, §1.2), and the PREFIX seam notices when one does not.
///
/// Following woneprpb16's rule, the seam is exercised twice: against the real
/// tree, where it holds, and against a synthetic core built to cross it.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);

  // Per the workspace rule, scratch trees go to <ws-root>/ztmp.
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'woneqr34_prefix'));
  var counter = 0;

  /// A synthetic `app_webwork` whose core has all five entry points; the
  /// default one exports [exported] from `lib/src/api.dart` through
  /// [exportLine].
  String fixture(String exported,
      {String exportLine = "export 'src/api.dart';"}) {
    final root = p.join(scratch.path, 'f${counter++}');
    final dir = Directory(root);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    void write(String path, String text) =>
        File(p.join(root, 'tom_webwork_core', path))
          ..createSync(recursive: true)
          ..writeAsStringSync(text);
    write('pubspec.yaml', 'name: tom_webwork_core\n');
    for (final entryPoint in prefixedEntryPoints) {
      write(entryPoint, '');
    }
    write('lib/tom_webwork_core.dart',
        "$exportLine\nexport 'package:kdbx/kdbx.dart';\n");
    write('lib/src/api.dart', exported);
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    return root;
  }

  /// The findings about names, without the unused-exemption reports a
  /// fixture that declares few of the exempt names necessarily produces.
  List<String> nameFindings(String root) => [
        for (final v in auditPublicPrefix(root))
          if (!v.message.contains('the exemption for')) v.message,
      ];

  group('woneqr34 item 7 — the Webwork prefix', () {
    test(
        'WONEQR34-R1: an unprefixed exported class and function are each a '
        'finding under PREFIX [1002]', () {
      final root = fixture('''
class WebworkThing {}
class PlainMedium {}
void webworkDo() {}
String plainHelper(String s) => s;
class _Private {}
''');
      final violations = auditPublicPrefix(root)
          .where((v) => v.message.contains(' exports the '))
          .toList();
      expect(violations.map((v) => v.seam).toSet(), {'PREFIX'});
      expect(violations, hasLength(2));
      expect(violations[0].message, contains('class PlainMedium'));
      expect(violations[0].message, contains('`Webwork`'));
      expect(violations[1].message, contains('function plainHelper'));
      expect(violations[1].message, contains('`webwork`'));
    });

    test(
        'WONEQR34-R2: an exempt name, a hidden name and a name another '
        'package exports are not findings [1002]', () {
      final root = fixture(
        '''
enum ScriptProfile { full, agent }
class ScriptRunRecord {}
class ScriptProfiles {}
class Hidden {}
''',
        exportLine: "export 'src/api.dart' hide Hidden;",
      );
      // An exemption is exact: `ScriptProfiles` is not `ScriptProfile`.
      expect(nameFindings(root), hasLength(1));
      expect(nameFindings(root).single, contains('class ScriptProfiles'));
    });

    test(
        'WONEQR34-R3: a walk that finds no declaration fails rather than '
        'passing empty [1002]', () {
      final root = fixture('');
      final found = auditPublicPrefix(root);
      expect(found.single.seam, 'PREFIX');
      expect(found.single.message, contains('proved nothing'));
    });

    test(
        'WONEQR34-R4: an exemption that matches nothing is reported, so the '
        'list cannot outlive what it exempts [1002]', () {
      final root = fixture('class WebworkThing {}\n');
      final stale = auditPublicPrefix(root)
          .where((v) => v.message.contains('the exemption for ScriptRunStatus'));
      expect(stale, hasLength(1));
    });

    test('WONEQR34-R5: the real tree holds, and the aggregate runs the seam '
        '[1002]', () {
      expect(auditPublicPrefix(webworkRoot).map((v) => v.message), isEmpty);
      final root = fixture('class Unprefixed {}\n');
      final seams = auditAllSeams(webworkRoot: root, workspaceRoot: root)
          .where((v) => v.seam == 'PREFIX');
      expect(seams.map((v) => v.message).join('\n'),
          contains('class Unprefixed'));
    });
  });
}
