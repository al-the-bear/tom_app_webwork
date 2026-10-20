/// woneqr28 — D12 §5: a hosted Webwork keeps its settings and remembered keys
/// in Webwork's own device container, and reaches the D5 §7/§8 and D9 §6.2
/// host commands.
///
/// The container is the one `tom_webwork_desktop` gives both desktop hosts;
/// the "restart" is a second module over the same directory and secret store,
/// which is what a relaunched Forge is. The output commands are driven through
/// the module's own Forge actions, against fake host capabilities that record
/// what reached them — no printer, clipboard or dialog of the machine running
/// the suite is touched.
///
/// **Deadline.** The settings container and a KDBX document each run a key
/// derivation.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = 'e0280000-0000-4000-8000-000000000001';
const _idCalendar = 'e0280000-0000-4000-8000-000000000002';
const _idText = 'e0280000-0000-4000-8000-000000000003';
const _passphrase = 'correct horse';

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: [
        const WebworkChild(ref: WebworkRef(sectionId: _idCalendar)),
        const WebworkChild(ref: WebworkRef(sectionId: _idText)),
      ],
    ),
  ]);
  final calendar = WebworkSection(
    id: _idCalendar,
    headline: 'Team calendar',
    type: WebworkSectionType.calendar,
  );
  d
    ..attachSection(calendar)
    ..attachSection(WebworkSection(
      id: _idText,
      headline: 'Chapter one',
      type: WebworkSectionType.text,
    ));
  const WebworkCalendarCodec().storeAppointmentsInSection(calendar, [
    WebworkAppointment(
      id: 'standup@example.com',
      title: 'Standup',
      start: DateTime.utc(2026, 6, 10, 9),
      end: DateTime.utc(2026, 6, 10, 10),
    ),
  ]);
  return d;
}

/// A Forge shell with [module] registered and activated.
DefaultShellApi _host(
  WebworkForgeModule module, {
  GlobalKey<NavigatorState>? navigatorKey,
}) {
  final shell = DefaultShellApi.withDefaults(
    fileSystemSeed: const {},
    appName: 'forge',
    navigatorKey: navigatorKey ?? GlobalKey<NavigatorState>(),
  );
  (shell.modules as DefaultModuleRegistry).register(module);
  module.activate(shell);
  return shell;
}

/// Waits for [condition] — a settings write the controller fires and does not
/// hand back.
Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 500 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(condition(), isTrue, reason: 'the write never reported back');
}

