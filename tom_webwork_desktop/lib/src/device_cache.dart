/// The D3 §3 cache as the desktop hosts keep it: a directory of its own under
/// the host's data directory, configured from device settings, sealed — when
/// the device asks — under a key in the platform keychain.
///
/// Here, beside the settings container, because both desktop hosts keep one:
/// the standalone root under its app-support directory, the Forge module
/// under the data directory its host names. `<data>/cache/` holds `blobs/`
/// and `meta/` and nothing else, so emptying the cache is deleting that
/// directory. The D3 §4 commit journal is *beside* it, not inside it: what
/// has not been pushed yet is the one thing here that cannot be fetched
/// again.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/cipher.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// Owns the cache, its policy and the controller the settings panel edits.
///
/// Built by [webworkDesktopStorageTiers] for both desktop hosts, and usable
/// at once but **inert until [adopt]**: the backends are built before device
/// settings are read, and the first thing a cache does with a file is decide
/// whether to seal it, so it waits for the device's answer rather than acting
/// on a default the device may have overridden.
/// The secret-store handle Webwork keeps its cache key under: named for the
/// application, so another application on the same device sealing its own
/// cache never shares a key with it.
const webworkCacheKeyHandle = 'webwork.cache.key';

class WebworkDeviceCache {
  /// The directory under the data directory that is the cache.
  static const directoryName = 'cache';

  final TomStorageCache cache;
  final WebworkCacheController controller;
  final WebworkSecretStore secrets;
  final TomDiagnostics diagnostics;

  final Completer<TomCachePolicy> _initial;
  WebworkDeviceSettings? _device;

  WebworkDeviceCache._(
    this.cache,
    this.controller,
    this.secrets,
    this.diagnostics,
    this._initial,
  );

  /// The cache under [dataDirectory] — `<dataDirectory>/cache/` on disk.
  factory WebworkDeviceCache({
    required String dataDirectory,
    required WebworkSecretStore secrets,
    TomDiagnostics diagnostics = const TomNullDiagnostics(),
  }) =>
      WebworkDeviceCache._over(
        TomDirectoryBundleMedium(
          Directory('$dataDirectory/$directoryName'),
        ),
        location: '$dataDirectory/$directoryName',
        secrets: secrets,
        diagnostics: diagnostics,
      );

  /// A cache that lives for the process: what a host with no data directory
  /// keeps, which is honest rather than convenient — a second read of a
  /// document this session is served from memory, and the next launch fetches
  /// it again.
  factory WebworkDeviceCache.inMemory({
    required WebworkSecretStore secrets,
    TomDiagnostics diagnostics = const TomNullDiagnostics(),
  }) =>
      WebworkDeviceCache._over(
        TomMemoryBundleMedium(),
        location: null,
        secrets: secrets,
        diagnostics: diagnostics,
      );

  factory WebworkDeviceCache._over(
    TomBundleMedium medium, {
    required String? location,
    required WebworkSecretStore secrets,
    required TomDiagnostics diagnostics,
  }) {
    final initial = Completer<TomCachePolicy>();
    final cache = TomStorageCache(
      medium: medium,
      policy: () => initial.future,
      diagnostics: diagnostics,
    );
    final owner = WebworkDeviceCache._(
      cache,
      WebworkCacheController(location: location),
      secrets,
      diagnostics,
      initial,
    );
    owner.controller
      ..persist = owner._apply
      ..clear = cache.clear
      ..heldBytes = (() => cache.heldBytes);
    return owner;
  }

  /// Takes what [device] states — or the platform defaults, when it states
  /// nothing or could not be read — and lets the cache start.
  ///
  /// Always completes the policy, because everything the cache does waits on
  /// it: a launch whose settings failed to load must still be able to read a
  /// document.
  Future<void> adopt(WebworkDeviceSettings? device) async {
    _device = device;
    final settings = TomCacheSettings(
      quotaBytes:
          device?.cacheQuotaBytes ?? TomCachePolicy.desktopQuotaBytes,
      // Off unless asked for: a desktop has disk encryption to rely on, which
      // is D3 §3.2's stated baseline.
      encrypted: device?.cacheEncryption ?? false,
    );
    controller.adopt(settings);
    final policy = await _policyFor(settings);
    if (_initial.isCompleted) {
      await cache.adopt(policy);
    } else {
      _initial.complete(policy);
    }
  }

  Future<bool> _apply(TomCacheSettings settings) async {
    await cache.adopt(await _policyFor(settings));
    final device = _device;
    if (device == null) return false;
    device
      ..cacheQuotaBytes = settings.quotaBytes
      ..cacheEncryption = settings.encrypted;
    try {
      await device.save(message: 'Record the Webwork cache settings');
      return true;
    } on TomStorageException {
      return false;
    }
  }

  Future<TomCachePolicy> _policyFor(TomCacheSettings settings) async {
    if (!settings.encrypted) {
      return TomCachePolicy(quotaBytes: settings.quotaBytes);
    }
    TomCacheCipher cipher;
    try {
      cipher = await TomAesGcmCacheCipher.forDevice(
        secrets,
        handle: webworkCacheKeyHandle,
      );
    } on Object catch (error) {
      // The keychain would not give up or take a key. The device asked for a
      // sealed cache, so the answer is no cache — never a plaintext one.
      diagnostics.log(TomDiagnosticEvent(
        operation: 'cache.key.unavailable',
        level: TomDiagnosticLevel.warn,
        fields: {'error': error.runtimeType.toString()},
      ));
      cipher = const _NoKey();
    }
    return TomCachePolicy(quotaBytes: settings.quotaBytes, cipher: cipher);
  }
}

/// Seals nothing and opens nothing: every write is refused and every read is
/// a miss, which the cache absorbs.
class _NoKey implements TomCacheCipher {
  const _NoKey();

  @override
  Future<Uint8List> seal(Uint8List plain) async =>
      throw StateError('No cache key is available on this device');

  @override
  Future<Uint8List> open(Uint8List sealed) async =>
      throw StateError('No cache key is available on this device');
}
