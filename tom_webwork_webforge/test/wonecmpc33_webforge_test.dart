/// wonecmpc33 — Webforge (D37 §1.2): Tom Forge with all of its functionality
/// and the Webwork full-screen application, from one launcher.
///
/// - **Composition.** The extensions the launcher is given compose with Forge's
///   suite: the tom_forge application first, then the Webwork application the
///   module adds, both in Forge's application switcher, with Forge's own
///   modules and the Webwork module registered. (On Forge's in-memory shell:
///   over a local folder Forge starts a PTY terminal and the platform
///   keychain, which a widget test cannot load; the release build is started
///   by hand.)
/// - **Both applications show.** The tom_forge application is the panel
///   layout; activating the Webwork application fills the content area with
///   Webwork's own shell.
/// - **The command line's documents** open through Forge's own open path into
///   the session's state, in this application's own settings directory, with
///   every desktop storage tier and the D3 §3 cache under that directory.
/// - **Forge's Dart editor** reads the summaries `tom_forge_suite` carries.
/// - **The launch** is read the way `main` reads it.
///
/// **Deadline.** The settings container runs a key derivation (seam
/// TEST-DEADLINE).
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tom_core_storage/git.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_forge_suite/forge_suite.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_test_support/roots.dart';
import 'package:tom_webwork_webforge/webforge.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_file_drop/tom_webwork_file_drop.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = 'e0500000-0000-4000-8000-000000000331';

