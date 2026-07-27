import 'dart:typed_data';

import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

/// The user-supplied key material for one KDBX file (spec_app_shell §4.2, key
/// prompt W11). A KDBX credential is a passphrase, a key file, or both — at
/// least one must be present.
class WebworkKeyMaterial {
  final String? passphrase;
  final Uint8List? keyFileBytes;

  const WebworkKeyMaterial({this.passphrase, this.keyFileBytes});

  bool get isEmpty =>
      (passphrase == null || passphrase!.isEmpty) &&
      (keyFileBytes == null || keyFileBytes!.isEmpty);

  /// Builds kdbx [Credentials] from this material.
  ///
  /// Throws [ArgumentError] when no material was supplied — the caller (the key
  /// prompt) must validate before submitting.
  Credentials toCredentials() {
    if (isEmpty) {
      throw ArgumentError('A KDBX key needs a passphrase and/or a key file.');
    }
    final passwordPart = (passphrase != null && passphrase!.isNotEmpty)
        ? ProtectedValue.fromString(passphrase!)
        : null;
    if (keyFileBytes != null && keyFileBytes!.isNotEmpty) {
      return Credentials.composite(passwordPart, keyFileBytes);
    }
    return Credentials(passwordPart!);
  }
}

/// Persists KDBX keys across sessions (spec_technical_design §2: the roaming
/// `settings.webwork.kdbx`). Only the in-memory implementation exists so far;
/// the platform secret-store / settings-KDBX backend is specified in D3 §1.4
/// (the settings-KDBX master key lives in the platform secret store, its handle
/// in device settings).
///
/// Keys are opaque bytes here: the store never interprets them, it only holds
/// the default key and per-file overrides so the [WebworkKeyController] can
/// re-hydrate a [WebworkKeyProvider] at start-up.
abstract class WebworkKeyStore {
  /// Loads the persisted default key material, or `null` if none was saved.
  Future<WebworkKeyMaterial?> loadDefaultKey();

  /// Persists (or clears, when [material] is `null`) the default key.
  Future<void> saveDefaultKey(WebworkKeyMaterial? material);

  /// Loads every persisted per-file override, keyed by document locator.
  Future<Map<String, WebworkKeyMaterial>> loadOverrides();

  /// Persists a per-file override for [locator].
  Future<void> saveOverride(String locator, WebworkKeyMaterial material);

  /// Removes the persisted override for [locator].
  Future<void> removeOverride(String locator);
}

/// Volatile [WebworkKeyStore] — keys live only for the session. Used by tests
/// and as the default until the D3 §1.4 secret-store backend lands.
class InMemoryWebworkKeyStore implements WebworkKeyStore {
  WebworkKeyMaterial? _defaultKey;
  final Map<String, WebworkKeyMaterial> _overrides = {};

  @override
  Future<WebworkKeyMaterial?> loadDefaultKey() async => _defaultKey;

  @override
  Future<void> saveDefaultKey(WebworkKeyMaterial? material) async =>
      _defaultKey = material;

  @override
  Future<Map<String, WebworkKeyMaterial>> loadOverrides() async =>
      Map.of(_overrides);

  @override
  Future<void> saveOverride(String locator, WebworkKeyMaterial material) async =>
      _overrides[locator] = material;

  @override
  Future<void> removeOverride(String locator) async =>
      _overrides.remove(locator);
}
