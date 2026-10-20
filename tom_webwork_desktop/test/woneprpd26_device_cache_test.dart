/// woneprpd26 — the D3 §3 cache as the desktop hosts keep it: a directory of
/// its own, configured from device settings, sealed under a keychain key when
/// the device asks. Written against the standalone root, which held the class
/// until woneqrc1 moved it here for the Forge module to bind too.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_webwork_core/tom_webwork_cipher.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';

Uint8List bytesOf(String text) => Uint8List.fromList(utf8.encode(text));

/// A keychain that is locked, absent or refusing.
class BrokenSecretStore implements WebworkSecretStore {
  @override
  Future<String?> read(String handle) async =>
      throw const FileSystemException('keychain unavailable');

  @override
  Future<void> write(String handle, String secret) async =>
      throw const FileSystemException('keychain unavailable');

  @override
  Future<void> delete(String handle) async {}
}

void main() {
  late Directory data;
  late WebworkInMemorySecretStore secrets;

  setUp(() {
    data = workspaceZtmp().createTempSync('woneprpd26-');
    secrets = WebworkInMemorySecretStore();
  });
  tearDown(() => data.deleteSync(recursive: true));

  Future<WebworkDeviceSettings> device({
    int? quota,
    bool? encryption,
  }) async {
    final settings = WebworkDeviceSettings(
      locator: '${data.path}/${WebworkDeviceSettings.fileName}',
      storage: const WebworkLocalFileSystemStorage(),
    );
    await settings.load();
    if (quota != null || encryption != null) {
      settings
        ..cacheQuotaBytes = quota
        ..cacheEncryption = encryption;
      await settings.save();
    }
    return settings;
  }

  List<File> cacheFiles() {
    final directory = Directory('${data.path}/cache');
    if (!directory.existsSync()) return const [];
    return directory.listSync(recursive: true).whereType<File>().toList();
  }

  test(
      'WONEPRPD26-A1: nothing is written until the device has been asked, '
      'and then it is — so a default is never acted on in place of a '
      'setting [0929]', () async {
    final owner = WebworkDeviceCache(
      dataDirectory: data.path,
      secrets: secrets,
    );
    final write = owner.cache.writeBlob('aa11', bytesOf('Hello world.'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(cacheFiles(), isEmpty);

    await owner.adopt(await device(encryption: true));
    await write;

    expect(await owner.cache.readBlob('aa11'), bytesOf('Hello world.'));
    for (final file in cacheFiles()) {
      expect(
        latin1.decode(file.readAsBytesSync()),
        isNot(contains('Hello world.')),
        reason: file.path,
      );
    }
  });

  test(
      'WONEPRPD26-A2: a device that states nothing gets the desktop '
      'defaults — 1 GiB, unsealed [0929]', () async {
    final owner = WebworkDeviceCache(
      dataDirectory: data.path,
      secrets: secrets,
    );
    await owner.adopt(await device());

    expect(owner.controller.settings, const WebworkCacheSettings());
    expect(owner.controller.settings.quotaBytes, 1 << 30);
    await owner.cache.writeBlob('aa11', bytesOf('Hello world.'));
    expect(
      cacheFiles().map((f) => latin1.decode(f.readAsBytesSync())),
      contains(contains('Hello world.')),
    );
    expect(await secrets.read(WebworkAesGcmCacheCipher.keyHandle), isNull,
        reason: 'no key is minted for a cache that is not sealed');
  });

  test(
      'WONEPRPD26-A3: settings that could not be read at all still let the '
      'cache start [0929]', () async {
    final owner = WebworkDeviceCache(
      dataDirectory: data.path,
      secrets: secrets,
    );
    await owner.adopt(null);

    await owner.cache.writeBlob('aa11', bytesOf('Hello world.'));
    expect(await owner.cache.readBlob('aa11'), isNotNull);
    expect(await owner.controller.apply(const WebworkCacheSettings()), isFalse,
        reason: 'with no device file there is nowhere to save to');
  });

  test(
      'WONEPRPD26-A4: what the panel applies takes effect now and is on '
      'the device file for the next launch [0929]', () async {
    final owner = WebworkDeviceCache(
      dataDirectory: data.path,
      secrets: secrets,
    );
    await owner.adopt(await device());
    await owner.cache.writeBlob('aa11', bytesOf('Hello world.'));

    final saved = await owner.controller.apply(
      const WebworkCacheSettings(quotaBytes: 64 << 20, encrypted: true),
    );

    expect(saved, isTrue);
    expect(cacheFiles(), isEmpty, reason: 'sealing on empties the cache');
    expect(await secrets.read(WebworkAesGcmCacheCipher.keyHandle), isNotNull);

    final next = WebworkDeviceCache(
      dataDirectory: data.path,
      secrets: secrets,
    );
    await next.adopt(await device());
    expect(
      next.controller.settings,
      const WebworkCacheSettings(quotaBytes: 64 << 20, encrypted: true),
    );
  });

  test(
      'WONEPRPD26-A5: a sealed cache with no keychain to keep its key in is '
      'no cache — and never a plaintext one [0929]', () async {
    final log = TomInMemoryDiagnostics();
    final owner = WebworkDeviceCache(
      dataDirectory: data.path,
      secrets: BrokenSecretStore(),
      diagnostics: log,
    );
    await owner.adopt(await device(encryption: true));

    await owner.cache.writeBlob('aa11', bytesOf('Hello world.'));
    await owner.cache.writeMeta(['github', 'o'], {'path': 'quarterly-losses'});

    expect(await owner.cache.readBlob('aa11'), isNull);
    expect(cacheFiles(), isEmpty);
    expect(
      log.events.map((e) => e.operation),
      contains('cache.key.unavailable'),
    );
  });

  test(
      'WONEPRPD26-A6: the cache is a directory of its own, so the journal '
      'beside it is not in what emptying it removes [0929]', () async {
    final journal = WebworkMediumCommitJournal(
      medium: WebworkDirectoryBundleMedium(data),
    );
    await journal.append(
      locator: 'github:o/r@main/notes.webwork',
      changeset: WebworkChangeset(writes: {'webwork.yaml': bytesOf('m')}),
      baseHead: 'h0',
      version: 1,
    );
    final owner = WebworkDeviceCache(
      dataDirectory: data.path,
      secrets: secrets,
    );
    await owner.adopt(await device());
    await owner.cache.writeBlob('aa11', bytesOf('Hello world.'));
    expect(cacheFiles(), isNotEmpty);

    await owner.controller.clearCache();

    expect(cacheFiles(), isEmpty);
    expect(await journal.pending(), hasLength(1));
  });
}
