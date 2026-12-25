/// wonetesta13 — golden shots of the D36 §9 editors in the real desktop
/// root: a text file, a `.env` file as its table and as its masked raw view
/// (values hidden — the switch is off on every open, and no golden is taken
/// with it on), and a YAML file as its tree beside its source with a schema
/// finding.
///
/// The root folder is a fixture written at a fixed path under `testlog/` and
/// removed when each case ends. Every case asserts what it shows before it
/// compares pixels. Run with the other goldens: `flutter test --tags golden
/// test/goldens`.
@Tags(['golden'])
@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_yaml_editor/tom_yaml_editor.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_ui_testing/tom_ui_testing.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';
import 'package:tom_core_agentic/agent_sdk.dart';

import '../ui_flows/support/ui_flow.dart' show FakeAiTransport, settle;
import 'support/golden_harness.dart';

/// Relative to the package, so no shot names this machine (wonetestb20/b21).
final String _testlog = 'testlog';
final Directory _data = Directory('$_testlog/editors_goldens_data');
final Directory _root = Directory('$_testlog/editors_goldens_root/notes');

final GlobalKey _boundary = GlobalKey();

const Map<String, String> _files = {
  'garden/water.sh': '''#!/usr/bin/env bash
# Water the beds in turn.
set -euo pipefail

for bed in south north herbs; do
  echo "watering \$bed"
  sleep 20
done
''',
  'garden/service.env': '''# Database
DB_HOST=db.garden.local
DB_PASSWORD="correct horse battery"  # rotated monthly
# DB_OLD_PASSWORD=tr0ub4dor

# Mail
export MAIL_TOKEN=xoxb-not-a-real-token
MAIL_FROM=garden@example.org
''',
  'garden/service.yaml': '''# yaml-language-server: \$schema=service.schema.json
name: garden
port: eighty
beds:
  - name: south
    size: 4
  - name: north
    size: 3
watering:
  mornings: true
  minutes: 20
''',
  'garden/service.schema.json': '''{
  "type": "object",
  "required": ["name"],
  "properties": {
    "name": {"type": "string"},
    "port": {"type": "integer"}
  }
}''',
};

void _writeTree() {
  final parent = _root.parent;
  if (parent.existsSync()) parent.deleteSync(recursive: true);
  addTearDown(() {
    if (parent.existsSync()) parent.deleteSync(recursive: true);
  });
  for (final e in _files.entries) {
    File('${_root.path}/${e.key}')
      ..createSync(recursive: true)
      ..writeAsStringSync(e.value);
  }
}

Future<void> _real(WidgetTester tester, [Future<void> Function()? work]) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() async {
      if (i == 0) await work?.call();
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await settle(tester);
  }
}

Future<WebworkAppState> _boot(
  WidgetTester tester, {
  required String path,
  Brightness brightness = Brightness.light,
}) async {
  _writeTree();
  if (_data.existsSync()) _data.deleteSync(recursive: true);
  _data.createSync(recursive: true);
  tester.view.physicalSize = goldenDesktopSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: WebworkApp(
        dataDirectory: _data.path,
        auditLog: AgentMemoryAuditLog(),
        secrets: TomInMemorySecretStore(),
        // The stand-in transport's state is the test's, so its sessions run here.
        aiSessions: AgentSdkSessionManager(
          hosting: AgentSdkSessionHosting.inProcess,
        ),
        aiTransports: (_) => [FakeAiTransport()],
      ),
    ),
  );
  await _real(tester);
  final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
  final browser = (app.workspaceHost! as WebworkLocalWorkspaceHost).browser;
  // The root's path is shown from the package root, the same everywhere.
  browser.home = tomGoldenHome;
  await _real(tester, () => browser.addRoot(_root.path));
  browser.toggle('garden');
  await tester.tap(find.byKey(TomAreaLayout.leftTabKey(WebworkAreaIds.workspaceTab)));
  app.workspace.openFile(root: _root.path, path: path);
  await _real(tester);
  return app;
}

Future<void> _shot(WidgetTester tester, String name) async {
  await settle(tester);
  expect(tester.takeException(), isNull);
  await expectTomGolden(
    tester,
    find.byKey(_boundary),
    'macos/editors_$name.png',
  );
}

void _case(
  String id,
  String description,
  Future<void> Function(WidgetTester) body,
) => testWidgets('$id: $description [1012]', (tester) async {
  if (tomGoldenSkipReason case final reason?) {
    markTestSkipped(reason);
    return;
  }
  await body(tester);
}, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

/// The secrets of `service.env`, which no shot may show.
const List<String> _secrets = [
  'db.garden.local',
  'correct horse',
  'tr0ub4dor',
  'xoxb-',
  'garden@example.org',
];

void _noSecretOnScreen(WidgetTester tester) {
  final shown = [
    for (final t in tester.widgetList<Text>(find.byType(Text)))
      t.data ?? t.textSpan?.toPlainText() ?? '',
    for (final e in tester.widgetList<EditableText>(find.byType(EditableText)))
      e.controller.text,
  ].join('\n');
  for (final s in _secrets) {
    expect(shown, isNot(contains(s)), reason: 'a value in clear: $s');
  }
}

/// The [T] at or below [finder]: a key on a Tom component names the
/// component, the Flutter widget it draws is below it.
T _under<T extends Widget>(WidgetTester tester, Finder finder) =>
    tester.widget<T>(
      find
          .descendant(
            of: finder,
            matching: find.byWidgetPredicate((w) => w is T),
            matchRoot: true,
          )
          .first,
    );

void main() {
  setUpAll(() async {
    await loadTomGoldenFonts();
    useTomTestlogComparator(
      'test/goldens/wonetesta13_editors_goldens_test.dart',
    );
  });

  _case(
    'WONETESTA13-G1',
    'a shell script in the text editor: line numbers, '
        'its encoding and line endings named',
    (tester) async {
      await _boot(tester, path: 'garden/water.sh');
      expect(find.byKey(const Key('tom-text-editor')), findsOneWidget);
      expect(find.byKey(const Key('tom-text-gutter')), findsOneWidget);
      await _shot(tester, 'text');
    },
  );

  _case(
    'WONETESTA13-G2',
    'a .env file as its table: sections as headings, a '
        'commented-out entry told apart, every value hidden',
    (tester) async {
      await _boot(tester, path: 'garden/service.env');
      expect(find.byKey(const Key('tom-env-table')), findsOneWidget);
      expect(
        _under<Switch>(
          tester,
          find.byKey(const Key('tom-env-show-values')),
        ).value,
        isFalse,
      );
      _noSecretOnScreen(tester);
      await _shot(tester, 'env_table');
    },
  );

  _case(
    'WONETESTA13-G3',
    'the same .env file raw: masked and read-only while '
        'values are hidden',
    (tester) async {
      await _boot(tester, path: 'garden/service.env');
      await tester.tap(find.text('Raw'));
      await _real(tester);
      expect(find.byKey(const Key('tom-text-source')), findsOneWidget);
      _noSecretOnScreen(tester);
      await _shot(tester, 'env_raw_masked');
    },
  );

  _case('WONETESTA13-G4', 'a YAML file in Forge\'s YAML editor', (
    tester,
  ) async {
    await _boot(tester, path: 'garden/service.yaml');
    expect(find.byKey(const Key('webwork-yaml-editor')), findsOneWidget);
    expect(find.byType(YamlSchemaEditor), findsOneWidget);
    await _shot(tester, 'yaml');
  });
}
