/// wonecmps15 — the AGENT-SDK seam: the Agent SDK transports are declared and
/// imported only by Webwork's AI wiring and the composition roots.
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
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps15'));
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

  String pubspec(
    String name, {
    List<String> deps = const [],
    bool dev = false,
  }) {
    final buffer = StringBuffer('name: $name\n');
    if (deps.isNotEmpty) {
      buffer.writeln(dev ? 'dev_dependencies:' : 'dependencies:');
      for (final d in deps) {
        buffer.writeln('  $d:\n    path: ../../x/$d');
      }
    }
    return buffer.toString();
  }

  const sdkImport =
      "import 'package:tom_core_agent_sdk/tom_core_agent_sdk.dart';\n";

  test('WONECMPS15-S1: the real tree holds', () {
    expect(auditAgentSdkConfinement(webworkRoot), isEmpty);
  });

  test('WONECMPS15-S2: the wiring and a composition root may declare and '
      'import it; a test-only use elsewhere is allowed', () {
    final root = fixture({
      'tom_webwork_ai/pubspec.yaml': pubspec(
        'tom_webwork_ai',
        deps: [agentSdkPackage],
      ),
      'tom_webwork_ai/lib/src/wiring.dart': sdkImport,
      'tom_webwork_app/pubspec.yaml': pubspec(
        'tom_webwork_app',
        deps: [agentSdkPackage],
      ),
      'tom_webwork_app/lib/main.dart': sdkImport,
      'tom_webwork_ui/pubspec.yaml': pubspec(
        'tom_webwork_ui',
        deps: [agentSdkPackage],
        dev: true,
      ),
    });
    expect(auditAgentSdkConfinement(root), isEmpty);
  });

  test('WONECMPS15-S3: the shell declaring or importing it is reported, '
      'each as its own finding', () {
    final root = fixture({
      'tom_webwork_ai/pubspec.yaml': pubspec(
        'tom_webwork_ai',
        deps: [agentSdkPackage],
      ),
      'tom_webwork_ui/pubspec.yaml': pubspec(
        'tom_webwork_ui',
        deps: [agentSdkPackage],
      ),
      'tom_webwork_ui/lib/src/ai/ai_controller.dart': sdkImport,
    });
    final violations = auditAgentSdkConfinement(root);
    expect(violations.map((v) => v.seam).toSet(), {'AGENT-SDK'});
    expect(
      violations.map((v) => v.message).join('\n'),
      allOf(
        contains('tom_webwork_ui declares tom_core_agent_sdk'),
        contains('ai_controller.dart'),
      ),
    );
    expect(violations, hasLength(2));
  });

  test('WONECMPS15-S4: a wiring package that no longer declares it fails '
      'rather than passing empty', () {
    final root = fixture({
      'tom_webwork_ai/pubspec.yaml': pubspec('tom_webwork_ai'),
    });
    expect(
      auditAgentSdkConfinement(root).map((v) => v.message).join(),
      contains('confines nothing'),
    );
  });
}
