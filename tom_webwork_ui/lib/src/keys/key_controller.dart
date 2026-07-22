import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import 'key_store.dart';

/// Drives the P8 per-file key flow (spec_app_shell §4.2) on top of the core
/// [WebworkKeyProvider] and a [WebworkKeyStore].
///
/// Responsibilities:
/// * hydrate the provider from the persisted default key + per-file overrides
///   at start-up;
/// * turn user-supplied [WebworkKeyMaterial] (from the key-prompt dialog W11)
///   into kdbx [Credentials], register them as a per-file override, and
///   optionally persist them ("remember for this file");
/// * expose the same flow for both documents and collaboration sidecars — a
///   sidecar is just another locator.
class WebworkKeyController {
  final WebworkKeyProvider provider;
  final WebworkKeyStore store;

  const WebworkKeyController({required this.provider, required this.store});

  /// Loads the persisted default key and per-file overrides into [provider].
  /// Call once at application start.
  Future<void> hydrate() async {
    final defaultMaterial = await store.loadDefaultKey();
    if (defaultMaterial != null && !defaultMaterial.isEmpty) {
      provider.defaultKey = defaultMaterial.toCredentials();
    }
    final overrides = await store.loadOverrides();
    for (final entry in overrides.entries) {
      if (entry.value.isEmpty) continue;
      provider.setKeyFor(entry.key, entry.value.toCredentials());
    }
  }

  /// Sets the default key used for documents and collaboration files. Persists
  /// it when [persist] is true.
  Future<void> setDefaultKey(
    WebworkKeyMaterial material, {
    bool persist = true,
  }) async {
    provider.defaultKey = material.toCredentials();
    if (persist) await store.saveDefaultKey(material);
  }

  /// Registers a per-file key override for [locator] from a key-prompt
  /// submission. Persists it when [remember] is true (the "remember for this
  /// file" checkbox), otherwise the override lives only for this session.
  Future<void> registerOverride(
    String locator,
    WebworkKeyMaterial material, {
    bool remember = true,
  }) async {
    provider.setKeyFor(locator, material.toCredentials());
    if (remember) await store.saveOverride(locator, material);
  }

  /// Forgets a per-file override (both in memory and persisted).
  Future<void> forgetOverride(String locator) async {
    await store.removeOverride(locator);
  }
}
