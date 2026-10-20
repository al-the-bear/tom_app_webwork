/// woneprpd145 — the `scripting` ceiling a user sets lands in the settings
/// container and is what the next launch reads.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('webwork-scripting-'));
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets('WONEPRPD145-A1: the ceiling survives a restart', (tester) async {
    final secrets = TomInMemorySecretStore();
    final ceiling = ScriptingPermissionSet.empty
        .withProfile(
          ScriptProfile.full,
          const WebworkScriptPermissionsNarrowing(dcliBridges: false),
        )
        .withProfile(
          ScriptProfile.agent,
          const WebworkScriptPermissionsNarrowing(timeout: Duration(seconds: 3)),
        );

    await tester.runAsync(() async {
      final first = await WebworkAppSettings.local(
        keys: WebworkKeyProvider(),
        secrets: secrets,
        directory: dir.path,
      );
      await first.hydrate();
      expect(await first.persistScripting(ceiling), isTrue);

      final second = await WebworkAppSettings.local(
        keys: WebworkKeyProvider(),
        secrets: secrets,
        directory: dir.path,
      );
      await second.hydrate();
      expect(second.scripting, ceiling);
    });
  });
}