void main() {
  late Directory scratch, workspace, data;
  late String zip;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    scratch = tomWorkspaceZtmp().createTempSync('wonecmpc33-webforge-');
    // Host separators: the session keys a document opened through Forge by
    // its file path on this host (Uri.file), `\` on Windows.
    workspace = Directory('${scratch.path}${Platform.pathSeparator}workspace')
      ..createSync();
    data = Directory('${scratch.path}/app-support')..createSync();
    zip = '${workspace.path}${Platform.pathSeparator}handbook.webwork.zip';
    final app = webworkForgeDefaultApp(WebworkForgeHosting.fresh());
    await app.lifecycle.save(
      WebworkOpenDocument(
        locator: zip,
        document: WebworkDocument.of(
          rootId: _idRoot,
          sections: [
            WebworkSection(
              id: _idRoot,
              headline: 'Handbook',
              type: WebworkBodyKind.container,
            ),
          ],
        ),
      ),
    );
    app.dispose();
  });

  tearDownAll(() {
    if (scratch.existsSync()) scratch.deleteSync(recursive: true);
  });

  testWidgets(
    'WONECMPC33-1: Forge composes with the tom_forge application and the '
    'Webwork application, and a document opened through Forge opens in the '
    'session [1104]',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // The suite the launcher composes, on Forge's in-memory shell: over a
      // local folder Forge starts a PTY terminal and the platform keychain,
      // which a widget test cannot load (the release build runs those).
      final navigatorKey = GlobalKey<NavigatorState>();
      final shell = DefaultShellApi.withDefaults(
        fileSystemSeed: const {'/README.md': '# Workspace\n'},
        appName: webforgeAppName,
        navigatorKey: navigatorKey,
      );
      final suite = await composeForgeSuite(
        shell: shell,
        workspaceRoot: '/',
        navigatorKey: navigatorKey,
        extensions: webforgeExtensions(
          dataDirectory: data.path,
          secrets: TomInMemorySecretStore(),
          // No AI: probing the transports is a port scan.
          aiTransports: (_) =>
              (_) => const [],
        ),
        dartSummaryAssets: forgeSuiteDartSummaries,
        restoreApplications: false,
        // LibreOffice detection starts short processes with timeouts, which
        // would stay pending on the test's clock: this suite's office module
        // answers without one.
        officeLokModule: ForgeOfficeLokModule(
          detect: (_) async =>
              const LibreOfficeInstallation(state: LibreOfficeState.missing),
          libreOfficePath: () => '',
          cleanUpHelpers: () async {},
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
      webforgeOpen(suite, zip);
      var settled = false;
      unawaited(webwork.settingsLoaded.then((_) => settled = true));
      for (
        var i = 0;
        i < 300 &&
            (!settled ||
                webwork.app == null ||
                webwork.app!.workspace.openDocuments.isEmpty);
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(shell.applications.all.map((a) => a.id), [
        forgeApplicationId,
        webworkApplicationId,
      ]);
      expect(
        shell.modules.allModules,
        containsAll(<ForgeModule>[
          suite.shellModule,
          suite.appModule,
          suite.questsModule,
          webwork,
        ]),
      );
      // Forge's quest applications come with Forge (qim_none-4, tom_forge
      // quest): their factory is registered, so the quest applications open at
      // the last exit come back, and the Open Quest picker is there.
      expect(shell.applications.hasFactory(questApplicationKind), isTrue);
      // The TomSpecs editor is offered for spec documents (qim_none-9).
      expect(
        suite.fileEditorsModule.alternatives.map((a) => a.id),
        contains(webforgeTomSpecsEditorId),
      );
      expect(shell.isActionEnabled(forgeOpenQuestActionId), isTrue);
      expect(find.byType(ForgeShellScaffold), findsOneWidget);
      expect(shell.applications.active?.id, forgeApplicationId);
      expect(
        (shell.layout as DefaultLayoutController).dartSummaryAssets.sdkSummary,
        'packages/tom_forge_suite/assets/summaries/sdk_summary.sum',
      );

      // The command line's document, in the session state.
      expect(webwork.app!.workspace.openDocuments.keys, [zip]);
      // D3 §5: every desktop tier, the cache beside the settings container.
      final backends = webwork.storageBackends!;
      expect(backends, hasLength(3));
      expect(backends[0], isA<TomLocalFileSystemStorage>());
      expect(backends[1], isA<TomGitHubStorage>());
      expect(backends[2], isA<TomGitStorage>());
      expect(
        webwork.cache!.controller.location,
        '${data.path}/${WebworkDeviceCache.directoryName}',
      );
      // Webwork's settings, in this application's directory.
      expect(webwork.settings, isNotNull);
      expect(
        File('${data.path}/$webworkSettingsFileName').existsSync(),
        isTrue,
      );

      shell.applications.activate(webworkApplicationId);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-application')), findsOneWidget);
      expect(find.byType(WebworkShell), findsOneWidget);
      // D37 as amended (06_woneb11): one command stack — Webwork's icon bar,
      // Forge's title bar without its action cluster — and one status row,
      // Forge's, with Webwork's fields as the application's item.
      expect(find.byType(ForgeActionBar), findsOneWidget);
      expect(find.byType(ForgeStatusBarWidget), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('webwork-application')),
          matching: find.byType(ForgeStatusBar),
        ),
        findsNothing,
      );
      expect(find.byKey(webworkApplicationStatusKey), findsOneWidget);
      // The frame's commands are Forge's while Webwork is shown.
      expect(
        shell.actionRegistry.getAction('webwork.toggleLeftPanel'),
        isNotNull,
      );

      // D2 §2.5: Webforge takes dropped files (05a_woneb16). The module's state
      // carries tom_webwork_file_drop's target — the drop itself needs the
      // platform, which a widget test has not, so the files are handed on the
      // shell's path a drop takes: each becomes a section of its MIME type.
      final app = webwork.app!;
      expect(identical(app.fileDrop, webworkFileDrop), isTrue);
      final open = app.workspace.openDocuments[zip]!.document;
      final added = runWebworkAddFiles(
        tester.element(find.byType(WebworkShell)),
        document: open,
        section: open.sections[_idRoot]!,
        files: [
          WebworkDroppedFile(name: 'scan.pdf', bytes: utf8.encode('%PDF-1.7')),
        ],
        host: app,
      );
      await tester.pump();
      expect(added.single.typeName, 'application/pdf');
      expect(
        open.sections[_idRoot]!.children.last.ref.sectionId,
        added.single.id,
      );
      await tester.pumpAndSettle();

      shell.applications.activate(forgeApplicationId);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-application')), findsNothing);
      expect(find.byKey(webworkApplicationStatusKey), findsNothing);
      expect(shell.actionRegistry.getAction('webwork.toggleLeftPanel'), isNull);

      // The scaffold disposes the shell it renders, deactivating the modules.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  group('WONECMPC33-2 the launch', () {
    // Absolute paths of this host: the launch makes every path absolute here.
    final separator = Platform.pathSeparator;
    final w = tomWorkspaceZtmp().path;
    final notes = '$w${separator}notes';
    final document = '$notes${separator}a.webwork.zip';

    test('a folder named by --workspace, the rest files to open', () {
      final launch = WebforgeLaunch.parse([
        '--workspace=$notes',
        document,
        '-v',
      ]);
      expect(launch.workspace!.path, notes);
      expect(launch.documents, [document]);
      expect(WebforgeLaunch.parse(['--workspace', w]).workspace!.path, w);
    });

    test('files without a folder open in the first file\'s folder', () {
      final launch = WebforgeLaunch.parse([document]);
      expect(launch.workspace!.path, notes);
    });

    test('a path written with / is one of this host', () {
      final launch = WebforgeLaunch.parse(['$w/notes/a.webwork.zip']);
      expect(launch.documents, [document]);
      expect(launch.workspace!.path, notes);
    }, testOn: 'windows');

    test('nothing shows the welcome page', () {
      final launch = WebforgeLaunch.parse(const []);
      expect(launch.workspace, isNull);
      expect(launch.documents, isEmpty);
    });
  });

  test('WONECMPC33-3: main reads the device file once and hands it to the '
      'settings container, and chooses the formula backend [1104]', () {
    final root = '${tomFindRepositoryRoot().path}/tom_webwork_webforge';
    final main = File('$root/lib/main.dart').readAsStringSync();
    expect(main, contains('getApplicationSupportDirectory()'));
    expect(main, contains('device: device'));
    expect(main, contains('selectWebworkFormulaBackend(device)'));
    expect(main, contains('openWebworkAuditLog(data.path)'));
    expect(main, contains('openWebworkDartScriptEditor('));
  });
}
