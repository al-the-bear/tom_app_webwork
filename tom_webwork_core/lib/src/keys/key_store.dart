/// The P8 key **port**, second half: where a key is kept between sessions.
///
/// The key half of the arrangement `WebworkTokenSource` describes for
/// credentials — a port in core, a KDBX binding beside it
/// (`WebworkKdbxKeyStore`, behind `tom_webwork_kdbx.dart`), and a volatile
/// implementation for tests and for builds with nowhere durable to put a key.
/// It lives in core rather than in the shell because the D3 §1.2 `keys` group
/// is read by things that have no widget tree: the §1.4 bootstrap opens the
/// settings container before any UI exists, and a sync loop opens a document's
/// container with no prompt available at all.
library;

import 'key_material.dart';

/// Persists KDBX keys across sessions.
///
/// Keys are opaque to this interface: it holds the two default keys and the
/// per-file overrides so a start-up can re-hydrate a key registry
/// without prompting for anything the user has already answered.
///
/// Two defaults rather than one because P8 gives documents and collaboration
/// files independent keys — a shared folder's `collaboration.webwork.kdbx` is
/// routinely opened by people who cannot open every document in it.
abstract class WebworkKeyStore {
  /// The persisted default **document** key, or null when none was saved.
  Future<WebworkKeyMaterial?> loadDefaultKey();

  /// Persists (or clears, when [material] is null) the default document key.
  Future<void> saveDefaultKey(WebworkKeyMaterial? material);

  /// The persisted default **collaboration-file** key, or null.
  Future<WebworkKeyMaterial?> loadCollaborationDefaultKey();

  /// Persists (or clears) the default collaboration-file key.
  Future<void> saveCollaborationDefaultKey(WebworkKeyMaterial? material);

  /// Every persisted per-file override, keyed by locator.
  Future<Map<String, WebworkKeyMaterial>> loadOverrides();

  /// Persists a per-file override for [locator].
  Future<void> saveOverride(String locator, WebworkKeyMaterial material);

  /// Removes the persisted override for [locator].
  Future<void> removeOverride(String locator);
}

/// Volatile [WebworkKeyStore] — keys live only for the session.
///
/// Used by tests and by any build with nowhere durable to put them. It is
/// honest rather than convenient: a run against this store prompts for every
/// key on every launch, which is exactly what "the keys were not persisted"
/// means.
class InMemoryWebworkKeyStore implements WebworkKeyStore {
  WebworkKeyMaterial? _defaultKey;
  WebworkKeyMaterial? _collaborationDefaultKey;
  final Map<String, WebworkKeyMaterial> _overrides = {};

  @override
  Future<WebworkKeyMaterial?> loadDefaultKey() async => _defaultKey;

  @override
  Future<void> saveDefaultKey(WebworkKeyMaterial? material) async =>
      _defaultKey = material;

  @override
  Future<WebworkKeyMaterial?> loadCollaborationDefaultKey() async =>
      _collaborationDefaultKey;

  @override
  Future<void> saveCollaborationDefaultKey(WebworkKeyMaterial? material) async =>
      _collaborationDefaultKey = material;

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
