/// woneqrb9 — the Forge host over a secret store that cannot be asked.
///
/// The hosted equivalent of the standalone root's case: the module's
/// container opens on `activate`, and a keychain that is locked or denied
/// used to be logged as a container that would not open, with no way back
/// short of a relaunch. Now the module activates, says once through Forge's
/// notifications that the secret store could not be reached, every hosted
/// state's Settings panel — the module's config panel — leads with the state
/// and a "Try again", and a retry over a store that has come back makes the
/// container writable for every open document.
///
/// **Deadline.** Each container open runs a KDBX key derivation.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = 'e0b90000-0000-4000-8000-000000000001';
const _idText = 'e0b90000-0000-4000-8000-000000000002';

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: _idRoot, sections: [
    WebworkSection(
      id: _idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [WebworkChild(ref: WebworkRef(sectionId: _idText))],
    ),
  ]);
  d.attachSection(WebworkSection(
    id: _idText,
    headline: 'Chapter one',
    type: WebworkSectionType.text,
  ));
  return d;
}

/// A keychain the user can lock and unlock between calls.
class _LockableSecretStore implements TomSecretStore {
  bool locked = true;
  final entries = <String, String>{};

  void _check() {
    if (locked) {
      throw PlatformException(
          code: 'errSecInteractionNotAllowed',
          message: 'User interaction is not allowed.');
    }
  }

  @override
  Future<String?> read(String handle) async {
    _check();
    return entries[handle];
  }

  @override
  Future<void> write(String handle, String secret) async {
    _check();
    entries[handle] = secret;
  }

  @override
  Future<void> delete(String handle) async {
    _check();
    entries.remove(handle);
  }
}

/// A Forge shell with [module] registered and activated.
DefaultShellApi _host(WebworkForgeModule module) {
  final shell = DefaultShellApi.withDefaults(
    fileSystemSeed: const {},
    appName: 'forge',
    navigatorKey: GlobalKey<NavigatorState>(),
  );
  (shell.modules as DefaultModuleRegistry).register(module);
  module.activate(shell);
  return shell;
}

List<String> _warnings(DefaultShellApi shell) => [
      for (final item
          in (shell.notifications as DefaultNotificationManager).history.value)
        if (item.severity == NotificationSeverity.warning) item.message,
    ];

