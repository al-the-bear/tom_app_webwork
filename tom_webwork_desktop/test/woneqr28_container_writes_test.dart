/// woneqr28 — the two properties a container shared by every hosted document
/// needs: a key the prompt remembers is committed when the write returns, and
/// writes made at the same moment all land.
///
/// Both were latent in the standalone root, where one window rarely issues two
/// writes at once. A Forge host issues them routinely — opening a document
/// registers its folder while the user is already changing a setting — and a
/// refused second write is a setting reported unsaved for no reason the user
/// can see.
///
/// **Deadline.** Each container open runs a key derivation.
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('webwork-writes-'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<WebworkAppSettings> open(TomSecretStore secrets) async {
    final settings = await WebworkAppSettings.local(
      keys: WebworkKeyProvider(),
      secrets: secrets,
      directory: dir.path,
    );
    await settings.hydrate();
    return settings;
  }

  testWidgets('WONEQR28-D1: a remembered key is on disk when the write '
      'returns, with no other group written [1002]', (tester) async {
    final secrets = TomInMemorySecretStore();
    await tester.runAsync(() async {
      final first = await open(secrets);
      await first.keyStore!.saveOverride(
        '/docs/vault.webwork.kdbx',
        const TomKeyMaterial(passphrase: 'kept'),
      );

      final second = await open(secrets);
      final overrides = await second.keyStore!.loadOverrides();
      expect(overrides['/docs/vault.webwork.kdbx']?.passphrase, 'kept');

      await second.keyStore!.removeOverride('/docs/vault.webwork.kdbx');
      final third = await open(secrets);
      expect(await third.keyStore!.loadOverrides(), isEmpty);
    });
  });

  testWidgets('WONEQR28-D2: writes issued together all land [1002]',
      (tester) async {
    final secrets = TomInMemorySecretStore();
    await tester.runAsync(() async {
      final first = await open(secrets);
      const theme =
          WebworkRoamingPreferences(themeMode: WebworkThemeMode.dark);
      const ada = TomIdentity(displayName: 'Ada L', authorId: 'ada');
      final results = await Future.wait([
        first.persistPreferences(theme),
        first.persistIdentity(ada),
        first.register(const TomStorageLocation(
          displayName: 'docs',
          locator: '/docs',
        )),
      ]);
      expect(results, [true, true, true]);

      final second = await open(secrets);
      expect(second.preferences, theme);
      expect(second.identity, ada);
      expect(second.locations.map((l) => l.locator), ['/docs']);
    });
  });
}