void main() {
  late Directory dir;
  late String bundle, kdbx;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = Directory.systemTemp.createTempSync('woneqr28');
    Directory('${dir.path}/docs').createSync();
    bundle = '${dir.path}/docs/handbook.webwork';
    kdbx = '${dir.path}/docs/vault.webwork.kdbx';
    final hosting = WebworkForgeHosting.fresh();
    await hosting.keys.registerOverride(
      kdbx,
      const TomKeyMaterial(passphrase: _passphrase),
    );
    final app = webworkForgeDefaultApp(hosting);
    for (final locator in [bundle, kdbx]) {
      await app.lifecycle.save(
        WebworkOpenDocument(locator: locator, document: _doc()),
      );
    }
    app.dispose();
  });

  tearDownAll(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  group('WONEQR28 §5 settings and keys persist', () {
    test('WONEQR28-1: a remembered key and every settings group survive a '
        'restart, in Webwork\'s container [1002]', () async {
      final device = Directory('${dir.path}/device-1')..createSync();
      final secrets = TomInMemorySecretStore();
      WebworkForgeModule module() => WebworkForgeModule(
            openSettings: webworkForgeDeviceSettings(
              directory: device.path,
              secrets: secrets,
            ),
          );

      // First session.
      final first = module();
      _host(first);
      await first.settingsLoaded;
      expect(first.settings, isNotNull);
      // What the key prompt does with "remember" ticked.
      await first.keys.registerOverride(
        kdbx,
        const TomKeyMaterial(passphrase: _passphrase),
      );
      final app = (await first.openDocument(bundle))!.app;

      const theme = WebworkRoamingPreferences(themeMode: WebworkThemeMode.dark);
      expect(
        await app.preferences.apply(theme),
        isTrue,
        reason: 'saved, not "applied, but not saved"',
      );
      final sync = WebworkSyncSettings(
        pollInterval: const Duration(minutes: 7),
      );
      app.sync.applySettings(sync);
      await _until(() => app.sync.settingsPersisted == true);
      const ai = WebworkAiSettings(hostedWorkspace: 'handbook');
      app.ai.applySettings(ai);
      await _until(() => app.ai.settingsPersisted == true);
      final ceiling = ScriptingPermissionSet.empty.withProfile(
        ScriptProfile.full,
        const WebworkScriptPermissionsNarrowing(dcliBridges: false),
      );
      app.scripts.applySettings(ceiling);
      await _until(() => app.scripts.settingsPersisted == true);
      await _until(
        () => first.settings!.locations.any(
          (l) => l.locator == '${dir.path}/docs',
        ),
      );
      first.deactivate();

      // The container is Webwork's own file, beside its device file.
      expect(
        File('${device.path}/${WebworkSettingsContainer.fileName}')
            .existsSync(),
        isTrue,
      );

      // Second session: a relaunched Forge over the same device.
      final second = module();
      _host(second);
      addTearDown(second.deactivate);
      await second.settingsLoaded;
      final vault = await second.openDocument(kdbx);
      expect(
        vault,
        isNotNull,
        reason: 'the remembered key opened the container with no prompt — '
            'there is no navigator to prompt on',
      );
      final reopened = vault!.app;
      expect(reopened.preferences.preferences, theme);
      expect(reopened.ai.settings, ai);
      expect(reopened.scripts.settings, ceiling);
      final settings = second.settings!;
      expect(settings.sync.pollInterval, sync.pollInterval);
      expect(
        settings.locations.map((l) => l.locator),
        contains('${dir.path}/docs'),
      );
    });

    test('WONEQR28-2: identity and collaboration written from a hosted '
        'annotation controller land in the same container [1002]', () async {
      final device = Directory('${dir.path}/device-2')..createSync();
      final secrets = TomInMemorySecretStore();
      final opener = webworkForgeDeviceSettings(
        directory: device.path,
        secrets: secrets,
      );
      final folder = '${dir.path}/docs';
      final first = WebworkForgeModule(
        openSettings: opener,
        // A host whose states carry an annotation controller binds its two
        // writes through the hosting, as the default state binds the others.
        createApp: (hosting) => WebworkAppState(
          workspace: WebworkWorkspaceController(),
          lifecycle: WebworkLifecycleController(
            keys: hosting.keys,
            backends: const [TomLocalFileSystemStorage()],
          ),
          keys: hosting.keys,
          annotations: WebworkAnnotationController(
            settings: WebworkCollaborationSettings(),
            createStore: (scope, backend, form) =>
                throw UnimplementedError('no folder is opened here'),
            persistSettings: hosting.persistCollaboration,
            persistIdentity: hosting.persistIdentity,
          ),
        ),
      );
      _host(first);
      await first.settingsLoaded;
      final annotations = (await first.openDocument(bundle))!.app.annotations!;
      const ada = TomIdentity(displayName: 'Ada L', authorId: 'ada');
      expect(await annotations.applyIdentity(ada), isTrue);
      expect(
        await annotations.applySettings(
          WebworkCollaborationSettings().withBackend(
            folder,
            WebworkAnnotationBackend.githubIssues,
          ),
        ),
        isTrue,
      );
      first.deactivate();

      final second = WebworkForgeModule(openSettings: opener);
      _host(second);
      addTearDown(second.deactivate);
      await second.settingsLoaded;
      expect(second.settings!.identity, ada);
      expect(
        second.settings!.collaboration.backendFor(folder),
        WebworkAnnotationBackend.githubIssues,
      );
    });

    test('WONEQR28-3: without a container an edit is applied and reported '
        'unsaved [1002]', () async {
      final module = WebworkForgeModule();
      _host(module);
      addTearDown(module.deactivate);
      await module.settingsLoaded;
      final app = (await module.openDocument(bundle))!.app;
      expect(
        await app.preferences.apply(
          const WebworkRoamingPreferences(themeMode: WebworkThemeMode.light),
        ),
        isFalse,
      );
      expect(app.preferences.preferences.themeMode, WebworkThemeMode.light);
    });
  });

  group('WONEQR28 print, copy and export', () {
    /// Opens [section] of the bundle in a hosted editor rendered on screen,
    /// with the print and clipboard capabilities recorded.
    Future<
        ({
          WebworkForgeModule module,
          DefaultShellApi shell,
          List<(String, String)> printed,
          List<(String, String)> copied,
        })> onScreen(WidgetTester tester, String section) async {
      final printed = <(String, String)>[];
      final copied = <(String, String)>[];
      final module = WebworkForgeModule(
        printHtml: (title, html) async {
          printed.add((title, html));
          return 'the fake printer';
        },
        placeOnClipboard: ({required html, required text}) async {
          copied.add((html, text));
          return TomClipboardPlacement.both;
        },
      );
      final shell = (await tester.runAsync(() async => _host(module)))!;
      addTearDown(module.deactivate);
      final editor = (await tester.runAsync(
        () => module.openDocument(bundle),
      ))!;
      expect(module.printAction.isEnabled(), isFalse, reason: 'off screen');
      editor.app.workspace.openSection(locator: bundle, sectionId: section);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Builder(builder: editor.buildMain))),
      );
      await tester.pumpAndSettle();
      return (
        module: module,
        shell: shell,
        printed: printed,
        copied: copied,
      );
    }

    testWidgets('WONEQR28-4: webwork.print reaches the host\'s print path '
        '[1002]', (tester) async {
      final h = await onScreen(tester, _idText);
      expect(h.module.printAction.isEnabled(), isTrue);
      final run = h.module.printAction.execute(const <String, Object>{});
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-print-confirm')));
      await tester.pumpAndSettle();
      await run;
      expect(h.printed, hasLength(1));
      expect(h.printed.single.$1, 'Chapter one');
      expect(h.printed.single.$2, contains('<html'));
      expect(find.byKey(const Key('webwork-print-done')), findsOneWidget);
    });

    testWidgets('WONEQR28-5: webwork.copyFormatted places both flavors through '
        'the host\'s clipboard [1002]', (tester) async {
      final h = await onScreen(tester, _idText);
      expect(h.module.copyFormattedAction.isEnabled(), isTrue);
      final run = h.module.copyFormattedAction.execute(const <String, Object>{});
      await tester.pumpAndSettle();
      await run;
      expect(h.copied, hasLength(1));
      expect(h.copied.single.$1, contains('Chapter one'));
      expect(h.copied.single.$2, contains('Chapter one'));
      expect(find.text('Copied with formatting.'), findsOneWidget);
    });

    testWidgets('WONEQR28-6: webwork.exportICalendar writes the file the '
        'shell\'s save dialog picked, through the shell\'s file system [1002]',
        (tester) async {
      final h = await onScreen(tester, _idCalendar);
      final asked = <String?>[];
      final target = Uri.file('/exports/team.ics');
      (h.shell.dialogs as DefaultDialogManager).onSaveDialog = ({
        String? title,
        Uri? defaultUri,
        List<FileFilter>? filters,
      }) async {
        asked.add(defaultUri?.path);
        return target;
      };
      expect(h.module.exportICalendarAction.isEnabled(), isTrue);
      final run =
          h.module.exportICalendarAction.execute(const <String, Object>{});
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('webwork-ical-export-scope-section')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-ical-export-confirm')));
      await tester.pumpAndSettle();
      await run;
      expect(asked.single, endsWith('.ics'));
      final ics = (await tester.runAsync(
        () => h.shell.fileSystem.read(target),
      ))!;
      expect(ics, startsWith('BEGIN:VCALENDAR'));
      expect(ics, contains('SUMMARY:Standup'));
      expect(find.byKey(const Key('webwork-ical-export-done')), findsOneWidget);
    });

    testWidgets('WONEQR28-7: a hosted state carries the Forge shell actions, '
        'so the Explorer row menu offers print and copy [1002]',
        (tester) async {
      final h = await onScreen(tester, _idText);
      final app = h.module.activeEditor.value?.app ??
          h.module.openEditors[bundle]!.app;
      expect(app.actions, isA<WebworkForgeShellActions>());
      final explorer = h.module.views.first;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WebworkAppScope(
              state: app,
              child: const WebworkExplorerPanel(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(explorer.title.value, 'Webwork Explorer');
      await tester.longPress(find.text('Chapter one').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-tree-print')), findsOneWidget);
      expect(
        find.byKey(const Key('webwork-tree-copy-formatted')),
        findsOneWidget,
      );
    });
  });
}
