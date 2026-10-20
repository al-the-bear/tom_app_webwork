/// The D3 §1.4 platform secret store: the one place a *device* holds a secret.
///
/// §1.4 is deliberately narrow about what this is for. Exactly one secret is
/// kept per device — the master key of `settings.webwork.kdbx` — and everything
/// else that is a secret (tokens, document keys) lives *inside* that container,
/// so a device that loses this store loses only its settings file. Documents
/// have their own keys (P8) and are unaffected.
///
/// The port is a port rather than an implementation because the backing store
/// is a platform fact and not a Webwork one: Keychain on macOS/iOS, libsecret
/// on Linux, Credential Manager on Windows, a session-scoped passphrase on the
/// web. All of those are `dart:io`- or Flutter-bound, so the composition root
/// supplies one and core names none — the same arrangement as the storage
/// backends.
library;

import 'package:meta/meta.dart';
import 'package:tom_core_storage/tom_core_storage.dart';

/// Reads and writes device-local secrets by opaque handle.
///
/// A *handle* is not a secret and not a name the user chose; it is an
/// identifier recorded in device settings so a later launch can find the value
/// again (§1.4). It carries no information about what it unlocks, which is why
/// writing it to a plaintext file is not a §1.3 violation.
abstract interface class WebworkSecretStore implements TomCacheKeyStore {
  /// The secret stored under [handle], or null when nothing is.
  ///
  /// A miss is an ordinary answer, not an error: a keychain wiped by a user, a
  /// restored machine, and a first run are all the same situation here.
  @override
  Future<String?> read(String handle);

  /// Stores [secret] under [handle], replacing any current value.
  @override
  Future<void> write(String handle, String secret);

  /// Forgets the secret at [handle], if any.
  Future<void> delete(String handle);
}

/// Which call on a [WebworkSecretStore] failed.
enum WebworkSecretStoreStep { read, write }

/// A platform secret store that could not answer (D3 §1.4).
///
/// Thrown by the settings bootstrap in place of whatever the store threw — a
/// keychain that is locked or denied, a missing entitlement, a platform
/// channel that errored — so a host can tell a *store that failed* from a
/// container that would not open, and from a miss, which is an ordinary
/// answer. The [cause] is the store's own exception, kept for its type and any
/// platform code; it is never a secret, and a host logs those two and nothing
/// else of it (§7.1).
class WebworkSecretStoreException implements Exception {
  /// The call that failed.
  final WebworkSecretStoreStep step;

  /// What the store threw.
  final Object cause;

  const WebworkSecretStoreException(this.step, this.cause);

  @override
  String toString() =>
      'WebworkSecretStoreException(${step.name}: ${cause.runtimeType})';
}

/// Volatile [WebworkSecretStore] — secrets live only for the session.
///
/// Used by tests and by any build with no platform secret store to speak of.
/// It is honest rather than convenient: a run against this store re-mints the
/// settings key every launch, and the *existing* settings container then
/// refuses to open, which is exactly what a lost device secret means.
@visibleForTesting
class WebworkInMemorySecretStore implements WebworkSecretStore {
  final Map<String, String> _secrets = {};

  @override
  Future<String?> read(String handle) async => _secrets[handle];

  @override
  Future<void> write(String handle, String secret) async =>
      _secrets[handle] = secret;

  @override
  Future<void> delete(String handle) async => _secrets.remove(handle);

  /// Forgets everything — the wiped-keychain case.
  Future<void> clear() async => _secrets.clear();
}
