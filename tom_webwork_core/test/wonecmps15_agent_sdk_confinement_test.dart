/// wonecmps15 — the AGENT-SDK seam: the Agent SDK library of tom_core_agentic
/// is imported only by Webwork's AI wiring and the composition roots. The
/// package also holds the agent tool framework, which any package may import.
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

  const sdkImport = "import 'package:tom_core_agentic/agent_sdk.dart';\n";

  test('WONECMPS15-S1: the real tree holds', () {
    expect(auditAgentSdkConfinement(webworkRoot), isEmpty);
  });

  test('WONECMPS15-S2: the wiring and a composition root may import it; a '
      'test-only use elsewhere is allowed', () {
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

  test('WONECMPS15-S3: the shell importing it is reported, one finding '
      'naming each importing file', () {
    final root = fixture({
      'tom_webwork_ai/pubspec.yaml': pubspec(
        'tom_webwork_ai',
        deps: [agentSdkPackage],
      ),
      'tom_webwork_ai/lib/src/wiring.dart': sdkImport,
      'tom_webwork_ui/pubspec.yaml': pubspec(
        'tom_webwork_ui',
        deps: [agentSdkPackage],
      ),
      'tom_webwork_ui/lib/src/ai/ai_controller.dart': sdkImport,
      'tom_webwork_ui/lib/src/ai/probe.dart':
          "import 'package:tom_core_agentic/agent_sdk_live_probe.dart';\n",
      'tom_webwork_ui/lib/src/ai/deep.dart':
          "import 'package:tom_core_agentic/src/agent_sdk/stall_bound.dart';\n",
    });
    final violations = auditAgentSdkConfinement(root);
    expect(violations.map((v) => v.seam).toSet(), {'AGENT-SDK'});
    expect(violations, hasLength(1));
    expect(
      violations.single.message,
      allOf(
        contains('tom_webwork_ui/lib imports the Agent SDK library'),
        contains('ai_controller.dart'),
        contains('probe.dart'),
        contains('deep.dart'),
      ),
    );
  });

  test('WONECMPS15-S3b: declaring the package and importing its agent tools '
      'is not a finding', () {
    final root = fixture({
      'tom_webwork_ai/pubspec.yaml': pubspec(
        'tom_webwork_ai',
        deps: [agentSdkPackage],
      ),
      'tom_webwork_ai/lib/src/wiring.dart': sdkImport,
      'tom_webwork_ui/pubspec.yaml': pubspec(
        'tom_webwork_ui',
        deps: [agentSdkPackage],
      ),
      'tom_webwork_ui/lib/src/ai/tools.dart':
          "import 'package:tom_core_agentic/agent_tools.dart';\n",
    });
    expect(auditAgentSdkConfinement(root), isEmpty);
  });

  test('WONECMPS15-S4: a wiring package that no longer imports it fails '
      'rather than passing empty', () {
    final root = fixture({
      'tom_webwork_ai/pubspec.yaml': pubspec(
        'tom_webwork_ai',
        deps: [agentSdkPackage],
      ),
      'tom_webwork_ai/lib/src/wiring.dart':
          "import 'package:tom_core_agentic/agent_tools.dart';\n",
    });
    expect(
      auditAgentSdkConfinement(root).map((v) => v.message).join(),
      contains('confines nothing'),
    );
  });
}
