/// The P8 key **port**: what a KDBX key is made of, and where one is kept
/// between sessions.
///
/// This is the key half of the same arrangement `WebworkTokenSource` describes
/// for credentials — a port in core, a KDBX binding beside it, and a volatile
/// implementation for tests. It lives in core rather than in the shell because
/// the D3 §1.2 `keys` group is read by things that have no widget tree: the
/// §1.4 bootstrap opens the settings container before any UI exists, and a sync
/// loop opens a document's container with no prompt available at all.
library;

import 'dart:typed_data';

import 'package:kdbx/kdbx.dart';

/// The key material for one KDBX file (D4 §4.2, key prompt W11).
///
/// A KDBX credential is a passphrase, a key file, or both. The three fields are
/// not three alternatives, though — they sit at two different levels, and the
/// distinction is what the two predicates below are for:
///
/// - [passphrase] and [keyFileBytes] are the *material*. They open a file.
/// - [keyFileLocator] is a *pointer* to material. It is what the `keys` group
///   stores, because D3 §1.3 keeps secrets in the settings container and a
///   path is not the secret — the bytes are, and the bytes are never stored.
///
/// So material read back from settings routinely states a key file it has not
/// resolved. That is [isResolvable] being false while [isEmpty] is also false,
/// and keeping the two apart is what lets the key controller *skip* such an
/// entry at start-up instead of throwing on it.
class WebworkKeyMaterial {
  final String? passphrase;

  /// The key file's contents — present only once something has read them.
  final Uint8List? keyFileBytes;

  /// Where the key file lives (a D3 §2.2 locator), when it is known.
  final String? keyFileLocator;

  const WebworkKeyMaterial({
    this.passphrase,
    this.keyFileBytes,
    this.keyFileLocator,
  });

  /// Whether this states nothing at all — the "no key saved" case.
  bool get isEmpty =>
      (passphrase == null || passphrase!.isEmpty) &&
      (keyFileBytes == null || keyFileBytes!.isEmpty) &&
      (keyFileLocator == null || keyFileLocator!.isEmpty);

  /// Whether [toCredentials] would succeed — i.e. whether enough *material*
  /// (not merely a pointer to it) is present to open a file.
  bool get isResolvable =>
      (passphrase != null && passphrase!.isNotEmpty) ||
      (keyFileBytes != null && keyFileBytes!.isNotEmpty);

  WebworkKeyMaterial copyWith({
    String? passphrase,
    Uint8List? keyFileBytes,
    String? keyFileLocator,
  }) =>
      WebworkKeyMaterial(
        passphrase: passphrase ?? this.passphrase,
        keyFileBytes: keyFileBytes ?? this.keyFileBytes,
        keyFileLocator: keyFileLocator ?? this.keyFileLocator,
      );

  /// Builds kdbx [Credentials] from this material.
  ///
  /// Throws [StateError] when the material is not [isResolvable] — including
  /// the case where a key file is named but unread. A caller that might hold
  /// unresolved material must ask first; a caller that just collected the
  /// material from the W11 prompt cannot be in that state.
  Credentials toCredentials() {
    if (!isResolvable) {
      throw StateError(
        isEmpty
            ? 'A KDBX key needs a passphrase and/or a key file.'
            : 'The key file "$keyFileLocator" has not been read, so this '
                'material cannot open anything yet.',
      );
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

/// Persists KDBX keys across sessions.
///
/// Keys are opaque to this interface: it holds the two default keys and the
/// per-file overrides so a start-up can re-hydrate a `WebworkKeyProvider`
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
