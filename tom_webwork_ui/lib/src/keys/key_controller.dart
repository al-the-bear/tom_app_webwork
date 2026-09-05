import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

/// Drives the P8 per-file key flow (spec_app_shell §4.2) on top of the core
/// [WebworkKeyProvider] and a [WebworkKeyStore].
///
/// Responsibilities:
/// * hydrate the providers from the persisted default keys + per-file overrides
///   (the D3 §1.2 `keys` group) once the settings container is open;
/// * turn user-supplied [WebworkKeyMaterial] (from the key-prompt dialog W11)
///   into kdbx [Credentials], register them as a per-file override, and
///   optionally persist them ("remember for this file");
/// * expose the same flow for both documents and collaboration sidecars.
///
/// **Two providers, one flow.** P8 gives documents and collaboration files
/// *separate* default keys — the `keys` group stores them as two scopes — but
/// the overwhelmingly common case is one key for both. So
/// [collaborationProvider] falls back to the document default whenever no
/// collaboration default is configured: splitting the scopes must not make a
/// single-key setup stop opening its sidecars. Per-file **overrides** are
/// registered in both providers, because an override is keyed by locator and a
/// locator is unambiguous — there is nothing for the caller to get wrong.
///
/// **The store is late-bound.** It arrives as an in-session store and is
/// replaced with the settings-container one after the D3 §1.4 bootstrap: the
/// `keys` group lives *inside* `settings.webwork.kdbx`, whose own key comes
/// from the platform secret store, so the container is open before the key
/// store it contains can exist. A `late final` store would force the whole
/// start-up to wait on that read; a mutable one lets the first frame run with
/// no keys and gain them a moment later, which is what actually happens.
class WebworkKeyController {
  final WebworkKeyProvider provider;

  /// The provider collaboration sidecars are opened through (D11).
  ///
  /// A distinct object rather than [provider], so a user who has configured a
  /// separate collaboration key gets it — and [hydrate] copies the document
  /// default across when they have not.
  final WebworkKeyProvider collaborationProvider;

  /// Where keys are persisted. Replaced once the settings container is open.
  WebworkKeyStore store;

  WebworkKeyController({
    required this.provider,
    required this.store,
    WebworkKeyProvider? collaborationProvider,
  }) : collaborationProvider = collaborationProvider ?? WebworkKeyProvider();

  /// Loads the persisted default keys and per-file overrides into the
  /// providers. Call after the settings container has been opened, and again
  /// whenever [store] is replaced.
  ///
  /// Material that names a key file which could not be read is **skipped**
  /// rather than raising: one detached USB stick would otherwise fail the whole
  /// hydration and take every other key with it. The affected file then prompts
  /// through the ordinary W11 flow, which is the accurate outcome.
  Future<void> hydrate() async {
    final documentDefault = await store.loadDefaultKey();
    if (documentDefault != null && documentDefault.isResolvable) {
      provider.defaultKey = documentDefault.toCredentials();
    }
    final collaborationDefault = await store.loadCollaborationDefaultKey();
    collaborationProvider.defaultKey =
        (collaborationDefault != null && collaborationDefault.isResolvable)
            ? collaborationDefault.toCredentials()
            : provider.defaultKey;

    final overrides = await store.loadOverrides();
    for (final entry in overrides.entries) {
      if (!entry.value.isResolvable) continue;
      final credentials = entry.value.toCredentials();
      provider.setKeyFor(entry.key, credentials);
      collaborationProvider.setKeyFor(entry.key, credentials);
    }
  }

  /// Sets the default key used for documents (and, absent a collaboration
  /// default of its own, for collaboration files too). Persists it when
  /// [persist] is true.
  Future<void> setDefaultKey(
    WebworkKeyMaterial material, {
    bool persist = true,
  }) async {
    final credentials = material.toCredentials();
    provider.defaultKey = credentials;
    // Kept in step: without a collaboration default of its own, the sidecar
    // provider *is* following the document key, and a stale copy would leave it
    // on the key the user just replaced.
    final collaborationDefault = await store.loadCollaborationDefaultKey();
    if (collaborationDefault == null || !collaborationDefault.isResolvable) {
      collaborationProvider.defaultKey = credentials;
    }
    if (persist) await store.saveDefaultKey(material);
  }

  /// Sets the default key used for collaboration sidecars (D11), independently
  /// of the document default.
  Future<void> setCollaborationDefaultKey(
    WebworkKeyMaterial material, {
    bool persist = true,
  }) async {
    collaborationProvider.defaultKey = material.toCredentials();
    if (persist) await store.saveCollaborationDefaultKey(material);
  }

  /// Registers a per-file key override for [locator] from a key-prompt
  /// submission. Persists it when [remember] is true (the "remember for this
  /// file" checkbox), otherwise the override lives only for this session.
  Future<void> registerOverride(
    String locator,
    WebworkKeyMaterial material, {
    bool remember = true,
  }) async {
    final credentials = material.toCredentials();
    provider.setKeyFor(locator, credentials);
    collaborationProvider.setKeyFor(locator, credentials);
    if (remember) await store.saveOverride(locator, material);
  }

  /// Forgets a per-file override, in memory and persisted.
  ///
  /// Both halves, deliberately: dropping only the persisted copy would keep
  /// opening the file for the rest of the session, so the action would look
  /// like it had done nothing until the next launch.
  Future<void> forgetOverride(String locator) async {
    provider.removeKeyFor(locator);
    collaborationProvider.removeKeyFor(locator);
    await store.removeOverride(locator);
  }
}
