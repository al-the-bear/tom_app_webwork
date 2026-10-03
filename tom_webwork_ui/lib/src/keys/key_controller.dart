import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Drives the P8 per-file key flow (spec_app_shell §4.2) on top of a core
/// [WebworkKeyRegistry] and a [WebworkKeyStore].
///
/// Responsibilities:
/// * hydrate the registries from the persisted default keys + per-file
///   overrides (the D3 §1.2 `keys` group) once the settings container is open;
/// * register user-supplied [WebworkKeyMaterial] (from the key-prompt dialog
///   W11) as a per-file override, and optionally persist it ("remember for
///   this file");
/// * expose the same flow for both documents and collaboration sidecars.
///
/// **Typed on the port, not on a binding.** The registries are
/// [WebworkKeyRegistry], stated in key material, so the shell names no `kdbx`
/// type. Which binding a build has — the KDBX provider that opens containers,
/// or the in-memory one for a build with no KDBX codec — is decided by the
/// composition root, like its storage backends and document codecs. That is
/// what lets the browser root build this controller without linking
/// `package:kdbx`, which it could link and never run.
///
/// **Two registries, one flow.** P8 gives documents and collaboration files
/// *separate* default keys — the `keys` group stores them as two scopes — but
/// the overwhelmingly common case is one key for both. So
/// [collaborationProvider] follows the document default whenever no
/// collaboration default is configured: splitting the scopes must not make a
/// single-key setup stop opening its sidecars. Per-file **overrides** are
/// registered in both, because an override is keyed by locator and a locator
/// is unambiguous — there is nothing for the caller to get wrong.
///
/// **The store is late-bound.** It arrives as an in-session store and is
/// replaced with the settings-container one after the D3 §1.4 bootstrap: the
/// `keys` group lives *inside* `settings.webwork.kdbx`, whose own key comes
/// from the platform secret store, so the container is open before the key
/// store it contains can exist. A `late final` store would force the whole
/// start-up to wait on that read; a mutable one lets the first frame run with
/// no keys and gain them a moment later, which is what actually happens.
class WebworkKeyController {
  final WebworkKeyRegistry provider;

  /// The registry collaboration sidecars are opened through (D11).
  ///
  /// A distinct object rather than [provider], so a user who has configured a
  /// separate collaboration key gets it — and [hydrate] copies the document
  /// default across when they have not. Defaults to a second scope of
  /// [provider]'s own binding.
  final WebworkKeyRegistry collaborationProvider;

  /// Where keys are persisted. Replaced once the settings container is open.
  WebworkKeyStore store;

  /// The document default as last registered, kept so the collaboration
  /// registry can follow it: the port states keys as material, and material is
  /// what a second registry has to be given.
  WebworkKeyMaterial? _documentDefault;

  WebworkKeyController({
    required this.provider,
    required this.store,
    WebworkKeyRegistry? collaborationProvider,
  }) : collaborationProvider = collaborationProvider ?? provider.newScope();

  /// Loads the persisted default keys and per-file overrides into the
  /// registries. Call after the settings container has been opened, and again
  /// whenever [store] is replaced.
  ///
  /// Material that names a key file which could not be read is **skipped**
  /// rather than raising: one detached USB stick would otherwise fail the whole
  /// hydration and take every other key with it. The affected file then prompts
  /// through the ordinary W11 flow, which is the accurate outcome.
  Future<void> hydrate() async {
    final documentDefault = await store.loadDefaultKey();
    if (documentDefault != null && documentDefault.isResolvable) {
      provider.registerDefault(documentDefault);
      _documentDefault = documentDefault;
    }
    final collaborationDefault = await store.loadCollaborationDefaultKey();
    collaborationProvider.registerDefault(
      (collaborationDefault != null && collaborationDefault.isResolvable)
          ? collaborationDefault
          : _documentDefault,
    );

    final overrides = await store.loadOverrides();
    for (final entry in overrides.entries) {
      if (!entry.value.isResolvable) continue;
      provider.registerKeyFor(entry.key, entry.value);
      collaborationProvider.registerKeyFor(entry.key, entry.value);
    }
  }

  /// Sets the default key used for documents (and, absent a collaboration
  /// default of its own, for collaboration files too). Persists it when
  /// [persist] is true.
  Future<void> setDefaultKey(
    WebworkKeyMaterial material, {
    bool persist = true,
  }) async {
    provider.registerDefault(material);
    _documentDefault = material;
    // Kept in step: without a collaboration default of its own, the sidecar
    // registry *is* following the document key, and a stale copy would leave
    // it on the key the user just replaced.
    final collaborationDefault = await store.loadCollaborationDefaultKey();
    if (collaborationDefault == null || !collaborationDefault.isResolvable) {
      collaborationProvider.registerDefault(material);
    }
    if (persist) await store.saveDefaultKey(material);
  }

  /// Sets the default key used for collaboration sidecars (D11), independently
  /// of the document default.
  Future<void> setCollaborationDefaultKey(
    WebworkKeyMaterial material, {
    bool persist = true,
  }) async {
    collaborationProvider.registerDefault(material);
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
    provider.registerKeyFor(locator, material);
    collaborationProvider.registerKeyFor(locator, material);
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

  /// Removes the document default key, in memory and persisted.
  ///
  /// The collaboration registry follows it down when it had no default of its
  /// own, for the reason [setDefaultKey] keeps them in step: it was opening
  /// sidecars with the key the user has just removed.
  Future<void> clearDefaultKey() async {
    provider.registerDefault(null);
    _documentDefault = null;
    final collaborationDefault = await store.loadCollaborationDefaultKey();
    if (collaborationDefault == null || !collaborationDefault.isResolvable) {
      collaborationProvider.registerDefault(null);
    }
    await store.saveDefaultKey(null);
  }

  /// Removes the collaboration default key (D11 §2.3), in memory and
  /// persisted; sidecars then follow the document default again.
  Future<void> clearCollaborationDefaultKey() async {
    collaborationProvider.registerDefault(_documentDefault);
    await store.saveCollaborationDefaultKey(null);
  }

  /// What the `keys` group holds, as the Settings area's Keys section lists it
  /// (D4 §5) — which defaults are set and which files have their own key.
  /// Never a key's value.
  Future<WebworkKeyInventory> inventory() async {
    final documentDefault = await store.loadDefaultKey();
    final collaborationDefault = await store.loadCollaborationDefaultKey();
    final overrides = await store.loadOverrides();
    return WebworkKeyInventory(
      hasDocumentDefault: documentDefault != null && !documentDefault.isEmpty,
      hasCollaborationDefault:
          collaborationDefault != null && !collaborationDefault.isEmpty,
      overriddenLocators: overrides.keys.toList()..sort(),
    );
  }
}

/// The `keys` group described without a single key in it (D4 §5: "values
/// never displayed").
class WebworkKeyInventory {
  /// Whether a P8 default document key is set.
  final bool hasDocumentDefault;

  /// Whether the D11 §2.3 collaboration default key is set — absent, sidecars
  /// open with the document default.
  final bool hasCollaborationDefault;

  /// The files with a key of their own, sorted.
  final List<String> overriddenLocators;

  const WebworkKeyInventory({
    required this.hasDocumentDefault,
    required this.hasCollaborationDefault,
    required this.overriddenLocators,
  });
}
