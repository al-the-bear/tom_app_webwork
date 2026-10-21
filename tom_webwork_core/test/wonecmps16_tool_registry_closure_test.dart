/// wonecmps16 — the D35-2R seam: Webwork constructs the D35 tool registry
/// once, in `agent_tool_set.dart`, and derives every other set from it.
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
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps16'));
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

  const home = '''
final webworkAgentTools = AgentToolRegistry<WebworkAgentToolContext>([]);
final webworkScriptAgentTools = webworkAgentTools.where((t) => true);
''';

  test('WONECMPS16-S1: the real tree holds', () {
    expect(auditToolRegistryClosure(webworkRoot), isEmpty);
  });

  test('WONECMPS16-S2: the home constructing it, and a derived set elsewhere, '
      'are allowed', () {
    final root = fixture({
      'tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
      toolRegistryHome: home,
      'tom_webwork_ui/pubspec.yaml': 'name: tom_webwork_ui\n',
      'tom_webwork_ui/lib/run.dart':
          'final narrowed = webworkAgentTools.where((t) => !t.isWrite);\n',
    });
    expect(auditToolRegistryClosure(root), isEmpty);
  });

  test('WONECMPS16-S3: a registry constructed anywhere else is reported, '
      'typed or not', () {
    final root = fixture({
      'tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
      toolRegistryHome: home,
      'tom_webwork_ui/pubspec.yaml': 'name: tom_webwork_ui\n',
      'tom_webwork_ui/lib/extra.dart':
          'final extra = AgentToolRegistry<WebworkAgentToolContext>([]);\n',
      'tom_webwork_scripts/pubspec.yaml': 'name: tom_webwork_scripts\n',
      'tom_webwork_scripts/lib/bridges.dart':
          'final mine = AgentToolRegistry([]);\n',
    });
    final violations = auditToolRegistryClosure(root);
    expect(violations.map((v) => v.seam).toSet(), {'D35-2R'});
    expect(
      violations.map((v) => v.message).join('\n'),
      allOf(contains('extra.dart'), contains('bridges.dart')),
    );
    expect(violations, hasLength(2));
  });

  test('WONECMPS16-S4: a home that constructs nothing fails rather than '
      'passing empty', () {
    final root = fixture({
      'tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
      toolRegistryHome: 'final tools = <Object>[];\n',
    });
    expect(
      auditToolRegistryClosure(root).map((v) => v.message).join(),
      contains('checks nothing'),
    );
  });
}
