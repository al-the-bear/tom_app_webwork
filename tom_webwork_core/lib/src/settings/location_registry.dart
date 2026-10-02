/// Reading and writing the D3 §1.2 `locations` group.
///
/// The group had a store (`WebworkKdbxLocationStore`) and no consumer — the
/// only one of the wave-1 groups in that state. This is the port the consumers
/// reach it through, and it is deliberately **not** the KDBX store itself:
/// registering a location has to work on a build that persists nothing (D3 §5
/// leaves the browser root no container), and a port with an in-memory
/// implementation is how "this build remembers for the session" is said
/// truthfully rather than by a null check at every call site.
///
/// It lives in core, beside [WebworkStorageLocation] and off the `kdbx` entry
/// point, for the reason the P8 key port does: its consumers are composition
/// roots, and one of them cannot link `package:kdbx` at all.
library;

import 'storage_location.dart';

/// Where the registered storage locations live.
abstract interface class WebworkLocationRegistry {
  /// Every registered location. Empty is the ordinary first-run answer.
  List<WebworkStorageLocation> get locations;

  /// Registers [location], replacing whatever was held for its locator.
  ///
  /// Returns whether it was **persisted**. False is not an error the caller
  /// must handle — the location is registered for this session either way, on
  /// the same terms as every other settings write: "in effect now, gone at
  /// restart" is a materially different promise from "saved", and only the
  /// caller that has somewhere to say so should say it.
  Future<bool> register(WebworkStorageLocation location);

  /// Forgets the location at [locator], if any.
  ///
  /// **Forgetting a location does not touch anything stored at it.** The group
  /// is a list of places the shell offers, not a list of places the user is
  /// allowed to open — nothing consults it before opening a locator, and a
  /// document opened by path works whether or not its location is listed.
  Future<bool> forget(String locator);
}

/// A registry that remembers for the session and no longer.
///
/// What a build with no settings container gets (D3 §5). Opening a second
/// document from the same repository in one sitting is the case it serves, and
/// it is the same decision already made for P8 keys on that platform: an
/// in-session store is the truthful answer, where a store that claimed to
/// persist would not be.
class WebworkInMemoryLocationRegistry implements WebworkLocationRegistry {
  /// Insertion-ordered, keyed by locator — never by display name. Two
  /// locations may share a name: a `notes` repository and a `notes` folder are
  /// not a mistake, so the label is a label and never a key.
  final Map<String, WebworkStorageLocation> _byLocator = {};

  @override
  List<WebworkStorageLocation> get locations =>
      List.unmodifiable(_byLocator.values);

  @override
  Future<bool> register(WebworkStorageLocation location) async {
    _byLocator[location.locator] = location;
    // Never persisted, and that is the answer rather than a failure: the
    // caller renders it as "not saved", which is exactly what happened.
    return false;
  }

  @override
  Future<bool> forget(String locator) async {
    _byLocator.remove(locator);
    return false;
  }
}