void main() {
  late Directory dir;
  late String bundle;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = Directory.systemTemp.createTempSync('woneqrb9-forge-');
    Directory('${dir.path}/docs').createSync();
    bundle = '${dir.path}/docs/handbook.webwork';
    final hosting = WebworkForgeHosting.fresh();
    final app = webworkForgeDefaultApp(hosting);
    await app.lifecycle.save(
      WebworkOpenDocument(locator: bundle, document: _doc()),
    );
    app.dispose();
  });

  tearDownAll(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('WONEQRB9-13: a locked keychain activates the module, is said once '
      'through Forge\'s notifications, and every hosted state carries the '
      'state with a "Try again" [1005]', () async {
    final device = Directory('${dir.path}/device-13')..createSync();
    final secrets = _LockableSecretStore();
    final module = WebworkForgeModule(
      openSettings: webworkForgeDeviceSettings(
        directory: device.path,
        secrets: secrets,
      ),
      settingsLocation:
          '${device.path}/${WebworkSettingsContainer.fileName}',
    );
    final shell = _host(module);
    addTearDown(module.deactivate);
    await module.settingsLoaded;

    expect(module.settings, isNotNull,
        reason: 'the container object exists; its key does not');
    expect(module.settings!.storageState,
        WebworkSettingsStorageState.keyUnavailable);
    final said = _warnings(shell);
    expect(said, hasLength(1));
    expect(said.single, contains('secret store'));
    expect(said.single, contains('documents are unaffected'));

    final editor = await module.openDocument(bundle);
    expect(editor, isNotNull);
    final status = editor!.app.settingsStorage!;
    expect(status.state, WebworkSettingsStorageState.keyUnavailable);
    expect(status.canRetry, isTrue);
    expect(status.canStartFresh, isFalse);
    // An edit applies and is reported unsaved, as without a container.
    expect(
      await editor.app.preferences.apply(
          const WebworkRoamingPreferences(themeMode: WebworkThemeMode.dark)),
      isFalse,
    );

    // Still locked: the same episode, nothing new said.
    expect(await status.retry(), WebworkSettingsStorageState.keyUnavailable);
    expect(_warnings(shell), hasLength(1));
  });

  test('WONEQRB9-14: "Try again" after unlocking makes the container '
      'writable for the open document, and the next session reads what it '
      'then saved [1005]', () async {
    final device = Directory('${dir.path}/device-14')..createSync();
    final secrets = _LockableSecretStore();
    WebworkForgeModule module() => WebworkForgeModule(
          openSettings: webworkForgeDeviceSettings(
            directory: device.path,
            secrets: secrets,
          ),
        );
    final first = module();
    _host(first);
    await first.settingsLoaded;
    final app = (await first.openDocument(bundle))!.app;
    final status = app.settingsStorage!;
    expect(status.state, WebworkSettingsStorageState.keyUnavailable);

    secrets.locked = false;
    expect(await status.retry(), WebworkSettingsStorageState.writable);
    expect(secrets.entries, hasLength(1));
    const theme = WebworkRoamingPreferences(themeMode: WebworkThemeMode.dark);
    expect(await app.preferences.apply(theme), isTrue,
        reason: 'the hosted state was told about the container the retry '
            'opened');
    first.deactivate();

    final second = module();
    _host(second);
    addTearDown(second.deactivate);
    await second.settingsLoaded;
    expect(second.settings!.storageState,
        WebworkSettingsStorageState.writable);
    expect(second.settings!.preferences, theme);
  });

  testWidgets('WONEQRB9-15: the module\'s config panel — the Settings panel '
      'under a hosted state — shows the banner and its "Try again" [1005]',
      (tester) async {
    final device = Directory('${dir.path}/device-15')..createSync();
    final secrets = _LockableSecretStore();
    // Built, hosted and retried inside `runAsync`, all of it: the module's
    // `settingsLoaded` completer and the settings object's write queue belong
    // to the zone that created them, and a completion scheduled in the test
    // body's fake-async zone never runs while `runAsync` holds the test.
    // Only the panel is pumped in the test zone.
    late WebworkForgeModule module;
    final app = await tester.runAsync(() async {
      module = WebworkForgeModule(
        openSettings: webworkForgeDeviceSettings(
          directory: device.path,
          secrets: secrets,
        ),
      );
      _host(module);
      await module.settingsLoaded;
      return (await module.openDocument(bundle))!.app;
    });
    addTearDown(() => module.deactivate());

    // What `configPanels.single` builds once a Webwork editor is active.
    // Pumped by frames, never settled: the hosted state carries the
    // session's sync loop, whose timer keeps a settle from ever arriving.
    await tester.pumpWidget(MaterialApp(
      home: WebworkAppScope(
        state: app!,
        child: const Scaffold(
          body: SizedBox(
            width: 420,
            height: 900,
            child: WebworkSettingsPanel(),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(
      find.byKey(const Key('webwork-settings-storage-keyUnavailable')),
      findsOneWidget,
    );
    expect(find.textContaining('secret store'), findsOneWidget);
    expect(find.byKey(const Key('webwork-settings-retry-key')),
        findsOneWidget);

    secrets.locked = false;
    final state = await tester.runAsync(() => app.settingsStorage!.retry());
    expect(state, WebworkSettingsStorageState.writable);
    await tester.pump();
    expect(
      find.byKey(const Key('webwork-settings-storage-keyUnavailable')),
      findsNothing,
    );
    expect(app.settingsStorage!.state, WebworkSettingsStorageState.writable);
  });
}
