/// woneqrb8 — what a launch hands the root: `--open <locator>` and a session
/// GitHub token in the environment.
///
/// The parsing is pure and tested as such; the open is tested through the
/// real composition root, because the thing that matters is its *place* in
/// the start — after the restore, through the lifecycle, into the remembered
/// layout — and only the root has that order.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_app/src/launch_arguments.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  group('woneqrb8 launch arguments', () {
    test('WONEQRB8-2: --open names locators, in order and once each, and '
        'leaves every other argument alone [1005]', () {
      expect(
        webworkLaunchLocators([
          '-psn_0_12345',
          '--open',
          '/docs/a.webwork',
          '--enable-dart-profiling',
          '--open=github:o/r@main/b.webwork',
          '--open',
          '/docs/a.webwork',
          '--open=',
          '--open',
        ]),
        ['/docs/a.webwork', 'github:o/r@main/b.webwork'],
      );
      expect(webworkLaunchLocators(const []), isEmpty);
    });

    test('WONEQRB8-3: the session token comes from WEBWORK_GITHUB_TOKEN and '
        'nothing else; an empty value is no token [1005]', () {
      final tokens = webworkSessionTokens({
        'HOME': '/Users/ada',
        webworkGitHubSessionTokenEnvVar: 'ghp_session',
      });
      expect(tokens, hasLength(1));
      expect(tokens.single.host, 'github.com');
      expect(tokens.single.secret, 'ghp_session');
      expect(tokens.single.toString(), isNot(contains('ghp_session')));
      expect(
        webworkSessionTokens({webworkGitHubSessionTokenEnvVar: ''}),
        isEmpty,
      );
      expect(webworkSessionTokens({'GITHUB_TOKEN': 'ghp_other'}), isEmpty);
    });
  });

  group('woneqrb8 open on launch', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('webwork-launch-'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<String> bundle(String name, String headline) async {
      final locator = '${dir.path}/$name.webwork';
      final store = WebworkDocumentStore(
        backends: const [TomLocalFileSystemStorage()],
      );
      await store.create(
        locator,
        WebworkDocument.of(
          rootId: _rootId,
          sections: [
            WebworkSection(
              id: _rootId,
              headline: headline,
              type: WebworkBodyKind.container,
            ),
          ],
        ),
      );
      store.close();
      return locator;
    }

    List<Map<String, Object?>> logged(String operation) => [
      for (final line in File('${dir.path}/logs/webwork.log').readAsLinesSync())
        if (line.contains('"operation":"$operation"'))
          jsonDecode(line) as Map<String, Object?>,
    ];

    testWidgets('WONEQRB8-4: a document named by --open is open after the '
        'start, logged as launch.open, and written into the remembered '
        'layout so the next start restores it [1005]', (tester) async {
      final locator = await bundle('launched', 'Launched at start');

      await tester.pumpWidget(
        WebworkApp(
          auditLog: AgentMemoryAuditLog(),
          aiTransports: (_) => const [],
          secrets: TomInMemorySecretStore(),
          dataDirectory: dir.path,
          openOnLaunch: [locator],
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Open or create a document to begin.'),
        findsNothing,
        reason: 'the welcome pane gives way to the opened document',
      );
      expect(find.text('Launched at start'), findsWidgets);
      expect(logged('launch.open').map((e) => e['locator']), [locator]);
      expect(logged('launch.open.failed'), isEmpty);

      // The area layout keeps the open documents as the Documents area's
      // state in the device file, which is what makes the next start —
      // without the argument — reopen it (D4 §2.7).
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final device = TomDeviceSettings(
        locator: '${dir.path}/${WebworkDeviceKeys.fileName}',
        storage: const TomLocalFileSystemStorage(),
      );
      await device.load();
      final areas = device.workspaceLayout?['areas'] as Map?;
      final documents = (areas?['documents'] as Map?)?['state'] as Map?;
      expect(documents?['documents'], contains(locator));
    });

    testWidgets('WONEQRB8-5: a locator that does not open is reported and '
        'skipped; the start completes without it [1005]', (tester) async {
      final good = await bundle('good', 'The one that opens');
      final missing = '${dir.path}/missing.webwork';

      await tester.pumpWidget(
        WebworkApp(
          auditLog: AgentMemoryAuditLog(),
          aiTransports: (_) => const [],
          secrets: TomInMemorySecretStore(),
          dataDirectory: dir.path,
          openOnLaunch: [missing, good],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('The one that opens'), findsWidgets);
      expect(logged('launch.open').map((e) => e['locator']), [good]);
      final failed = logged('launch.open.failed');
      expect(failed.map((e) => e['locator']), [missing]);
      expect(failed.single['level'], 'warn');
    });
  });
}

/// Section ids are UUIDs (D1 §5); the codec names a part after one.
const _rootId = '8d1f6c2e-0b5a-4a7e-9c3d-2f1e4b6a8c0d';
