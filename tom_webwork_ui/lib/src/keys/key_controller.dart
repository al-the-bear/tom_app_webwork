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
/// no keys and gain them a moment later, which is what actually happens. The
/// replacement goes through [adoptStore], which carries a key remembered in
/// the meantime across — a root that assigned [store] directly would lose it.
class WebworkKeyController {
  final WebworkKeyRegistry provider;

  /// The registry collaboration sidecars are opened through (D11).
  ///
  /// A distinct object rather than [provider], so a user who has configured a
  /// separate collaboration key gets it — and [hydrate] copies the document
  /// default across when they have not. Defaults to a second scope of
  /// [provider]'s own binding.
  final WebworkKeyRegistry collaborationProvider;

  /// Where keys are persisted. Replaced once the settings container is open —
  /// through [adoptStore] only, which is why there is no setter.
  WebworkKeyStore get store => _store;
  WebworkKeyStore _store;

  /// The document default as last registered, kept so the collaboration
  /// registry can follow it: the port states keys as material, and material is
  /// what a second registry has to be given.
  WebworkKeyMaterial? _documentDefault;

  WebworkKeyController({
    required this.provider,
    required WebworkKeyStore store,
    WebworkKeyRegistry? collaborationProvider,
  })  : _store = store,
        collaborationProvider = collaborationProvider ?? provider.newScope();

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

  /// Moves onto [next] — the D3 §1.2 `keys` group once the settings container
  /// is open — **carrying every key the outgoing store holds** into it first,
  /// then hydrating the registries from it.
  ///
  /// The carry is the whole point, and the reason this is a method rather
  /// than an assignment followed by [hydrate]. The in-session store the
  /// controller starts on is where a key prompt's "remember" lands while the
  /// container is still opening — a key derivation and a keychain read away
  /// at start-up — and a plain replacement left that key in memory only: it
  /// opened the document for the session and was gone at the next launch,
  /// which is the one outcome ticking "remember" exists to rule out (D3 §1.2;
  /// woneqrb1). The alternative, withholding the option until the container
  /// is open, makes a prompt that cannot offer "remember" — which reads as a
  /// bug, in the seconds a user is most likely to meet it.
  ///
  /// What the outgoing store holds **wins** over what [next] holds for the
  /// same locator or default: it was entered this session and opened a file,
  /// so it is the key the user means. Nothing the outgoing store does not
  /// hold is touched. Each carried key is written through [next]'s own write
  /// path, so a container-backed store commits it as it commits any other
  /// remembered key.
  Future<void> adoptStore(WebworkKeyStore next) async {
    final previous = store;
    if (!identical(previous, next)) {
      final documentDefault = await previous.loadDefaultKey();
      if (documentDefault != null && !documentDefault.isEmpty) {
        await next.saveDefaultKey(documentDefault);
      }
      final collaborationDefault = await previous.loadCollaborationDefaultKey();
      if (collaborationDefault != null && !collaborationDefault.isEmpty) {
        await next.saveCollaborationDefaultKey(collaborationDefault);
      }
      for (final entry in (await previous.loadOverrides()).entries) {
        await next.saveOverride(entry.key, entry.value);
      }
      _store = next;
    }
    await hydrate();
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
      documentDefault: WebworkKeyShape.of(documentDefault),
      collaborationDefault: WebworkKeyShape.of(collaborationDefault),
      overrides: {
        for (final locator in overrides.keys.toList()..sort())
          locator: ?WebworkKeyShape.of(overrides[locator]),
      },
    );
  }
}

/// What a held key is made of — a passphrase, a key file, or both — never
/// what it is. The one thing about a key the Settings area may say (D4 §5).
///
/// The key file is named by its locator, which is what the `keys` group
/// stores for it (D3 §1.3: the path is the reference, the bytes are the
/// secret and are never stored), so naming it reveals nothing the group does
/// not already hold in plain sight of its owner.
class WebworkKeyShape {
  final bool hasPassphrase;

  /// Where the key file lives, or null for a passphrase alone.
  final String? keyFileLocator;

  const WebworkKeyShape({required this.hasPassphrase, this.keyFileLocator});

  /// The shape of [material], or null when it states nothing.
  static WebworkKeyShape? of(WebworkKeyMaterial? material) {
    if (material == null || material.isEmpty) return null;
    final passphrase = material.passphrase;
    final keyFile = material.keyFileLocator;
    return WebworkKeyShape(
      hasPassphrase: passphrase != null && passphrase.isNotEmpty,
      keyFileLocator: keyFile == null || keyFile.isEmpty ? null : keyFile,
    );
  }

  /// The key file's own name, for a row that shows it.
  String? get keyFileName {
    final locator = keyFileLocator;
    if (locator == null) return null;
    final cut = locator.lastIndexOf(RegExp(r'[/\\]'));
    return cut < 0 ? locator : locator.substring(cut + 1);
  }
}

/// The `keys` group described without a single key in it (D4 §5: "values
/// never displayed").
class WebworkKeyInventory {
  /// The P8 default document key's shape, or null when none is set.
  final WebworkKeyShape? documentDefault;

  /// The D11 §2.3 collaboration default key's shape, or null when none is
  /// set — absent, sidecars open with the document default.
  final WebworkKeyShape? collaborationDefault;

  /// The files with a key of their own, by locator, sorted.
  final Map<String, WebworkKeyShape> overrides;

  const WebworkKeyInventory({
    required this.documentDefault,
    required this.collaborationDefault,
    required this.overrides,
  });

  /// Whether a P8 default document key is set.
  bool get hasDocumentDefault => documentDefault != null;

  /// Whether the D11 §2.3 collaboration default key is set.
  bool get hasCollaborationDefault => collaborationDefault != null;

  /// The files with a key of their own, sorted.
  List<String> get overriddenLocators => overrides.keys.toList();
}
