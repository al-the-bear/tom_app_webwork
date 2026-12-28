/// 10_woneb1 — the mobile root on a device (an iPhone, an iPad, an Android
/// phone; D3 §5): run with `flutter test integration_test -d <device>`.
///
/// - MD-1: the settings key round-trips through the platform keystore: the
///   first boot mints it into the Keychain / Keystore and names its handle in
///   the device file; a second boot over the same folder opens the container
///   with it, and a setting written before is read back.
/// - MD-2: a bundle and a KDBX document in the app's documents folder are
///   created, opened, edited and saved, and the edit is there when they are
///   opened again (the KDBX one with its key).
/// - MD-3: the same on GitHub, with a token passed at build time
///   (`--dart-define=GITHUB_TEST_TOKEN=... --dart-define=TOM_LIVE=1`,
///   optionally `GITHUB_TEST_REPO=owner/repo`); skipped without one.
///
/// Every run works in folders of its own under the app's folders and removes
/// them, and its keystore entry, at the end.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_mobile/main.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _token = String.fromEnvironment('GITHUB_TEST_TOKEN');
const _live = String.fromEnvironment('TOM_LIVE');
const _repo = String.fromEnvironment(
  'GITHUB_TEST_REPO',
  defaultValue: 'al-the-bear-automated/tom_github_api_test',
);
const _passphrase = 'mobile-kdbx-key';

final _run = DateTime.now().toUtc().millisecondsSinceEpoch.toString();

/// The run's own folders under the app's support and documents folders.
late Directory _data;
late Directory _documents;

Future<WebworkAppState> _boot(
  WidgetTester tester, {
  List<TomToken> tokens = const [],
}) async {
  await tester.pumpWidget(
    WebworkMobileApp(
      key: UniqueKey(),
      dataDirectory: _data.path,
      documentsDirectory: _documents.path,
      auditLog: AgentMemoryAuditLog(),
      sessionTokens: tokens,
    ),
  );
  final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
  for (
    var i = 0;
    i < 200 &&
        app.settingsStorage?.state == WebworkSettingsStorageState.keyPending;
    i++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
  return app;
}

/// Unmounts the app, so its controllers are released before the next boot.
Future<void> _shutDown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
}

WebworkDocument _document(String title) {
  final root = 'r-$_run-${title.hashCode.abs()}';
  return WebworkDocument.of(
    rootId: root,
    sections: [
      WebworkSection(
        id: root,
        headline: title,
        type: WebworkBodyKind.container,
      ),
    ],
  );
}

/// Creates [locator], edits its headline, saves, opens it again and answers
/// the headline found.
Future<String> _createEditSaveReopen(
  WidgetTester tester,
  WebworkAppState app,
  String locator,
) async {
  final created = (await tester.runAsync(
    () => app.lifecycle.create(locator, _document('Mobile $_run')),
  ))!;
  final opened = (await tester.runAsync(() => app.lifecycle.open(locator)))!;
  expect(opened.document.rootId, created.document.rootId);
  app.workspace.openDocument(opened);
  await tester.pump();
  opened.document.updateHeadline(opened.document.rootId, 'Edited $_run');
  await tester.runAsync(() => app.lifecycle.save(opened));
  app.workspace.closeDocument(locator);
  final again = (await tester.runAsync(() => app.lifecycle.open(locator)))!;
  return again.document.sections[again.document.rootId]!.headline;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // What main() does before the first widget.
    await webworkInstallTextResources(
      'assets/resources/tom_webwork_mobile_en.json',
    );
    await webworkInstallAuthorization(
      'assets/resources/tom_webwork_mobile_auth.json',
    );
    final support = await getApplicationSupportDirectory();
    final documents = await getApplicationDocumentsDirectory();
    _data = Directory('${support.path}/it-$_run')..createSync(recursive: true);
    _documents = Directory('${documents.path}/it-$_run')
      ..createSync(recursive: true);
  });

  tearDownAll(() async {
    final device = TomDeviceSettings(
      locator: '${_data.path}/${WebworkDeviceKeys.fileName}',
      storage: const TomLocalFileSystemStorage(),
    );
    try {
      await device.load();
      final handle = device.settingsKeyHandle;
      if (handle != null) await webworkPlatformSecretStore.delete(handle);
    } on Object {
      // Nothing was minted: nothing to remove from the keystore.
    }
    if (_data.existsSync()) _data.deleteSync(recursive: true);
    if (_documents.existsSync()) _documents.deleteSync(recursive: true);
  });

  testWidgets('MD-1: the settings key round-trips through the platform '
      'keystore [1228]', (tester) async {
    final first = await _boot(tester);
    expect(
      first.settingsStorage!.state,
      WebworkSettingsStorageState.writable,
      reason: 'the key was minted into the keystore and the container written',
    );
    await tester.runAsync(
      () => first.preferences.apply(
        first.preferences.preferences.copyWith(
          themeMode: WebworkThemeMode.dark,
        ),
      ),
    );
    await _shutDown(tester);

    final device = TomDeviceSettings(
      locator: '${_data.path}/${WebworkDeviceKeys.fileName}',
      storage: const TomLocalFileSystemStorage(),
    );
    await tester.runAsync(device.load);
    final handle = device.settingsKeyHandle;
    expect(handle, isNotNull, reason: 'the device file names the key');
    final secret = await tester.runAsync(
      () => webworkPlatformSecretStore.read(handle!),
    );
    expect(secret, isNotNull, reason: 'the keystore holds the key');

    final second = await _boot(tester);
    expect(second.settingsStorage!.state, WebworkSettingsStorageState.writable);
    expect(
      second.preferences.preferences.themeMode,
      WebworkThemeMode.dark,
      reason: 'the container opened with the key from the keystore',
    );
    await _shutDown(tester);
  });

  testWidgets('MD-2: a bundle and a KDBX document in the app\'s folder open, '
      'edit and save [1228]', (tester) async {
    final app = await _boot(tester);
    final bundle = '${_documents.path}/notes.webwork.zip';
    expect(await _createEditSaveReopen(tester, app, bundle), 'Edited $_run');
    expect(File(bundle).existsSync(), isTrue);

    final kdbx = '${_documents.path}/vault.webwork.kdbx';
    await tester.runAsync(
      () => app.keys.registerOverride(
        kdbx,
        const TomKeyMaterial(passphrase: _passphrase),
        remember: false,
      ),
    );
    expect(await _createEditSaveReopen(tester, app, kdbx), 'Edited $_run');
    await _shutDown(tester);
  });

  testWidgets(
    'MD-3: a bundle and a KDBX document on GitHub open, edit and save '
    '[1228]',
    (tester) async {
      if (_token.isEmpty || _live.isEmpty) {
        markTestSkipped('no GITHUB_TEST_TOKEN and TOM_LIVE at build time');
        return;
      }
      final app = await _boot(
        tester,
        tokens: [TomToken(host: 'github.com', secret: _token)],
      );
      final folder = 'github:$_repo/webwork-mobile-it/$_run';
      expect(
        await _createEditSaveReopen(tester, app, '$folder/notes.webwork.zip'),
        'Edited $_run',
      );
      final kdbx = '$folder/vault.webwork.kdbx';
      await tester.runAsync(
        () => app.keys.registerOverride(
          kdbx,
          const TomKeyMaterial(passphrase: _passphrase),
          remember: false,
        ),
      );
      expect(await _createEditSaveReopen(tester, app, kdbx), 'Edited $_run');
      await _shutDown(tester);
    },
  );
}
