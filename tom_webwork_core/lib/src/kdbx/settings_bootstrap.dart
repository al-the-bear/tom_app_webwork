/// The D3 §1.4 bootstrap: how a device comes to hold a key for
/// `settings.webwork.kdbx`.
///
/// §1.4 is a chicken-and-egg problem with exactly one escape. The settings
/// container holds the tokens and the document keys (§1.2), so it must be
/// encrypted — but its own key cannot live inside it, and §1.3 forbids putting
/// it in device settings. So **one** secret is held per device, outside both:
/// in the platform secret store, with only its *handle* recorded in
/// `device.webwork.yaml`.
///
/// Two consequences worth stating, because they are what make the arrangement
/// safe rather than merely workable:
///
/// - **The key is minted, not chosen.** There is no passphrase prompt at first
///   launch. Asking a user to invent a password for a file they did not know
///   existed produces a weak one, and the device already has somewhere better
///   to keep a strong one.
/// - **Losing it loses only the settings.** Documents have their own keys (P8),
///   which is why a wiped keychain is survivable at all — and why the honest
///   response to one is a container that refuses to open rather than a fresh
///   empty container written over the user's settings.
library;

import 'dart:convert';
import 'dart:math';

import 'package:kdbx/kdbx.dart';
import 'package:uuid/uuid.dart';

import '../settings/device_settings.dart';
import '../settings/secret_store.dart';
import '../storage/storage.dart';
import 'key_provider.dart';
import 'settings_container.dart';

/// Ensures this device has a usable key for the settings container.
class WebworkSettingsBootstrap {
  /// How many random bytes a minted key is made of.
  ///
  /// 32 — the same order as the KDBX master key it protects. The point of
  /// minting rather than prompting is that this number can be chosen for the
  /// threat model instead of for what a person will retype.
  static const secretBytes = 32;

  final WebworkDeviceSettings device;
  final WebworkSecretStore secrets;
  final WebworkKeyProvider keys;
  final WebworkStorage storage;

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
  /// Idempotent: a second run finds the handle and the secret and writes
  /// nothing. Device settings are committed **only when the handle changed**,
  /// which is what keeps an ordinary launch free of a pointless commit — and,
  /// more importantly, what makes a wiped keychain re-mint only the *secret*.
  /// Re-minting the handle too would orphan a secret that a restored keychain
  /// might otherwise have brought back.
  ///
  /// The container is returned unloaded. Whether it opens is a separate
  /// question from whether a key exists, and conflating them here would hide
  /// exactly the case §1.4 cares about — a key that no longer matches the file.
  Future<WebworkSettingsContainer> ensure({String? message}) async {
    if (!device.isLoaded) await device.load();

    final storedHandle = device.settingsKeyHandle;
    final handle = storedHandle ?? const Uuid().v4();

    var secret = await secrets.read(handle);
    if (secret == null || secret.isEmpty) {
      secret = mintSecret();
      await secrets.write(handle, secret);
    }

    if (storedHandle == null) {
      device.settingsKeyHandle = handle;
      await device.save(
        message: message ?? 'Record the Webwork settings key handle',
      );
    }

    keys.setKeyFor(locator, Credentials(ProtectedValue.fromString(secret)));

    return WebworkSettingsContainer(
      locator: locator,
      storage: storage,
      keys: keys,
      format: format,
    );
  }

  /// A fresh device key: [secretBytes] cryptographically random bytes, base64url
  /// so it survives being stored as text by a platform secret store.
  static String mintSecret() {
    final random = Random.secure();
    return base64Url.encode(
      List<int>.generate(secretBytes, (_) => random.nextInt(256)),
    );
  }
}
