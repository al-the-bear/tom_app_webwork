/// The D3 §1.4 bootstrap: opening `settings.webwork.kdbx` with the one key a
/// device holds.
///
/// Minting that key, keeping it in the platform secret store and recording its
/// handle in device settings is `tom_core_settings`'
/// [TomSettingsKeyBootstrap], which knows no container format. What is left
/// here is the KDBX half: registering the key with the key provider and handing
/// back the container it opens.
library;

import 'package:kdbx/kdbx.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';

import 'key_provider.dart';
import 'settings_container.dart';

/// Ensures this device has a usable key for the settings container.
class WebworkSettingsBootstrap {
  final TomDeviceSettings device;
  final TomSecretStore secrets;
  final WebworkKeyProvider keys;
  final TomStorage storage;

  /// Where `settings.webwork.kdbx` lives.
  final String locator;

  final KdbxFormat format;

  WebworkSettingsBootstrap({
    required this.device,
    required this.secrets,
    required this.keys,
    required this.storage,
    required this.locator,
    KdbxFormat? format,
  }) : format = format ?? KdbxFormat();

  /// Registers this device's settings key with [keys] and returns the
  /// container it opens.
  ///
  /// The key comes from [TomSettingsKeyBootstrap.ensure]: idempotent, and a
  /// secret store that fails raises [TomSecretStoreException].
  ///
  /// The container is returned unloaded. Whether it opens is a separate
  /// question from whether a key exists, and conflating them here would hide
  /// exactly the case §1.4 cares about — a key that no longer matches the file.
  Future<WebworkSettingsContainer> ensure({String? message}) async {
    final key = await TomSettingsKeyBootstrap(
      device: device,
      secrets: secrets,
    ).ensure(message: message ?? 'Record the Webwork settings key handle');

    keys.setKeyFor(
      locator,
      Credentials(ProtectedValue.fromString(key.secret)),
    );

    return WebworkSettingsContainer(
      locator: locator,
      storage: storage,
      keys: keys,
      format: format,
    );
  }
}
