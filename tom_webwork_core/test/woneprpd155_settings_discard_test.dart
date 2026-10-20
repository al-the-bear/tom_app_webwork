/// woneprpd155 — the one operation that removes a settings container.
///
/// A wiped keychain leaves `settings.webwork.kdbx` intact and unopenable. The
/// Settings area offers to start fresh; this is what that runs, and it has to
/// refuse every case in which the old file could still be read.
library;

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';

const locator = 'mem:/device/settings.webwork.kdbx';

Future<({MemoryRemote remote, WebworkKeyProvider keys})> _written() async {
  final remote = MemoryRemote();
  final keys = WebworkKeyProvider()
    ..registerKeyFor(locator, const WebworkKeyMaterial(passphrase: 'old'));
  final container = WebworkSettingsContainer(
    locator: locator,
    storage: MemoryStorage(remote),
    keys: keys,
  );
  final store = await container.load();
  store.identity = const WebworkIdentity(
    authorId: 'alexis',
    displayName: 'Alexis',
  );
  await container.save();
  return (remote: remote, keys: keys);
}

WebworkSettingsContainer _reopened(MemoryRemote remote, String passphrase) =>
    WebworkSettingsContainer(
      locator: locator,
      storage: MemoryStorage(remote),
      keys: WebworkKeyProvider()
        ..registerKeyFor(locator, WebworkKeyMaterial(passphrase: passphrase)),
    );

void main() {
  test('WONEPRPD155-C1: a locked container is replaced by a fresh one, and the '
      'backup is the old file, openable with the old key [1001]', () async {
    final written = await _written();
    final locked = _reopened(written.remote, 'minted-after-a-wipe');
    await expectLater(
      locked.load(),
      throwsA(isA<TomKeyRequiredException>()),
    );

    final backup = await locked.discardUnopenable(
      keepBackup: true,
      now: DateTime.utc(2026, 10, 1, 14, 30, 5),
    );
    expect(backup, '$locator.locked-20261001-143005');

    // The new container opens with the new key and states nothing.
    final fresh = _reopened(written.remote, 'minted-after-a-wipe');
    expect((await fresh.load()).identity, WebworkIdentity.unknown);

    // The backup is the old file: the old key still opens it.
    final old = WebworkSettingsContainer(
      locator: backup!,
      storage: MemoryStorage(written.remote),
      keys: WebworkKeyProvider()
        ..registerKeyFor(backup, const WebworkKeyMaterial(passphrase: 'old')),
    );
    expect((await old.load()).identity.authorId, 'alexis');
  });

  test('WONEPRPD155-C2: without a backup nothing of the old file remains '
      '[1001]', () async {
    final written = await _written();
    final locked = _reopened(written.remote, 'new');
    final at = DateTime.utc(2026, 10, 1, 9);
    expect(await locked.discardUnopenable(keepBackup: false, now: at), isNull);
    expect(written.remote.exists('$locator.locked-20261001-090000'), isFalse);
    expect(
      written.remote.exists(locator),
      isTrue,
      reason: 'a fresh container was committed in its place',
    );
  });

  test('WONEPRPD155-C3: a container that opens is refused and left as it was '
      '[1001]', () async {
    final written = await _written();
    final openable = _reopened(written.remote, 'old');
    await expectLater(
      openable.discardUnopenable(keepBackup: true),
      throwsA(isA<StateError>()),
    );
    expect(
      (await _reopened(written.remote, 'old').load()).identity.authorId,
      'alexis',
    );
  });

  test('WONEPRPD155-C4: with no key configured the file is not locked, and is '
      'refused [1001]', () async {
    final written = await _written();
    final keyless = WebworkSettingsContainer(
      locator: locator,
      storage: MemoryStorage(written.remote),
      keys: WebworkKeyProvider(),
    );
    await expectLater(
      keyless.discardUnopenable(keepBackup: false),
      throwsA(isA<StateError>()),
    );
    expect(
      (await _reopened(written.remote, 'old').load()).identity.authorId,
      'alexis',
    );
  });
}
