/// wonetestb14 — a key given to the standalone transport is the only
/// credential the server child can use.
///
/// The environment map is asserted in `woneqrb8_child_environment_test.dart`;
/// here the transport is run against a fixture that reports what it actually
/// received, so the per-child configuration directory is seen from the far
/// side of the spawn: created empty under the root the transport was given,
/// handed to the child, and removed when the transport closes.
///
/// The live counterpart — an invalid explicit key yields "no model" on a
/// machine logged in to Claude Code — is WONEPRPD111-P1 in
/// `woneprp8_anthropic_live_test.dart`.
// Spawns a child: the harness bound is three times the startup bound, as
// `support/spawn_timings.dart` requires.
@Timeout(Duration(seconds: 90))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart' show webworkNodeAt;

import 'support/credential_ai_server.dart' show credentialReportPrefix;
import 'support/spawn_timings.dart';
import 'support/stand_in.dart';

Future<Map<String, Object?>> _connectAndReport(
  StandaloneNodeAiTransport transport,
  List<String> reported,
) async {
  await transport.connect();
  final line = reported.firstWhere(
    (l) => l.startsWith(credentialReportPrefix),
    orElse: () => '',
  );
  expect(line, isNotEmpty, reason: 'the fixture reported nothing');
  return jsonDecode(line.substring(credentialReportPrefix.length))
      as Map<String, Object?>;
}

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('wonetestb14-');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('WONETESTB14-3: a child started with a key gets a fresh, empty '
      'configuration directory under the given root, and only that key '
      '[1013]', () async {
    final reported = <String>[];
    final transport = StandaloneNodeAiTransport(
      node: webworkNodeAt(standInExecutable),
      serverScript: 'test/support/credential_ai_server.dart',
      apiKey: 'sk-ant-test-wonetestb14',
      credentialIsolationRoot: root.path,
      startupTimeout: spawnStartupTimeout,
      onStderr: reported.add,
    );
    addTearDown(transport.close);
    final report = await _connectAndReport(transport, reported);

    final configDir = report['configDir'] as String?;
    expect(configDir, isNotNull);
    expect(Directory(configDir!).parent.path, root.path);
    expect(report['configDirEmpty'], isTrue);
    expect(report['names'], ['ANTHROPIC_API_KEY', 'CLAUDE_CONFIG_DIR']);

    await transport.close();
    expect(Directory(configDir).existsSync(), isFalse,
        reason: 'the directory is the child\'s and goes with it');
  });

  test('WONETESTB14-4: two children never share a configuration directory '
      '[1013]', () async {
    final dirs = <String>[];
    for (var i = 0; i < 2; i++) {
      final reported = <String>[];
      final transport = StandaloneNodeAiTransport(
        node: webworkNodeAt(standInExecutable),
        serverScript: 'test/support/credential_ai_server.dart',
        apiKey: 'sk-ant-test-wonetestb14',
        credentialIsolationRoot: root.path,
        startupTimeout: spawnStartupTimeout,
        onStderr: reported.add,
      );
      addTearDown(transport.close);
      dirs.add((await _connectAndReport(transport, reported))['configDir']!
          as String);
    }
    expect(dirs.toSet(), hasLength(2));
  });

  test('WONETESTB14-5: with no key no configuration directory is made and '
      'the parent\'s is kept [1013]', () async {
    final reported = <String>[];
    final transport = StandaloneNodeAiTransport(
      node: webworkNodeAt(standInExecutable),
      serverScript: 'test/support/credential_ai_server.dart',
      credentialIsolationRoot: root.path,
      startupTimeout: spawnStartupTimeout,
      onStderr: reported.add,
    );
    addTearDown(transport.close);
    final report = await _connectAndReport(transport, reported);
    expect(report['configDir'], Platform.environment['CLAUDE_CONFIG_DIR']);
    expect(root.listSync(), isEmpty);
  });

  test('WONETESTB14-6: an app keeps its configuration directories beside '
      'the installed server [1013]', () {
    final sep = Platform.pathSeparator;
    expect(
      StandaloneNodeAiTransport.credentialIsolationRootFor('${sep}data'),
      '${sep}data${sep}ai${sep}isolated-config',
    );
  });
}
