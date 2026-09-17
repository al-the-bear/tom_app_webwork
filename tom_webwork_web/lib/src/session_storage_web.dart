/// The browser half of [openBrowserMedium]'s conditional import: a
/// [BundleMedium] over `window.localStorage`.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:web/web.dart' as web;

BundleMedium openBrowserMediumImpl(String namespace) =>
    BrowserStorageBundleMedium(namespace);

/// A [BundleMedium] whose files are `localStorage` entries under one prefix.
///
/// Every key this medium owns starts with `<namespace>/`, so the origin's
/// storage stays legible and a clear of this medium cannot reach another
/// component's entries — the same reasoning the desktop secret store applies to
/// the keychain namespace.
///
/// **Quota is real and unhandled here.** `localStorage` is a few megabytes per
/// origin, and a write past it throws `QuotaExceededError`. That is left to
/// surface rather than be caught: the journal's entire purpose is that work
/// which could not be delivered is not lost, so a silent discard on a full
/// store would fail the one property it exists for. A caller that wants to
/// degrade gracefully has to decide what to drop, and this class is not in a
/// position to know.
class BrowserStorageBundleMedium extends BundleMedium {
  /// Prefix on every key, including the trailing separator.
  final String prefix;

  BrowserStorageBundleMedium(String namespace) : prefix = '$namespace/';

  web.Storage get _store => web.window.localStorage;

  @override
  bool exists(String path) => _store.getItem(prefix + path) != null;

  @override
  String readString(String path) {
    final value = _store.getItem(prefix + path);
    if (value == null) {
      throw StateError('No such file in browser storage: $path');
    }
    return value;
  }

  @override
  void writeString(String path, String content) =>
      _store.setItem(prefix + path, content);

  @override
  void delete(String path) => _store.removeItem(prefix + path);

  @override
  List<String> listFiles() {
    // Index-walked rather than key-iterated: `Storage` exposes `length` and
    // `key(i)` and nothing else, so this is the only enumeration there is.
    final paths = <String>[];
    for (var i = 0; i < _store.length; i++) {
      final key = _store.key(i);
      if (key != null && key.startsWith(prefix)) {
        paths.add(key.substring(prefix.length));
      }
    }
    return paths..sort();
  }
}
