/// The standalone app's user-settings bootstrap (D3 §1.1/§1.2).
///
/// D3 §1.1 places `settings.webwork.kdbx` at "a storage location like any
/// document". The standalone app's only registered location in wave 1 is the
/// local filesystem, so its default is the platform app-support directory —
/// the same place the device settings would sit, reached through the *same*
/// [WebworkStorage] backend the documents use rather than through `dart:io`, so
/// pointing the container at a GitHub location later is a change of locator and
/// nothing else.
///
/// **There is no plaintext fallback, by design.** The container holds tokens
/// and P8 keys (D3 §1.2), so D3 §1.3 forbids an unencrypted copy of it — which
/// has a visible consequence: until a key exists, user settings cannot be
/// stored at all. That is the spec's own arithmetic, not a shortcut, and
/// [isWritable] is how the settings UI tells the user about it instead of
/// silently discarding their edit.
library;

import 'package:path_provider/path_provider.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

/// Reads and writes the D3 §1.2 groups the standalone app uses.
///
/// Deliberately thin: it owns *when* the container is read and committed, and
/// delegates every question of layout to the group bindings
/// (`WebworkSettingsGroups`). Adding a group here is adding a getter/setter
/// pair, never a change to the loading logic — the same open-registry shape
/// seam S23 asks of the store itself.
class WebworkAppSettings {
  final WebworkSettingsContainer container;

  /// The last value read from (or written to) the container.
  ///
  /// Held rather than re-read because settings are advisory and read on every
  /// tick: a cached value that is one commit stale costs a slightly late
  /// cadence change, whereas decrypting a KDBX file on the sync clock costs
  /// the clock.
  WebworkSyncSettings sync = WebworkSyncSettings.defaults;

  /// The D3 §1.2 `collaboration` group — the per-location backend and container
  /// form the D11 store factory selects on (§4.2, §5).
  ///
  /// Written only by a completed §5 migration, never by a settings toggle: the
  /// pin says which backend a folder's annotations *are in*, so flipping it on
  /// its own would point the folder at a store holding none of them. The
  /// migration copies first and pins second — see [persistCollaboration].
  WebworkCollaborationSettings collaboration = WebworkCollaborationSettings();

  WebworkAppSettings(this.container);

  /// Builds the container over the local filesystem in the app-support
  /// directory.
  static Future<WebworkAppSettings> local({
    required WebworkKeyProvider keys,
    WebworkStorage storage = const LocalFileSystemStorage(),
  }) async {
    final dir = await getApplicationSupportDirectory();
    return WebworkAppSettings(
      WebworkSettingsContainer(
        locator: '${dir.path}/${WebworkSettingsContainer.fileName}',
        storage: storage,
        keys: keys,
      ),
    );
  }

  /// Whether an edit made now could actually be persisted.
  ///
  /// False before any P8 key is configured. The settings panel surfaces this,
  /// because "your change is live and will not survive a restart" is a
  /// materially different promise from "saved".
  bool get isWritable => container.hasKey;

  /// Reads the container if a key allows it, leaving every group at its
  /// defaults otherwise.
  ///
  /// Never throws and never prompts: this runs at start-up, before the user
  /// has opened anything, and an application that demands a passphrase for a
  /// file the user has not heard of has taught them to type it without
  /// reading. A locked container simply means the built-in defaults — the
  /// bottom rung of the D3 §1.1 ladder — stay in force.
  Future<void> hydrate() async {
    if (!isWritable) return;
    try {
      final store = await container.load();
      sync = store.syncSettings;
      collaboration = store.collaborationSettings;
    } on WebworkKeyRequiredException {
      // Configured but rejected: same outcome as absent, for the same reason.
    } on WebworkStorageException {
      // Unreadable location. Settings are advisory; documents are not.
    }
  }

  /// Writes the D3 §1.2 `sync` group.
  ///
  /// Returns whether it landed. A false is not an error the caller must handle
  /// — the loop has already adopted the value (see
  /// `WebworkSyncController.applySettings`) — it is what the panel reports.
  Future<bool> persistSync(WebworkSyncSettings settings) async {
    sync = settings;
    if (!isWritable) return false;
    try {
      final store = container.store ?? await container.load();
      store.syncSettings = settings;
      await container.save(message: 'Update sync settings');
      return true;
    } on WebworkKeyRequiredException {
      return false;
    } on WebworkStorageException {
      return false;
    }
  }

  /// Writes the D3 §1.2 `collaboration` group.
  ///
  /// Called by the D11 §5 migration once the copy has landed, and it is the
  /// half of the switch that makes it outlast the session: the store factory
  /// resolves a folder's backend from this pin, so a migration that copied but
  /// did not pin would come back on the old backend at next launch — and read
  /// a store the operator may since have retired.
  ///
  /// Returns whether it landed, for the same reason [persistSync] does: before
  /// a P8 key exists there is nowhere to write it (D3 §1.3 forbids a plaintext
  /// copy), and the migration panel reports that rather than pretending. The
  /// in-memory value is updated either way, so the running session stays on the
  /// backend that now holds the annotations.
  Future<bool> persistCollaboration(WebworkCollaborationSettings settings) async {
    collaboration = settings;
    if (!isWritable) return false;
    try {
      final store = container.store ?? await container.load();
      store.collaborationSettings = settings;
      await container.save(message: 'Update collaboration settings');
      return true;
    } on WebworkKeyRequiredException {
      return false;
    } on WebworkStorageException {
      return false;
    }
  }

  /// The credential for [host], read from the container's `tokens` group.
  ///
  /// Never cached, unlike [sync] and [collaboration]: those are read on the
  /// sync clock and a stale copy costs a late cadence change, whereas a token
  /// is read once per backend authentication and a stale copy is a session
  /// that keeps using a credential the user just revoked.
  ///
  /// Null — never an exception — when the container is unreadable. The caller
  /// is a backend that is about to raise its own, better-placed
  /// [WebworkTokenRequiredException]; a second exception here would only
  /// obscure it.
  Future<WebworkToken?> tokenFor(String host) async {
    if (!isWritable) return null;
    try {
      final store = container.store ?? await container.load();
      return await WebworkKdbxTokenStore(store).tokenFor(host);
    } on WebworkKeyRequiredException {
      return null;
    } on WebworkStorageException {
      return null;
    }
  }
}

/// The app's [WebworkTokenSource], deferring to the settings container once it
/// has been hydrated.
///
/// Indirect through a callback because the container is built asynchronously
/// while the storage backends are registered synchronously in `initState` —
/// and the backends need a token source at *construction*, not at first use.
/// Resolving the settings lazily is what lets the two live on different
/// clocks; the alternative is a `FutureBuilder` gate over the whole shell for
/// the benefit of a credential most sessions never ask for.
///
/// A null settings object answers null, which every consumer already treats as
/// "no credential configured" — the same answer a container with no `tokens`
/// entry gives.
class WebworkAppTokenSource extends WebworkTokenSource {
  final WebworkAppSettings? Function() _settings;

  const WebworkAppTokenSource(this._settings);

  @override
  Future<WebworkToken?> tokenFor(String host) async =>
      await _settings()?.tokenFor(host);
}
