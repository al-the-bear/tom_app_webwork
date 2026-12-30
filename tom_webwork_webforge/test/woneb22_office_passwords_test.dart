/// 07_woneb22 — Webforge: the remembered passwords of a KDBX document's
/// protected office files reach Forge's office editor.
///
/// The suite's office module asks [ForgeSuite.officePasswords]; Webforge's
/// extension adds the Webwork session's host once its module is registered
/// (`ForgeSuiteExtension.officePasswords`). Here the suite is given its own
/// module made with the same hosts (`officeLokModule`, as a host that builds
/// its own does), on Forge's in-memory shell.
///
/// - WP-1: the office module's passwords are the suite's hosts: the Webwork
///   session's host first, Forge's Tom Secrets Manager host last;
/// - WP-2: a KDBX document's file section is named for the prompt (*Remember
///   in this document*), a password typed there is remembered in the
///   document, and the file then opens with it;
/// - WP-3: a YAML bundle's file section gets nothing.
///
/// **Deadline.** The settings container runs a key derivation (seam
/// TEST-DEADLINE).
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_forge_suite/forge_suite.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_test_support/roots.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_webforge/webforge.dart';

const _root = '22000000-0000-4000-9000-0000000c2200';
const _budget = '22000000-0000-4000-9000-0000000c2201';

WebworkDocument _open(WebworkAppState app, String locator) {
  final document = WebworkDocument(rootId: _root)
    ..attachSection(
      WebworkSection(
        id: _root,
        headline: 'Plans',
        type: WebworkBodyKind.container,
      ),
    );
  webworkAddFileSection(
    document,
    id: _budget,
    fileName: 'budget.ods',
    bytes: Uint8List.fromList([0x50, 0x4b, 3, 4]),
    parentId: _root,
  );
  document.markClean();
  app.workspace.openDocument(
    WebworkOpenDocument(locator: locator, document: document),
  );
  return document;
}

void main() {
  late Directory scratch;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    scratch = tomWorkspaceZtmp().createTempSync('woneb22-webforge-');
  });

  tearDownAll(() {
    if (scratch.existsSync()) scratch.deleteSync(recursive: true);
  });

  testWidgets('WP-1…3: the Webwork session\'s passwords reach the suite\'s '
      'office module [1228]', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    final shell = DefaultShellApi.withDefaults(
      fileSystemSeed: const {'/README.md': '# Workspace\n'},
      appName: webforgeAppName,
      navigatorKey: navigatorKey,
    );
    final hosts = ForgeOfficePasswordHosts();
    final suite = await composeForgeSuite(
      shell: shell,
      workspaceRoot: '/',
      navigatorKey: navigatorKey,
      extensions: webforgeExtensions(
        dataDirectory: scratch.path,
        secrets: TomInMemorySecretStore(),
        // No AI: probing the transports is a port scan.
        aiTransports: (_) =>
            (_) => const [],
      ),
      dartSummaryAssets: forgeSuiteDartSummaries,
      restoreApplications: false,
      officePasswords: hosts,
      // LibreOffice detection starts short processes with timeouts, which
      // would stay pending on the test's clock: this module answers without
      // one, and takes the suite's hosts as Forge's own does.
      officeLokModule: ForgeOfficeLokModule(
        detect: (_) async =>
            const LibreOfficeInstallation(state: LibreOfficeState.missing),
        libreOfficePath: () => '',
        cleanUpHelpers: () async {},
        passwords: hosts,
      ),
    );
    final webwork = webforgeWebworkModule(suite);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: ForgeShellScaffold(
          shell: shell,
          layoutController: shell.layout as DefaultLayoutController,
          systemState: shell.systemState as DefaultSystemState,
          statusBarController: shell.statusBar,
          notificationManager:
              shell.notifications as DefaultNotificationManager,
        ),
      ),
    );
    var settled = false;
    unawaited(webwork.settingsLoaded.then((_) => settled = true));
    for (var i = 0; i < 300 && (!settled || webwork.app == null); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    final app = webwork.app!;

    // WP-1
    expect(suite.officePasswords, same(hosts));
    expect(suite.officeLokModule.passwords, same(hosts));
    // Webwork's host first, Forge's Tom Secrets Manager host last.
    expect(hosts.hosts.first, same(webwork.officePasswords));
    expect(hosts.hosts, hasLength(2));
    expect(hosts.hosts.last, isA<TomSecretsOfficePasswords>());

    // WP-2
    const kdbx = '/plans.webwork.kdbx';
    final document = _open(app, kdbx);
    final uri = app.sectionFiles.uriOfSection(kdbx, _budget).toString();
    final passwords =
        suite.officeLokModule.passwords! as ForgeOfficePasswordHosts;
    final place = passwords.placeOf(uri)!;
    expect(place.headline, 'budget.ods');
    expect(place.container, 'plans.webwork.kdbx');
    expect(
      await tester.runAsync(() => passwords.passwordFor(uri, toModify: false)),
      isNull,
    );
    await tester.runAsync(
      () => passwords.remember(uri, password: 'secret', toModify: false),
    );
    expect(document.officePasswords[_budget]!.open!.reveal(), 'secret');
    expect(
      await tester.runAsync(() => passwords.passwordFor(uri, toModify: false)),
      'secret',
    );

    // WP-3
    const bundle = '/plans.webwork';
    final plain = _open(app, bundle);
    final bundleUri = app.sectionFiles.uriOfSection(bundle, _budget).toString();
    expect(passwords.placeOf(bundleUri), isNull);
    await tester.runAsync(
      () => passwords.remember(bundleUri, password: 'secret', toModify: false),
    );
    expect(plain.officePasswords.isEmpty, isTrue);
    expect(
      await tester.runAsync(
        () => passwords.passwordFor(bundleUri, toModify: false),
      ),
      isNull,
    );
  });
}
