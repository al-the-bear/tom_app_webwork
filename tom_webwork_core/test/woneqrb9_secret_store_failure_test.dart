/// woneqrb9 — a secret store that fails is told apart from one that misses.
///
/// D3 §1.4's bootstrap handles a *miss* — a wiped keychain, a first run — by
/// minting. A store that could not be asked at all (a locked or denied
/// keychain, a missing entitlement, a channel that errored) used to escape as
/// whatever the platform threw, which no host could name without depending on
/// that platform. The bootstrap now wraps both calls as a
/// `WebworkSecretStoreException` that says which call failed and carries the
/// cause, so the desktop hosts can run the session on in-memory settings and
/// log the type and code — never the secret.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';

/// A keychain the process cannot reach: every call throws the platform's own
/// error.
class _DeniedSecretStore implements WebworkSecretStore {
  _DeniedSecretStore({this.readFails = true, this.writeFails = true});

  final bool readFails;
  final bool writeFails;
  final written = <String, String>{};

  @override
  Future<String?> read(String handle) async {
    if (readFails) throw StateError('keychain denied: read');
    return written[handle];
  }

  @override
  Future<void> write(String handle, String secret) async {
    if (writeFails) throw StateError('keychain denied: write');
    written[handle] = secret;
  }

  @override
  Future<void> delete(String handle) async => written.remove(handle);
}

void main() {
  late MemoryStorage storage;
  const deviceLocator = 'mem:/support/device.webwork.yaml';
  const settingsLocator = 'mem:/support/settings.webwork.kdbx';

  setUp(() => storage = MemoryStorage(MemoryRemote()));

  WebworkSettingsBootstrap bootstrapWith(WebworkSecretStore secrets) =>
      WebworkSettingsBootstrap(
        device: WebworkDeviceSettings(locator: deviceLocator, storage: storage),
        secrets: secrets,
        keys: WebworkKeyProvider(),
        storage: storage,
        locator: settingsLocator,
      );

  test('WONEQRB9-1: a read that throws is raised as a secret-store failure '
      'naming the read, with the cause, and nothing is minted [1005]',
      () async {
    final secrets = _DeniedSecretStore();
    await expectLater(
      bootstrapWith(secrets).ensure(),
      throwsA(isA<WebworkSecretStoreException>()
          .having((e) => e.step, 'step', WebworkSecretStoreStep.read)
          .having((e) => e.cause, 'cause', isA<StateError>())),
    );
    expect(secrets.written, isEmpty,
        reason: 'a read that failed is not a miss; nothing is minted over it');
  });

  test('WONEQRB9-2: a write that throws is raised naming the write, and the '
      'device file records no handle for a secret that did not land [1005]',
      () async {
    final secrets = _DeniedSecretStore(readFails: false);
    await expectLater(
      bootstrapWith(secrets).ensure(),
      throwsA(isA<WebworkSecretStoreException>()
          .having((e) => e.step, 'step', WebworkSecretStoreStep.write)),
    );
    final device = WebworkDeviceSettings(
      locator: deviceLocator,
      storage: storage,
    );
    await device.load();
    expect(device.settingsKeyHandle, isNull,
        reason: 'the handle is committed after the secret, so a secret the '
            'store refused leaves no handle pointing at nothing');
  });

  test('WONEQRB9-3: a store that already throws the typed failure is passed '
      'through, not wrapped twice [1005]', () async {
    final secrets = _Typed();
    await expectLater(
      bootstrapWith(secrets).ensure(),
      throwsA(isA<WebworkSecretStoreException>()
          .having((e) => e.cause, 'cause', 'original')),
    );
  });

  test('WONEQRB9-4: a store that answers runs the bootstrap as before — the '
      'wrapper is for failures only [1005]', () async {
    final secrets = _DeniedSecretStore(readFails: false, writeFails: false);
    final container = await bootstrapWith(secrets).ensure();
    expect(container.hasKey, isTrue);
    expect(secrets.written, hasLength(1));
  });
}

class _Typed implements WebworkSecretStore {
  @override
  Future<String?> read(String handle) async =>
      throw const WebworkSecretStoreException(
          WebworkSecretStoreStep.read, 'original');

  @override
  Future<void> write(String handle, String secret) async {}

  @override
  Future<void> delete(String handle) async {}
}
