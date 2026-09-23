/// The browser half of [openBrowserMedium]'s conditional import: a
/// [BundleMedium] over `window.localStorage`.
library;

import 'dart:convert';
import 'dart:typed_data';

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
/// **Values are stored base64.** A [BundleMedium] carries bytes, and
/// `localStorage` is a string map — its values are UTF-16 and a `Storage` has
/// no byte API at all, so arbitrary bytes have to be encoded to survive it.
/// Base64 rather than a tagged scheme that keeps text legible: a discriminator
/// would have to be trusted on the way back out, and a journal entry that
/// decoded under the wrong branch is a corrupted commit rather than a failed
/// read. The cost is 4/3 of the bytes, which lands on the quota below.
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
  Future<bool> exists(String path) async =>
      _store.getItem(prefix + path) != null;

  @override
  Future<Uint8List> readBytes(String path) async {
    final value = _store.getItem(prefix + path);
    if (value == null) {
      throw StateError('No such file in browser storage: $path');
    }
    return base64Decode(value);
  }

  /// Atomic for free: `setItem` replaces a key's whole value in one step, so
  /// the [BundleMedium] contract needs nothing extra here. That matters for the
  /// same reason it does on disk — the D3 §4 journal is the one thing this
  /// medium carries, and a torn entry would be an unparseable queue.
  @override
  Future<void> writeBytes(String path, Uint8List bytes) async =>
      _store.setItem(prefix + path, base64Encode(bytes));

  @override
  Future<void> delete(String path) async => _store.removeItem(prefix + path);

  @override
  Future<List<String>> listFiles() async {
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
