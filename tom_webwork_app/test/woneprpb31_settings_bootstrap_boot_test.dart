/// woneprpb31 — the D3 §1.4 bootstrap through the *real* composition root.
///
/// `tom_webwork_core` already proves the bootstrap in isolation (B31-20..24).
/// What it cannot prove is the ordering this app depends on: the container's
/// own key is not a P8 key, so the container has to be opened *before* the
/// `keys` group inside it can be read, and hydrating the key controller first
/// would find nothing and then unlock nothing. That ordering lives in
/// `_WebworkAppState._hydrate`, and this is where it is checked.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
// `TomLocalFileSystemStorage` sits behind the io entry point (seam S26).
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('webwork-boot-'));
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets(
    'B31-28: a first launch mints a key and records only its handle',
    (tester) async {
      final secrets = TomInMemorySecretStore();

      await tester.pumpWidget(
        WebworkApp(
          auditLog: AgentMemoryAuditLog(),
          aiTransports: (_) => const [],
          secrets: secrets,
          dataDirectory: dir.path,
        ),
      );
      await tester.pumpAndSettle();

      // The shell came up regardless — settings are advisory, so a launch never
      // waits on them.
      expect(find.text('Open or create a document to begin.'), findsOneWidget);

      // The plaintext device file exists, because the handle is what a launch
      // has to remember. The container does **not** yet: nothing has been
      // written to it, and minting a key is not a reason to write a file. A
      // bootstrap that created an empty container on every fresh install would
      // also be the bootstrap that overwrites a real one whose key was lost.
      expect(
        File('${dir.path}/${WebworkDeviceKeys.fileName}').existsSync(),
        isTrue,
      );
      expect(
        File('${dir.path}/$webworkSettingsFileName').existsSync(),
        isFalse,
      );

      // And the minted key is in the platform store, not in the plaintext file.
      final device = TomDeviceSettings(
        locator: '${dir.path}/${WebworkDeviceKeys.fileName}',
        storage: const TomLocalFileSystemStorage(),
      );
      await device.load();
      final handle = device.settingsKeyHandle;
      expect(handle, isNotNull);
      expect(await secrets.read(handle!), isNotNull);
      expect(
        File('${dir.path}/${WebworkDeviceKeys.fileName}').readAsStringSync(),
        isNot(contains((await secrets.read(handle))!)),
      );
    },
  );

  testWidgets('B31-29: a second launch reuses the key rather than replacing '
      'the file', (tester) async {
    final secrets = TomInMemorySecretStore();

    // First launch: mint, then write something into a group.
    final first = await WebworkAppSettings.local(
      keys: TomKdbxKeyProvider(),
      secrets: secrets,
      directory: dir.path,
    );
    expect(
      await first.persistIdentity(
        const TomIdentity(displayName: 'Ada', authorId: 'ada'),
      ),
      isTrue,
    );

    // Second launch, through the widget this time.
    await tester.pumpWidget(
      WebworkApp(
        auditLog: AgentMemoryAuditLog(),
        aiTransports: (_) => const [],
        secrets: secrets,
        dataDirectory: dir.path,
      ),
    );
    await tester.pumpAndSettle();

    // The identity survived, which is only possible if the second run opened
    // the same container with the same key.
    final second = await WebworkAppSettings.local(
      keys: TomKdbxKeyProvider(),
      secrets: secrets,
      directory: dir.path,
    );
    await second.hydrate();
    expect(second.identity.authorId, 'ada');
  });

  testWidgets('B31-30: the key store binds only after the container is open', (
    tester,
  ) async {
    final secrets = TomInMemorySecretStore();
    final settings = await WebworkAppSettings.local(
      keys: TomKdbxKeyProvider(),
      secrets: secrets,
      directory: dir.path,
    );

    // Before the read there is no `keys` group to bind, and the app says so by
    // answering null rather than by handing out a store that answers null for
    // a key that is on disk.
    expect(settings.keyStore, isNull);

    await settings.hydrate();
    final store = settings.keyStore;
    expect(store, isNotNull);

    // And it is a real round-trip, not merely a non-null object.
    await store!.saveOverride(
      '/docs/x.webwork.kdbx',
      const TomKeyMaterial(passphrase: 'file'),
    );
    expect(
      (await store.loadOverrides())['/docs/x.webwork.kdbx']!.passphrase,
      'file',
    );
  });

  testWidgets('WONEPRPC18-17: the persisted identity reaches the annotation '
      'controller, not just the settings object', (tester) async {
    final secrets = TomInMemorySecretStore();
    final first = await WebworkAppSettings.local(
      keys: TomKdbxKeyProvider(),
      secrets: secrets,
      directory: dir.path,
    );
    expect(
      await first.persistIdentity(
        const TomIdentity(displayName: 'Ada L', authorId: 'ada'),
      ),
      isTrue,
    );

    await tester.pumpWidget(
      WebworkApp(
        auditLog: AgentMemoryAuditLog(),
        aiTransports: (_) => const [],
        secrets: secrets,
        dataDirectory: dir.path,
      ),
    );
    await tester.pumpAndSettle();

    // B31-29 proves the container round-trips the group. What it cannot see is
    // the line after it: `_hydrate` has to hand the identity to the object that
    // *stamps* it. Without that the setting is a value the app reads and never
    // uses, and every annotation goes out as `unknown` — which looks exactly
    // like a build that was never configured.
    final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
    expect(app.annotations!.identity.authorId, 'ada');
    expect(app.annotations!.identity.displayName, 'Ada L');
    expect(
      app.annotations!.author,
      'ada',
      reason: 'the id is what an envelope carries, never the display name',
    );
  });
}
