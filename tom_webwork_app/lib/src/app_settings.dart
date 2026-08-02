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
}
