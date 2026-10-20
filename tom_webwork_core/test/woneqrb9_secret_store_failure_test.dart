/// woneqrb9 — the KDBX half of the D3 §1.4 bootstrap over a store that
/// answers.
///
/// How a store that fails is told apart from one that misses is
/// `tom_core_settings`' (SETTINGS-BOOT-4…6): the key bootstrap wraps both calls
/// as a `TomSecretStoreException`. What is left here is that the wrapper is
/// for failures only — a store that answers yields a container with a key.
library;

import 'package:test/test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';

void main() {
  test('WONEQRB9-4: a store that answers runs the bootstrap — the key is '
      'registered and the container has it [1005]', () async {
    final storage = MemoryStorage(MemoryRemote());
    final secrets = TomInMemorySecretStore();
    final container = await WebworkSettingsBootstrap(
      device: TomDeviceSettings(
        locator: 'mem:/support/device.webwork.yaml',
        storage: storage,
      ),
      secrets: secrets,
      keys: WebworkKeyProvider(),
      storage: storage,
      locator: 'mem:/support/settings.webwork.kdbx',
    ).ensure();
    expect(container.hasKey, isTrue);
  });
}
