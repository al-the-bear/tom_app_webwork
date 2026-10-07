/// woneqrc9 — D3 §7.2 for `settings.webwork.kdbx`: a container written by a
/// newer **major** settings layout is refused with both versions named.
///
/// Found by the unreferenced-export audit: the getter that read
/// `webwork.settingsVersion` was named by nothing, because nothing compared it
/// — and the load path stamped this build's version over whatever the file
/// said, so a newer container was relabelled rather than refused.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';

const _locator = 'mem:/device/settings.webwork.kdbx';
const _versionKey = 'webwork.settingsVersion';

WebworkSettingsContainer _container(MemoryRemote remote) =>
    WebworkSettingsContainer(
      locator: _locator,
      storage: MemoryStorage(remote),
      keys: WebworkKeyProvider()
        ..registerKeyFor(_locator, const WebworkKeyMaterial(passphrase: 'k')),
    );

/// A saved container whose marker says [version] (null: no marker at all).
Future<MemoryRemote> _writtenAs(String? version) async {
  final remote = MemoryRemote();
  final container = _container(remote);
  final store = await container.load();
  store.identity =
      const WebworkIdentity(authorId: 'alexis', displayName: 'Alexis');
  final customData = store.file.body.meta.customData;
  if (version == null) {
    customData.remove(_versionKey);
  } else {
    customData[_versionKey] = version;
  }
  await container.save();
  return remote;
}

void main() {
  test(
      'WONEQRC9-20: a newer major layout is refused, naming both versions, '
      'and the container is not relabelled', () async {
    final remote = await _writtenAs('2.0');
    final reopened = _container(remote);

    await expectLater(
      reopened.load(),
      throwsA(isA<WebworkSettingsVersionException>()
          .having((e) => e.found, 'found', '2.0')
          .having((e) => e.supported, 'supported', '1.0')
          .having((e) => e.message, 'message',
              allOf(contains('2.0'), contains('1.0')))
          .having((e) => e.locator, 'locator', _locator)),
    );
    expect(reopened.isLoaded, isFalse,
        reason: 'a refused container is not held, so no write can follow it');

    // Still refused: the refusal did not stamp this build's version on it.
    await expectLater(_container(remote).load(),
        throwsA(isA<WebworkSettingsVersionException>()));
  });

  test(
      'WONEQRC9-21: the same major, a newer minor, opens — minor versions are '
      'additive (D3 §7.2)', () async {
    final remote = await _writtenAs('1.7');
    final store = await _container(remote).load();
    expect(store.identity.authorId, 'alexis');
  });

  test(
      'WONEQRC9-22: a container with no marker, or one this build cannot '
      'parse, opens — a malformed marker is not a reason to lock settings '
      'away', () async {
    for (final version in [null, 'next', '']) {
      final store = await _container(await _writtenAs(version)).load();
      expect(store.identity.authorId, 'alexis', reason: 'marker $version');
      expect(store.isSettingsContainer, isTrue);
    }
  });
}
