/// The user-settings container `settings.webwork.kdbx` (D3 §1.1/§1.2) as a
/// *stored artifact*: where it lives, how it is opened, how it is committed.
///
/// [WebworkKdbxSettingsStore] models the container's **layout** and knows
/// nothing about storage; this models its **lifecycle** and knows nothing about
/// groups. Keeping them apart is what lets a settings file sit on GitHub next
/// to the documents (D3 §1.1 — "a storage location like any document") without
/// the layout learning a second transport, and lets the layout be tested
/// against an in-memory file with no backend at all.
///
/// The P8 rules are the ordinary ones: the container is a KDBX file, so
/// [WebworkKeyProvider] supplies its key and a missing or rejected key raises
/// [WebworkKeyRequiredException] for the caller's prompt. There is deliberately
/// **no plaintext fallback** — the container holds tokens and keys (D3 §1.2),
/// and an unencrypted copy of it is precisely what §1.3 forbids.
library;

import 'dart:typed_data';

import 'package:kdbx/kdbx.dart';

import '../storage/storage.dart';
import 'kdbx_settings_store.dart';
import 'key_provider.dart';

/// Opens, holds and commits `settings.webwork.kdbx` at one locator.
///
/// A single instance per application: the container is read once, edited in
/// memory by whichever D3 §1.2 group the user touched, and committed under
/// compare-and-swap like any other Webwork container — so two devices editing
/// settings converge through the same KDBX per-entry merge documents use, and
/// no bespoke settings-sync protocol exists (D3 §1.2).
class WebworkSettingsContainer {
  /// The conventional file name of the container.
  static const fileName = 'settings.webwork.kdbx';

  /// The KDBX database name written into a freshly created container.
  static const databaseName = 'settings';

  final String locator;
  final WebworkStorage storage;
  final WebworkKeyProvider keys;
  final KdbxFormat format;

  WebworkKdbxSettingsStore? _store;
  String? _head;

  WebworkSettingsContainer({
    required this.locator,
    required this.storage,
    required this.keys,
    KdbxFormat? format,
  }) : format = format ?? KdbxFormat();

  /// The loaded container, or null before [load] has succeeded.
  ///
  /// Exposed as a nullable rather than behind an `isLoaded` guard so a caller
  /// that can carry on without settings — which is every caller, since D3 §1.1
  /// makes settings the *middle* layer of a ladder whose bottom is the built-in
  /// defaults — can simply fall through on null.
  WebworkKdbxSettingsStore? get store => _store;

  bool get isLoaded => _store != null;

  /// Whether a key is configured that could open (or create) the container.
  ///
  /// Checked before [load] by callers that must not raise: at start-up nothing
  /// has prompted for a key yet, and a start-up that pops a key dialog before
  /// the user has opened anything is asking them to unlock a file they do not
  /// know exists.
  bool get hasKey => keys.keyFor(locator) != null;

  /// Reads the container, creating an empty one in memory when the locator
  /// holds nothing yet.
  ///
  /// A container that does not exist is **not** an error: the first run of the
  /// application has no settings file, and the difference between "no file"
  /// and "a file that states nothing" is invisible to every group, all of which
  /// read an absent fragment as the defaults.
  ///
  /// Throws [WebworkKeyRequiredException] when no configured key opens it.
  Future<WebworkKdbxSettingsStore> load() async {
    final credentials = keys.keyFor(locator);
    if (credentials == null) {
      throw WebworkKeyRequiredException(locator, 'no key configured');
    }

    Uint8List? bytes;
    try {
      bytes = await storage.readBytes(locator);
      _head = await storage.headOf(locator);
    } on WebworkContainerNotFoundException {
      bytes = null;
      _head = null;
    }

    final store = bytes == null
        ? WebworkKdbxSettingsStore.create(
            format,
            credentials,
            name: databaseName,
          )
        : WebworkKdbxSettingsStore(
            await keys.open(format, locator, bytes),
          )
      ..markAsSettings();

    _store = store;
    return store;
  }

  /// Commits the in-memory container, refusing the write if it moved.
  ///
  /// Returns the new head. Does nothing and returns null when nothing has been
  /// loaded — persisting a container you never read would replace whatever is
  /// there with an empty one.
  Future<String?> save({String? message}) async {
    final store = _store;
    if (store == null) return null;
    final bytes = await store.file.save();
    final head = await storage.commit(
      locator,
      WebworkChangeset.singleFile(bytes),
      expectedHead: _head,
      message: message ?? 'Update Webwork settings',
    );
    _head = head;
    return head;
  }
}
